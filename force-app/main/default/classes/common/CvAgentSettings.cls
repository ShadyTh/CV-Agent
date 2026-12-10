/**
 * Typed access to CV_Agent_Setting__mdt (record "Default").
 *
 * The shipped values are also the code defaults, so the agent keeps working if the record is missing or a field
 * is blank. The values that change scores are hashed into a rubric version that every evaluation stores, so a
 * score can always be traced back to the weights and thresholds that produced it.
 */
public inherited sharing class CvAgentSettings {
  public static final String DEFAULT_RECORD = 'Default';

  @TestVisible
  private static CV_Agent_Setting__mdt testOverride;
  private static CvAgentSettings cached;

  public final Decimal weightMustHave;
  public final Decimal weightExperience;
  public final Decimal weightNiceToHave;
  public final Decimal weightEducation;
  public final Decimal strongThreshold;
  public final Decimal moderateThreshold;
  public final Decimal listedOnlyCredit;
  public final Decimal textSearchCredit;
  public final Decimal conflictToleranceYears;
  public final Integer maxFileSizeMb;
  public final Integer maxFilesPerBatch;
  public final Integer maxCandidatesPerComparison;
  public final Integer maxCandidatesFullTextQa;
  public final Integer maxCandidatesDigestQa;
  public final Integer chainBudget;
  public final String transcribeTemplate;
  public final String extractTemplate;
  public final String answerTemplate;
  public final String judgeTemplate;

  /**
   * @return the settings for this transaction (read once, then cached)
   */
  public static CvAgentSettings get() {
    if (cached == null) {
      cached = new CvAgentSettings(
        testOverride != null
          ? testOverride
          : CV_Agent_Setting__mdt.getInstance(DEFAULT_RECORD)
      );
    }
    return cached;
  }

  /**
   * Test hook: use the given values (unset fields fall back to the defaults) for the rest of the transaction.
   * @param values in-memory settings record
   */
  @TestVisible
  private static void useForTest(CV_Agent_Setting__mdt values) {
    testOverride = values;
    cached = null;
  }

  private CvAgentSettings(CV_Agent_Setting__mdt r) {
    weightMustHave = valueOr(r?.Weight_Must_Have__c, 50);
    weightExperience = valueOr(r?.Weight_Experience__c, 25);
    weightNiceToHave = valueOr(r?.Weight_Nice_To_Have__c, 15);
    weightEducation = valueOr(r?.Weight_Education__c, 10);
    strongThreshold = valueOr(r?.Strong_Threshold__c, 75);
    moderateThreshold = valueOr(r?.Moderate_Threshold__c, 55);
    listedOnlyCredit = valueOr(r?.Listed_Only_Credit__c, 0.6);
    textSearchCredit = valueOr(r?.Text_Search_Credit__c, 0.5);
    conflictToleranceYears = valueOr(r?.Conflict_Tolerance_Years__c, 1);
    maxFileSizeMb = valueOr(r?.Max_File_Size_MB__c, 10).intValue();
    maxFilesPerBatch = valueOr(r?.Max_Files_Per_Batch__c, 20).intValue();
    maxCandidatesPerComparison = valueOr(
        r?.Max_Candidates_Per_Comparison__c,
        15
      )
      .intValue();
    maxCandidatesFullTextQa = valueOr(r?.Max_Candidates_Full_Text_QA__c, 5)
      .intValue();
    maxCandidatesDigestQa = valueOr(r?.Max_Candidates_Digest_QA__c, 30)
      .intValue();
    chainBudget = valueOr(r?.Chain_Budget__c, 4).intValue();
    transcribeTemplate = textOr(
      r?.Transcribe_Template__c,
      'CV_Transcribe_Document'
    );
    extractTemplate = textOr(
      r?.Extract_Template__c,
      'CV_Extract_Candidate_Card'
    );
    answerTemplate = textOr(r?.Answer_Template__c, 'CV_Answer_Question');
    judgeTemplate = textOr(r?.Judge_Template__c, 'CV_Judge_Requirements');
  }

  /**
   * Short, stable hash of every value that can change a score or a tier.
   * @return e.g. "R-1a2b3c4d"
   */
  public String rubricVersion() {
    // Plain, trailing-zero-free numbers so 0.6 and 0.60 hash the same.
    List<String> parts = new List<String>();
    for (
      Decimal value : new List<Decimal>{
        weightMustHave,
        weightExperience,
        weightNiceToHave,
        weightEducation,
        strongThreshold,
        moderateThreshold,
        listedOnlyCredit,
        textSearchCredit
      }
    ) {
      parts.add(value.stripTrailingZeros().toPlainString());
    }
    Blob digest = Crypto.generateDigest(
      'SHA-256',
      Blob.valueOf(String.join(parts, '|'))
    );
    return 'R-' + EncodingUtil.convertToHex(digest).left(8);
  }

  private static Decimal valueOr(Decimal value, Decimal fallback) {
    return value == null ? fallback : value;
  }

  private static String textOr(String value, String fallback) {
    return String.isBlank(value) ? fallback : value;
  }
}
