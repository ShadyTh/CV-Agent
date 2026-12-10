/**
 * Finds candidates by structured facts and by words in their CVs, and shows one candidate's card.
 *
 * - Skills match the verified Candidate_Skill__c rows, through aliases and implications (GitHub Actions counts for
 *   CI/CD). Every skill asked for must match. Mentions that only a text search finds are left to the evaluation,
 *   which credits them as "mentioned in passing".
 * - Keywords are searched as whole words in the CV text, and every hit comes back with its line, so the recruiter
 *   can check it. Every keyword must appear.
 * - Results are alphabetical. Search finds; only the evaluation ranks.
 *
 * Large text fields are never selected for lists. CV text is loaded only to locate keyword hits, for at most
 * SCAN_LIMIT candidates; above that, SOSL narrows the set first (its index can lag a few minutes behind new CVs).
 */
public with sharing class CandidateSearchService {
  @TestVisible
  private static final Integer SCAN_LIMIT = 50;
  private static final Integer MAX_SHOWN = 20;
  private static final Integer MAX_POOL = 500;
  private static final Integer MAX_HITS_PER_KEYWORD = 2;
  private static final Integer MAX_SUMMARY = 6000;
  private static final Integer MAX_CARD = 9000;
  private static final List<String> PROCESSED = new List<String>{
    CandidateRepository.STATUS_READY,
    CandidateRepository.STATUS_NEEDS_REVIEW
  };
  private static final List<String> PENDING = new List<String>{
    CandidateRepository.STATUS_QUEUED,
    CandidateRepository.STATUS_PROCESSING
  };
  private static final Pattern WORD_SUFFIX = Pattern.compile(
    '(?i)([a-z]{4,}?)(ings|ing|ers|er|ed|es|s|ments|ment|ship|ions|ion|e)'
  );
  private static final Pattern SOSL_RESERVED = Pattern.compile(
    '([?&|!{}\\[\\]()^~*:\\\\"\'+\\-])'
  );

  /**
   * What to search for. At least one filter (or an opening) is required.
   */
  public class Filters {
    public Job_Opening__c opening;
    public List<String> skills = new List<String>();
    /** Minimum total experience in years, computed from the role dates */
    public Decimal minYears;
    public String educationLevel;
    public List<String> keywords = new List<String>();

    public Boolean isEmpty() {
      return opening == null &&
        skills.isEmpty() &&
        minYears == null &&
        String.isBlank(educationLevel) &&
        keywords.isEmpty();
    }
  }

  /**
   * One candidate that matched, with the evidence for each skill and keyword.
   */
  public class Match {
    public Candidate__c candidate;
    public List<String> evidence = new List<String>();

    Match(Candidate__c candidate) {
      this.candidate = candidate;
    }
  }

  public class Result {
    public List<Match> matches = new List<Match>();
    /** CVs of the opening that are still being processed, so weren't searched */
    public Integer pending = 0;
    /** Candidates the search index found that weren't checked because of SCAN_LIMIT */
    public Integer notChecked = 0;
    public String summary;

    public List<Id> candidateIds() {
      List<Id> ids = new List<Id>();
      for (Match m : matches) {
        ids.add(m.candidate.Id);
      }
      return ids;
    }
  }

  /**
   * @param filters what to search for
   * @return the matching candidates (alphabetical) and a plain-text summary
   * @throws CvValidationException when no filter is given or a filter is invalid
   */
  public Result find(Filters filters) {
    validate(filters);
    List<Match> matches = new List<Match>();
    for (Candidate__c candidate : pool(filters)) {
      matches.add(new Match(candidate));
    }
    Result result = new Result();
    if (!filters.skills.isEmpty()) {
      matches = withSkills(matches, filters.skills);
    }
    if (!filters.keywords.isEmpty()) {
      matches = withKeywords(matches, filters.keywords, result);
    }
    result.matches = matches;
    result.pending = filters.opening == null
      ? 0
      : pendingCount(filters.opening.Id);
    result.summary = summarize(filters, result);
    return result;
  }

  /**
   * @param candidate a candidate queried with RecordResolver.CANDIDATE_FIELDS
   * @param comparisonId optional: adds the candidate's evaluation from that comparison
   * @return the card as text, or the processing status when there is no card yet
   */
  public String card(Candidate__c candidate, String comparisonId) {
    List<Candidate__c> rows = [
      SELECT Id, Card_JSON__c
      FROM Candidate__c
      WHERE Id = :candidate.Id
      WITH USER_MODE
    ];
    String json = rows.isEmpty() ? null : rows[0].Card_JSON__c;
    if (
      !PROCESSED.contains(candidate.Processing_Status__c) ||
      String.isBlank(json)
    ) {
      return notReady(candidate);
    }
    String text = CandidateCardFormatter.digest(
      candidate,
      CandidateCard.fromJson(json)
    );
    // The closing line matters to the agent: without an evaluation there is no score, strength or concern to show.
    String closing = String.isBlank(comparisonId)
      ? 'Not evaluated here: a score, strengths and concerns come from evaluating ' +
        candidate.Name +
        ' for a role.'
      : evaluation(candidate, comparisonId.trim());
    Integer room = Math.max(MAX_CARD - closing.length() - 2, MAX_CARD / 2);
    return (text.abbreviate(room) + '\n\n' + closing).abbreviate(MAX_CARD);
  }

  /**
   * @param candidate a candidate that has no card
   * @return its processing state in words
   */
  public static String notReady(Candidate__c candidate) {
    String status = candidate.Processing_Status__c;
    if (PENDING.contains(status)) {
      return candidate.Name +
        '\'s CV is still being processed (' +
        status +
        '). Ask again in a minute.';
    }
    return candidate.Name +
      ': no Candidate Card' +
      (status == null ? '' : ' (status ' + status + ')') +
      (String.isBlank(candidate.Processing_Error__c)
        ? '.'
        : '. ' + candidate.Processing_Error__c) +
      ' The owner can process the CV again from the opening\'s page.';
  }

  // ---------------------------------------------------------------- pool and filters

  private static void validate(Filters filters) {
    if (filters.isEmpty()) {
      throw new CvValidationException(
        'Say what to search for: an opening, skills, minimum years of experience, an education level or words in the CV.'
      );
    }
    if (
      filters.minYears != null &&
      (filters.minYears < 0 ||
      filters.minYears > 50)
    ) {
      throw new CvValidationException(
        'Minimum years of experience must be between 0 and 50.'
      );
    }
    if (String.isNotBlank(filters.educationLevel)) {
      String level = EducationLevels.normalize(filters.educationLevel);
      if (level == null) {
        throw new CvValidationException(
          'Education level must be one of: ' +
            String.join(EducationLevels.LADDER, ', ') +
            '.'
        );
      }
      filters.educationLevel = level;
    }
    for (String keyword : filters.keywords) {
      if (keyword.trim().length() < 2) {
        throw new CvValidationException(
          'Search words need at least two characters.'
        );
      }
    }
  }

  private static List<Candidate__c> pool(Filters filters) {
    List<String> conditions = new List<String>{
      'Processing_Status__c IN :processed'
    };
    Map<String, Object> binds = new Map<String, Object>{
      'processed' => PROCESSED
    };
    if (filters.opening != null) {
      conditions.add('Job_Opening__c = :openingId');
      binds.put('openingId', filters.opening.Id);
    }
    if (filters.minYears != null) {
      conditions.add('Total_Experience_Years__c >= :minYears');
      binds.put('minYears', filters.minYears);
    }
    if (String.isNotBlank(filters.educationLevel)) {
      conditions.add('Highest_Education_Level__c IN :levels');
      binds.put('levels', levelsAtLeast(filters.educationLevel));
    }
    return Database.queryWithBinds(
      'SELECT ' +
        RecordResolver.CANDIDATE_FIELDS +
        ' FROM Candidate__c WHERE ' +
        String.join(conditions, ' AND ') +
        ' ORDER BY Name, Id LIMIT ' +
        MAX_POOL,
      binds,
      AccessLevel.USER_MODE
    );
  }

  private static List<String> levelsAtLeast(String level) {
    List<String> levels = new List<String>();
    for (String candidateLevel : EducationLevels.LADDER) {
      if (EducationLevels.rank(candidateLevel) >= EducationLevels.rank(level)) {
        levels.add(candidateLevel);
      }
    }
    return levels;
  }

  /**
   * Keeps the candidates with verified evidence for every skill; the strongest evidence is reported.
   */
  private static List<Match> withSkills(
    List<Match> matches,
    List<String> skills
  ) {
    if (matches.isEmpty()) {
      return matches;
    }
    SkillNormalizer normalizer = SkillNormalizer.get();
    // requirement (as asked) → keys of the canonical skills that satisfy it
    Map<String, Set<String>> acceptedKeys = new Map<String, Set<String>>();
    Set<String> skillNames = new Set<String>();
    for (String skill : skills) {
      String canonicalName = normalizer.canonical(skill);
      Set<String> keys = new Set<String>();
      for (String term : normalizer.searchTerms(canonicalName)) {
        String termCanonical = normalizer.canonical(term);
        keys.add(SkillNormalizer.key(termCanonical));
        skillNames.add(termCanonical);
      }
      acceptedKeys.put(canonicalName, keys);
    }
    Map<Id, Match> byId = new Map<Id, Match>();
    for (Match m : matches) {
      byId.put(m.candidate.Id, m);
    }
    Set<Id> ids = byId.keySet();
    // candidate → requirement → best row
    Map<Id, Map<String, Candidate_Skill__c>> best = new Map<Id, Map<String, Candidate_Skill__c>>();
    for (Candidate_Skill__c row : [
      SELECT Candidate__c, Name, Evidence_Strength__c, Line_Ref__c, Quote__c
      FROM Candidate_Skill__c
      WHERE
        Candidate__c IN :ids
        AND Evidence_Verified__c = TRUE
        AND Name IN :skillNames
      WITH USER_MODE
      ORDER BY Line_Ref__c
      LIMIT 5000
    ]) {
      String rowKey = SkillNormalizer.key(row.Name);
      for (String requirement : acceptedKeys.keySet()) {
        if (!acceptedKeys.get(requirement).contains(rowKey)) {
          continue;
        }
        if (!best.containsKey(row.Candidate__c)) {
          best.put(row.Candidate__c, new Map<String, Candidate_Skill__c>());
        }
        Candidate_Skill__c current = best.get(row.Candidate__c)
          .get(requirement);
        if (
          current == null ||
          (current.Evidence_Strength__c != 'In Role' &&
          row.Evidence_Strength__c == 'In Role')
        ) {
          best.get(row.Candidate__c).put(requirement, row);
        }
      }
    }
    List<Match> kept = new List<Match>();
    for (Match m : matches) {
      Map<String, Candidate_Skill__c> found = best.get(m.candidate.Id);
      if (found == null || found.size() < acceptedKeys.size()) {
        continue;
      }
      for (String requirement : acceptedKeys.keySet()) {
        Candidate_Skill__c row = found.get(requirement);
        Boolean via = !SkillNormalizer.key(row.Name)
          .equals(SkillNormalizer.key(requirement));
        m.evidence.add(
          requirement +
            ': ' +
            (row.Evidence_Strength__c == 'In Role'
              ? 'shown in a role'
              : 'listed only') +
            (via ? ', as ' + row.Name : '') +
            (row.Line_Ref__c == null
              ? ''
              : ' (line ' + row.Line_Ref__c.intValue() + ')')
        );
      }
      kept.add(m);
    }
    return kept;
  }

  /**
   * Keeps the candidates whose CV text contains every keyword (or an alias of it) as a whole word.
   */
  private static List<Match> withKeywords(
    List<Match> matches,
    List<String> keywords,
    Result result
  ) {
    if (matches.isEmpty()) {
      return matches;
    }
    List<Match> scope = matches;
    if (scope.size() > SCAN_LIMIT) {
      Set<Id> indexed = searchIndex(keywords, scope);
      scope = new List<Match>();
      for (Match m : matches) {
        if (indexed.contains(m.candidate.Id)) {
          if (scope.size() < SCAN_LIMIT) {
            scope.add(m);
          } else {
            result.notChecked++;
          }
        }
      }
    }
    Map<Id, Match> byId = new Map<Id, Match>();
    for (Match m : scope) {
      byId.put(m.candidate.Id, m);
    }
    Set<Id> ids = byId.keySet();
    Map<Id, String> texts = new Map<Id, String>();
    for (Candidate__c row : [
      SELECT Id, CV_Text__c
      FROM Candidate__c
      WHERE Id IN :ids
      WITH USER_MODE
    ]) {
      texts.put(row.Id, row.CV_Text__c);
    }

    SkillNormalizer normalizer = SkillNormalizer.get();
    Map<String, List<Pattern>> patternsByKeyword = new Map<String, List<Pattern>>();
    for (String keyword : keywords) {
      Set<String> terms = normalizer.searchTerms(normalizer.canonical(keyword));
      terms.remove(keyword.trim());
      List<Pattern> patterns = new List<Pattern>{
        keywordPattern(keyword.trim())
      };
      for (String term : terms) {
        patterns.add(SkillNormalizer.wordPattern(term));
      }
      patternsByKeyword.put(keyword.trim(), patterns);
    }

    List<Match> kept = new List<Match>();
    for (Match m : scope) {
      CvText text = new CvText(texts.get(m.candidate.Id));
      List<String> evidence = new List<String>();
      for (String keyword : patternsByKeyword.keySet()) {
        List<String> hits = hits(text, patternsByKeyword.get(keyword));
        if (hits.isEmpty()) {
          evidence = null;
          break;
        }
        evidence.add('"' + keyword + '": ' + String.join(hits, '; '));
      }
      if (evidence != null) {
        m.evidence.addAll(evidence);
        kept.add(m);
      }
    }
    return kept;
  }

  /**
   * Whole-word pattern for a search word that also finds its other forms: "mentoring" finds mentor, mentored and
   * mentorship; "integration" finds integrate and integrated. Only the last word of a phrase varies. Acronyms and
   * short words (SOQL, CRM, JS) are matched exactly.
   * @param term a search word or phrase
   * @return compiled pattern
   */
  @TestVisible
  private static Pattern keywordPattern(String term) {
    Integer lastSpace = term.lastIndexOf(' ');
    String head = lastSpace < 0 ? '' : term.substring(0, lastSpace + 1);
    String word = term.substring(lastSpace + 1);
    if (
      word.length() < 4 ||
      word.equals(word.toUpperCase()) ||
      !word.isAlpha()
    ) {
      return SkillNormalizer.wordPattern(term);
    }
    Matcher suffix = WORD_SUFFIX.matcher(word);
    String stem = suffix.matches() ? suffix.group(1) : word;
    return Pattern.compile(
      '(?i)(?<![A-Za-z0-9])' +
        Pattern.quote(head + stem) +
        '(?:e|e?(?:s|es|d|ed|ing|ings|er|ers|ment|ments|ship|ion|ions))?(?![A-Za-z0-9])'
    );
  }

  private static List<String> hits(CvText text, List<Pattern> patterns) {
    List<String> found = new List<String>();
    for (Integer lineNumber = 1; lineNumber <= text.lineCount(); lineNumber++) {
      String line = text.line(lineNumber);
      for (Pattern p : patterns) {
        if (p.matcher(line).find()) {
          found.add(
            'line ' +
              lineNumber +
              ' "' +
              line.trim().replaceAll('^[-*•]\\s*', '').abbreviate(100) +
              '"'
          );
          break;
        }
      }
      if (found.size() >= MAX_HITS_PER_KEYWORD) {
        break;
      }
    }
    return found;
  }

  /**
   * Narrows a large pool with the search index before CV texts are loaded.
   */
  @TestVisible
  private static Set<Id> searchIndex(List<String> keywords, List<Match> scope) {
    List<String> phrases = new List<String>();
    for (String keyword : keywords) {
      phrases.add(
        '"' + SOSL_RESERVED.matcher(keyword.trim()).replaceAll('\\\\$1') + '"'
      );
    }
    String searchText = String.join(phrases, ' AND ');
    List<String> scopeIds = new List<String>();
    for (Match m : scope) {
      scopeIds.add(m.candidate.Id);
    }
    // Dynamic SOSL for user mode; the words are escaped above and the ids come from a query.
    List<List<SObject>> found = Search.query(
      'FIND {' +
        searchText +
        '} IN ALL FIELDS RETURNING Candidate__c(Id WHERE Id IN (\'' +
        String.join(scopeIds, '\',\'') +
        '\')) LIMIT 2000',
      AccessLevel.USER_MODE
    );
    Set<Id> ids = new Set<Id>();
    for (SObject row : found[0]) {
      ids.add(row.Id);
    }
    return ids;
  }

  private static Integer pendingCount(Id openingId) {
    return [
      SELECT COUNT()
      FROM Candidate__c
      WHERE Job_Opening__c = :openingId AND Processing_Status__c IN :PENDING
      WITH USER_MODE
    ];
  }

  // ---------------------------------------------------------------- text

  private static String evaluation(
    Candidate__c candidate,
    String comparisonId
  ) {
    List<Candidate_Evaluation__c> rows = [
      SELECT
        Role_Title__c,
        Rank__c,
        Compared_Count__c,
        Rubric_Version__c,
        Explanation__c,
        Strengths__c,
        Concerns__c,
        Interview_Focus__c
      FROM Candidate_Evaluation__c
      WHERE Comparison_Id__c = :comparisonId AND Candidate__c = :candidate.Id
      WITH USER_MODE
      LIMIT 1
    ];
    if (rows.isEmpty()) {
      return candidate.Name +
        ' was not part of the latest evaluation, so there is no score, strengths or concerns for them yet: ' +
        'evaluate them for the role first.';
    }
    Candidate_Evaluation__c e = rows[0];
    List<String> lines = new List<String>{
      'Evaluation for ' +
      e.Role_Title__c +
      ' (rank ' +
      e.Rank__c?.intValue() +
      ' of ' +
      e.Compared_Count__c?.intValue() +
      ', rubric ' +
      e.Rubric_Version__c +
      '):',
      e.Explanation__c
    };
    addSection(lines, 'Strengths', e.Strengths__c);
    addSection(lines, 'Concerns', e.Concerns__c);
    addSection(lines, 'Interview focus', e.Interview_Focus__c);
    return String.join(lines, '\n');
  }

  private static void addSection(
    List<String> lines,
    String title,
    String body
  ) {
    if (String.isNotBlank(body)) {
      lines.add(title + ':\n' + body);
    }
  }

  private static String summarize(Filters filters, Result result) {
    String criteria = describe(filters);
    List<String> lines = new List<String>();
    if (result.matches.isEmpty()) {
      lines.add('No candidates match ' + criteria + '.');
      if (!filters.skills.isEmpty()) {
        lines.add(
          'Skills count only when the CV shows them (verified); try fewer skills, or search the CV text with keywords.'
        );
      }
    } else {
      lines.add(
        'Found ' +
          result.matches.size() +
          ' candidate' +
          (result.matches.size() == 1 ? '' : 's') +
          ' matching ' +
          criteria +
          ':'
      );
      for (Integer i = 0; i < Math.min(result.matches.size(), MAX_SHOWN); i++) {
        lines.add(line(result.matches[i]));
      }
      if (result.matches.size() > MAX_SHOWN) {
        lines.add(
          '(' +
            (result.matches.size() - MAX_SHOWN) +
            ' more not shown: narrow the search.)'
        );
      }
    }
    if (result.notChecked > 0) {
      lines.add(
        result.notChecked +
        ' more candidates may mention these words but were not checked: narrow the search.'
      );
    }
    if (result.pending > 0) {
      lines.add(
        result.pending +
          (result.pending == 1
            ? ' CV of this opening is'
            : ' CVs of this opening are') +
          ' still being processed and could not be searched.'
      );
    }
    if (!result.matches.isEmpty()) {
      lines.add(
        'Results are alphabetical, not ranked. Evaluate the candidates against the role for a ranking.'
      );
    }
    return String.join(lines, '\n').abbreviate(MAX_SUMMARY);
  }

  private static String line(Match m) {
    Candidate__c c = m.candidate;
    List<String> facts = new List<String>{ c.Name };
    if (String.isNotBlank(c.Headline__c)) {
      facts.add(c.Headline__c);
    }
    if (c.Job_Opening__r?.Name != null) {
      facts.add('applied to ' + c.Job_Opening__r.Name);
    }
    if (c.Total_Experience_Years__c != null) {
      facts.add(
        c.Total_Experience_Years__c.stripTrailingZeros().toPlainString() +
          ' yrs experience' +
          (c.Experience_Status__c == 'Conflicting'
            ? ' (conflicts with the stated total)'
            : '')
      );
    }
    if (String.isNotBlank(c.Highest_Education_Level__c)) {
      facts.add(c.Highest_Education_Level__c);
    }
    facts.add('data confidence ' + c.Data_Confidence__c);
    if (c.Processing_Status__c == CandidateRepository.STATUS_NEEDS_REVIEW) {
      facts.add('needs review');
    }
    if (c.Has_Suspicious_Content__c == true) {
      facts.add('CV contains text aimed at AI tools');
    }
    String text = '- ' + String.join(facts, '; ');
    if (!m.evidence.isEmpty()) {
      text += '\n  ' + String.join(m.evidence, '\n  ');
    }
    return text;
  }

  private static String describe(Filters filters) {
    List<String> parts = new List<String>();
    if (!filters.skills.isEmpty()) {
      parts.add('skills ' + String.join(filters.skills, ', '));
    }
    if (filters.minYears != null) {
      parts.add(
        'at least ' +
          filters.minYears.stripTrailingZeros().toPlainString() +
          ' years of total experience'
      );
    }
    if (String.isNotBlank(filters.educationLevel)) {
      parts.add('education ' + filters.educationLevel + ' or higher');
    }
    if (!filters.keywords.isEmpty()) {
      parts.add('CV mentions "' + String.join(filters.keywords, '", "') + '"');
    }
    String text = parts.isEmpty()
      ? 'all processed candidates'
      : String.join(parts, '; ');
    return filters.opening == null
      ? text
      : text + ' (opening ' + filters.opening.Name + ')';
  }
}
