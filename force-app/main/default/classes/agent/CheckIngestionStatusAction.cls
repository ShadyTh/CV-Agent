/**
 * Agent action: reports how far CV processing has got, for an opening or for named candidates.
 */
public with sharing class CheckIngestionStatusAction {
  private static final Integer MAX_LISTED = 25;

  public class Request {
    @InvocableVariable(
      label='Job Opening'
      description='The job opening: its title (or part of it) or record id. Give this or candidate names.'
    )
    public String opening;
    @InvocableVariable(
      label='Candidates'
      description='Optional: candidate names or ids, comma-separated, to check only those.'
    )
    public String candidates;
  }

  public class Response {
    @InvocableVariable(
      label='Summary'
      description='Processing status per CV: ready, needs review (with the reason), failed (with the reason) or still processing.'
    )
    public String summary;
  }

  @InvocableMethod(
    label='Check CV Processing Status'
    description='Reports which CVs of a job opening (or which named candidates) are processed, still processing, need review or failed, with the reasons.'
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
        'CheckIngestionStatus',
        AuditLogger.Channel.AGENT
      );
      try {
        Job_Opening__c opening = RecordResolver.opening(requests[i].opening);
        List<Candidate__c> candidates = RecordResolver.candidates(
          requests[i].candidates,
          opening?.Id
        );
        if (candidates.isEmpty()) {
          if (opening == null) {
            throw new CvValidationException(
              'Which job opening, or which candidates, should I check?'
            );
          }
          candidates = ofOpening(opening.Id);
        }
        log.related(opening?.Id);
        response.summary = summarize(opening, candidates);
        log.summary('candidates=' + candidates.size()).success();
      } catch (Exception e) {
        response.summary = AgentActionSupport.failure(e, log);
      }
    }
    AuditLogger.flush();
    return responses;
  }

  private static List<Candidate__c> ofOpening(Id openingId) {
    return Database.queryWithBinds(
      'SELECT ' +
        RecordResolver.CANDIDATE_FIELDS +
        ' FROM Candidate__c WHERE Job_Opening__c = :openingId ORDER BY Name, Id LIMIT 200',
      new Map<String, Object>{ 'openingId' => openingId },
      AccessLevel.USER_MODE
    );
  }

  @TestVisible
  private static String summarize(
    Job_Opening__c opening,
    List<Candidate__c> candidates
  ) {
    if (candidates.isEmpty()) {
      return 'No CVs have been processed for ' +
        opening.Name +
        ' yet. Upload them on the opening\'s page, or ask me to process files already attached to it.';
    }
    Map<String, List<String>> byStatus = new Map<String, List<String>>{
      CandidateRepository.STATUS_READY => new List<String>(),
      CandidateRepository.STATUS_NEEDS_REVIEW => new List<String>(),
      CandidateRepository.STATUS_FAILED => new List<String>(),
      CandidateRepository.STATUS_PROCESSING => new List<String>(),
      CandidateRepository.STATUS_QUEUED => new List<String>()
    };
    for (Candidate__c c : candidates) {
      String status = byStatus.containsKey(c.Processing_Status__c)
        ? c.Processing_Status__c
        : CandidateRepository.STATUS_QUEUED;
      String item = RecordResolver.label(c);
      if (status == CandidateRepository.STATUS_READY) {
        item += ', data confidence ' + c.Data_Confidence__c;
      } else if (String.isNotBlank(c.Processing_Error__c)) {
        item += ': ' + c.Processing_Error__c;
      }
      byStatus.get(status).add(item);
    }
    List<String> counts = new List<String>();
    List<String> lines = new List<String>();
    for (String status : byStatus.keySet()) {
      List<String> items = byStatus.get(status);
      if (items.isEmpty()) {
        continue;
      }
      counts.add(items.size() + ' ' + status.toLowerCase());
      lines.add('');
      lines.add(status + ':');
      for (Integer i = 0; i < Math.min(items.size(), MAX_LISTED); i++) {
        lines.add('- ' + items[i]);
      }
      if (items.size() > MAX_LISTED) {
        lines.add('- and ' + (items.size() - MAX_LISTED) + ' more');
      }
    }
    String head =
      (opening == null ? 'CV processing' : 'CVs for ' + opening.Name) +
      ': ' +
      String.join(counts, ', ') +
      '.';
    Boolean pending =
      !byStatus.get(CandidateRepository.STATUS_QUEUED).isEmpty() ||
      !byStatus.get(CandidateRepository.STATUS_PROCESSING).isEmpty();
    if (pending) {
      head += ' Processing takes about a minute per CV.';
    }
    if (!byStatus.get(CandidateRepository.STATUS_FAILED).isEmpty()) {
      head += ' The owner of a failed CV can process it again from the opening\'s page.';
    }
    return head + '\n' + String.join(lines, '\n');
  }
}
