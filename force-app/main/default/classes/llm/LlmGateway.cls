/**
 * The only way the CV Agent talks to a language model.
 *
 * Every call runs a Prompt Builder template (so prompts are versioned metadata and go through the Einstein Trust
 * Layer) and returns raw text. Nothing returned here is trusted: callers parse it and verify every reference
 * against the CV text before anything is saved.
 *
 * Tests replace the provider with useForTest(); Prompt Builder can't run in Apex tests.
 */
public inherited sharing class LlmGateway {
  @TestVisible
  private static Provider testProvider;

  /**
   * Runs a request against a model.
   */
  public interface Provider {
    /**
     * @param request template and inputs
     * @return the generated text
     * @throws LlmException when the service fails or returns nothing
     */
    Response generate(Request request);
  }

  /**
   * A prompt template call: the template's API name plus its inputs, keyed by input API name.
   */
  public class Request {
    public final String templateName;
    /** Input API name (e.g. "CvFile") → value: a String, or a record reference map {"id" => recordId} */
    public final Map<String, Object> inputs = new Map<String, Object>();

    public Request(String templateName) {
      this.templateName = templateName;
    }

    /**
     * @param inputName API name of a record input (e.g. "CvFile" of type ContentDocument)
     * @param recordId the record
     * @return this request
     */
    public Request withRecord(String inputName, Id recordId) {
      inputs.put(inputName, new Map<String, Object>{ 'id' => recordId });
      return this;
    }

    /**
     * @param inputName API name of a text input
     * @param value the text
     * @return this request
     */
    public Request withText(String inputName, String value) {
      inputs.put(inputName, value);
      return this;
    }
  }

  /**
   * Raw model output.
   */
  public class Response {
    public String text;
    /** As reported by the model, e.g. "stop" or "length"; null when unknown */
    public String finishReason;
    public Long durationMs;

    /**
     * @return true when the model stopped because it ran out of output tokens
     */
    public Boolean cutOff() {
      return finishReason != null &&
        (finishReason.equalsIgnoreCase('length') ||
        finishReason.equalsIgnoreCase('max_tokens'));
    }
  }

  /**
   * @return the provider for this transaction: Prompt Builder, or the test double
   */
  public static Provider provider() {
    return testProvider != null ? testProvider : new PromptTemplateGateway();
  }

  /**
   * @param request template and inputs
   * @return the generated text
   */
  public static Response generate(Request request) {
    return provider().generate(request);
  }

  /**
   * Test hook: route all calls in this transaction to the given provider.
   * @param provider test double
   */
  @TestVisible
  private static void useForTest(Provider provider) {
    testProvider = provider;
  }
}
