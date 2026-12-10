/**
 * Gets the JSON object out of a model response.
 *
 * Models sometimes wrap JSON in markdown fences or add a sentence before or after it, and a response that hits the
 * output limit ends mid-object. This class takes the first complete, balanced JSON object, ignoring braces inside
 * strings, and reports a cut-off object as a retryable failure instead of letting a parser guess.
 */
public inherited sharing class LlmResponseParser {
  private static final Integer QUOTE = '"'.charAt(0);
  private static final Integer BACKSLASH = '\\'.charAt(0);
  private static final Integer OPEN_BRACE = '{'.charAt(0);
  private static final Integer CLOSE_BRACE = '}'.charAt(0);

  /**
   * @param text raw model output
   * @return the first complete JSON object in the text
   * @throws LlmException (retryable) when there is no object or it is cut off
   */
  public static String jsonObject(String text) {
    if (String.isBlank(text)) {
      throw new LlmException('The AI response was empty.').markRetryable();
    }
    Integer start = text.indexOf('{');
    if (start < 0) {
      throw new LlmException('The AI response contained no JSON object.')
        .markRetryable();
    }
    Integer depth = 0;
    Boolean inString = false;
    Boolean escaped = false;
    for (Integer i = start; i < text.length(); i++) {
      Integer c = text.charAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (c == BACKSLASH) {
          escaped = true;
        } else if (c == QUOTE) {
          inString = false;
        }
      } else if (c == QUOTE) {
        inString = true;
      } else if (c == OPEN_BRACE) {
        depth++;
      } else if (c == CLOSE_BRACE) {
        depth--;
        if (depth == 0) {
          return text.substring(start, i + 1);
        }
      }
    }
    throw new LlmException('The AI response was cut off before the end.')
      .markRetryable();
  }

  /**
   * @param response output of the CV_Extract_Candidate_Card template
   * @return the parsed extraction (still unverified)
   * @throws LlmException (retryable) when the output is cut off or doesn't match the schema
   */
  public static CvExtraction extraction(LlmGateway.Response response) {
    String json = jsonObject(response?.text);
    try {
      return CvExtraction.parse(json);
    } catch (CvAgentException e) {
      throw new LlmException(e.getMessage()).markRetryable();
    }
  }
}
