@IsTest
private class LlmGatewayTest {
  @IsTest
  static void requestCarriesRecordAndTextInputs() {
    Id docId = CvAgentTestFixtures.fakeId(ContentDocument.SObjectType, 1);
    LlmGateway.Request request = new LlmGateway.Request('Template')
      .withRecord('CvFile', docId)
      .withText('CvText', 'L1: Jane');

    Assert.areEqual('Template', request.templateName);
    Assert.areEqual(
      docId,
      ((Map<String, Object>) request.inputs.get('CvFile')).get('id')
    );
    Assert.areEqual('L1: Jane', request.inputs.get('CvText'));
  }

  @IsTest
  static void promptTemplateInputPrefixesInputNamesAndGenerates() {
    Id docId = CvAgentTestFixtures.fakeId(ContentDocument.SObjectType, 1);
    ConnectApi.EinsteinPromptTemplateGenerationsInput input = PromptTemplateGateway.buildInput(
      new LlmGateway.Request('CV_Transcribe_Document')
        .withRecord('CvFile', docId)
        .withText('Note', 'x')
    );

    Assert.isFalse(input.isPreview, 'must generate, not preview');
    Assert.areEqual(
      PromptTemplateGateway.APPLICATION_NAME,
      input.additionalConfig.applicationName
    );
    Assert.areEqual(
      docId,
      ((Map<String, Object>) input.inputParams.get('Input:CvFile').value)
        .get('id')
    );
    Assert.areEqual('x', input.inputParams.get('Input:Note').value);
  }

  @IsTest
  static void finishReasonIsReadFromEitherFormat() {
    Assert.areEqual(
      'stop',
      PromptTemplateGateway.finishReason(
        '{finish_reason=stop, refusal=null, index=0, logprobs=null}'
      )
    );
    Assert.areEqual(
      'length',
      PromptTemplateGateway.finishReason('{"finish_reason":"LENGTH"}')
    );
    Assert.isNull(PromptTemplateGateway.finishReason('{finish_reason=null}'));
    Assert.isNull(PromptTemplateGateway.finishReason('{index=0}'));
    Assert.isNull(PromptTemplateGateway.finishReason(null));
  }

  @IsTest
  static void cutOffMeansTheOutputLimitWasHit() {
    LlmGateway.Response response = new LlmGateway.Response();
    Assert.isFalse(response.cutOff());
    response.finishReason = 'stop';
    Assert.isFalse(response.cutOff());
    response.finishReason = 'length';
    Assert.isTrue(response.cutOff());
  }

  @IsTest
  static void promptBuilderIsTheDefaultProviderAndTestsCanReplaceIt() {
    Assert.isTrue(LlmGateway.provider() instanceof PromptTemplateGateway);

    MockLlmProvider mock = MockLlmProvider.install().respond('T', 'hello');

    Assert.areEqual(
      'hello',
      LlmGateway.generate(new LlmGateway.Request('T')).text
    );
    Assert.areEqual(1, mock.requestsFor('T').size());
  }

  @IsTest
  static void promptBuilderFailuresBecomeUserSafeLlmExceptions() {
    // Prompt Builder can't run in Apex tests, so this exercises the error path.
    try {
      new PromptTemplateGateway()
        .generate(
          new LlmGateway.Request('CV_Transcribe_Document')
            .withText('CvText', 'x')
        );
      Assert.fail('Expected an LlmException');
    } catch (LlmException e) {
      Assert.isTrue(
        e.getMessage().startsWith('The AI service') ||
        e.getMessage().startsWith('The prompt template'),
        e.getMessage()
      );
    }
  }

  @IsTest
  static void retryableFlagIsOptIn() {
    Assert.isFalse(new LlmException('x').isRetryable());
    Assert.isTrue(new LlmException('x').markRetryable().isRetryable());
  }
}
