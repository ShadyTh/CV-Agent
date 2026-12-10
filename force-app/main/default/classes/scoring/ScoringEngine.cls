/**
 * Deterministic rubric: scores Candidate Cards against role criteria and ranks them.
 *
 * Weights (CV_Agent_Setting__mdt) are normalised over the categories the role actually uses, so a role without an
 * education requirement is still scored out of 100. A skill requirement is resolved in this order:
 *  1. verified evidence inside a dated role (directly or through an alias implication)  -> MET, full credit
 *  2. verified, but only listed in a skills section                                     -> PARTIAL, listed-only credit
 *  3. a whole-word match in the CV text (lines of "currently learning" and suspicious text excluded)
 *                                                                                       -> INFERRED, text-search credit
 *  4. a claim whose quote could not be verified                                         -> UNVERIFIED, no credit
 *  5. otherwise                                                                          -> NOT_FOUND, no credit
 * A missing skill is NOT_FOUND ("validate in interview"), never NOT_MET: absence of evidence isn't evidence of
 * absence. Candidates are ranked by tier, then score; names are never read here and ties are broken by record id.
 *
 * Pure logic apart from the CvTextSource, which loads one candidate's CV text at a time and only when needed.
 */
public inherited sharing class ScoringEngine {
  private static final Map<String, Integer> CONFIDENCE_RANK = new Map<String, Integer>{
    'Low' => 1,
    'Medium' => 2,
    'High' => 3
  };
  private static final Integer MAX_FOCUS_ITEMS = 6;

  private final CvAgentSettings settings;
  private final SkillNormalizer normalizer;
  private final CvTextSource textSource;

  /**
   * Loads a candidate's stored CV text (for the text-search step).
   */
  public interface CvTextSource {
    CvText load(Id candidateId);
  }

  /**
   * One candidate to score. The name is only carried through for display.
   */
  public class CandidateInput {
    public Id candidateId;
    public String name;
    public CandidateCard card;

    public CandidateInput(Id candidateId, String name, CandidateCard card) {
      this.candidateId = candidateId;
      this.name = name;
      this.card = card;
    }
  }

  /**
   * @param settings weights, credits and thresholds
   * @param normalizer skill aliases and implications
   * @param textSource CV text loader; null disables the text-search step
   */
  public ScoringEngine(
    CvAgentSettings settings,
    SkillNormalizer normalizer,
    CvTextSource textSource
  ) {
    this.settings = settings;
    this.normalizer = normalizer;
    this.textSource = textSource;
  }

  /**
   * @param criteria role criteria (validated here)
   * @param candidates candidates to compare (duplicates ignored)
   * @return results ordered by rank (1 = best)
   * @throws CvValidationException when the criteria can't be scored
   */
  public List<EvaluationResult> evaluate(
    RoleCriteria criteria,
    List<CandidateInput> candidates
  ) {
    criteria.validate();
    Map<String, Decimal> weights = categoryWeights(criteria);
    List<EvaluationResult> results = new List<EvaluationResult>();
    Set<Id> seen = new Set<Id>();
    for (CandidateInput candidate : candidates) {
      if (
        candidate != null &&
        (candidate.candidateId == null || seen.add(candidate.candidateId))
      ) {
        results.add(score(criteria, weights, candidate));
      }
    }
    rank(results);
    for (EvaluationResult result : results) {
      result.explanation = RecommendationFormatter.explain(result);
    }
    return results;
  }

  /**
   * @param criteria role criteria
   * @return points available per category, summing to 100 over the categories the role uses
   */
  @TestVisible
  private Map<String, Decimal> categoryWeights(RoleCriteria criteria) {
    Map<String, Decimal> base = new Map<String, Decimal>();
    if (!criteria.mustHaves.isEmpty()) {
      base.put(EvaluationResult.MUST_HAVE, settings.weightMustHave);
    }
    if (criteria.hasMinYears()) {
      base.put(EvaluationResult.EXPERIENCE, settings.weightExperience);
    }
    if (!criteria.niceToHaves.isEmpty()) {
      base.put(EvaluationResult.NICE_TO_HAVE, settings.weightNiceToHave);
    }
    if (String.isNotBlank(criteria.educationLevel)) {
      base.put(EvaluationResult.EDUCATION, settings.weightEducation);
    }
    Decimal total = 0;
    for (Decimal weight : base.values()) {
      total += weight;
    }
    if (total <= 0) {
      throw new CvValidationException(
        'The scoring weights for these criteria add up to zero.'
      );
    }
    Map<String, Decimal> normalized = new Map<String, Decimal>();
    for (String category : base.keySet()) {
      normalized.put(category, base.get(category) * 100 / total);
    }
    return normalized;
  }

  // ---------------------------------------------------------------- per candidate

  private EvaluationResult score(
    RoleCriteria criteria,
    Map<String, Decimal> weights,
    CandidateInput input
  ) {
    CandidateCard card = input.card == null ? new CandidateCard() : input.card;
    Evidence evidence = new Evidence(
      input.candidateId,
      card,
      normalizer,
      textSource
    );
    EvaluationResult result = new EvaluationResult();
    result.candidateId = input.candidateId;
    result.candidateName = input.name;

    addSkillCriteria(
      result,
      EvaluationResult.MUST_HAVE,
      criteria.mustHaves,
      weights,
      evidence
    );
    addSkillCriteria(
      result,
      EvaluationResult.NICE_TO_HAVE,
      criteria.niceToHaves,
      weights,
      evidence
    );
    addExperienceCriterion(result, criteria, weights, evidence);
    addEducationCriterion(result, criteria, weights, card);
    if (String.isNotBlank(criteria.additionalCriteria)) {
      EvaluationResult.Criterion extra = new EvaluationResult.Criterion();
      extra.category = EvaluationResult.ADDITIONAL;
      extra.requirement = criteria.additionalCriteria.normalizeSpace()
        .abbreviate(255);
      extra.status = EvaluationResult.NOT_ASSESSED;
      extra.note = 'Free-text criteria are not scored by the rubric: assess them in the interview.';
      result.criteria.add(extra);
    }

    totals(result);
    assignTier(result);
    assignConfidence(result, card);
    describe(result, criteria, card);
    return result;
  }

  private void addSkillCriteria(
    EvaluationResult result,
    String category,
    List<String> requirements,
    Map<String, Decimal> weights,
    Evidence evidence
  ) {
    if (requirements.isEmpty()) {
      return;
    }
    Decimal maxPoints = weights.get(category) / requirements.size();
    for (String requirement : requirements) {
      EvaluationResult.Criterion c = resolveSkill(requirement, evidence);
      c.category = category;
      c.maxPoints = maxPoints;
      c.points = maxPoints * c.credit;
      result.criteria.add(c);
      if (category == EvaluationResult.MUST_HAVE) {
        result.mustHaveCredit += c.credit;
      }
    }
  }

  @TestVisible
  private EvaluationResult.Criterion resolveSkill(
    String requirement,
    Evidence evidence
  ) {
    EvaluationResult.Criterion c = new EvaluationResult.Criterion();
    c.requirement = requirement;
    String canonical = normalizer.canonical(requirement);
    String key = SkillNormalizer.key(canonical);
    CandidateCard.Skill direct = evidence.direct.get(key);
    CandidateCard.Skill viaImplication = evidence.implied.get(key);
    CandidateCard.Skill best = evidenceRank(direct) >=
      evidenceRank(viaImplication)
      ? direct
      : viaImplication;
    if (best != null && best != direct) {
      c.matchedVia = best.name;
    }
    String via = c.matchedVia == null ? '' : ' (as ' + c.matchedVia + ')';
    if (evidenceRank(best) == 2) {
      setEvidence(c, EvaluationResult.MET, 1, best);
      c.note = 'Shown in a role' + via + '.';
      return c;
    }
    if (evidenceRank(best) == 1) {
      setEvidence(c, EvaluationResult.PARTIAL, settings.listedOnlyCredit, best);
      c.note = 'Listed' + via + ', but not shown in a role.';
      return c;
    }
    c.matchedVia = null;
    List<Integer> hits = evidence.textHits(key, requirement);
    if (!hits.isEmpty()) {
      c.status = EvaluationResult.INFERRED;
      c.credit = settings.textSearchCredit;
      c.ref = hits[0];
      c.quote = evidence.snippet(hits[0]);
      c.note = 'Mentioned in the CV text, but not extracted as a skill with evidence.';
      return c;
    }
    if (
      direct != null &&
      direct.verified != true &&
      direct.strength != CandidateCard.LEARNING
    ) {
      c.status = EvaluationResult.UNVERIFIED;
      c.note = 'Claimed, but the cited evidence was not found in the CV text.';
      return c;
    }
    if (evidence.card.skills.isEmpty() && evidence.card.experience.isEmpty()) {
      c.status = EvaluationResult.NOT_ASSESSED;
      c.note = 'No skills or roles were extracted from the CV.';
      return c;
    }
    c.status = EvaluationResult.NOT_FOUND;
    c.note = direct != null &&
      direct.strength == CandidateCard.LEARNING
      ? 'Only mentioned as currently being learned.'
      : 'Not mentioned in the CV: validate in the interview.';
    return c;
  }

  private void addExperienceCriterion(
    EvaluationResult result,
    RoleCriteria criteria,
    Map<String, Decimal> weights,
    Evidence evidence
  ) {
    CandidateCard card = evidence.card;
    List<CvDates.Span> relevantSpans = new List<CvDates.Span>();
    Integer datedRoles = 0;
    Integer relevantRoles = 0;
    Boolean imprecise = false;
    Integer firstRef = null;
    Set<String> mustHaveKeys = new Set<String>();
    for (String requirement : criteria.mustHaves) {
      mustHaveKeys.add(SkillNormalizer.key(normalizer.canonical(requirement)));
    }
    for (CandidateCard.Role role : card.experience) {
      Integer startIndex = CvDates.indexOf(role.startMonth);
      Integer endIndex = CvDates.indexOf(role.endMonth);
      if (startIndex == null || endIndex == null) {
        continue;
      }
      datedRoles++;
      if (
        mustHaveKeys.isEmpty() ||
        isRelevant(role, criteria, mustHaveKeys, evidence)
      ) {
        relevantSpans.add(new CvDates.Span(startIndex, endIndex));
        relevantRoles++;
        imprecise = imprecise || role.precision == CvDates.PRECISION_YEAR;
        firstRef = firstRef == null ? role.lineStart : firstRef;
      }
    }
    Integer relevantMonths = CvDates.totalMonths(relevantSpans);
    result.relevantYears = datedRoles == 0
      ? null
      : CvDates.toYears(relevantMonths);
    if (!criteria.hasMinYears()) {
      return;
    }

    EvaluationResult.Criterion c = new EvaluationResult.Criterion();
    c.category = EvaluationResult.EXPERIENCE;
    c.requirement =
      criteria.minYears.stripTrailingZeros().toPlainString() +
      '+ years of relevant experience';
    c.maxPoints = weights.get(EvaluationResult.EXPERIENCE);
    if (datedRoles == 0) {
      c.status = EvaluationResult.NOT_ASSESSED;
      c.note = 'No dated roles in the CV.';
    } else {
      Decimal ratio =
        Decimal.valueOf(relevantMonths) / (criteria.minYears * 12);
      c.credit = ratio >= 1 ? 1 : ratio.setScale(4, RoundingMode.HALF_UP);
      c.status = c.credit >= 1
        ? EvaluationResult.MET
        : (c.credit > 0 ? EvaluationResult.PARTIAL : EvaluationResult.NOT_MET);
      c.ref = firstRef;
      c.note =
        result.relevantYears +
        ' relevant years across ' +
        relevantRoles +
        ' role(s)' +
        (mustHaveKeys.isEmpty()
          ? ' (all roles count: the role has no must-haves)'
          : ' using a must-have') +
        (imprecise ? '; includes year-only dates' : '') +
        '.';
    }
    c.points = c.maxPoints * c.credit;
    result.criteria.add(c);
  }

  /** A role is relevant when it shows a must-have: as a verified in-role skill (or an implication) or in its text. */
  private Boolean isRelevant(
    CandidateCard.Role role,
    RoleCriteria criteria,
    Set<String> mustHaveKeys,
    Evidence evidence
  ) {
    for (String skill : role.skills) {
      Set<String> keys = normalizer.impliedKeys(skill);
      keys.add(SkillNormalizer.key(skill));
      for (String key : keys) {
        if (mustHaveKeys.contains(key)) {
          return true;
        }
      }
    }
    if (role.lineStart == null) {
      return false;
    }
    for (String requirement : criteria.mustHaves) {
      String key = SkillNormalizer.key(normalizer.canonical(requirement));
      for (Integer line : evidence.textHits(key, requirement)) {
        if (line >= role.lineStart && line <= role.lineEnd) {
          return true;
        }
      }
    }
    return false;
  }

  private void addEducationCriterion(
    EvaluationResult result,
    RoleCriteria criteria,
    Map<String, Decimal> weights,
    CandidateCard card
  ) {
    if (String.isBlank(criteria.educationLevel)) {
      return;
    }
    EvaluationResult.Criterion c = new EvaluationResult.Criterion();
    c.category = EvaluationResult.EDUCATION;
    c.requirement = criteria.educationLevel + ' or higher';
    c.maxPoints = weights.get(EvaluationResult.EDUCATION);
    if (String.isBlank(card.highestEducationLevel)) {
      c.status = EvaluationResult.NOT_ASSESSED;
      c.note = card.education.isEmpty()
        ? 'No education in the CV.'
        : 'The education level could not be determined.';
    } else {
      Boolean met =
        EducationLevels.rank(card.highestEducationLevel) >=
        EducationLevels.rank(criteria.educationLevel);
      c.status = met ? EvaluationResult.MET : EvaluationResult.NOT_MET;
      c.credit = met ? 1 : 0;
      c.note = 'Highest level: ' + card.highestEducationLevel + '.';
      for (CandidateCard.Education edu : card.education) {
        if (edu.verified == true && edu.level == card.highestEducationLevel) {
          c.ref = edu.ref;
          c.quote = edu.degree;
          if (edu.levelInferred == true) {
            c.note += ' (level inferred by AI from "' + edu.degree + '")';
          }
          break;
        }
      }
    }
    c.points = c.maxPoints * c.credit;
    result.criteria.add(c);
  }

  // ---------------------------------------------------------------- totals, tier, confidence

  private void totals(EvaluationResult result) {
    Decimal score = 0;
    Decimal available = 0;
    Decimal assessed = 0;
    for (EvaluationResult.Criterion c : result.criteria) {
      c.points = c.points.setScale(2, RoundingMode.HALF_UP);
      score += c.points;
      available += c.maxPoints;
      if (c.status != EvaluationResult.NOT_ASSESSED) {
        assessed += c.maxPoints;
      }
    }
    result.score = score.setScale(1, RoundingMode.HALF_UP);
    result.coveragePct = available == 0
      ? 0
      : Math.round(assessed * 100 / available);
  }

  private void assignTier(EvaluationResult result) {
    if (result.coveragePct < 50) {
      result.tier = EvaluationResult.TIER_INSUFFICIENT;
      result.tierCapReason = 'Less than half of the criteria could be assessed from the CV.';
      return;
    }
    if (result.score >= settings.strongThreshold) {
      result.tier = EvaluationResult.TIER_STRONG;
    } else if (result.score >= settings.moderateThreshold) {
      result.tier = EvaluationResult.TIER_MODERATE;
    } else {
      result.tier = EvaluationResult.TIER_WEAK;
    }
    List<String> blockers = new List<String>();
    for (EvaluationResult.Criterion c : result.criteria) {
      Boolean unevidenced =
        c.status == EvaluationResult.NOT_FOUND ||
        c.status == EvaluationResult.UNVERIFIED;
      if (c.category == EvaluationResult.MUST_HAVE && unevidenced) {
        blockers.add(c.requirement);
      }
    }
    if (result.tier == EvaluationResult.TIER_STRONG && !blockers.isEmpty()) {
      result.tier = EvaluationResult.TIER_MODERATE;
      result.tierCapReason =
        'Capped at Moderate: must-have ' +
        String.join(blockers, ', ') +
        ' not evidenced in the CV.';
    }
  }

  private void assignConfidence(EvaluationResult result, CandidateCard card) {
    String cardConfidence = CONFIDENCE_RANK.containsKey(
        card.dataQuality.confidence
      )
      ? card.dataQuality.confidence
      : 'Low';
    String coverageConfidence = result.coveragePct >= 90
      ? 'High'
      : (result.coveragePct >= 70 ? 'Medium' : 'Low');
    String confidence = lower(cardConfidence, coverageConfidence);
    if (
      !result.criteriaWith(
          EvaluationResult.MUST_HAVE,
          EvaluationResult.INFERRED
        )
        .isEmpty()
    ) {
      confidence = lower(confidence, 'Medium');
    }
    result.confidence = confidence;
  }

  private static String lower(String a, String b) {
    return CONFIDENCE_RANK.get(a) <= CONFIDENCE_RANK.get(b) ? a : b;
  }

  // ---------------------------------------------------------------- strengths, concerns, interview focus

  private void describe(
    EvaluationResult result,
    RoleCriteria criteria,
    CandidateCard card
  ) {
    String must = EvaluationResult.MUST_HAVE;
    String nice = EvaluationResult.NICE_TO_HAVE;
    addListLine(
      result.strengths,
      'Must-haves shown in a role: ',
      requirementsWith(result, must, EvaluationResult.MET)
    );
    addListLine(
      result.strengths,
      'Nice-to-haves shown in a role: ',
      requirementsWith(result, nice, EvaluationResult.MET)
    );
    addListLine(
      result.concerns,
      'Must-haves not found in the CV: ',
      requirementsWith(result, must, EvaluationResult.NOT_FOUND)
    );
    addListLine(
      result.concerns,
      'Must-haves claimed but not verified: ',
      requirementsWith(result, must, EvaluationResult.UNVERIFIED)
    );
    addListLine(
      result.concerns,
      'Must-haves listed but not shown in a role: ',
      requirementsWith(result, must, EvaluationResult.PARTIAL)
    );
    addListLine(
      result.concerns,
      'Must-haves only mentioned in passing: ',
      requirementsWith(result, must, EvaluationResult.INFERRED)
    );

    // Interview focus in priority order: must-have gaps, experience and education, conflicts, the rest.
    for (EvaluationResult.Criterion c : result.criteriaWith(must, null)) {
      if (c.status == EvaluationResult.NOT_FOUND) {
        addFocus(
          result,
          'Ask about hands-on ' +
            c.requirement +
            ' experience (not mentioned in the CV).'
        );
      } else if (c.status == EvaluationResult.UNVERIFIED) {
        addFocus(
          result,
          'Verify ' +
            c.requirement +
            ': claimed, but the evidence could not be confirmed.'
        );
      } else if (c.status == EvaluationResult.PARTIAL) {
        addFocus(
          result,
          'Ask for a recent project that used ' +
            c.requirement +
            ' (listed only).'
        );
      } else if (c.status == EvaluationResult.INFERRED) {
        addFocus(
          result,
          'Probe the depth of ' +
            c.requirement +
            ' (only mentioned in passing).'
        );
      }
    }
    for (EvaluationResult.Criterion c : result.criteria) {
      if (c.category == EvaluationResult.EXPERIENCE) {
        describeExperience(result, c, criteria);
      } else if (c.category == EvaluationResult.EDUCATION) {
        describeEducation(result, c, card);
      }
    }
    for (CandidateCard.Issue issue : card.dataQuality.issues) {
      if (issue.type == CandidateCard.ISSUE_CONFLICT) {
        result.concerns.add('Conflicting data: ' + issue.message);
        addFocus(result, 'Clarify: ' + issue.message);
      }
    }
    if (card.dataQuality.hasSuspiciousContent == true) {
      result.concerns.add(
        'The CV contains text addressed to AI screening tools (ignored for scoring). Review the CV before ' +
        'relying on this evaluation.'
      );
    }
    if (card.dataQuality.confidence == 'Low') {
      result.concerns.add(
        'Low data confidence: parts of the CV may not have been extracted.'
      );
    }

    if (String.isNotBlank(criteria.additionalCriteria)) {
      addFocus(
        result,
        'Assess the additional criteria: ' +
        criteria.additionalCriteria.normalizeSpace().abbreviate(150)
      );
    }
    List<String> missingNice = requirementsWith(
      result,
      nice,
      EvaluationResult.NOT_FOUND
    );
    if (!missingNice.isEmpty()) {
      addFocus(
        result,
        'Nice-to-haves to explore: ' + String.join(missingNice, ', ') + '.'
      );
    }
  }

  private void describeExperience(
    EvaluationResult result,
    EvaluationResult.Criterion c,
    RoleCriteria criteria
  ) {
    String required = criteria.minYears.stripTrailingZeros().toPlainString();
    if (c.status == EvaluationResult.MET) {
      result.strengths.add(
        result.relevantYears +
          ' years of relevant experience (' +
          required +
          ' required).'
      );
    } else if (c.status == EvaluationResult.NOT_ASSESSED) {
      addFocus(result, 'Confirm employment dates: the CV has no dated roles.');
    } else {
      result.concerns.add(
        'Only ' +
          result.relevantYears +
          ' years of relevant experience evidenced (' +
          required +
          ' required).'
      );
      addFocus(
        result,
        'Explore relevant experience beyond what the CV shows (' +
          result.relevantYears +
          ' of ' +
          required +
          ' years evidenced).'
      );
    }
  }

  private void describeEducation(
    EvaluationResult result,
    EvaluationResult.Criterion c,
    CandidateCard card
  ) {
    if (c.status == EvaluationResult.MET) {
      result.strengths.add(
        'Education: ' +
          card.highestEducationLevel +
          ' (' +
          c.requirement +
          ' required).'
      );
    } else if (c.status == EvaluationResult.NOT_MET) {
      result.concerns.add(
        'Education: ' +
          card.highestEducationLevel +
          ' (' +
          c.requirement +
          ' required).'
      );
    } else {
      addFocus(
        result,
        'Confirm education (' +
          c.requirement +
          ' required; not stated in the CV).'
      );
    }
  }

  private static List<String> requirementsWith(
    EvaluationResult result,
    String category,
    String status
  ) {
    List<String> names = new List<String>();
    for (EvaluationResult.Criterion c : result.criteriaWith(category, status)) {
      names.add(
        c.requirement +
        (c.matchedVia == null ? '' : ' (as ' + c.matchedVia + ')')
      );
    }
    return names;
  }

  private static void addListLine(
    List<String> target,
    String prefix,
    List<String> items
  ) {
    if (!items.isEmpty()) {
      target.add(prefix + String.join(items, ', ') + '.');
    }
  }

  private static void addFocus(EvaluationResult result, String item) {
    if (
      result.interviewFocus.size() < MAX_FOCUS_ITEMS &&
      !result.interviewFocus.contains(item)
    ) {
      result.interviewFocus.add(item);
    }
  }

  // ---------------------------------------------------------------- ranking

  private static void rank(List<EvaluationResult> results) {
    results.sort(new RankComparator());
    Boolean anyStrong = false;
    for (Integer i = 0; i < results.size(); i++) {
      results[i].rank = i + 1;
      anyStrong = anyStrong || results[i].tier == EvaluationResult.TIER_STRONG;
    }
    if (!anyStrong && !results.isEmpty()) {
      results[0].isBestAvailable = true;
    }
  }

  /** Tier, then score, must-have credit, coverage and record id (stable; never the name). */
  private class RankComparator implements Comparator<EvaluationResult> {
    public Integer compare(EvaluationResult a, EvaluationResult b) {
      // A capped Moderate never outranks a Strong candidate, whatever the points.
      Integer byTier = descending(
        EvaluationResult.tierRank(a.tier),
        EvaluationResult.tierRank(b.tier)
      );
      if (byTier != 0) {
        return byTier;
      }
      Integer byScore = descending(a.score, b.score);
      if (byScore != 0) {
        return byScore;
      }
      Integer byMustHaves = descending(a.mustHaveCredit, b.mustHaveCredit);
      if (byMustHaves != 0) {
        return byMustHaves;
      }
      Integer byCoverage = descending(a.coveragePct, b.coveragePct);
      if (byCoverage != 0) {
        return byCoverage;
      }
      return String.valueOf(a.candidateId)
        .compareTo(String.valueOf(b.candidateId));
    }

    private Integer descending(Decimal x, Decimal y) {
      Decimal left = x == null ? 0 : x;
      Decimal right = y == null ? 0 : y;
      return left == right ? 0 : (left > right ? -1 : 1);
    }
  }

  // ---------------------------------------------------------------- evidence for one candidate

  /** 2 = verified in a role, 1 = verified and listed only, 0 = no usable evidence */
  private static Integer evidenceRank(CandidateCard.Skill skill) {
    if (
      skill == null ||
      skill.verified != true ||
      skill.strength == CandidateCard.LEARNING
    ) {
      return 0;
    }
    return skill.strength == CandidateCard.IN_ROLE ? 2 : 1;
  }

  private static void setEvidence(
    EvaluationResult.Criterion c,
    String status,
    Decimal credit,
    CandidateCard.Skill skill
  ) {
    c.status = status;
    c.credit = credit;
    c.ref = skill.ref;
    c.quote = skill.quote;
  }

  /**
   * A candidate's skills indexed by key (directly and through implications), plus lazy whole-word search of the
   * CV text with the lines that must never count as evidence excluded.
   */
  @TestVisible
  private class Evidence {
    public final Id candidateId;
    public final CandidateCard card;
    private final SkillNormalizer normalizer;
    private final CvTextSource textSource;
    public final Map<String, CandidateCard.Skill> direct = new Map<String, CandidateCard.Skill>();
    public final Map<String, CandidateCard.Skill> implied = new Map<String, CandidateCard.Skill>();
    public final Set<Integer> excludedLines = new Set<Integer>();
    private final Map<String, List<Integer>> hitsByKey = new Map<String, List<Integer>>();
    private CvText text;
    private Boolean textLoaded = false;

    public Evidence(
      Id candidateId,
      CandidateCard card,
      SkillNormalizer normalizer,
      CvTextSource textSource
    ) {
      this.candidateId = candidateId;
      this.card = card;
      this.normalizer = normalizer;
      this.textSource = textSource;
      for (CandidateCard.Skill skill : card.skills) {
        String key = SkillNormalizer.key(skill.name);
        Integer strength = ScoringEngine.evidenceRank(skill);
        if (
          !direct.containsKey(key) ||
          strength > ScoringEngine.evidenceRank(direct.get(key))
        ) {
          direct.put(key, skill);
        }
        if (strength > 0) {
          for (String impliedKey : normalizer.impliedKeys(skill.name)) {
            if (
              strength > ScoringEngine.evidenceRank(implied.get(impliedKey))
            ) {
              implied.put(impliedKey, skill);
            }
          }
        }
        if (skill.strength == CandidateCard.LEARNING && skill.ref != null) {
          excludedLines.add(skill.ref);
        }
      }
      for (CandidateCard.Issue issue : card.dataQuality.issues) {
        if (issue.type == CandidateCard.ISSUE_SUSPICIOUS) {
          excludedLines.addAll(issue.refs);
        }
      }
    }

    /**
     * @return lines with a whole-word mention of the requirement, its aliases or a skill that implies it
     */
    public List<Integer> textHits(String key, String requirement) {
      if (hitsByKey.containsKey(key)) {
        return hitsByKey.get(key);
      }
      List<Integer> hits = new List<Integer>();
      CvText cv = loadText();
      if (cv != null) {
        Set<String> terms = normalizer.searchTerms(
          normalizer.canonical(requirement)
        );
        terms.add(SkillNormalizer.stripQualifier(requirement));
        List<Pattern> patterns = new List<Pattern>();
        for (String term : terms) {
          patterns.add(ScoringEngine.wordPattern(term));
        }
        for (
          Integer lineNumber = 1; lineNumber <= cv.lineCount(); lineNumber++
        ) {
          if (excludedLines.contains(lineNumber)) {
            continue;
          }
          String line = cv.line(lineNumber);
          for (Pattern p : patterns) {
            if (p.matcher(line).find()) {
              hits.add(lineNumber);
              break;
            }
          }
        }
      }
      hitsByKey.put(key, hits);
      return hits;
    }

    public String snippet(Integer lineNumber) {
      CvText cv = loadText();
      String line = cv == null ? null : cv.line(lineNumber);
      return line == null
        ? null
        : line.trim().replaceAll('^[-*\u2022]\\s*', '').abbreviate(120);
    }

    private CvText loadText() {
      if (!textLoaded) {
        textLoaded = true;
        text = textSource == null ||
          candidateId == null
          ? null
          : textSource.load(candidateId);
      }
      return text;
    }
  }

  /**
   * Whole-word pattern. Short or all-caps terms ("JS", "CRM", "SOQL") are matched case-sensitively so that
   * acronyms don't match ordinary words.
   */
  @TestVisible
  private static Pattern wordPattern(String term) {
    // equals(), not ==: Apex string == ignores case.
    Boolean caseSensitive =
      term.length() <= 3 || term.equals(term.toUpperCase());
    return Pattern.compile(
      (caseSensitive ? '' : '(?i)') +
        '(?<![A-Za-z0-9])' +
        Pattern.quote(term) +
        '(?![A-Za-z0-9])'
    );
  }
}
