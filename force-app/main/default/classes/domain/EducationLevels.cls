/**
 * The education ladder used to compare a candidate's highest degree with an opening's requirement. Values match
 * the Education_Level global value set. Graduation years are never read: they are a proxy for age.
 */
public inherited sharing class EducationLevels {
  public static final List<String> LADDER = new List<String>{
    'High School',
    'Associate',
    'Bachelor',
    'Master',
    'Doctorate'
  };

  // Checked from the highest level down, so "MSc after a BSc" style strings resolve to the higher degree.
  private static final List<String> ORDER = new List<String>{
    'Doctorate',
    'Master',
    'Bachelor',
    'Associate',
    'High School'
  };
  private static final Map<String, Pattern> PATTERNS = new Map<String, Pattern>{
    'Doctorate' => Pattern.compile(
      '(?i)\\b(ph\\.? ?d|doctorate|doctoral|doctor of|d\\.?phil|ed\\.?d)\\b'
    ),
    'Master' => Pattern.compile(
      '(?i)\\b(masters?|master\'s|m\\.?sc|m\\.s\\.?|ms|m\\.a\\.?|ma|mba|m\\.?eng|m\\.?phil|ll\\.?m|mres)\\b'
    ),
    'Bachelor' => Pattern.compile(
      '(?i)\\b(bachelors?|bachelor\'s|b\\.?sc|b\\.s\\.?|bs|b\\.a\\.?|ba|b\\.?eng|b\\.?tech|bba|b\\.?com|ll\\.?b)\\b'
    ),
    'Associate' => Pattern.compile('(?i)\\bassociate(\'s)? (degree|of)\\b'),
    'High School' => Pattern.compile(
      '(?i)\\b(high school|secondary school|a-levels?|abitur|baccalaur[eé]at)\\b'
    )
  };
  private static final Pattern YEARS = Pattern.compile(
    '(?i)[,(\\s]*\\b(19|20)\\d{2}\\b(\\s*[-–—]\\s*((19|20)\\d{2}|present))?[)]?'
  );

  /**
   * @param level a ladder value
   * @return 1 (High School) .. 5 (Doctorate), or 0 when unknown/blank
   */
  public static Integer rank(String level) {
    return String.isBlank(level) ? 0 : LADDER.indexOf(level) + 1;
  }

  /**
   * @param degree degree as written, e.g. "BSc Computer Science", "MBA"
   * @return the ladder level, or null when the text doesn't name a known degree
   */
  public static String fromDegree(String degree) {
    if (String.isBlank(degree)) {
      return null;
    }
    for (String level : ORDER) {
      if (PATTERNS.get(level).matcher(degree).find()) {
        return level;
      }
    }
    return null;
  }

  /**
   * @param level any text
   * @return the matching ladder value (case-insensitive), or null
   */
  public static String normalize(String level) {
    if (String.isBlank(level)) {
      return null;
    }
    for (String value : LADDER) {
      if (value.equalsIgnoreCase(level.trim())) {
        return value;
      }
    }
    return null;
  }

  /**
   * Removes years and year ranges ("2016 - 2020") from education text, so no age proxy is stored.
   * @param text degree or institution
   * @return text without years
   */
  public static String withoutYears(String text) {
    if (String.isBlank(text)) {
      return text;
    }
    return YEARS.matcher(text)
      .replaceAll('')
      .replaceAll('\\s{2,}', ' ')
      .replaceAll('[,\\s]+$', '')
      .trim();
  }
}
