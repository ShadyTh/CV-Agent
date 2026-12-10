/**
 * The CV_Answer_Question template's output: one answer per candidate, each with the CV lines it relies on.
 * Unverified as parsed; GroundedAnswerService checks every citation against the stored CV text.
 */
public inherited sharing class GroundedAnswer {
  public static final String STATED = 'STATED';
  public static final String PARTLY_STATED = 'PARTLY_STATED';
  public static final String NOT_STATED = 'NOT_STATED';

  /** True when the question asks about protected characteristics. parse() sets missing values and empty lists:
   * JSON.deserialize doesn't run field initializers. */
  public Boolean declined;
  /** Cross-candidate answer; refers to candidates by block id (C1, C2) */
  public String overall;
  public List<CandidateAnswer> candidates;
  /** Last key of the object: present only when the model finished it */
  public Boolean complete;

  public class CandidateAnswer {
    /** Block id, e.g. "C1" */
    public String id;
    public String status;
    public String answer;
    public List<Citation> evidence;
  }

  public class Citation {
    public Integer line;
    public String quote;
  }

  /**
   * @param json the JSON object from the model
   * @return the parsed answer
   * @throws LlmException (retryable) when it isn't a complete answer object
   */
  public static GroundedAnswer parse(String json) {
    GroundedAnswer parsed;
    try {
      parsed = (GroundedAnswer) System.JSON.deserialize(
        json,
        GroundedAnswer.class
      );
    } catch (JSONException e) {
      throw new LlmException('The AI answer was not in the expected format.')
        .markRetryable();
    }
    if (parsed.complete != true) {
      throw new LlmException('The AI answer was incomplete.').markRetryable();
    }
    parsed.declined = parsed.declined == true;
    if (parsed.candidates == null) {
      parsed.candidates = new List<CandidateAnswer>();
    }
    for (CandidateAnswer answer : parsed.candidates) {
      if (answer.evidence == null) {
        answer.evidence = new List<Citation>();
      }
    }
    return parsed;
  }
}
