/**
 * Backs the cvIntake component on the Job Opening page: start processing uploaded CVs, show their progress,
 * and process a CV again.
 *
 * Errors reach the browser as AuraHandledException with a message the recruiter can act on; unexpected errors are
 * logged and shown as a generic message (no stack traces or record data).
 */
public with sharing class CvIntakeController {
  private static final String GENERIC_ERROR = 'Something went wrong. Try again; if it keeps failing, contact your administrator.';

  /**
   * One candidate's processing state, as shown in the intake list.
   */
  public class CandidateStatus {
    @AuraEnabled
    public Id candidateId;
    @AuraEnabled
    public String name;
    @AuraEnabled
    public String fileName;
    @AuraEnabled
    public String status;
    @AuraEnabled
    public String message;
    @AuraEnabled
    public String confidence;
    @AuraEnabled
    public Decimal completeness;
    @AuraEnabled
    public Decimal issueCount;
    @AuraEnabled
    public Boolean suspicious;
    @AuraEnabled
    public Boolean canRetry;
    @AuraEnabled
    public Datetime createdDate;
  }

  /**
   * @param jobOpeningId the opening the files were uploaded to
   * @param contentDocumentIds ids from lightning-file-upload
   * @return one outcome per file
   */
  @AuraEnabled
  public static List<CvIngestionService.FileResult> startIngestion(
    Id jobOpeningId,
    List<String> contentDocumentIds
  ) {
    AuditLogger.Entry log = AuditLogger.start(
        'IngestCvs',
        AuditLogger.Channel.UI
      )
      .related(jobOpeningId);
    try {
      List<CvIngestionService.FileResult> results = new CvIngestionService()
        .ingest(jobOpeningId, toIds(contentDocumentIds));
      log.summary(summarize(results)).success();
      return results;
    } catch (Exception e) {
      throw toAuraException(e, log);
    } finally {
      AuditLogger.flush();
    }
  }

  /**
   * Processes files attached to the opening that have no candidate yet.
   * @param jobOpeningId the opening
   * @return one outcome per file found
   */
  @AuraEnabled
  public static List<CvIngestionService.FileResult> ingestAttached(
    Id jobOpeningId
  ) {
    AuditLogger.Entry log = AuditLogger.start(
        'IngestAttachedCvs',
        AuditLogger.Channel.UI
      )
      .related(jobOpeningId);
    try {
      List<CvIngestionService.FileResult> results = new CvIngestionService()
        .ingestAttached(jobOpeningId);
      log.summary(summarize(results)).success();
      return results;
    } catch (Exception e) {
      throw toAuraException(e, log);
    } finally {
      AuditLogger.flush();
    }
  }

  /**
   * Polled by the component while CVs are processing. Not cacheable: it must return fresh statuses.
   * @param jobOpeningId the opening
   * @return the opening's candidates, newest first
   */
  @AuraEnabled
  public static List<CandidateStatus> getStatuses(Id jobOpeningId) {
    try {
      List<Candidate__c> candidates = [
        SELECT
          Id,
          Name,
          OwnerId,
          Source_File_Name__c,
          Processing_Status__c,
          Processing_Error__c,
          Data_Confidence__c,
          Completeness_Pct__c,
          Issue_Count__c,
          Has_Suspicious_Content__c,
          CreatedDate
        FROM Candidate__c
        WHERE Job_Opening__c = :jobOpeningId
        WITH USER_MODE
        ORDER BY CreatedDate DESC, Id DESC
        LIMIT 200
      ];
      List<CandidateStatus> statuses = new List<CandidateStatus>();
      for (Candidate__c candidate : candidates) {
        CandidateStatus row = new CandidateStatus();
        row.candidateId = candidate.Id;
        row.name = candidate.Name;
        row.fileName = candidate.Source_File_Name__c;
        row.status = candidate.Processing_Status__c;
        row.message = candidate.Processing_Error__c;
        row.confidence = candidate.Data_Confidence__c;
        row.completeness = candidate.Completeness_Pct__c;
        row.issueCount = candidate.Issue_Count__c;
        row.suspicious = candidate.Has_Suspicious_Content__c;
        row.canRetry =
          candidate.OwnerId == UserInfo.getUserId() &&
          candidate.Processing_Status__c != CandidateRepository.STATUS_QUEUED &&
          candidate.Processing_Status__c !=
          CandidateRepository.STATUS_PROCESSING;
        row.createdDate = candidate.CreatedDate;
        statuses.add(row);
      }
      return statuses;
    } catch (Exception e) {
      throw toAuraException(
        e,
        AuditLogger.start('GetIngestionStatus', AuditLogger.Channel.UI)
          .related(jobOpeningId)
      );
    } finally {
      AuditLogger.flush();
    }
  }

  /**
   * @param candidateId candidate to process again from its file
   */
  @AuraEnabled
  public static void retry(Id candidateId) {
    AuditLogger.Entry log = AuditLogger.start(
        'ReprocessCv',
        AuditLogger.Channel.UI
      )
      .related(candidateId);
    try {
      new CvIngestionService().reprocess(candidateId);
      log.success();
    } catch (Exception e) {
      throw toAuraException(e, log);
    } finally {
      AuditLogger.flush();
    }
  }

  private static List<Id> toIds(List<String> values) {
    List<Id> ids = new List<Id>();
    for (String value : values == null ? new List<String>() : values) {
      try {
        Id docId = Id.valueOf(value);
        if (docId.getSObjectType() != ContentDocument.SObjectType) {
          throw new CvValidationException('Only CV files can be processed.');
        }
        ids.add(docId);
      } catch (StringException e) {
        throw new CvValidationException('Only CV files can be processed.');
      }
    }
    return ids;
  }

  private static String summarize(List<CvIngestionService.FileResult> results) {
    Map<String, Integer> counts = new Map<String, Integer>();
    for (CvIngestionService.FileResult result : results) {
      Integer count = counts.get(result.outcome);
      counts.put(result.outcome, count == null ? 1 : count + 1);
    }
    List<String> parts = new List<String>{ 'files=' + results.size() };
    for (String outcome : counts.keySet()) {
      parts.add(outcome.toLowerCase() + '=' + counts.get(outcome));
    }
    return String.join(parts, ' ');
  }

  private static AuraHandledException toAuraException(
    Exception e,
    AuditLogger.Entry log
  ) {
    log.failure(e);
    String message = e instanceof CvAgentException
      ? e.getMessage()
      : GENERIC_ERROR;
    AuraHandledException error = new AuraHandledException(message);
    error.setMessage(message);
    return error;
  }
}
