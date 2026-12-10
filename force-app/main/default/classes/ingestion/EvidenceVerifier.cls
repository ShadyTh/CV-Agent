/**
 * Checks that a quote cited by the LLM really appears in the CV text.
 *
 * "No evidence, no points": a value or skill only counts when its quote is found. Matching is deliberately
 * tolerant of formatting (case, curly quotes, dashes, bullets, separators, whitespace, a quote split over a line
 * break, "..." between fragments) and strict about words: a paraphrase does not verify.
 */
public inherited sharing class EvidenceVerifier {
  private static final List<Integer> NEARBY_OFFSETS = new List<Integer>{
    0,
    -1,
    1
  };
  private static final Pattern ELLIPSIS = Pattern.compile('\\.{3}|\u2026');

  private final List<String> normalizedLines = new List<String>();
  private final Set<Integer> ignoredLines = new Set<Integer>();

  /**
   * @param text the stored CV text
   */
  public EvidenceVerifier(CvText text) {
    for (Integer lineNumber = 1; lineNumber <= text.lineCount(); lineNumber++) {
      normalizedLines.add(normalize(text.line(lineNumber)));
    }
  }

  /**
   * Excludes lines from every later match, e.g. text addressed to AI tools, so that it can never serve as evidence.
   * @param lineNumbers 1-based line numbers
   */
  public void ignoreLines(Set<Integer> lineNumbers) {
    if (lineNumbers != null) {
      ignoredLines.addAll(lineNumbers);
    }
  }

  /**
   * @param lineNumber 1-based line number
   * @return true when the line was excluded from evidence
   */
  public Boolean isIgnored(Integer lineNumber) {
    return ignoredLines.contains(lineNumber);
  }

  /**
   * Looks for the quote at the cited line, the line above or the line below.
   * @param quote cited text
   * @param citedLine 1-based line the LLM cited
   * @return the line where the quote starts, or null
   */
  public Integer locate(String quote, Integer citedLine) {
    List<String> parts = quoteParts(quote);
    if (parts.isEmpty() || citedLine == null) {
      return null;
    }
    for (Integer offset : NEARBY_OFFSETS) {
      if (matchesAt(parts, citedLine + offset)) {
        return citedLine + offset;
      }
    }
    return null;
  }

  /**
   * Looks for the quote anywhere in the text.
   * @param quote cited text
   * @return the first line where the quote starts, or null
   */
  public Integer find(String quote) {
    List<String> parts = quoteParts(quote);
    if (parts.isEmpty()) {
      return null;
    }
    for (
      Integer lineNumber = 1; lineNumber <= normalizedLines.size(); lineNumber++
    ) {
      if (matchesAt(parts, lineNumber)) {
        return lineNumber;
      }
    }
    return null;
  }

  /**
   * Near the cited line first; anywhere in the text otherwise (the LLM sometimes cites a neighbouring block).
   * @param quote cited text
   * @param citedLine 1-based line the LLM cited, may be null
   * @return the line where the quote was found, or null
   */
  public Integer locateOrFind(String quote, Integer citedLine) {
    Integer found = locate(quote, citedLine);
    return found != null ? found : find(quote);
  }

  /**
   * Canonical form used on both sides of a comparison.
   * @param text any text
   * @return lower-case text with uniform quotes, dashes and spacing, and no leading bullet
   */
  public static String normalize(String text) {
    if (text == null) {
      return '';
    }
    String s = text.toLowerCase()
      .replace('\u00A0', ' ')
      .replaceAll('[\u2018\u2019\u201A\u201B\u2032`]', '\'')
      .replaceAll('[\u201C\u201D\u201E\u2033]', '"')
      .replaceAll('[\u2010\u2011\u2012\u2013\u2014\u2015\u2212]', '-')
      .replaceAll('[\u00B7\u2022\u25AA\u25CF|]', ' ')
      .replaceAll('\\s+', ' ')
      .trim();
    return s.replaceAll('^[-*] ', '');
  }

  private Boolean matchesAt(List<String> parts, Integer lineNumber) {
    if (
      lineNumber == null ||
      lineNumber < 1 ||
      lineNumber > normalizedLines.size() ||
      ignoredLines.contains(lineNumber)
    ) {
      return false;
    }
    String here = normalizedLines[lineNumber - 1];
    if (containsInOrder(here, parts)) {
      return true;
    }
    if (
      lineNumber < normalizedLines.size() &&
      !ignoredLines.contains(lineNumber + 1)
    ) {
      String next = normalizedLines[lineNumber];
      if (containsInOrder(next, parts)) {
        return false; // the quote is on the next line, not split across both
      }
      // A quote split over a line break, or a word hyphenated at the end of a line.
      return containsInOrder(here + ' ' + next, parts) ||
        (here.endsWith('-') && containsInOrder(here + next, parts));
    }
    return false;
  }

  private static Boolean containsInOrder(String haystack, List<String> parts) {
    Integer searchFrom = 0;
    for (String part : parts) {
      Integer at = haystack.indexOf(part, searchFrom);
      if (at < 0) {
        return false;
      }
      searchFrom = at + part.length();
    }
    return true;
  }

  private static List<String> quoteParts(String quote) {
    List<String> parts = new List<String>();
    if (String.isBlank(quote)) {
      return parts;
    }
    String trimmed = quote.trim()
      .removeStart('"')
      .removeEnd('"')
      .removeStart('\'')
      .removeEnd('\'');
    for (String fragment : ELLIPSIS.split(trimmed)) {
      String part = normalize(fragment).removeEnd('.').trim();
      if (String.isNotBlank(part)) {
        parts.add(part);
      }
    }
    return parts;
  }
}
