/**
 * Asks the CV_Extract_Candidate_Card prompt template to read the stored CV text and return its facts as JSON,
 * each with a line number and a short quote. The text is sent with "L<n>: " line prefixes so references point at
 * the stored text; CandidateCardAnalyzer then verifies every one of them.
 */
public inherited sharing class CandidateCardExtractor {
  public static final String TEXT_INPUT = 'CvText';

  /**
   * @param cvText stored CV text
   * @return the raw extraction (unverified)
   * @throws LlmException when the call fails or the output can't be parsed (retryable)
   */
  public CvExtraction extract(CvText cvText) {
    LlmGateway.Response response = LlmGateway.generate(
      new LlmGateway.Request(CvAgentSettings.get().extractTemplate)
        .withText(TEXT_INPUT, cvText.numbered())
    );
    return LlmResponseParser.extraction(response);
  }
}
