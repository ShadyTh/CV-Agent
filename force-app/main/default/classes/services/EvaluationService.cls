/**
 * Compares candidates for a role: criteria from a job opening or given ad hoc, scored by the deterministic
 * ScoringEngine, explained by RecommendationFormatter and saved as one Candidate_Evaluation__c per candidate.
 *
 * Who is compared: the candidates named, or else every processed candidate of the opening (or, with ad hoc criteria
 * and no opening, every processed candidate the user can see). Above Max_Candidates_Per_Comparison__c (15) the pool is
 * shortlisted by the number of required skills their CVs show, and the summary says so. Pure Apex: no AI call, so the
 * same cards and criteria always give the same ranking.
 */
public with sharing class EvaluationService {
  private static final Integer MAX_POOL = 200;
  private static final List<String> PROCESSED = new List<String>{
    CandidateRepository.STATUS_READY,
    CandidateRepository.STATUS_NEEDS_REVIEW
  };

  public class Request {
    public Job_Opening__c opening;
    /** Ad hoc criteria; when they hold any requirement they replace the opening's criteria */
    public RoleCriteria criteria;
    /** Candidates to compare (queried with RecordResolver.CANDIDATE_FIELDS); empty means the whole pool */
    public List<Candidate__c> candidates = new List<Candidate__c>();
  }

  public class Outcome {
    public String comparisonId;
    public RoleCriteria criteria;
    public String rubricVersion;
    public List<EvaluationResult> ranked = new List<EvaluationResult>();
    /** Evaluation id by candidate id */
    public Map<Id, Id> evaluationIds = new Map<Id, Id>();
    public List<String> notes = new List<String>();
    public String summary;

    public Boolean noStrongMatch() {
      return !ranked.isEmpty() && ranked[0].isBestAvailable == true;
    }
  }

  /**
   * @param request what to compare
   * @return the ranking, saved, with its summary
   * @throws CvValidationException when there are no criteria, no processed candidates or too many named
   */
  public Outcome evaluate(Request request) {
    if (
      !Schema.SObjectType.Candidate_Evaluation__c.isAccessible() ||
      !Schema.SObjectType.Candidate__c.isAccessible()
    ) {
      throw new CvValidationException(
        'You don\'t have access to candidate evaluations. Ask your administrator for the CV Agent Recruiter permission set.'
      );
    }
    CvAgentSettings settings = CvAgentSettings.get();
    Outcome outcome = new Outcome();
    outcome.criteria = criteriaFor(request);
    outcome.criteria.validate();
    outcome.rubricVersion = settings.rubricVersion();

    List<Candidate__c> pool = poolFor(request, outcome, settings);
    List<ScoringEngine.CandidateInput> inputs = inputsFor(pool, outcome);
    if (inputs.isEmpty()) {
      throw new CvValidationException(
        'None of these candidates could be evaluated.'
      );
    }
    outcome.ranked = new ScoringEngine(
        settings,
        SkillNormalizer.get(),
        new StoredCvText()
      )
      .evaluate(outcome.criteria, inputs);
    outcome.comparisonId = UUID.randomUUID().toString();
    outcome.evaluationIds = EvaluationRepository.save(
      outcome.comparisonId,
      outcome.criteria,
      outcome.ranked,
      outcome.rubricVersion
    );
    String summary = RecommendationFormatter.rankingSummary(
      outcome.ranked,
      outcome.criteria,
      outcome.rubricVersion
    );
    if (!outcome.notes.isEmpty()) {
      summary += '\n\n' + String.join(outcome.notes, '\n');
    }
    outcome.summary = summary;
    return outcome;
  }

  private static RoleCriteria criteriaFor(Request request) {
    RoleCriteria adHoc = request.criteria;
    if (adHoc != null && !adHoc.isEmpty()) {
      adHoc.openingId = request.opening?.Id;
      if (String.isBlank(adHoc.roleTitle)) {
        adHoc.roleTitle = request.opening != null
          ? request.opening.Name + ' (custom criteria)'
          : 'the role';
      }
      return adHoc;
    }
    if (request.opening != null) {
      return RoleCriteria.fromOpening(request.opening);
    }
    throw new CvValidationException(
      'Name an opening, or give the role\'s criteria: must-have skills, nice-to-have skills, minimum years of experience or education level.'
    );
  }

  private static List<Candidate__c> poolFor(
    Request request,
    Outcome outcome,
    CvAgentSettings settings
  ) {
    Integer max = settings.maxCandidatesPerComparison;
    List<Candidate__c> pool;
    Boolean named = request.candidates != null && !request.candidates.isEmpty();
    if (named) {
      if (request.candidates.size() > max) {
        throw new CvValidationException(
          'Compare at most ' + max + ' candidates at a time.'
        );
      }
      pool = request.candidates;
    } else {
      pool = Database.queryWithBinds(
        'SELECT ' +
          RecordResolver.CANDIDATE_FIELDS +
          ' FROM Candidate__c WHERE Processing_Status__c IN :processed' +
          (request.opening != null ? ' AND Job_Opening__c = :openingId' : '') +
          ' ORDER BY CreatedDate, Id LIMIT ' +
          MAX_POOL,
        new Map<String, Object>{
          'processed' => PROCESSED,
          'openingId' => request.opening?.Id
        },
        AccessLevel.USER_MODE
      );
      if (pool.size() == MAX_POOL) {
        outcome.notes.add(
          'Only the first ' +
            MAX_POOL +
            ' processed candidates were considered.'
        );
      }
    }

    List<Candidate__c> ready = new List<Candidate__c>();
    List<String> skipped = new List<String>();
    for (Candidate__c candidate : pool) {
      if (PROCESSED.contains(candidate.Processing_Status__c)) {
        ready.add(candidate);
      } else {
        skipped.add(
          candidate.Name + ' (' + candidate.Processing_Status__c + ')'
        );
      }
    }
    if (!skipped.isEmpty()) {
      outcome.notes.add(
        'Not evaluated (CV not processed): ' + String.join(skipped, ', ') + '.'
      );
    }
    if (ready.isEmpty()) {
      throw new CvValidationException(
        'No processed candidates to evaluate' +
          (request.opening != null ? ' for ' + request.opening.Name : '') +
          '.' +
          (named
            ? ''
            : ' Upload CVs to the opening, or name the candidates to compare.')
      );
    }
    if (ready.size() > max) {
      Integer total = ready.size();
      ready = shortlist(ready, outcome.criteria, max);
      outcome.notes.add(
        'Shortlisted ' +
          max +
          ' of ' +
          total +
          ' candidates by how many of the required skills their CVs show; name candidates to compare others.'
      );
    }
    return ready;
  }

  /**
   * Keeps the candidates whose CVs show the most must-have skills (counted twice) and nice-to-have skills, with
   * verified evidence; ties go to more total experience, then record id. Names are never used.
   */
  @TestVisible
  private static List<Candidate__c> shortlist(
    List<Candidate__c> candidates,
    RoleCriteria criteria,
    Integer max
  ) {
    SkillNormalizer normalizer = SkillNormalizer.get();
    Map<String, Integer> weightByRequirement = new Map<String, Integer>();
    Map<String, Set<String>> keysByRequirement = new Map<String, Set<String>>();
    Set<String> skillNames = new Set<String>();
    for (String skill : criteria.niceToHaves) {
      weightByRequirement.put(normalizer.canonical(skill), 1);
    }
    for (String skill : criteria.mustHaves) {
      weightByRequirement.put(normalizer.canonical(skill), 2);
    }
    for (String requirement : weightByRequirement.keySet()) {
      Set<String> keys = new Set<String>();
      for (String term : normalizer.searchTerms(requirement)) {
        String canonicalName = normalizer.canonical(term);
        keys.add(SkillNormalizer.key(canonicalName));
        skillNames.add(canonicalName);
      }
      keysByRequirement.put(requirement, keys);
    }

    Map<Id, Set<String>> metByCandidate = new Map<Id, Set<String>>();
    if (!skillNames.isEmpty()) {
      for (Candidate_Skill__c row : [
        SELECT Candidate__c, Name
        FROM Candidate_Skill__c
        WHERE
          Candidate__c IN :candidates
          AND Evidence_Verified__c = TRUE
          AND Name IN :skillNames
        WITH USER_MODE
        LIMIT 10000
      ]) {
        String rowKey = SkillNormalizer.key(row.Name);
        for (String requirement : keysByRequirement.keySet()) {
          if (keysByRequirement.get(requirement).contains(rowKey)) {
            if (!metByCandidate.containsKey(row.Candidate__c)) {
              metByCandidate.put(row.Candidate__c, new Set<String>());
            }
            metByCandidate.get(row.Candidate__c).add(requirement);
          }
        }
      }
    }

    List<ShortlistEntry> entries = new List<ShortlistEntry>();
    for (Candidate__c candidate : candidates) {
      Integer points = 0;
      for (
        String requirement : metByCandidate.containsKey(candidate.Id)
          ? metByCandidate.get(candidate.Id)
          : new Set<String>()
      ) {
        points += weightByRequirement.get(requirement);
      }
      entries.add(new ShortlistEntry(candidate, points));
    }
    entries.sort();
    List<Candidate__c> kept = new List<Candidate__c>();
    for (Integer i = 0; i < Math.min(max, entries.size()); i++) {
      kept.add(entries[i].candidate);
    }
    return kept;
  }

  private class ShortlistEntry implements Comparable {
    final Candidate__c candidate;
    final Integer points;

    ShortlistEntry(Candidate__c candidate, Integer points) {
      this.candidate = candidate;
      this.points = points;
    }

    public Integer compareTo(Object other) {
      ShortlistEntry that = (ShortlistEntry) other;
      if (points != that.points) {
        return points > that.points ? -1 : 1;
      }
      Decimal mine = candidate.Total_Experience_Years__c == null
        ? 0
        : candidate.Total_Experience_Years__c;
      Decimal theirs = that.candidate.Total_Experience_Years__c == null
        ? 0
        : that.candidate.Total_Experience_Years__c;
      if (mine != theirs) {
        return mine > theirs ? -1 : 1;
      }
      return String.valueOf(candidate.Id)
        .compareTo(String.valueOf(that.candidate.Id));
    }
  }

  private static List<ScoringEngine.CandidateInput> inputsFor(
    List<Candidate__c> candidates,
    Outcome outcome
  ) {
    Map<Id, Candidate__c> cards = new Map<Id, Candidate__c>(
      [
        SELECT Id, Card_JSON__c
        FROM Candidate__c
        WHERE Id IN :candidates
        WITH USER_MODE
      ]
    );
    List<ScoringEngine.CandidateInput> inputs = new List<ScoringEngine.CandidateInput>();
    List<String> unreadable = new List<String>();
    for (Candidate__c candidate : candidates) {
      CandidateCard card;
      try {
        card = CandidateCard.fromJson(cards.get(candidate.Id)?.Card_JSON__c);
      } catch (CvAgentException e) {
        card = null;
      }
      if (card == null) {
        unreadable.add(candidate.Name);
        continue;
      }
      inputs.add(
        new ScoringEngine.CandidateInput(candidate.Id, candidate.Name, card)
      );
    }
    if (!unreadable.isEmpty()) {
      outcome.notes.add(
        'Not evaluated (Candidate Card missing or unreadable; process the CV again): ' +
          String.join(unreadable, ', ') +
          '.'
      );
    }
    return inputs;
  }

  /**
   * Loads one candidate's stored CV text, in user mode, when the rubric needs to search it.
   */
  private inherited sharing class StoredCvText implements ScoringEngine.CvTextSource {
    public CvText load(Id candidateId) {
      List<Candidate__c> rows = [
        SELECT CV_Text__c
        FROM Candidate__c
        WHERE Id = :candidateId
        WITH USER_MODE
      ];
      return rows.isEmpty() ? null : new CvText(rows[0].CV_Text__c);
    }
  }
}
