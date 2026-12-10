/**
 * Agent action: shows one candidate's Candidate Card, and optionally their evaluation from a comparison.
 */
public with sharing class GetCandidateCardAction {
  public class Request {
    @InvocableVariable(
      label='Candidate'
      description='One candidate: name (or part of it) or record id.'
      required=true
    )
    public String candidate;
    @InvocableVariable(
      label='Job Opening'
      description='Optional: a job opening, used only to tell apart candidates who share a name.'
    )
    public String opening;
    @InvocableVariable(
      label='Comparison Id'
      description='Optional: the id of the last evaluation, to include this candidate\'s score breakdown from it.'
    )
    public String comparisonId;
  }

  public class Response {
    @InvocableVariable(
      label='Summary'
      description='The Candidate Card: facts with line numbers and status (missing, inferred, conflicting), data-quality issues and, if asked, the score breakdown. Show it as it is.'
    )
    public String summary;
    @InvocableVariable(
      label='Candidate Id'
      description='The candidate\'s record id.'
    )
    public String candidateId;
  }

  @InvocableMethod(
    label='Get Candidate Card'
    description='Shows one candidate\'s Candidate Card: contact details, experience, skills, education and data-quality issues, each with the CV line it comes from, plus their score breakdown when a comparison id is given.'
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
        'GetCandidateCard',
        AuditLogger.Channel.AGENT
      );
      try {
        Request request = requests[i];
        Job_Opening__c opening = RecordResolver.opening(request.opening);
        // The opening only settles a tie: the agent sometimes passes the opening being discussed, not the one the
        // candidate applied to.
        List<Candidate__c> found = RecordResolver.candidatesPreferring(
          request.candidate,
          opening?.Id
        );
        if (found.isEmpty()) {
          throw new CvValidationException('Which candidate?');
        }
        if (found.size() > 1) {
          throw new CvValidationException('Ask about one candidate at a time.');
        }
        log.related(found[0].Id);
        response.summary = new CandidateSearchService()
          .card(found[0], request.comparisonId);
        response.candidateId = found[0].Id;
        log.success();
      } catch (Exception e) {
        response.summary = AgentActionSupport.failure(e, log);
      }
    }
    AuditLogger.flush();
    return responses;
  }
}
