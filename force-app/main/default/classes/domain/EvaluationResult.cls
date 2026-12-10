/**
 * One candidate's result in one comparison, as produced by ScoringEngine and persisted as Candidate_Evaluation__c.
 */
public inherited sharing class EvaluationResult {
  // Criterion categories
  public static final String MUST_HAVE = 'MUST_HAVE';
  public static final String EXPERIENCE = 'EXPERIENCE';
  public static final String NICE_TO_HAVE = 'NICE_TO_HAVE';
  public static final String EDUCATION = 'EDUCATION';
  public static final String ADDITIONAL = 'ADDITIONAL';

  // Criterion statuses
  /** Verified evidence inside a dated role (full credit) */
  public static final String MET = 'MET';
  /** Verified, but only listed in a skills section (partial credit); or experience below the minimum */
  public static final String PARTIAL = 'PARTIAL';
  /** Found only by searching the CV text (partial credit) */
  public static final String INFERRED = 'INFERRED';
  /** The CV was searched and doesn't mention it: validate in interview */
  public static final String NOT_FOUND = 'NOT_FOUND';
  /** Assessable and below the requirement */
  public static final String NOT_MET = 'NOT_MET';
  /** Claimed, but the cited quote wasn't found in the CV */
  public static final String UNVERIFIED = 'UNVERIFIED';
  /** No data to judge (no dated roles, no education section, free-text criteria) */
  public static final String NOT_ASSESSED = 'NOT_ASSESSED';

  // Tiers (Fit_Tier global value set)
  public static final String TIER_STRONG = 'Strong';
  public static final String TIER_MODERATE = 'Moderate';
  public static final String TIER_WEAK = 'Weak';
  public static final String TIER_INSUFFICIENT = 'Insufficient Data';

  private static final Map<String, Integer> TIER_RANKS = new Map<String, Integer>{
    TIER_STRONG => 4,
    TIER_MODERATE => 3,
    TIER_WEAK => 2,
    TIER_INSUFFICIENT => 1
  };

  /**
   * @param tier a tier value
   * @return 4 (Strong) .. 1 (Insufficient Data), 0 when unknown: tiers rank before scores
   */
  public static Integer tierRank(String tier) {
    return tier != null && TIER_RANKS.containsKey(tier)
      ? TIER_RANKS.get(tier)
      : 0;
  }

  public Id candidateId;
  public String candidateName;
  public Decimal score;
  public Integer coveragePct;
  public Decimal relevantYears;
  public String tier;
  /** Why the tier was capped below what the score alone would give, if it was */
  public String tierCapReason;
  public String confidence;
  public Integer rank;
  public Boolean isBestAvailable = false;
  /** Sum of must-have credits: the first tie-breaker */
  public Decimal mustHaveCredit = 0;
  public List<Criterion> criteria = new List<Criterion>();
  public List<String> strengths = new List<String>();
  public List<String> concerns = new List<String>();
  public List<String> interviewFocus = new List<String>();
  public String explanation;

  /**
   * One scored requirement, with its evidence.
   */
  public class Criterion {
    public String category;
    public String requirement;
    public String status;
    /** 0..1 */
    public Decimal credit = 0;
    public Decimal maxPoints = 0;
    public Decimal points = 0;
    public Integer ref;
    public String quote;
    /** The candidate's skill that satisfied the requirement through an implication, e.g. GitHub Actions for CI/CD */
    public String matchedVia;
    public String note;
  }

  /**
   * @param category criterion category
   * @return points earned in that category
   */
  public Decimal pointsFor(String category) {
    Decimal total = 0;
    for (Criterion c : criteria) {
      if (c.category == category) {
        total += c.points;
      }
    }
    return total;
  }

  /**
   * @param category criterion category
   * @return maximum points in that category
   */
  public Decimal maxPointsFor(String category) {
    Decimal total = 0;
    for (Criterion c : criteria) {
      if (c.category == category) {
        total += c.maxPoints;
      }
    }
    return total;
  }

  /**
   * @param category criterion category
   * @param status criterion status
   * @return the criteria matching both
   */
  public List<Criterion> criteriaWith(String category, String status) {
    List<Criterion> matches = new List<Criterion>();
    for (Criterion c : criteria) {
      if (c.category == category && (status == null || c.status == status)) {
        matches.add(c);
      }
    }
    return matches;
  }
}
