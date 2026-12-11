/**
 * Accepts CV files for a job opening and starts processing them: one placeholder candidate and one
 * CvProcessingJob per file, so CVs are processed in parallel and one bad file can't hold up the others.
 *
 * Checks, all before anything is written:
 * - the opening is readable by the user;
 * - every file is attached to that opening and readable by the user, which stops a caller from passing arbitrary
 *   file ids;
 * - format (PDF, DOCX, TXT; legacy .doc gets a "convert" message), size and batch limits.
 * Duplicates are rejected by the database: Dedupe_Key__c (opening + file checksum) is unique, so the same file
 * uploaded twice, even under another name or at the same moment, creates one candidate.
 */
public with sharing class CvIngestionService {
  public static final String QUEUED = 'QUEUED';
  public static final String DUPLICATE = 'DUPLICATE';
  public static final String REJECTED_UNSUPPORTED_FORMAT = 'REJECTED_UNSUPPORTED_FORMAT';
  public static final String REJECTED_TOO_LARGE = 'REJECTED_TOO_LARGE';
  public static final String REJECTED_EMPTY = 'REJECTED_EMPTY';
  public static final String REJECTED_NOT_ATTACHED = 'REJECTED_NOT_ATTACHED';
  public static final String FAILED = 'FAILED';

  private static final Map<String, String> FILE_TYPES = new Map<String, String>{
    'pdf' => 'PDF',
    'docx' => 'DOCX',
    'txt' => 'TXT'
  };

  /**
   * What happened to one file.
   */
  public class FileResult {
    @AuraEnabled
    public String contentDocumentId;
    @AuraEnabled
    public String fileName;
    /** QUEUED, DUPLICATE or one of the REJECTED_ / FAILED outcomes */
    @AuraEnabled
    public String outcome;
    @AuraEnabled
    public String message;
    /** The new candidate, or the existing one for a duplicate */
    @AuraEnabled
    public Id candidateId;

    FileResult(String contentDocumentId, String fileName) {
      this.contentDocumentId = contentDocumentId;
      this.fileName = fileName;
    }

    FileResult set(String outcome, String message) {
      this.outcome = outcome;
      this.message = message;
      return this;
    }
  }

  /**
   * @param openingId job opening the CVs apply to
   * @param contentDocumentIds uploaded files, attached to the opening
   * @return one result per distinct file id, in the order given
   * @throws CvValidationException when the opening isn't accessible, no files are given or too many are
   */
  public List<FileResult> ingest(Id openingId, List<Id> contentDocumentIds) {
    requireOpening(openingId);
    List<Id> ids = distinct(contentDocumentIds);
    CvAgentSettings settings = CvAgentSettings.get();
    if (ids.isEmpty()) {
      throw new CvValidationException('Select at least one CV file.');
    }
    if (ids.size() > settings.maxFilesPerBatch) {
      throw new CvValidationException(
        'Upload at most ' + settings.maxFilesPerBatch + ' CVs at a time.'
      );
    }
    if (
      ids.size() > Limits.getLimitQueueableJobs() - Limits.getQueueableJobs()
    ) {
      throw new CvValidationException(
        'Too many CVs to start from here. Upload fewer files at a time.'
      );
    }

    Set<Id> attached = attachedFiles(openingId, ids);
    Map<Id, ContentVersion> versions = latestVersions(attached);
    List<FileResult> results = new List<FileResult>();
    List<Candidate__c> placeholders = new List<Candidate__c>();
    List<FileResult> placeholderResults = new List<FileResult>();
    for (Id docId : ids) {
      ContentVersion version = versions.get(docId);
      FileResult result = new FileResult(
        docId,
        version == null ? null : fileName(version)
      );
      results.add(result);
      String problem = version == null
        ? REJECTED_NOT_ATTACHED
        : check(version, settings);
      if (problem != null) {
        result.set(problem, messageFor(problem, settings));
        continue;
      }
      placeholders.add(placeholder(openingId, version));
      placeholderResults.add(result);
    }
    insertPlaceholders(placeholders, placeholderResults);
    enqueue(placeholderResults);
    return results;
  }

  /**
   * Starts processing for files attached to the opening that have no candidate yet (used by the agent, and by
   * recruiters who attached files outside the upload component).
   * @param openingId job opening
   * @return one result per file found; empty when there is nothing new
   */
  public List<FileResult> ingestAttached(Id openingId) {
    requireOpening(openingId);
    Set<String> known = new Set<String>();
    for (Candidate__c candidate : [
      SELECT Source_Document_Id__c
      FROM Candidate__c
      WHERE Job_Opening__c = :openingId
      WITH USER_MODE
    ]) {
      known.add(candidate.Source_Document_Id__c);
    }
    List<Id> fresh = new List<Id>();
    for (ContentDocumentLink link : [
      SELECT ContentDocumentId
      FROM ContentDocumentLink
      WHERE LinkedEntityId = :openingId
      WITH USER_MODE
      ORDER BY SystemModstamp DESC
    ]) {
      if (!known.contains(String.valueOf(link.ContentDocumentId).left(18))) {
        fresh.add(link.ContentDocumentId);
      }
    }
    Integer max = CvAgentSettings.get().maxFilesPerBatch;
    while (fresh.size() > max) {
      fresh.remove(fresh.size() - 1);
    }
    return fresh.isEmpty() ? new List<FileResult>() : ingest(openingId, fresh);
  }

  /**
   * Processes a CV again from the file (e.g. after a failure, or after fixing the file).
   * @param candidateId candidate whose status is Failed, Needs Review or Ready
   * @throws CvValidationException when the user can't edit the candidate or it is still processing
   */
  public void reprocess(Id candidateId) {
    List<Candidate__c> rows = [
      SELECT Id, Processing_Status__c
      FROM Candidate__c
      WHERE Id = :candidateId
      WITH USER_MODE
    ];
    if (rows.isEmpty()) {
      throw new CvValidationException('Candidate not found or not accessible.');
    }
    List<UserRecordAccess> access = [
      SELECT RecordId, HasEditAccess
      FROM UserRecordAccess
      WHERE UserId = :UserInfo.getUserId() AND RecordId = :candidateId
      WITH USER_MODE
    ];
    if (access.isEmpty() || !access[0].HasEditAccess) {
      throw new CvValidationException(
        'Only the candidate\'s owner can process the CV again.'
      );
    }
    String status = rows[0].Processing_Status__c;
    if (
      status == CandidateRepository.STATUS_QUEUED ||
      status == CandidateRepository.STATUS_PROCESSING
    ) {
      throw new CvValidationException('This CV is already being processed.');
    }
    // System mode: the CV text and status are derived fields that recruiters can't edit directly.
    Database.update(
      new Candidate__c(
        Id = candidateId,
        Processing_Status__c = CandidateRepository.STATUS_QUEUED,
        Processing_Error__c = null,
        CV_Text__c = null,
        Text_Source__c = null
      ),
      AccessLevel.SYSTEM_MODE
    );
    System.enqueueJob(
      new CvProcessingJob(candidateId, AuditLogger.correlationId())
    );
  }

  // ---------------------------------------------------------------- checks

  private static void requireOpening(Id openingId) {
    if (
      openingId == null ||
      openingId.getSObjectType() != Job_Opening__c.SObjectType ||
      [
        SELECT COUNT()
        FROM Job_Opening__c
        WHERE Id = :openingId
        WITH USER_MODE
      ] == 0
    ) {
      throw new CvValidationException(
        'Job opening not found or not accessible.'
      );
    }
  }

  /**
   * @return the given files that are attached to the opening and visible to the user
   */
  private static Set<Id> attachedFiles(Id openingId, List<Id> ids) {
    Set<Id> attached = new Set<Id>();
    for (ContentDocumentLink link : [
      SELECT ContentDocumentId
      FROM ContentDocumentLink
      WHERE LinkedEntityId = :openingId AND ContentDocumentId IN :ids
      WITH USER_MODE
    ]) {
      attached.add(link.ContentDocumentId);
    }
    return attached;
  }

  private static Map<Id, ContentVersion> latestVersions(Set<Id> docIds) {
    Map<Id, ContentVersion> byDocument = new Map<Id, ContentVersion>();
    if (docIds.isEmpty()) {
      return byDocument;
    }
    for (ContentVersion version : [
      SELECT Id, ContentDocumentId, Title, FileExtension, ContentSize, Checksum
      FROM ContentVersion
      WHERE ContentDocumentId IN :docIds AND IsLatest = TRUE
      WITH USER_MODE
    ]) {
      byDocument.put(version.ContentDocumentId, version);
    }
    return byDocument;
  }

  /**
   * @return the rejection outcome, or null when the file can be processed
   */
  private static String check(
    ContentVersion version,
    CvAgentSettings settings
  ) {
    if (!FILE_TYPES.containsKey(extension(version))) {
      return REJECTED_UNSUPPORTED_FORMAT;
    }
    if (version.ContentSize == null || version.ContentSize == 0) {
      return REJECTED_EMPTY;
    }
    if (version.ContentSize > settings.maxFileSizeMb * 1024 * 1024) {
      return REJECTED_TOO_LARGE;
    }
    return null;
  }

  @TestVisible
  private static String messageFor(String outcome, CvAgentSettings settings) {
    switch on outcome {
      when 'REJECTED_NOT_ATTACHED' {
        return 'The file is not attached to this job opening or you can\'t access it.';
      }
      when 'REJECTED_EMPTY' {
        return 'The file is empty.';
      }
      when 'REJECTED_TOO_LARGE' {
        return 'The file is larger than ' +
          settings.maxFileSizeMb +
          ' MB. Upload a smaller PDF or DOCX.';
      }
      when else {
        return 'Only PDF, DOCX and TXT CVs can be read. For a legacy Word (.doc) file, convert it: save it as PDF or DOCX and upload it again.';
      }
    }
  }

  // ---------------------------------------------------------------- placeholders and jobs

  private static Candidate__c placeholder(
    Id openingId,
    ContentVersion version
  ) {
    return new Candidate__c(
      Name = version.Title.abbreviate(80),
      Job_Opening__c = openingId,
      Source_Document_Id__c = version.ContentDocumentId,
      Source_File_Name__c = fileName(version).abbreviate(255),
      Source_File_Type__c = FILE_TYPES.get(extension(version)),
      Processing_Status__c = CandidateRepository.STATUS_QUEUED,
      Dedupe_Key__c = dedupeKey(openingId, version.Checksum)
    );
  }

  /**
   * Inserts in system mode: candidates are created only through this service (recruiters have no Create
   * permission on Candidate__c), after the checks above.
   */
  private static void insertPlaceholders(
    List<Candidate__c> placeholders,
    List<FileResult> results
  ) {
    if (placeholders.isEmpty()) {
      return;
    }
    List<Database.SaveResult> saved = Database.insert(
      placeholders,
      false,
      AccessLevel.SYSTEM_MODE
    );
    Map<String, FileResult> duplicates = new Map<String, FileResult>();
    for (Integer i = 0; i < saved.size(); i++) {
      FileResult result = results[i];
      if (saved[i].isSuccess()) {
        result.candidateId = saved[i].getId();
        result.set(QUEUED, 'Queued for processing.');
      } else if (isDuplicate(saved[i])) {
        result.set(
          DUPLICATE,
          'This CV was already uploaded to this job opening.'
        );
        duplicates.put(placeholders[i].Dedupe_Key__c, result);
      } else {
        result.set(FAILED, 'The candidate record could not be created.');
      }
    }
    if (!duplicates.isEmpty()) {
      for (Candidate__c existing : [
        SELECT Id, Dedupe_Key__c
        FROM Candidate__c
        WHERE Dedupe_Key__c IN :duplicates.keySet()
        WITH USER_MODE
      ]) {
        duplicates.get(existing.Dedupe_Key__c).candidateId = existing.Id;
      }
    }
  }

  // One job per CV on purpose (parallel, isolated failures); intake caps a batch at 20 files, under the 50-job limit.
  @SuppressWarnings('PMD.OperationWithLimitsInLoop')
  private static void enqueue(List<FileResult> results) {
    String correlationId = AuditLogger.correlationId();
    for (FileResult result : results) {
      if (result.outcome == QUEUED) {
        System.enqueueJob(
          new CvProcessingJob(result.candidateId, correlationId)
        );
      }
    }
  }

  private static Boolean isDuplicate(Database.SaveResult result) {
    for (Database.Error error : result.getErrors()) {
      if (error.getStatusCode() == StatusCode.DUPLICATE_VALUE) {
        return true;
      }
    }
    return false;
  }

  // ---------------------------------------------------------------- helpers

  @TestVisible
  private static String dedupeKey(Id openingId, String checksum) {
    return (String.valueOf(openingId).left(18) + '|' + checksum).left(100);
  }

  private static String extension(ContentVersion version) {
    return version.FileExtension == null
      ? ''
      : version.FileExtension.toLowerCase();
  }

  private static String fileName(ContentVersion version) {
    String ext = extension(version);
    return String.isBlank(ext) ||
      version.Title.toLowerCase().endsWith('.' + ext)
      ? version.Title
      : version.Title + '.' + ext;
  }

  private static List<Id> distinct(List<Id> ids) {
    List<Id> out = new List<Id>();
    if (ids == null) {
      return out;
    }
    Set<Id> seen = new Set<Id>();
    for (Id value : ids) {
      if (value != null && seen.add(value)) {
        out.add(value);
      }
    }
    return out;
  }
}
