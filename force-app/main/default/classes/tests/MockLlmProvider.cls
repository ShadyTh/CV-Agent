/**
 * Scripted stand-in for Prompt Builder (which can't run in Apex tests).
 *
 * Responses are queued per template; the last one repeats. Every request is recorded so tests can check what
 * was sent.
 *
 *   MockLlmProvider llm = MockLlmProvider.install()
 *     .respond('CV_Transcribe_Document', 'Jane Doe\n...\n<<END_OF_CV>>')
 *     .fail('CV_Extract_Candidate_Card', new LlmException('down').markRetryable());
 */
@IsTest
public class MockLlmProvider implements LlmGateway.Provider {
  public final List<LlmGateway.Request> requests = new List<LlmGateway.Request>();
  private final Map<String, List<Object>> scripted = new Map<String, List<Object>>();

  /**
   * @return a provider that LlmGateway uses for the rest of the test
   */
  public static MockLlmProvider install() {
    MockLlmProvider provider = new MockLlmProvider();
    LlmGateway.useForTest(provider);
    return provider;
  }

  public MockLlmProvider respond(String templateName, String text) {
    return add(templateName, text);
  }

  public MockLlmProvider fail(String templateName, Exception error) {
    return add(templateName, error);
  }

  /**
   * @param templateName template API name
   * @return the requests sent to that template
   */
  public List<LlmGateway.Request> requestsFor(String templateName) {
    List<LlmGateway.Request> matching = new List<LlmGateway.Request>();
    for (LlmGateway.Request request : requests) {
      if (request.templateName == templateName) {
        matching.add(request);
      }
    }
    return matching;
  }

  public LlmGateway.Response generate(LlmGateway.Request request) {
    requests.add(request);
    List<Object> queue = scripted.get(request.templateName);
    if (queue == null || queue.isEmpty()) {
      throw new LlmException(
        'No scripted response for ' + request.templateName
      );
    }
    Object next = queue.size() > 1 ? queue.remove(0) : queue[0];
    if (next instanceof Exception) {
      throw (Exception) next;
    }
    LlmGateway.Response response = new LlmGateway.Response();
    response.text = (String) next;
    response.finishReason = 'stop';
    response.durationMs = 1;
    return response;
  }

  private MockLlmProvider add(String templateName, Object item) {
    if (!scripted.containsKey(templateName)) {
      scripted.put(templateName, new List<Object>());
    }
    scripted.get(templateName).add(item);
    return this;
  }
}
