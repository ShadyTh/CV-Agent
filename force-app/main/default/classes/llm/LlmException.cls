/**
 * A call to the AI service failed or returned something unusable. The message is safe to show to a recruiter.
 *
 * Retryable failures (service errors, empty, cut-off or malformed output) may succeed on a second attempt because
 * model output varies between calls; the processing job retries them while its chain budget lasts.
 */
public class LlmException extends CvAgentException {
  private Boolean retryable = false;

  /**
   * @return this exception, marked as worth retrying
   */
  public LlmException markRetryable() {
    retryable = true;
    return this;
  }

  public Boolean isRetryable() {
    return retryable;
  }
}
