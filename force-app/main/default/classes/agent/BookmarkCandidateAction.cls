/**
 * Agent action: bookmarks a candidate from the last evaluation, with the recruiter's notes.
 */
public with sharing class BookmarkCandidateAction {
  public class Request {
    @InvocableVariable(
      label='Comparison Id'
      description='Id of the evaluation the candidate was ranked in, as returned by Evaluate Candidates.'
      required=true
    )
    public String comparisonId;
    @InvocableVariable(
      label='Candidate'
      description='The candidate to bookmark: name (or part of it) or record id. Must be part of that evaluation.'
    )
    public String candidate;
    @InvocableVariable(
      label='Notes'
      description='Optional: the recruiter\'s notes, in their own words.'
    )
    public String notes;
  }

  public class Response {
    @InvocableVariable(
      label='Summary'
      description='What was saved: the candidate, role, rank, score and tier, and whether notes were added.'
    )
    public String summary;
    @InvocableVariable(
      label='Bookmark Id'
      description='The bookmark record id.'
    )
    public String bookmarkId;
  }

  @InvocableMethod(
    label='Bookmark Candidate'
    description='Bookmarks a candidate from an evaluation, saving the role, score, tier, reasoning and an overview of the candidate together with the recruiter\'s notes. Bookmarking again adds the new notes.'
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
        'BookmarkCandidate',
        AuditLogger.Channel.AGENT
      );
      try {
        Request request = requests[i];
        BookmarkService.Outcome outcome = new BookmarkService()
          .bookmark(
            request.comparisonId,
            request.candidate,
            request.notes,
            BookmarkService.SOURCE_AGENT
          );
        response.summary = outcome.summary;
        response.bookmarkId = outcome.bookmarkId;
        log.related(outcome.bookmarkId)
          .summary(
            'created=' +
              outcome.created +
              ' notes=' +
              String.isNotBlank(request.notes)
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
