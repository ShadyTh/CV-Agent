/**
 * The plain text of a CV, addressed by 1-based line numbers.
 *
 * Line numbers anchor every piece of evidence (card values, skills, Q&A citations), so the text is cleaned once,
 * when it is stored in Candidate__c.CV_Text__c, and never re-wrapped afterwards.
 */
public inherited sharing class CvText {
  public static final String END_MARKER = '<<END_OF_CV>>';
  public static final String NO_CONTENT_MARKER = '<<NO_DOCUMENT_CONTENT>>';
  @TestVisible
  private static final Integer MIN_REPEATED_LINES = 3;
  private static final Integer MAX_LINES_FOR_REPEAT_CHECK = 1500;

  private final List<String> lines;

  /**
   * @param text stored (already cleaned) CV text
   */
  public CvText(String text) {
    lines = String.isBlank(text)
      ? new List<String>()
      : normalizeBreaks(text).split('\n', -1);
  }

  public Integer lineCount() {
    return lines.size();
  }

  /**
   * @param lineNumber 1-based line number
   * @return the line, or null when out of range
   */
  public String line(Integer lineNumber) {
    if (lineNumber == null || lineNumber < 1 || lineNumber > lines.size()) {
      return null;
    }
    return lines[lineNumber - 1];
  }

  public String body() {
    return String.join(lines, '\n');
  }

  /**
   * @return the text with "L<n>: " prefixes: the form sent to the LLM so that it can cite lines
   */
  public String numbered() {
    List<String> out = new List<String>();
    for (Integer i = 0; i < lines.size(); i++) {
      out.add('L' + (i + 1) + ': ' + lines[i]);
    }
    return String.join(out, '\n');
  }

  /**
   * Result of cleaning raw extracted or transcribed text.
   */
  public class Cleaned {
    public String text = '';
    /** False means the transcription stopped early (missing end marker). */
    public Boolean endMarkerFound = false;
    /** The transcriber could not see the document (it only got the file's record details). */
    public Boolean noContent = false;
    public Integer repeatedLinesRemoved = 0;
  }

  /**
   * Cleans raw text before it is stored: removes the end marker and anything after it, trailing whitespace,
   * runs of blank lines and repeated blocks (a transcriber sometimes reads the same page section twice).
   * @param raw raw text from a parser or the transcription template
   * @return cleaned text plus what was found
   */
  public static Cleaned clean(String raw) {
    Cleaned result = new Cleaned();
    String text = raw == null ? '' : normalizeBreaks(raw).replace('\u0000', '');
    if (text.contains(NO_CONTENT_MARKER)) {
      result.noContent = true;
      return result;
    }
    Integer markerAt = text.indexOf(END_MARKER);
    if (markerAt >= 0) {
      result.endMarkerFound = true;
      text = text.substring(0, markerAt);
    }
    List<String> kept = new List<String>();
    Boolean previousBlank = true; // also drops leading blank lines
    for (String line : text.split('\n', -1)) {
      String trimmed = line.replaceAll('\\s+$', '');
      Boolean blank = String.isBlank(trimmed);
      if (blank && previousBlank) {
        continue;
      }
      kept.add(blank ? '' : trimmed);
      previousBlank = blank;
    }
    while (!kept.isEmpty() && String.isBlank(kept[kept.size() - 1])) {
      kept.remove(kept.size() - 1);
    }
    List<String> deduplicated = removeRepeatedBlocks(kept);
    result.repeatedLinesRemoved = kept.size() - deduplicated.size();
    result.text = String.join(deduplicated, '\n');
    return result;
  }

  /**
   * Drops later copies of blocks of at least MIN_REPEATED_LINES consecutive non-blank lines that already
   * appeared earlier. Single repeated lines (e.g. the same bullet under two roles) are kept.
   * @param input lines
   * @return lines without repeated blocks
   */
  @TestVisible
  private static List<String> removeRepeatedBlocks(List<String> input) {
    Integer n = input.size();
    if (n > MAX_LINES_FOR_REPEAT_CHECK) {
      return input;
    }
    List<String> keys = new List<String>();
    for (String line : input) {
      keys.add(line.trim().toLowerCase());
    }
    Set<Integer> dropped = new Set<Integer>();
    Integer i = 0;
    while (i < n) {
      Integer repeatLength = String.isBlank(keys[i])
        ? 0
        : longestEarlierCopy(keys, i, dropped);
      if (repeatLength > 0) {
        for (Integer k = i; k < i + repeatLength; k++) {
          dropped.add(k);
        }
        i += repeatLength;
      } else {
        i++;
      }
    }
    List<String> out = new List<String>();
    for (Integer k = 0; k < n; k++) {
      if (!dropped.contains(k)) {
        out.add(input[k]);
      }
    }
    return out;
  }

  private static Integer longestEarlierCopy(
    List<String> keys,
    Integer start,
    Set<Integer> dropped
  ) {
    Integer best = 0;
    for (Integer j = 0; j < start; j++) {
      if (dropped.contains(j) || keys[j] != keys[start]) {
        continue;
      }
      Integer length = 0;
      Integer nonBlank = 0;
      while (
        start + length < keys.size() &&
        j + length < start &&
        keys[j + length] == keys[start + length]
      ) {
        if (String.isNotBlank(keys[start + length])) {
          nonBlank++;
        }
        length++;
      }
      if (nonBlank >= MIN_REPEATED_LINES && length > best) {
        best = length;
      }
    }
    return best;
  }

  private static String normalizeBreaks(String text) {
    return text.replace('\r\n', '\n').replace('\r', '\n');
  }
}
