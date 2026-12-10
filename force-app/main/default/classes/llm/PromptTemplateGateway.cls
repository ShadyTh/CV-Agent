/**
 * Runs Prompt Builder templates through ConnectApi.EinsteinLLM (the same path as the "Prompt Template" invocable
 * action), so calls go through the Einstein Trust Layer and are recorded in its audit trail.
 *
 * Findings from the Phase 2 spike (see README "Platform findings"): the call is not a callout, works after
 * uncommitted DML and takes 5–12 s for a one-page PDF. It can't run in Apex tests; tests use LlmGateway.useForTest.
 */
public inherited sharing class PromptTemplateGateway implements LlmGateway.Provider {
  @TestVisible
  private static final String APPLICATION_NAME = 'PromptTemplateGenerationsInvocable';
  private static final Pattern FINISH_REASON = Pattern.compile(
    '(?i)finish_?reason["\']?\\s*[=:]\\s*["\']?([a-z_]+)'
  );

  /**
   * @param request template and inputs
   * @return the first generation's text
   * @throws LlmException with a user-safe message when the service fails or returns no text
   */
  public LlmGateway.Response generate(LlmGateway.Request request) {
    Long startedAt = System.currentTimeMillis();
    ConnectApi.EinsteinPromptTemplateGenerationsRepresentation result;
    try {
      result = ConnectApi.EinsteinLLM.generateMessagesForPromptTemplate(
        request.templateName,
        buildInput(request)
      );
    } catch (ConnectApi.NotFoundException e) {
      throw new LlmException(
        'The prompt template ' +
          request.templateName +
          ' is missing or has no active version.'
      );
    } catch (Exception e) {
      // Service errors, rate limits and timeouts: the message may contain request details, so it is not passed on.
      throw new LlmException(
          'The AI service could not process the request (' +
            e.getTypeName() +
            ').'
        )
        .markRetryable();
    }
    if (
      result == null ||
      result.generations == null ||
      result.generations.isEmpty() ||
      String.isBlank(result.generations[0].text)
    ) {
      throw new LlmException('The AI service returned no text.')
        .markRetryable();
    }
    LlmGateway.Response response = new LlmGateway.Response();
    response.text = result.generations[0].text;
    response.finishReason = finishReason(
      String.valueOf(result.generations[0].parameters)
    );
    response.durationMs = System.currentTimeMillis() - startedAt;
    return response;
  }

  /**
   * @param request template and inputs
   * @return the ConnectApi input: every input becomes "Input:<name>"; the response is generated, not previewed
   */
  @TestVisible
  private static ConnectApi.EinsteinPromptTemplateGenerationsInput buildInput(
    LlmGateway.Request request
  ) {
    ConnectApi.EinsteinPromptTemplateGenerationsInput input = new ConnectApi.EinsteinPromptTemplateGenerationsInput();
    input.isPreview = false;
    input.inputParams = new Map<String, ConnectApi.WrappedValue>();
    for (String name : request.inputs.keySet()) {
      ConnectApi.WrappedValue wrapped = new ConnectApi.WrappedValue();
      wrapped.value = request.inputs.get(name);
      input.inputParams.put('Input:' + name, wrapped);
    }
    input.additionalConfig = new ConnectApi.EinsteinLlmAdditionalConfigInput();
    input.additionalConfig.applicationName = APPLICATION_NAME;
    return input;
  }

  /**
   * @param parameters the generation's parameters as text, e.g. "{finish_reason=stop, index=0}"
   * @return the finish reason in lower case, or null when absent
   */
  @TestVisible
  private static String finishReason(String parameters) {
    if (String.isBlank(parameters)) {
      return null;
    }
    Matcher m = FINISH_REASON.matcher(parameters);
    if (!m.find() || m.group(1).equalsIgnoreCase('null')) {
      return null;
    }
    return m.group(1).toLowerCase();
  }
}
