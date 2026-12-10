/**
 * Agent action: starts processing the CV files attached to a job opening that have no candidate yet.
 */
public with sharing class IngestCvsAction {
  public class Request {
    @InvocableVariable(
      label='Job Opening'
      description='The job opening whose attached CV files to process: its title (or part of it) or record id.'
      required=true
    )
    public String opening;
  }

  public class Response {
    @InvocableVariable(
      label='Summary'
      description='What was started, skipped or rejected, per file. Show it to the user as it is.'
    )
    public String summary;
    @InvocableVariable(
      label='Candidate Ids'
      description='Comma-separated ids of the candidates whose CVs are now processing.'
    )
    public String candidateIds;
  }

  @InvocableMethod(
    label='Ingest CVs'
    description='Starts processing the CV files (PDF, DOCX, TXT) attached to a job opening that have not been processed yet. Each CV becomes a Candidate Card in about a minute. Files are uploaded on the opening page, not in chat.'
    category='CV Agent'
  )
  public static List<Response> run(List<Request> requests) {
    List<Response> responses = new List<Response>();
    for (Integer i = 0; i < requests.size(); i++) {
      Response response = new Response();
      responses.add(response);
      if (i >= AgentActionSupport.MAX_REQUESTS) {
        response.summary = AgentActionSupport.TOO_MANY_REQUESTS;
        continue;
      }
      AuditLogger.Entry log = AuditLogger.start(
        'IngestCvs',
        AuditLogger.Channel.AGENT
      );
      try {
        Job_Opening__c opening = RecordResolver.opening(requests[i].opening);
        if (opening == null) {
          throw new CvValidationException('Which job opening are the CVs for?');
        }
        log.related(opening.Id);
        List<CvIngestionService.FileResult> results = new CvIngestionService()
          .ingestAttached(opening.Id);
        response.summary = summarize(opening, results);
        List<Id> started = new List<Id>();
        for (CvIngestionService.FileResult result : results) {
          if (result.outcome == CvIngestionService.QUEUED) {
            started.add(result.candidateId);
          }
        }
        response.candidateIds = AgentActionSupport.joinIds(started);
        log.summary('files=' + results.size() + ' queued=' + started.size())
          .success();
      } catch (Exception e) {
        response.summary = AgentActionSupport.failure(e, log);
      }
    }
    AuditLogger.flush();
    return responses;
  }

  @TestVisible
  private static String summarize(
    Job_Opening__c opening,
    List<CvIngestionService.FileResult> results
  ) {
    if (results.isEmpty()) {
      return 'No new CV files are attached to ' +
        opening.Name +
        '. Upload them on the opening\'s page (CV Intake), then ask again.';
    }
    List<String> queued = new List<String>();
    List<String> duplicates = new List<String>();
    List<String> rejected = new List<String>();
    for (CvIngestionService.FileResult result : results) {
      String name = String.isBlank(result.fileName)
        ? result.contentDocumentId
        : result.fileName;
      if (result.outcome == CvIngestionService.QUEUED) {
        queued.add(name);
      } else if (result.outcome == CvIngestionService.DUPLICATE) {
        duplicates.add(name);
      } else {
        rejected.add(name + ': ' + result.message);
      }
    }
    List<String> lines = new List<String>();
    if (!queued.isEmpty()) {
      lines.add(
        'Started processing ' +
          queued.size() +
          ' CV' +
          (queued.size() == 1 ? '' : 's') +
          ' for ' +
          opening.Name +
          ': ' +
          String.join(queued, ', ') +
          '. Each takes about a minute; ask me for the status.'
      );
    }
    if (!duplicates.isEmpty()) {
      lines.add(
        'Already processed for this opening (same file): ' +
          String.join(duplicates, ', ') +
          '.'
      );
    }
    if (!rejected.isEmpty()) {
      lines.add('Not processed:\n- ' + String.join(rejected, '\n- '));
    }
    return String.join(lines, '\n');
  }
}
