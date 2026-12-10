/**
 * Agent action: answers a question about one or more candidates from their CVs, with verified line references.
 */
public with sharing class AnswerCandidateQuestionAction {
  private static final Integer MAX_OPENING_CANDIDATES = 100;

  public class Request {
    @InvocableVariable(
      label='Question'
      description='The recruiter\'s question, as asked, e.g. "Which of them has led a team?".'
      required=true
    )
    public String question;
    @InvocableVariable(
      label='Candidates'
      description='Candidate names or ids, comma-separated. Leave empty to ask about every candidate of the opening.'
    )
    public String candidates;
    @InvocableVariable(
      label='Job Opening'
      description='Optional: the job opening (title or id). Without candidate names, the question covers all its candidates; with names, it only tells apart candidates who share a name.'
    )
    public String opening;
  }

  public class Response {
    @InvocableVariable(
      label='Summary'
      description='The answer per candidate with verified CV line references, "not stated in the CV" where the CV says nothing, and warnings. Show it as it is, with the references.'
    )
    public String summary;
    @InvocableVariable(
      label='Candidate Ids'
      description='Comma-separated ids of the candidates the answer covers.'
    )
    public String candidateIds;
  }

  @InvocableMethod(
    label='Answer Question About Candidates'
    description='Answers a natural-language question about one or more candidates using only their CVs, with line references checked against the CV text. Says when the CV does not state something. Declines questions about personal characteristics.'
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
          'AnswerCandidateQuestion',
          AuditLogger.Channel.AGENT
        )
        .template(CvAgentSettings.get().answerTemplate);
      try {
        Request request = requests[i];
        Job_Opening__c opening = RecordResolver.opening(request.opening);
        // Named candidates are found wherever they applied; the opening only settles a tie between namesakes.
        List<Candidate__c> candidates = RecordResolver.candidatesPreferring(
          request.candidates,
          opening?.Id
        );
        if (candidates.isEmpty()) {
          if (opening == null) {
            throw new CvValidationException(
              'Which candidates, or which job opening, is the question about?'
            );
          }
          candidates = ofOpening(opening.Id);
        }
        log.related(
          opening != null
            ? opening.Id
            : candidates.isEmpty() ? null : candidates[0].Id
        );
        GroundedAnswerService.Result result = new GroundedAnswerService()
          .answer(request.question, candidates);
        response.summary = result.summary;
        response.candidateIds = AgentActionSupport.joinIds(result.candidateIds);
        // Counts only: the question and the answer can hold personal details.
        log.summary(
            'candidates=' +
              result.candidateIds.size() +
              ' mode=' +
              (result.fullText ? 'full text' : 'card facts') +
              ' citations=' +
              result.citations +
              ' verified=' +
              result.verified +
              ' declined=' +
              result.declined
          )
          .success();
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
        ' FROM Candidate__c WHERE Job_Opening__c = :openingId ORDER BY Name, Id LIMIT ' +
        MAX_OPENING_CANDIDATES,
      new Map<String, Object>{ 'openingId' => openingId },
      AccessLevel.USER_MODE
    );
  }
}
