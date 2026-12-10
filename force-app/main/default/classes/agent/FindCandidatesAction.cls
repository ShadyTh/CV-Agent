/**
 * Agent action: finds candidates by skills, experience, education or words in their CVs.
 */
public with sharing class FindCandidatesAction {
  public class Request {
    @InvocableVariable(
      label='Job Opening'
      description='Optional: only candidates who applied to this opening (its title or record id).'
    )
    public String opening;
    @InvocableVariable(
      label='Skills'
      description='Optional: skills every candidate must show, comma-separated, e.g. "Apex, LWC, CI/CD". Synonyms and related tools count.'
    )
    public String skills;
    @InvocableVariable(
      label='Minimum Years'
      description='Optional: minimum total years of experience, computed from the role dates, e.g. "5".'
    )
    public String minYears;
    @InvocableVariable(
      label='Education Level'
      description='Optional: minimum education level: High School, Associate, Bachelor, Master or Doctorate.'
    )
    public String educationLevel;
    @InvocableVariable(
      label='Keywords'
      description='Optional: words or phrases every CV must mention, comma-separated, e.g. "mentoring". Each hit comes back with its line.'
    )
    public String keywords;
  }

  public class Response {
    @InvocableVariable(
      label='Summary'
      description='The matching candidates with the evidence for each filter (line numbers). Alphabetical, not ranked. Show it as it is.'
    )
    public String summary;
    @InvocableVariable(
      label='Candidate Ids'
      description='Comma-separated ids of the matching candidates, for follow-up questions or an evaluation.'
    )
    public String candidateIds;
  }

  @InvocableMethod(
    label='Find Candidates'
    description='Finds candidates who show given skills, have a minimum number of years of experience or education level, or whose CVs mention given words. Returns matches with line references. Does not rank: use Evaluate Candidates to compare or recommend.'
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
        'FindCandidates',
        AuditLogger.Channel.AGENT
      );
      try {
        Request request = requests[i];
        CandidateSearchService.Filters filters = new CandidateSearchService.Filters();
        filters.opening = RecordResolver.opening(request.opening);
        filters.skills = AgentActionSupport.listOf(request.skills);
        filters.minYears = AgentActionSupport.numberOf(
          request.minYears,
          'Minimum years'
        );
        filters.educationLevel = request.educationLevel?.trim();
        filters.keywords = AgentActionSupport.listOf(request.keywords);
        CandidateSearchService.Result result = new CandidateSearchService()
          .find(filters);
        response.summary = result.summary;
        response.candidateIds = AgentActionSupport.joinIds(
          result.candidateIds()
        );
        log.related(filters.opening?.Id)
          .summary(
            'skills=' +
              filters.skills.size() +
              ' keywords=' +
              filters.keywords.size() +
              ' matches=' +
              result.matches.size()
          )
          .success();
      } catch (Exception e) {
        response.summary = AgentActionSupport.failure(e, log);
      }
    }
    AuditLogger.flush();
    return responses;
  }
}
