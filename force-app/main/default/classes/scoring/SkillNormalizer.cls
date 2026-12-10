/**
 * Maps skill names to canonical names and knows which skills imply others, from Skill_Alias__mdt.
 *
 * "LWC" and "Lightning Web Component" become "Lightning Web Components"; GitHub Actions implies CI/CD; HubSpot
 * implies Marketing Automation and CRM. A new hiring domain needs alias rows, not code. Names that have no alias
 * row are kept as written (trimmed, without qualifiers such as "(basic)").
 */
public inherited sharing class SkillNormalizer {
  private static final Pattern QUALIFIER = Pattern.compile(
    '^(.*?)\\s*\\(([^)]*)\\)\\s*$'
  );

  @TestVisible
  private static List<Alias> testAliases;
  private static SkillNormalizer cached;

  /** key -> canonical display name, for aliases and canonical names */
  private final Map<String, String> canonicalByKey = new Map<String, String>();
  /** canonical key -> aliases (display) */
  private final Map<String, Set<String>> aliasesByKey = new Map<String, Set<String>>();
  /** canonical key -> canonical keys it implies directly */
  private final Map<String, Set<String>> impliesByKey = new Map<String, Set<String>>();

  /**
   * One alias row.
   */
  public class Alias {
    public String alias;
    public String canonical;
    public String implies;

    public Alias(String alias, String canonical, String implies) {
      this.alias = alias;
      this.canonical = canonical;
      this.implies = implies;
    }
  }

  /**
   * @return the normalizer built from Skill_Alias__mdt (cached per transaction)
   */
  public static SkillNormalizer get() {
    if (cached == null) {
      cached = new SkillNormalizer(
        testAliases != null ? testAliases : loadAliases()
      );
    }
    return cached;
  }

  /**
   * Test hook: use these aliases instead of the custom metadata for the rest of the transaction.
   * @param aliases alias rows
   */
  @TestVisible
  private static void useForTest(List<Alias> aliases) {
    testAliases = aliases;
    cached = null;
  }

  /**
   * @param aliases alias rows
   */
  public SkillNormalizer(List<Alias> aliases) {
    for (Alias row : aliases) {
      if (String.isBlank(row.alias) || String.isBlank(row.canonical)) {
        continue;
      }
      String canonical = row.canonical.trim();
      String canonicalKey = key(canonical);
      canonicalByKey.put(key(row.alias), canonical);
      if (!canonicalByKey.containsKey(canonicalKey)) {
        canonicalByKey.put(canonicalKey, canonical);
      }
      if (!aliasesByKey.containsKey(canonicalKey)) {
        aliasesByKey.put(canonicalKey, new Set<String>());
      }
      if (key(row.alias) != canonicalKey) {
        aliasesByKey.get(canonicalKey).add(row.alias.trim());
      }
      for (String implied : splitList(row.implies)) {
        if (!impliesByKey.containsKey(canonicalKey)) {
          impliesByKey.put(canonicalKey, new Set<String>());
        }
        impliesByKey.get(canonicalKey).add(key(implied));
      }
    }
  }

  /**
   * @param raw skill as written, e.g. "LWC", "Apex (basic)"
   * @return canonical name, or null for blank input
   */
  public String canonical(String raw) {
    String base = stripQualifier(raw);
    if (String.isBlank(base)) {
      return null;
    }
    String baseKey = key(base);
    String mapped = canonicalByKey.get(baseKey);
    if (mapped == null && baseKey.length() > 3 && baseKey.endsWith('s')) {
      // A plural of a known skill: "Flows" → "Flow", "REST APIs" → "REST API"
      mapped = canonicalByKey.get(baseKey.removeEnd('s'));
    }
    return mapped != null ? mapped : base;
  }

  /**
   * @param canonicalName a canonical skill
   * @return the canonical name and its aliases (display case), without the skills that imply it
   */
  public Set<String> names(String canonicalName) {
    Set<String> terms = new Set<String>{ canonicalName };
    addAliases(key(canonicalName), terms);
    return terms;
  }

  /**
   * Pattern that finds a skill name in CV text: whole words only, with an optional plural "s" ("Flow" finds
   * "Flows"). Short or all-caps terms ("JS", "CRM", "SOQL") are matched case-sensitively so that acronyms don't
   * match ordinary words.
   * @param term skill name or alias
   * @return compiled pattern
   */
  public static Pattern wordPattern(String term) {
    // equals(), not ==: Apex string == ignores case.
    Boolean caseSensitive =
      term.length() <= 3 || term.equals(term.toUpperCase());
    return Pattern.compile(
      (caseSensitive ? '' : '(?i)') +
        '(?<![A-Za-z0-9])' +
        Pattern.quote(term) +
        's?(?![A-Za-z0-9])'
    );
  }

  /**
   * @param canonicalName a canonical skill
   * @return keys of every skill it implies, directly or transitively (not including itself)
   */
  public Set<String> impliedKeys(String canonicalName) {
    Set<String> result = new Set<String>();
    List<String> queue = new List<String>{ key(canonicalName) };
    while (!queue.isEmpty()) {
      String current = queue.remove(0);
      for (
        String implied : impliesByKey.containsKey(current)
          ? impliesByKey.get(current)
          : new Set<String>()
      ) {
        if (result.add(implied)) {
          queue.add(implied);
        }
      }
    }
    result.remove(key(canonicalName));
    return result;
  }

  /**
   * Terms to search CV text for when looking for a requirement: the canonical name, its aliases, and every skill
   * that implies it (with their aliases).
   * @param canonicalName a canonical skill
   * @return search terms (display case)
   */
  public Set<String> searchTerms(String canonicalName) {
    String target = key(canonicalName);
    Set<String> terms = new Set<String>{ canonicalName };
    addAliases(target, terms);
    for (String skillKey : impliesByKey.keySet()) {
      if (impliedKeys(canonicalByKey.get(skillKey)).contains(target)) {
        terms.add(canonicalByKey.get(skillKey));
        addAliases(skillKey, terms);
      }
    }
    return terms;
  }

  /**
   * Comparison key: lower case, single spaces, plain dashes, "&" spelled "and".
   * @param name any skill name
   * @return key
   */
  public static String key(String name) {
    if (name == null) {
      return '';
    }
    return name.toLowerCase()
      .replaceAll('[‐-―]', '-')
      .replace('&', ' and ')
      .replaceAll('\\s+', ' ')
      .trim();
  }

  /**
   * @param raw e.g. "Apex (basic)"
   * @return "basic", or null when there is no qualifier
   */
  public static String qualifier(String raw) {
    if (String.isBlank(raw)) {
      return null;
    }
    Matcher m = QUALIFIER.matcher(raw.trim());
    return m.matches() && String.isNotBlank(m.group(2))
      ? m.group(2).trim()
      : null;
  }

  /**
   * @param raw e.g. "Apex (basic)."
   * @return "Apex"
   */
  public static String stripQualifier(String raw) {
    if (String.isBlank(raw)) {
      return null;
    }
    String text = raw.trim().replaceAll('[.;:,]+$', '');
    Matcher m = QUALIFIER.matcher(text);
    return (m.matches() && String.isNotBlank(m.group(1)) ? m.group(1) : text)
      .trim();
  }

  private void addAliases(String canonicalKey, Set<String> terms) {
    if (aliasesByKey.containsKey(canonicalKey)) {
      terms.addAll(aliasesByKey.get(canonicalKey));
    }
  }

  private static List<String> splitList(String raw) {
    List<String> items = new List<String>();
    if (String.isBlank(raw)) {
      return items;
    }
    for (String part : raw.split('[,;\\n]')) {
      if (String.isNotBlank(part)) {
        items.add(part.trim());
      }
    }
    return items;
  }

  private static List<Alias> loadAliases() {
    List<Alias> rows = new List<Alias>();
    for (Skill_Alias__mdt row : Skill_Alias__mdt.getAll().values()) {
      rows.add(new Alias(row.Alias__c, row.Canonical_Skill__c, row.Implies__c));
    }
    return rows;
  }
}
