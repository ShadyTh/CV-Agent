/**
 * Agent action: compares and ranks candidates for a role with the deterministic rubric, and saves the evaluation.
 */
public with sharing class EvaluateCandidatesAction {
  public class Request {
    @InvocableVariable(
      label='Job Opening'
      description='The opening to evaluate for (title or record id). Its criteria are used unless criteria are given below, and its candidates unless candidates are named.'
    )
    public String opening;
    @InvocableVariable(
      label='Candidates'
      description='Optional: candidate names or ids to compare, comma-separated (at most 15). Leave empty to compare all candidates of the opening.'
    )
    public String candidates;
    @InvocableVariable(
      label='Role Title'
      description='Optional: the role, when criteria are given here instead of taken from an opening.'
    )
    public String roleTitle;
    @InvocableVariable(
      label='Must-Have Skills'
      description='Optional: required skills, comma-separated. Giving any criterion here replaces the opening\'s criteria.'
    )
    public String mustHaveSkills;
    @InvocableVariable(
      label='Nice-to-Have Skills'
      description='Optional: preferred skills, comma-separated.'
    )
    public String niceToHaveSkills;
    @InvocableVariable(
      label='Minimum Years'
      description='Optional: minimum years of relevant experience, e.g. "5".'
    )
    public String minYears;
    @InvocableVariable(
      label='Education Level'
      description='Optional: required education level: High School, Associate, Bachelor, Master or Doctorate.'
    )
    public String educationLevel;
  }

  public class Response {
    @InvocableVariable(
      label='Summary'
      description='The ranking with scores, tiers, coverage and confidence, why #1 is ahead of #2, trade-offs, and a "no strong match" note with the gaps to validate when nobody fits. Show it as it is: never re-rank or recalculate.'
    )
    public String summary;
    @InvocableVariable(
      label='Comparison Id'
      description='Id of this evaluation. Needed to bookmark a candidate from it or to show a candidate\'s score breakdown.'
    )
    public String comparisonId;
  }

  @InvocableMethod(
    label='Evaluate Candidates'
    description='Compares and ranks candidates for a job opening or for criteria given in the conversation, with a transparent scoring rubric based only on verified CV evidence. Use it for any comparison, ranking or recommendation; it also says when there is no strong match.'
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
        'EvaluateCandidates',
        AuditLogger.Channel.AGENT
      );
      try {
        Request request = requests[i];
        EvaluationService.Request evaluation = new EvaluationService.Request();
        evaluation.opening = RecordResolver.opening(request.opening);
        evaluation.candidates = RecordResolver.candidatesPreferring(
          request.candidates,
          evaluation.opening?.Id
        );
        evaluation.criteria = criteria(request);
        log.related(evaluation.opening?.Id);
        EvaluationService.Outcome outcome = new EvaluationService()
          .evaluate(evaluation);
        response.summary = outcome.summary;
        response.comparisonId = outcome.comparisonId;
        log.rubric(outcome.rubricVersion)
          .summary(
            'comparison=' +
              outcome.comparisonId +
              ' candidates=' +
              outcome.ranked.size() +
              ' topTier=' +
              outcome.ranked[0].tier +
              ' noStrongMatch=' +
              outcome.noStrongMatch()
          )
          .success();
      } catch (Exception e) {
        response.summary = AgentActionSupport.failure(e, log);
      }
    }
    AuditLogger.flush();
    return responses;
  }

  private static RoleCriteria criteria(Request request) {
    RoleCriteria criteria = new RoleCriteria();
    criteria.roleTitle = request.roleTitle?.normalizeSpace()?.left(255);
    criteria.mustHaves = AgentActionSupport.listOf(request.mustHaveSkills);
    criteria.niceToHaves = AgentActionSupport.listOf(request.niceToHaveSkills);
    criteria.minYears = AgentActionSupport.numberOf(
      request.minYears,
      'Minimum years'
    );
    criteria.educationLevel = request.educationLevel?.trim();
    return criteria;
  }
}
