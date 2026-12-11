@IsTest
private class LlmResponseParserTest {
  @IsTest
  static void plainObjectIsReturnedAsIs() {
    Assert.areEqual('{"a":1}', LlmResponseParser.jsonObject('{"a":1}'));
  }

  @IsTest
  static void fencesAndProseAroundTheObjectAreDropped() {
    String text = 'Here is the JSON:\n```json\n{"a": {"b": [1, 2]}}\n```\nLet me know!';
    Assert.areEqual('{"a": {"b": [1, 2]}}', LlmResponseParser.jsonObject(text));
  }

  @IsTest
  static void bracesAndEscapedQuotesInsideStringsAreIgnored() {
    String json = '{"quote":"uses } and { and \\"quotes\\" and \\\\","n":{"x":1}}';
    Assert.areEqual(json, LlmResponseParser.jsonObject(json + ' {"second":2}'));
  }

  // The assertions are in the assert* helper.
  @SuppressWarnings('PMD.ApexUnitTestClassShouldHaveAsserts')
  @IsTest
  static void cutOffObjectIsRetryable() {
    assertRetryable('{"fullName": {"value": "Ana"}, "skills": [', 'cut off');
  }

  // The assertions are in the assert* helper.
  @SuppressWarnings('PMD.ApexUnitTestClassShouldHaveAsserts')
  @IsTest
  static void missingOrEmptyJsonIsRetryable() {
    assertRetryable('I cannot help with that.', 'no JSON');
    assertRetryable('  ', 'empty');
    assertRetryable(null, 'empty');
  }

  @IsTest
  static void extractionIsParsed() {
    LlmGateway.Response response = new LlmGateway.Response();
    response.text =
      '```json\n' +
      CvAgentTestFixtures.extractionJson('sara-haddad') +
      '\n```';

    CvExtraction extraction = LlmResponseParser.extraction(response);

    Assert.areEqual('Sara Haddad', extraction.fullName.value);
    Assert.isTrue(extraction.complete);
    Assert.isFalse(extraction.skills.isEmpty());
  }

  @IsTest
  static void extractionWithWrongTypesIsRetryable() {
    LlmGateway.Response response = new LlmGateway.Response();
    response.text = '{"fullName": "should be an object", "complete": true}';
    try {
      LlmResponseParser.extraction(response);
      Assert.fail('Expected an LlmException');
    } catch (LlmException e) {
      Assert.isTrue(e.isRetryable());
    }
  }

  private static void assertRetryable(String text, String expectedMessagePart) {
    try {
      LlmResponseParser.jsonObject(text);
      Assert.fail('Expected an LlmException for: ' + text);
    } catch (LlmException e) {
      Assert.isTrue(e.isRetryable(), 'should be retryable');
      Assert.isTrue(
        e.getMessage().contains(expectedMessagePart),
        e.getMessage()
      );
    }
  }
}
