/**
 * Parses CV dates and does the month arithmetic behind experience totals.
 *
 * Conventions (documented in the README and relied on by the golden set):
 * - Months are counted inclusively: Jan 2023 - Dec 2023 is 12 months.
 * - "Present" (and synonyms) is the as-of month.
 * - A year-only date is read as mid-year (start: July, end: June) and has YEAR precision, which callers report as
 *   inferred. A year-only role that starts and ends in the same year is read as April - September.
 * - Overlapping roles are merged, so concurrent work is never counted twice.
 */
public inherited sharing class CvDates {
  public static final String PRECISION_MONTH = 'MONTH';
  public static final String PRECISION_YEAR = 'YEAR';

  private static final Map<String, Integer> MONTHS = new Map<String, Integer>{
    'jan' => 1,
    'feb' => 2,
    'mar' => 3,
    'apr' => 4,
    'may' => 5,
    'jun' => 6,
    'jul' => 7,
    'aug' => 8,
    'sep' => 9,
    'oct' => 10,
    'nov' => 11,
    'dec' => 12
  };
  private static final List<String> MONTH_LABELS = new List<String>{
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec'
  };
  private static final Pattern PRESENT = Pattern.compile(
    '^(present|current|currently|now|today|to date|till date|until now|ongoing)$'
  );
  private static final Pattern MONTH_NAME_YEAR = Pattern.compile(
    '^([a-z]{3,9})\\.?,? (\\d{4})$'
  );
  private static final Pattern MONTH_NUMBER_YEAR = Pattern.compile(
    '^(\\d{1,2}) ?[/.\\-] ?(\\d{4})$'
  );
  private static final Pattern YEAR_MONTH_NUMBER = Pattern.compile(
    '^(\\d{4}) ?[/.\\-] ?(\\d{1,2})$'
  );
  private static final Pattern YEAR_ONLY = Pattern.compile('^(\\d{4})$');
  private static final Integer MIN_YEAR = 1950;

  /**
   * A calendar month with the precision it was given in.
   */
  public class YearMonth {
    public Integer year;
    public Integer month;
    public String precision;
    public Boolean isPresent = false;

    public YearMonth(Integer year, Integer month, String precision) {
      this.year = year;
      this.month = month;
      this.precision = precision;
    }

    /** @return months since year 0, for arithmetic */
    public Integer index() {
      return year * 12 + (month - 1);
    }

    /** @return "2023-01" */
    public String iso() {
      return year + '-' + (month < 10 ? '0' : '') + month;
    }
  }

  /**
   * An inclusive range of month indexes.
   */
  public class Span {
    public Integer startIndex;
    public Integer endIndex;

    public Span(Integer startIndex, Integer endIndex) {
      this.startIndex = startIndex;
      this.endIndex = endIndex;
    }

    public Integer months() {
      return endIndex - startIndex + 1;
    }
  }

  private class SpanStartComparator implements Comparator<Span> {
    public Integer compare(Span a, Span b) {
      return a.startIndex - b.startIndex;
    }
  }

  /**
   * @param raw date as written in the CV, e.g. "June 2020", "06/2020", "2020", "Present"
   * @param isEnd whether this is the end of a range ("Present" is only valid as an end)
   * @param asOf the date "Present" stands for
   * @return the parsed month, or null when the text isn't a date this parser understands
   */
  public static YearMonth parse(String raw, Boolean isEnd, Date asOf) {
    if (String.isBlank(raw)) {
      return null;
    }
    String text = raw.trim()
      .toLowerCase()
      .replaceAll('\\s+', ' ')
      .replaceAll('[.,;:]+$', '');
    if (PRESENT.matcher(text).matches()) {
      if (isEnd != true) {
        return null;
      }
      YearMonth present = new YearMonth(
        asOf.year(),
        asOf.month(),
        PRECISION_MONTH
      );
      present.isPresent = true;
      return present;
    }
    Matcher m = MONTH_NAME_YEAR.matcher(text);
    if (m.matches()) {
      return monthOrNull(
        Integer.valueOf(m.group(2)),
        MONTHS.get(m.group(1).left(3)),
        asOf
      );
    }
    m = MONTH_NUMBER_YEAR.matcher(text);
    if (m.matches()) {
      return monthOrNull(
        Integer.valueOf(m.group(2)),
        Integer.valueOf(m.group(1)),
        asOf
      );
    }
    m = YEAR_MONTH_NUMBER.matcher(text);
    if (m.matches()) {
      return monthOrNull(
        Integer.valueOf(m.group(1)),
        Integer.valueOf(m.group(2)),
        asOf
      );
    }
    m = YEAR_ONLY.matcher(text);
    if (m.matches()) {
      Integer year = Integer.valueOf(m.group(1));
      return isPlausibleYear(year, asOf)
        ? new YearMonth(year, isEnd == true ? 6 : 7, PRECISION_YEAR)
        : null;
    }
    return null;
  }

  /**
   * Turns a parsed start and end into a span, fixing the year-only same-year case and capping future ends.
   * @param startMonth parsed start
   * @param endMonth parsed end
   * @param asOf the as-of date
   * @return the span, or null when the range is unusable (missing date, end before start, starts in the future)
   */
  public static Span toSpan(
    YearMonth startMonth,
    YearMonth endMonth,
    Date asOf
  ) {
    if (startMonth == null || endMonth == null) {
      return null;
    }
    Integer asOfIndex = asOf.year() * 12 + (asOf.month() - 1);
    Integer startIndex = startMonth.index();
    Integer endIndex = Math.min(endMonth.index(), asOfIndex);
    Boolean bothYearOnly =
      startMonth.precision == PRECISION_YEAR &&
      endMonth.precision == PRECISION_YEAR;
    if (bothYearOnly && startMonth.year == endMonth.year) {
      startIndex = startMonth.year * 12 + 3; // April
      endIndex = Math.min(startMonth.year * 12 + 8, asOfIndex); // September
    }
    if (startIndex > asOfIndex || endIndex < startIndex) {
      return null;
    }
    return new Span(startIndex, endIndex);
  }

  /**
   * @param spans spans in any order (not modified)
   * @return non-overlapping spans sorted by start; adjacent spans are joined
   */
  public static List<Span> mergeSpans(List<Span> spans) {
    List<Span> sorted = new List<Span>();
    for (Span s : spans) {
      if (s != null) {
        sorted.add(new Span(s.startIndex, s.endIndex));
      }
    }
    sorted.sort(new SpanStartComparator());
    List<Span> merged = new List<Span>();
    for (Span s : sorted) {
      Span last = merged.isEmpty() ? null : merged[merged.size() - 1];
      if (last != null && s.startIndex <= last.endIndex + 1) {
        last.endIndex = Math.max(last.endIndex, s.endIndex);
      } else {
        merged.add(s);
      }
    }
    return merged;
  }

  /**
   * @param spans any spans
   * @return total months covered, overlaps counted once
   */
  public static Integer totalMonths(List<Span> spans) {
    Integer total = 0;
    for (Span s : mergeSpans(spans)) {
      total += s.months();
    }
    return total;
  }

  /**
   * @return months shared by both spans (0 when they don't overlap)
   */
  public static Integer overlapMonths(Span a, Span b) {
    return Math.max(
      0,
      Math.min(a.endIndex, b.endIndex) -
        Math.max(a.startIndex, b.startIndex) +
        1
    );
  }

  /**
   * @param months a number of months
   * @return years with one decimal, half-up
   */
  public static Decimal toYears(Integer months) {
    return (Decimal.valueOf(months == null ? 0 : months) / 12)
      .setScale(1, RoundingMode.HALF_UP);
  }

  /**
   * @param monthIndex month index (see YearMonth.index)
   * @return e.g. "Mar 2023"
   */
  public static String label(Integer monthIndex) {
    return MONTH_LABELS[Math.mod(monthIndex, 12)] + ' ' + (monthIndex / 12);
  }

  /**
   * @param monthIndex month index (see YearMonth.index)
   * @return e.g. "2023-03"
   */
  public static String iso(Integer monthIndex) {
    Integer month = Math.mod(monthIndex, 12) + 1;
    return (monthIndex / 12) + '-' + (month < 10 ? '0' : '') + month;
  }

  /**
   * @param isoMonth "YYYY-MM" as stored on the card
   * @return the month index, or null when the text isn't in that form
   */
  public static Integer indexOf(String isoMonth) {
    if (isoMonth == null || !Pattern.matches('\\d{4}-\\d{2}', isoMonth)) {
      return null;
    }
    return Integer.valueOf(isoMonth.left(4)) * 12 +
      Integer.valueOf(isoMonth.right(2)) -
      1;
  }

  private static YearMonth monthOrNull(Integer year, Integer month, Date asOf) {
    if (
      month == null ||
      month < 1 ||
      month > 12 ||
      !isPlausibleYear(year, asOf)
    ) {
      return null;
    }
    return new YearMonth(year, month, PRECISION_MONTH);
  }

  private static Boolean isPlausibleYear(Integer year, Date asOf) {
    return year >= MIN_YEAR && year <= asOf.year() + 1;
  }
}
