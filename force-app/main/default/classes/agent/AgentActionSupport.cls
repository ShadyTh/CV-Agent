/**
 * Shared plumbing for the agent's invocable actions.
 *
 * - Errors are returned as the action's summary instead of thrown: the agent can show a returned message, while a
 *   thrown one becomes a generic failure. Only CvAgentException messages are shown as they are (they are written
 *   for recruiters); anything else becomes a generic message, and every failure is logged.
 * - Inputs are flat strings (names or ids, comma-separated lists, numbers) parsed and validated here, so the planner
 *   never has to produce typed or nested values.
 * - The agent sends one request per call; Flow could send many, so each action handles at most MAX_REQUESTS and
 *   answers the rest with a message instead of running into governor limits.
 */
public with sharing class AgentActionSupport {
  public static final Integer MAX_REQUESTS = 5;
  public static final String GENERIC_ERROR = 'Something went wrong while doing that. Try again; if it keeps failing, contact your administrator.';
  public static final String TOO_MANY_REQUESTS =
    'This action handles at most ' +
    MAX_REQUESTS +
    ' requests per call.';

  private static final Pattern NUMBER_PATTERN = Pattern.compile(
    '(\\d+(?:[.,]\\d+)?)'
  );

  /**
   * @param error what went wrong
   * @param log the request's log entry, completed here as a failure
   * @return a message for the recruiter
   */
  public static String failure(Exception error, AuditLogger.Entry log) {
    log.failure(error);
    if (error instanceof LlmException) {
      return error.getMessage() + ' Try again in a moment.';
    }
    return error instanceof CvAgentException
      ? error.getMessage()
      : GENERIC_ERROR;
  }

  /**
   * @param raw e.g. "Apex, LWC; SOQL"
   * @return trimmed items without duplicates (at most 20)
   */
  public static List<String> listOf(String raw) {
    return RoleCriteria.parseList(raw);
  }

  /**
   * @param raw e.g. "5", "5+", "3.5 years"
   * @param label what the number is, for the error message
   * @return the number, or null for blank input
   * @throws CvValidationException when there is no number in the text
   */
  public static Decimal numberOf(String raw, String label) {
    if (String.isBlank(raw)) {
      return null;
    }
    Matcher m = NUMBER_PATTERN.matcher(raw);
    if (!m.find()) {
      throw new CvValidationException(
        label + ' must be a number, for example 5.'
      );
    }
    return Decimal.valueOf(m.group(1).replace(',', '.'));
  }

  /**
   * @param ids record ids
   * @return the ids, comma-separated
   */
  public static String joinIds(List<Id> ids) {
    return ids == null || ids.isEmpty() ? null : String.join(ids, ',');
  }
}
