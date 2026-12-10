/**
 * The Candidate Card (schema v1), stored as JSON in Candidate__c.Card_JSON__c.
 *
 * Every value carries how it was established (status), where it came from (1-based line of CV_Text__c and a short
 * quote) and whether Apex verified that quote. Nothing is silently resolved: a conflict keeps both sides, a missing
 * value is an explicit MISSING, and data-quality issues are listed with their evidence lines.
 *
 * Built by CandidateCardAnalyzer from the LLM's raw extraction; read by the scoring engine, the Q&A service and the
 * candidateCard LWC.
 */
public inherited sharing class CandidateCard {
  public static final String SCHEMA_VERSION = '1';

  // Value statuses
  public static final String EXTRACTED = 'EXTRACTED';
  public static final String INFERRED = 'INFERRED';
  public static final String MISSING = 'MISSING';
  public static final String CONFLICTING = 'CONFLICTING';

  // Skill evidence strengths
  public static final String IN_ROLE = 'IN_ROLE';
  public static final String LISTED_ONLY = 'LISTED_ONLY';
  public static final String LEARNING = 'LEARNING';

  // Issue types
  public static final String ISSUE_MISSING = 'MISSING';
  public static final String ISSUE_INFERRED = 'INFERRED';
  public static final String ISSUE_CONFLICT = 'CONFLICT';
  public static final String ISSUE_UNVERIFIED = 'UNVERIFIED';
  public static final String ISSUE_OVERLAP = 'OVERLAP';
  public static final String ISSUE_GAP_NOTE = 'GAP_NOTE';
  public static final String ISSUE_SUSPICIOUS = 'SUSPICIOUS_CONTENT';
  public static final String ISSUE_TRUNCATED = 'TRUNCATED';

  // Issue severities
  public static final String SEVERITY_INFO = 'INFO';
  public static final String SEVERITY_WARNING = 'WARNING';
  public static final String SEVERITY_HIGH = 'HIGH';

  public String schemaVersion = SCHEMA_VERSION;
  public Person person = new Person();
  public Value headline;
  public Value currentCompany;
  /** AI-written summary; always status INFERRED and labelled as AI-generated. */
  public Value summary;
  public List<Role> experience = new List<Role>();
  public TotalExperience totalExperience = new TotalExperience();
  public List<Skill> skills = new List<Skill>();
  public List<Education> education = new List<Education>();
  public String highestEducationLevel;
  public List<Value> certifications = new List<Value>();
  public List<Value> languages = new List<Value>();
  public DataQuality dataQuality = new DataQuality();
  public Provenance provenance = new Provenance();

  /**
   * A single value with its evidence.
   */
  public class Value {
    public String value;
    public String status;
    /** 1-based line in CV_Text__c */
    public Integer ref;
    public String quote;
    public Boolean verified;
    public String note;
  }

  public class Person {
    public Value fullName;
    public Value email;
    public Value phone;
    public Value location;
    public List<Value> links = new List<Value>();
  }

  public class Role {
    public String title;
    public String company;
    public String startRaw;
    public String endRaw;
    /** "YYYY-MM", null when unparseable */
    public String startMonth;
    /** "YYYY-MM", null when unparseable; the as-of month for current roles */
    public String endMonth;
    public Boolean isCurrent = false;
    /** MONTH, YEAR (inferred months) or UNKNOWN */
    public String precision;
    public Integer months;
    public Integer lineStart;
    public Integer lineEnd;
    public Boolean verified;
    /** Canonical skills with verified evidence inside this role's lines */
    public List<String> skills = new List<String>();
    public List<Value> highlights = new List<Value>();
  }

  public class TotalExperience {
    public Value claimed;
    public Decimal claimedYears;
    public Boolean claimedIsMinimum;
    public Decimal computedYears;
    /** EXTRACTED, INFERRED (imprecise dates), MISSING or CONFLICTING (claim vs computed) */
    public String status;
    public String note;
  }

  public class Skill {
    /** Canonical name (Skill_Alias__mdt) */
    public String name;
    public String rawMention;
    public String category;
    /** IN_ROLE, LISTED_ONLY or LEARNING */
    public String strength;
    public Integer ref;
    public String quote;
    public Boolean verified;
    /** Indexes into experience[] of the roles whose lines hold the evidence */
    public List<Integer> roleIndexes = new List<Integer>();
    /** Qualifier written next to the skill, e.g. "basic" in "Apex (basic)" */
    public String qualifier;
  }

  public class Education {
    public String degree;
    public String level;
    /** True when the level came from the LLM, not from the degree text */
    public Boolean levelInferred = false;
    public String institution;
    public Integer ref;
    public Boolean verified;
  }

  public class DataQuality {
    public Integer completenessPct;
    public String confidence;
    public Decimal verificationRate;
    public Boolean hasSuspiciousContent = false;
    public Boolean needsReview = false;
    public List<String> reviewReasons = new List<String>();
    public List<Issue> issues = new List<Issue>();
  }

  public class Issue {
    public String type;
    public String field;
    public String severity;
    public String message;
    public List<Integer> refs = new List<Integer>();
  }

  public class Provenance {
    public String fileName;
    public String contentDocumentId;
    public String textSource;
    public String extractionVersion;
    public String promptTemplate;
    public String model;
    public String extractedAt;
    /** The date "Present" was resolved against */
    public String asOf;
  }

  /**
   * @param type issue type
   * @return number of issues of that type
   */
  public Integer issueCount(String type) {
    Integer count = 0;
    for (Issue issue : dataQuality.issues) {
      if (issue.type == type) {
        count++;
      }
    }
    return count;
  }

  public Boolean hasIssue(String type) {
    return issueCount(type) > 0;
  }

  /**
   * @return the Processing_Status__c this card leads to: Needs Review when a human must look first, else Ready
   */
  public String processingStatus() {
    return dataQuality.needsReview == true ? 'Needs Review' : 'Ready';
  }

  /**
   * @return compact JSON (nulls omitted)
   */
  public String toJson() {
    return JSON.serialize(this, true);
  }

  /**
   * @param json stored card JSON
   * @return the card, or null for blank input
   * @throws CvAgentException when the JSON can't be read
   */
  public static CandidateCard fromJson(String json) {
    if (String.isBlank(json)) {
      return null;
    }
    try {
      return (CandidateCard) System.JSON.deserialize(json, CandidateCard.class);
    } catch (JSONException e) {
      throw new CvAgentException(
        'The stored Candidate Card could not be read. Re-process the CV.'
      );
    }
  }
}
