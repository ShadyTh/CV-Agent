/**
 * Reads and writes candidates for the ingestion pipeline.
 *
 * Writes here are system mode on purpose: recruiters can read every derived field (card, CV text, scores' inputs)
 * but can't edit them (field-level security), so that what is scored can only come from the CV. The pipeline
 * writes these fields after the entry point (CvIngestionService) has checked that the user may add the files to
 * the opening. Contact fields stay editable by the record owner for corrections.
 */
public inherited sharing class CandidateRepository {
  public static final String STATUS_QUEUED = 'Queued';
  public static final String STATUS_PROCESSING = 'Processing';
  public static final String STATUS_READY = 'Ready';
  public static final String STATUS_NEEDS_REVIEW = 'Needs Review';
  public static final String STATUS_FAILED = 'Failed';

  private static final Integer MAX_TOP_SKILLS = 10;
  private static final Pattern VALID_EMAIL = Pattern.compile(
    '^[A-Za-z0-9._%+\\-\']+@[A-Za-z0-9\\-]+(\\.[A-Za-z0-9\\-]+)*\\.[A-Za-z]{2,}$'
  );
  private static final Map<String, String> EXPERIENCE_STATUS = new Map<String, String>{
    CandidateCard.EXTRACTED => 'Extracted',
    CandidateCard.INFERRED => 'Inferred',
    CandidateCard.MISSING => 'Missing',
    CandidateCard.CONFLICTING => 'Conflicting'
  };
  private static final Map<String, String> SKILL_STRENGTH = new Map<String, String>{
    CandidateCard.IN_ROLE => 'In Role',
    CandidateCard.LISTED_ONLY => 'Listed Only'
  };

  /**
   * @param candidateId candidate to process
   * @return the candidate with the fields the pipeline needs, or null when it no longer exists
   */
  public static Candidate__c forProcessing(Id candidateId) {
    List<Candidate__c> rows = [
      SELECT
        Id,
        Name,
        Job_Opening__c,
        Source_Document_Id__c,
        Source_File_Name__c,
        Source_File_Type__c,
        CV_Text__c,
        Text_Source__c,
        Processing_Status__c
      FROM Candidate__c
      WHERE Id = :candidateId
      WITH SYSTEM_MODE
    ];
    return rows.isEmpty() ? null : rows[0];
  }

  public static void markProcessing(Id candidateId) {
    write(
      new Candidate__c(
        Id = candidateId,
        Processing_Status__c = STATUS_PROCESSING,
        Processing_Error__c = null
      )
    );
  }

  /**
   * @param candidateId candidate
   * @param reason user-safe reason
   */
  public static void markFailed(Id candidateId, String reason) {
    write(
      new Candidate__c(
        Id = candidateId,
        Processing_Status__c = STATUS_FAILED,
        Processing_Error__c = reason?.abbreviate(255),
        Processed_At__c = System.now()
      )
    );
  }

  /**
   * Stores the CV text, the source of truth every line reference points into.
   * @param candidate candidate (its CV_Text__c and Text_Source__c are updated in memory too)
   * @param text extracted text
   */
  public static void saveText(
    Candidate__c candidate,
    CvTextExtractor.Result text
  ) {
    candidate.CV_Text__c = text.text;
    candidate.Text_Source__c = text.textSource;
    write(
      new Candidate__c(
        Id = candidate.Id,
        CV_Text__c = text.text,
        Text_Source__c = text.textSource
      )
    );
  }

  /**
   * Saves the card, the header fields derived from it and the skill rows (replacing earlier ones).
   * Skills the CV describes as being learned stay on the card only: they earn no credit, so they are not rows.
   * @param candidate candidate
   * @param card verified card
   */
  public static void saveCard(Candidate__c candidate, CandidateCard card) {
    Candidate__c row = toRecord(candidate, card);
    write(row);
    List<Candidate_Skill__c> previous = [
      SELECT Id
      FROM Candidate_Skill__c
      WHERE Candidate__c = :candidate.Id
      WITH SYSTEM_MODE
    ];
    if (!previous.isEmpty()) {
      Database.delete(previous, AccessLevel.SYSTEM_MODE);
    }
    List<Candidate_Skill__c> skills = toSkillRecords(candidate.Id, card);
    if (!skills.isEmpty()) {
      Database.insert(skills, AccessLevel.SYSTEM_MODE);
    }
  }

  @TestVisible
  private static Candidate__c toRecord(
    Candidate__c candidate,
    CandidateCard card
  ) {
    CandidateCard.Person person = card.person;
    String fullName = valueOf(person.fullName);
    String email = valueOf(person.email);
    Candidate__c row = new Candidate__c(
      Id = candidate.Id,
      Name = String.isNotBlank(fullName)
        ? fullName.abbreviate(80)
        : candidate.Name,
      Email__c = email != null && VALID_EMAIL.matcher(email).matches()
        ? email
        : null,
      Phone__c = valueOf(person.phone)?.abbreviate(40),
      Location__c = valueOf(person.location)?.abbreviate(120),
      Headline__c = valueOf(card.headline)?.abbreviate(255),
      Current_Company__c = valueOf(card.currentCompany)?.abbreviate(255),
      Summary__c = valueOf(card.summary)?.abbreviate(5000),
      Total_Experience_Years__c = card.totalExperience.computedYears,
      Claimed_Experience__c = valueOf(card.totalExperience.claimed)
        ?.abbreviate(80),
      Experience_Status__c = EXPERIENCE_STATUS.get(card.totalExperience.status),
      Highest_Education_Level__c = card.highestEducationLevel,
      Top_Skills__c = topSkills(card),
      Completeness_Pct__c = card.dataQuality.completenessPct,
      Data_Confidence__c = card.dataQuality.confidence,
      Issue_Count__c = card.dataQuality.issues.size(),
      Conflict_Count__c = card.issueCount(CandidateCard.ISSUE_CONFLICT),
      Has_Suspicious_Content__c = card.dataQuality.hasSuspiciousContent == true,
      Card_JSON__c = card.toJson(),
      Extraction_Version__c = card.provenance.extractionVersion?.abbreviate(40),
      Processing_Status__c = card.processingStatus(),
      Processing_Error__c = card.dataQuality.needsReview == true
        ? String.join(card.dataQuality.reviewReasons, ' ').abbreviate(255)
        : null,
      Processed_At__c = System.now()
    );
    return row;
  }

  @TestVisible
  private static List<Candidate_Skill__c> toSkillRecords(
    Id candidateId,
    CandidateCard card
  ) {
    Map<String, Candidate_Skill__c> byKey = new Map<String, Candidate_Skill__c>();
    for (CandidateCard.Skill skill : card.skills) {
      String strength = SKILL_STRENGTH.get(skill.strength);
      String key = (candidateId +
        '|' +
        SkillNormalizer.key(skill.name))
        .left(120);
      if (
        strength == null ||
        String.isBlank(skill.name) ||
        byKey.containsKey(key)
      ) {
        continue;
      }
      byKey.put(
        key,
        new Candidate_Skill__c(
          Candidate__c = candidateId,
          Name = skill.name.abbreviate(80),
          Raw_Mention__c = skill.rawMention?.abbreviate(255),
          Category__c = skill.category,
          Evidence_Strength__c = strength,
          Evidence_Verified__c = skill.verified == true,
          Line_Ref__c = skill.ref,
          Quote__c = skill.quote?.abbreviate(255),
          Unique_Key__c = key
        )
      );
    }
    return byKey.values();
  }

  /**
   * @return up to ten verified skills, used in a role first, then listed
   */
  private static String topSkills(CandidateCard card) {
    List<String> names = new List<String>();
    for (
      String strength : new List<String>{
        CandidateCard.IN_ROLE,
        CandidateCard.LISTED_ONLY
      }
    ) {
      for (CandidateCard.Skill skill : card.skills) {
        if (
          names.size() < MAX_TOP_SKILLS &&
          skill.verified == true &&
          skill.strength == strength &&
          !names.contains(skill.name)
        ) {
          names.add(skill.name);
        }
      }
    }
    return names.isEmpty() ? null : String.join(names, ', ').abbreviate(255);
  }

  private static String valueOf(CandidateCard.Value value) {
    return value == null || String.isBlank(value.value) ? null : value.value;
  }

  private static void write(Candidate__c row) {
    Database.update(row, AccessLevel.SYSTEM_MODE);
  }
}
