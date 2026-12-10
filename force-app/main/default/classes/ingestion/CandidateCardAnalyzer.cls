/**
 * Turns the LLM's raw extraction into a Candidate Card. This is where "the LLM reads, code decides" happens:
 * - every value, skill, role and degree is checked against the CV text (EvidenceVerifier);
 * - dates are parsed and experience totals computed in Apex, with overlaps merged and gaps noted (never scored);
 * - a claimed total that disagrees with the dated roles is kept as a CONFLICT, not resolved;
 * - skills get a canonical name and an evidence strength from where they appear (inside a role or only listed);
 * - text addressed to AI tools is flagged for review (it never changes a score);
 * - completeness, verification rate and confidence are computed from the above.
 *
 * Pure logic: no SOQL, no DML, no LLM calls.
 */
public inherited sharing class CandidateCardAnalyzer {
  public static final String TEXT_SOURCE_LLM = 'LLM Transcription';
  public static final String TEXT_SOURCE_DETERMINISTIC = 'Deterministic';

  private static final Pattern CLAIM_YEARS = Pattern.compile(
    '(?i)(\\d{1,2}(?:[.,]\\d)?)\\s*(\\+)?\\s*(years?|yrs?)\\b'
  );
  private static final Pattern CLAIM_MINIMUM = Pattern.compile(
    '(?i)\\b(over|more than|at least|min(imum)?\\.?( of)?|nearly|almost)\\s+\\d'
  );
  private static final Pattern BULLET = Pattern.compile(
    '^\\s*([-–•*▪●◦]|\\d{1,2}[.)])\\s+'
  );
  private static final Pattern EMAIL = Pattern.compile(
    '^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$'
  );
  private static final Set<String> SKILL_CATEGORIES = new Set<String>{
    'Technical',
    'Platform',
    'Tool',
    'Methodology',
    'Domain',
    'Soft Skill',
    'Other'
  };
  private static final Map<String, String> NOUNS = new Map<String, String>{
    'skills' => 'Skill',
    'experience' => 'Role',
    'education' => 'Education entry',
    'certifications' => 'Certification',
    'languages' => 'Language',
    'person.links' => 'Link',
    'experience.highlights' => 'Highlight',
    'totalExperience.claimed' => 'Claimed experience'
  };
  private static final Integer OVERLAP_MIN_MONTHS = 2;
  private static final Integer GAP_MIN_MONTHS = 6;
  private static final Integer MAX_ROLES = 30;
  private static final Integer MAX_SKILLS = 100;
  private static final Integer MAX_LIST_ITEMS = 20;
  private static final Integer MAX_HIGHLIGHTS = 3;
  private static final Integer MAX_QUOTE = 150;
  private static final Integer MAX_TEXT = 255;
  private static final Integer MAX_SUMMARY = 1000;

  private final SkillNormalizer normalizer;
  private final CvAgentSettings settings;

  // State of the current analyze() call
  private CandidateCard card;
  private CvText text;
  private EvidenceVerifier verifier;
  private Integer evidenceChecked;
  private Integer evidenceVerified;
  private List<CvDates.Span> roleSpans;
  private Map<String, Integer> citedSkillLines;

  /**
   * Where the text came from and what it is resolved against.
   */
  public class Context {
    /** The date "Present" means; today when null */
    public Date asOf;
    public String fileName;
    public String contentDocumentId;
    /** Deterministic or LLM Transcription */
    public String textSource;
    public String extractionVersion;
    public String promptTemplate;
    public String model;
    /** True when the CV text itself may be incomplete (transcription stopped before the end marker) */
    public Boolean textTruncated = false;
  }

  /**
   * @param normalizer skill aliases
   * @param settings tolerances
   */
  public CandidateCardAnalyzer(
    SkillNormalizer normalizer,
    CvAgentSettings settings
  ) {
    this.normalizer = normalizer;
    this.settings = settings;
  }

  /**
   * @param extraction raw LLM output (untrusted)
   * @param cvText the stored CV text the extraction's line numbers refer to
   * @param context provenance and as-of date
   * @return the verified Candidate Card
   */
  public CandidateCard analyze(
    CvExtraction extraction,
    CvText cvText,
    Context context
  ) {
    card = new CandidateCard();
    text = cvText;
    verifier = new EvidenceVerifier(cvText);
    evidenceChecked = 0;
    evidenceVerified = 0;
    roleSpans = new List<CvDates.Span>();
    citedSkillLines = new Map<String, Integer>();
    Context ctx = context == null ? new Context() : context;
    Date asOf = ctx.asOf == null ? Date.today() : ctx.asOf;

    // First, so that text addressed to AI tools can never count as evidence.
    analyzeSuspiciousContent();
    analyzePerson(extraction);
    analyzeExperience(extraction.experience, asOf);
    analyzeTotalExperience(extraction.claimedExperience);
    analyzeSkills(extraction.skills);
    analyzeEducation(extraction.education);
    card.certifications = values(
      extraction.certifications,
      'certifications',
      true
    );
    card.languages = values(extraction.languages, 'languages', false);
    analyzeTruncation(extraction, ctx);
    scoreDataQuality(ctx);
    fillProvenance(ctx, asOf);
    return card;
  }

  // ---------------------------------------------------------------- person and profile

  private void analyzePerson(CvExtraction extraction) {
    card.person.fullName = value(
      extraction.fullName,
      'person.fullName',
      CandidateCard.SEVERITY_HIGH,
      true
    );
    card.person.email = value(
      extraction.email,
      'person.email',
      CandidateCard.SEVERITY_WARNING,
      true
    );
    if (
      card.person.email.value != null &&
      !EMAIL.matcher(card.person.email.value).matches()
    ) {
      card.person.email.note = 'Does not look like an email address.';
    }
    card.person.phone = phoneValue(extraction.phone);
    card.person.location = value(
      extraction.location,
      'person.location',
      CandidateCard.SEVERITY_INFO,
      true
    );
    card.person.links = values(extraction.links, 'person.links', false);
    card.headline = value(
      extraction.headline,
      'headline',
      CandidateCard.SEVERITY_INFO,
      true
    );
    card.currentCompany = value(
      extraction.currentCompany,
      'currentCompany',
      null,
      false
    );
    if (String.isNotBlank(extraction.summary)) {
      card.summary = new CandidateCard.Value();
      card.summary.value = extraction.summary.trim().abbreviate(MAX_SUMMARY);
      card.summary.status = CandidateCard.INFERRED;
      card.summary.note = 'AI-generated summary, not a quote from the CV.';
    }
  }

  /**
   * @param missingSeverity severity of the MISSING issue when the value is absent; null raises no issue
   * @param countForVerification whether the value counts towards the verification rate
   */
  private CandidateCard.Value value(
    CvExtraction.Item item,
    String field,
    String missingSeverity,
    Boolean countForVerification
  ) {
    CandidateCard.Value v = new CandidateCard.Value();
    if (item == null || String.isBlank(item.value)) {
      v.status = CandidateCard.MISSING;
      if (missingSeverity != null) {
        addIssue(
          CandidateCard.ISSUE_MISSING,
          field,
          missingSeverity,
          label(field) + ' not found in the CV.',
          null
        );
      }
      return v;
    }
    v.value = clip(item.value, MAX_TEXT);
    v.status = CandidateCard.EXTRACTED;
    String quote = String.isNotBlank(item.quote) ? item.quote : item.value;
    v.ref = verifier.locateOrFind(quote, item.line);
    if (v.ref == null && String.isNotBlank(item.quote)) {
      v.ref = verifier.locateOrFind(item.value, item.line);
    }
    v.verified = v.ref != null;
    v.quote = v.verified ? clip(quote, MAX_QUOTE) : null;
    recordVerification(
      v.verified,
      countForVerification,
      field,
      v.value,
      item.line
    );
    return v;
  }

  /** Phone numbers are compared by their digits, so "+44 20 7946 0000" matches "+44 20-7946-0000". */
  private CandidateCard.Value phoneValue(CvExtraction.Item item) {
    CandidateCard.Value v = value(
      item,
      'person.phone',
      CandidateCard.SEVERITY_WARNING,
      false
    );
    if (v.status == CandidateCard.MISSING) {
      return v;
    }
    if (v.verified != true) {
      v.ref = findDigits(item.value);
      v.verified = v.ref != null;
      v.quote = v.verified ? v.value : null;
    }
    recordVerification(v.verified, true, 'person.phone', v.value, item.line);
    return v;
  }

  private List<CandidateCard.Value> values(
    List<CvExtraction.Item> items,
    String field,
    Boolean countForVerification
  ) {
    List<CandidateCard.Value> result = new List<CandidateCard.Value>();
    Set<String> seen = new Set<String>();
    for (
      CvExtraction.Item item : items == null
        ? new List<CvExtraction.Item>()
        : items
    ) {
      if (
        item == null ||
        String.isBlank(item.value) ||
        !seen.add(item.value.trim().toLowerCase())
      ) {
        continue;
      }
      if (result.size() >= MAX_LIST_ITEMS) {
        break;
      }
      result.add(value(item, field, null, countForVerification));
    }
    return result;
  }

  // ---------------------------------------------------------------- experience

  private void analyzeExperience(List<CvExtraction.RoleItem> items, Date asOf) {
    if (items == null) {
      return;
    }
    for (CvExtraction.RoleItem item : items) {
      if (card.experience.size() >= MAX_ROLES) {
        break;
      }
      if (
        item == null ||
        (String.isBlank(item.title) && String.isBlank(item.company))
      ) {
        continue;
      }
      card.experience.add(analyzeRole(item, asOf));
    }
    extendRoleRanges();
    flagOverlaps();
  }

  /**
   * The LLM sometimes ends a role's range a line early. A role keeps the bullet points that follow its last line,
   * and their wrapped continuation lines, up to the next role's first line. Headings and blank lines stop it.
   */
  private void extendRoleRanges() {
    Set<Integer> roleStarts = new Set<Integer>();
    for (CandidateCard.Role role : card.experience) {
      roleStarts.add(role.lineStart);
    }
    for (CandidateCard.Role role : card.experience) {
      if (role.verified != true || role.lineEnd == null) {
        continue;
      }
      Integer next = role.lineEnd + 1;
      while (
        next <= text.lineCount() &&
        !roleStarts.contains(next) &&
        continuesRole(text.line(next))
      ) {
        role.lineEnd = next++;
      }
    }
  }

  private static Boolean continuesRole(String line) {
    if (String.isBlank(line)) {
      return false;
    }
    String first = line.trim().left(1);
    return BULLET.matcher(line).find() || first.isAllLowerCase();
  }

  private CandidateCard.Role analyzeRole(
    CvExtraction.RoleItem item,
    Date asOf
  ) {
    CandidateCard.Role role = new CandidateCard.Role();
    role.title = clip(item.title, MAX_TEXT);
    role.company = clip(item.company, MAX_TEXT);
    role.startRaw = clip(item.startDate, 50);
    role.endRaw = clip(item.endDate, 50);
    locateRole(role, item);
    String name = roleName(role);

    CvDates.YearMonth startMonth = CvDates.parse(item.startDate, false, asOf);
    CvDates.YearMonth endMonth = CvDates.parse(item.endDate, true, asOf);
    CvDates.Span span = CvDates.toSpan(startMonth, endMonth, asOf);
    if (span == null) {
      role.precision = 'UNKNOWN';
      addIssue(
        CandidateCard.ISSUE_MISSING,
        'experience.dates',
        CandidateCard.SEVERITY_WARNING,
        'Dates of ' +
          name +
          ' could not be read (' +
          describeRange(role) +
          '); not counted in totals.',
        role.lineStart
      );
      roleSpans.add(null);
    } else {
      role.startMonth = CvDates.iso(span.startIndex);
      role.endMonth = CvDates.iso(span.endIndex);
      role.isCurrent = endMonth.isPresent;
      role.months = span.months();
      Boolean yearOnly =
        startMonth.precision == CvDates.PRECISION_YEAR ||
        endMonth.precision == CvDates.PRECISION_YEAR;
      role.precision = yearOnly
        ? CvDates.PRECISION_YEAR
        : CvDates.PRECISION_MONTH;
      if (yearOnly) {
        addIssue(
          CandidateCard.ISSUE_INFERRED,
          'experience.dates',
          CandidateCard.SEVERITY_INFO,
          'Year-only dates for ' +
            name +
            ': months assumed (' +
            CvDates.label(span.startIndex) +
            ' - ' +
            CvDates.label(span.endIndex) +
            ').',
          role.lineStart
        );
      }
      roleSpans.add(span);
    }
    if (item.highlights != null) {
      for (CvExtraction.Item highlight : item.highlights) {
        if (role.highlights.size() >= MAX_HIGHLIGHTS) {
          break;
        }
        if (highlight != null && String.isNotBlank(highlight.value)) {
          role.highlights.add(
            value(highlight, 'experience.highlights', null, false)
          );
        }
      }
    }
    return role;
  }

  /**
   * Anchors a role to its lines. The LLM's line range is kept when the title or company is found at its start;
   * otherwise the range is moved to where the title is found; otherwise the role is marked unverified.
   */
  private void locateRole(CandidateCard.Role role, CvExtraction.RoleItem item) {
    Integer lineStart = clampLine(item.lineStart);
    Integer lineEnd = clampLine(item.lineEnd);
    if (lineStart != null && (lineEnd == null || lineEnd < lineStart)) {
      lineEnd = lineStart;
    }
    Integer anchor = null;
    for (String label : new List<String>{ role.title, role.company }) {
      if (anchor == null && String.isNotBlank(label) && lineStart != null) {
        anchor = verifier.locate(label, lineStart);
      }
    }
    if (anchor == null) {
      Integer found = verifier.find(
        String.isNotBlank(role.title) ? role.title : role.company
      );
      if (found != null && lineStart != null) {
        lineEnd = Math.min(text.lineCount(), lineEnd + (found - lineStart));
        lineStart = found;
      } else if (found != null) {
        lineStart = found;
        lineEnd = found;
      }
      anchor = found;
    }
    role.lineStart = lineStart;
    role.lineEnd = lineEnd;
    role.verified = anchor != null;
    recordVerification(
      role.verified,
      true,
      'experience',
      roleName(role),
      item.lineStart
    );
  }

  private void flagOverlaps() {
    for (Integer i = 0; i < roleSpans.size(); i++) {
      for (Integer j = i + 1; j < roleSpans.size(); j++) {
        CvDates.Span a = roleSpans[i];
        CvDates.Span b = roleSpans[j];
        if (a == null || b == null) {
          continue;
        }
        Integer shared = CvDates.overlapMonths(a, b);
        if (shared >= OVERLAP_MIN_MONTHS) {
          CandidateCard.Issue issue = addIssue(
            CandidateCard.ISSUE_OVERLAP,
            'experience',
            CandidateCard.SEVERITY_INFO,
            roleName(card.experience[i]) +
              ' and ' +
              roleName(card.experience[j]) +
              ' overlap by ' +
              shared +
              ' months; the shared months are counted once.',
            card.experience[i].lineStart
          );
          addRef(issue, card.experience[j].lineStart);
        }
      }
    }
  }

  private void analyzeTotalExperience(CvExtraction.Item claimedItem) {
    CandidateCard.TotalExperience total = card.totalExperience;
    List<CvDates.Span> dated = new List<CvDates.Span>();
    Boolean imprecise = false;
    Integer undated = 0;
    for (Integer i = 0; i < roleSpans.size(); i++) {
      if (roleSpans[i] == null) {
        undated++;
      } else {
        dated.add(roleSpans[i]);
        imprecise =
          imprecise || card.experience[i].precision == CvDates.PRECISION_YEAR;
      }
    }
    List<CvDates.Span> merged = CvDates.mergeSpans(dated);
    flagGaps(merged);

    if (claimedItem != null && String.isNotBlank(claimedItem.value)) {
      total.claimed = value(claimedItem, 'totalExperience.claimed', null, true);
      Matcher m = CLAIM_YEARS.matcher(claimedItem.value);
      if (m.find()) {
        total.claimedYears = Decimal.valueOf(m.group(1).replace(',', '.'));
        total.claimedIsMinimum =
          m.group(2) != null || CLAIM_MINIMUM.matcher(claimedItem.value).find();
      }
    }

    if (dated.isEmpty()) {
      total.status = CandidateCard.MISSING;
      total.note = 'No dated roles, so total experience could not be computed.';
      addIssue(
        CandidateCard.ISSUE_MISSING,
        'totalExperience',
        CandidateCard.SEVERITY_WARNING,
        total.note,
        null
      );
      return;
    }
    total.computedYears = CvDates.toYears(CvDates.totalMonths(merged));
    total.status = imprecise || undated > 0
      ? CandidateCard.INFERRED
      : CandidateCard.EXTRACTED;
    List<String> notes = new List<String>();
    if (imprecise) {
      notes.add('Some roles only give years; months were assumed.');
    }
    if (undated > 0) {
      notes.add(undated + ' role(s) without readable dates are not counted.');
    }
    if (card.hasIssue(CandidateCard.ISSUE_OVERLAP)) {
      notes.add('Overlapping roles are counted once.');
    }
    total.note = notes.isEmpty() ? null : String.join(notes, ' ');
    checkClaimConflict(total);
  }

  /** A verified claim that disagrees with the dated roles by more than the tolerance is a conflict; both are kept. */
  private void checkClaimConflict(CandidateCard.TotalExperience total) {
    if (
      total.claimedYears == null ||
      total.claimed == null ||
      total.claimed.verified != true
    ) {
      return;
    }
    Decimal tolerance = settings.conflictToleranceYears;
    Boolean conflict = total.claimedIsMinimum == true
      ? total.computedYears < total.claimedYears - tolerance
      : Math.abs(total.claimedYears - total.computedYears) > tolerance;
    if (!conflict) {
      return;
    }
    total.status = CandidateCard.CONFLICTING;
    total.claimed.status = CandidateCard.CONFLICTING;
    addIssue(
      CandidateCard.ISSUE_CONFLICT,
      'totalExperience',
      CandidateCard.SEVERITY_WARNING,
      'The CV states "' +
        total.claimed.value +
        '", but the dated roles add up to ' +
        total.computedYears +
        ' years.',
      total.claimed.ref
    );
  }

  /** Gaps are a neutral note for the recruiter: they are never scored and never raised as a concern. */
  private void flagGaps(List<CvDates.Span> merged) {
    for (Integer i = 1; i < merged.size(); i++) {
      Integer gapStart = merged[i - 1].endIndex + 1;
      Integer gapEnd = merged[i].startIndex - 1;
      Integer months = gapEnd - gapStart + 1;
      if (months >= GAP_MIN_MONTHS) {
        addIssue(
          CandidateCard.ISSUE_GAP_NOTE,
          'experience',
          CandidateCard.SEVERITY_INFO,
          'No dated role between ' +
            CvDates.label(gapStart) +
            ' and ' +
            CvDates.label(gapEnd) +
            ' (' +
            months +
            ' months). Neutral note: not scored.',
          null
        );
      }
    }
  }

  // ---------------------------------------------------------------- skills

  private void analyzeSkills(List<CvExtraction.SkillItem> items) {
    Map<String, CandidateCard.Skill> byKey = new Map<String, CandidateCard.Skill>();
    List<String> order = new List<String>();
    for (
      CvExtraction.SkillItem item : items == null
        ? new List<CvExtraction.SkillItem>()
        : items
    ) {
      CandidateCard.Skill skill = toSkill(item);
      if (skill == null) {
        continue;
      }
      String key = SkillNormalizer.key(skill.name);
      if (!citedSkillLines.containsKey(key)) {
        citedSkillLines.put(key, item.line);
      }
      CandidateCard.Skill existing = byKey.get(key);
      if (existing == null) {
        if (byKey.size() >= MAX_SKILLS) {
          continue;
        }
        byKey.put(key, skill);
        order.add(key);
      } else if (strengthRank(skill) > strengthRank(existing)) {
        mergeRoles(skill, existing);
        byKey.put(key, skill);
      } else {
        mergeRoles(existing, skill);
      }
    }
    for (String key : order) {
      CandidateCard.Skill skill = byKey.get(key);
      promoteIfUsedInRole(skill);
      card.skills.add(skill);
      recordVerification(
        skill.verified,
        true,
        'skills',
        skill.name,
        citedSkillLines.get(key)
      );
      if (skill.verified == true && skill.strength == CandidateCard.IN_ROLE) {
        for (Integer roleIndex : skill.roleIndexes) {
          if (!card.experience[roleIndex].skills.contains(skill.name)) {
            card.experience[roleIndex].skills.add(skill.name);
          }
        }
      }
    }
  }

  private CandidateCard.Skill toSkill(CvExtraction.SkillItem item) {
    if (item == null || String.isBlank(item.name)) {
      return null;
    }
    String canonical = normalizer.canonical(item.name);
    if (String.isBlank(canonical)) {
      return null;
    }
    CandidateCard.Skill skill = new CandidateCard.Skill();
    skill.name = clip(canonical, 100);
    skill.rawMention = clip(item.name, MAX_TEXT);
    skill.qualifier = clip(SkillNormalizer.qualifier(item.name), 50);
    skill.category = SKILL_CATEGORIES.contains(item.category)
      ? item.category
      : 'Other';

    String quote = String.isNotBlank(item.quote)
      ? item.quote
      : SkillNormalizer.stripQualifier(item.name);
    skill.ref = verifier.locateOrFind(quote, item.line);
    if (skill.ref == null && item.line != null) {
      // The quote was paraphrased, but the skill name itself is at the cited line.
      quote = SkillNormalizer.stripQualifier(item.name);
      skill.ref = verifier.locate(quote, item.line);
    }
    skill.verified = skill.ref != null;
    skill.quote = skill.verified ? clip(quote, MAX_QUOTE) : null;

    if (item.context == CvExtraction.CONTEXT_LEARNING) {
      skill.strength = CandidateCard.LEARNING;
    } else if (skill.verified) {
      // Where the evidence is decides the strength, not the LLM's label.
      for (Integer i = 0; i < card.experience.size(); i++) {
        CandidateCard.Role role = card.experience[i];
        if (
          role.lineStart != null &&
          skill.ref >= role.lineStart &&
          skill.ref <= role.lineEnd
        ) {
          skill.roleIndexes.add(i);
        }
      }
      skill.strength = skill.roleIndexes.isEmpty()
        ? CandidateCard.LISTED_ONLY
        : CandidateCard.IN_ROLE;
    } else {
      skill.strength = CandidateCard.LISTED_ONLY;
    }
    return skill;
  }

  /**
   * The LLM sometimes reports a skill only from the skills list although a role's description uses it too. Apex
   * looks for the skill's name and aliases (whole words) in each verified role's lines; a hit makes the skill
   * IN_ROLE with that line as its evidence. Only listed, verified skills are promoted, never learning ones, and
   * lines flagged as text aimed at AI tools are skipped.
   */
  private void promoteIfUsedInRole(CandidateCard.Skill skill) {
    if (skill.verified != true || skill.strength != CandidateCard.LISTED_ONLY) {
      return;
    }
    List<Pattern> patterns = new List<Pattern>();
    for (String term : normalizer.names(skill.name)) {
      patterns.add(SkillNormalizer.wordPattern(term));
    }
    for (Integer i = 0; i < card.experience.size(); i++) {
      Integer line = lineInRole(card.experience[i], patterns);
      if (line == null) {
        continue;
      }
      if (skill.strength != CandidateCard.IN_ROLE) {
        skill.strength = CandidateCard.IN_ROLE;
        skill.ref = line;
        skill.quote = clip(text.line(line).trim(), MAX_QUOTE);
      }
      skill.roleIndexes.add(i);
    }
  }

  private Integer lineInRole(CandidateCard.Role role, List<Pattern> patterns) {
    if (
      role.verified != true ||
      role.lineStart == null ||
      role.lineEnd == null
    ) {
      return null;
    }
    for (Integer line = role.lineStart; line <= role.lineEnd; line++) {
      String content = text.line(line);
      if (content == null || verifier.isIgnored(line)) {
        continue;
      }
      for (Pattern p : patterns) {
        if (p.matcher(content).find()) {
          return line;
        }
      }
    }
    return null;
  }

  /** verified in a role > verified, listed only > learning > unverified */
  private static Integer strengthRank(CandidateCard.Skill skill) {
    if (skill.strength == CandidateCard.LEARNING) {
      return 2;
    }
    if (skill.verified != true) {
      return 1;
    }
    return skill.strength == CandidateCard.IN_ROLE ? 4 : 3;
  }

  private static void mergeRoles(
    CandidateCard.Skill target,
    CandidateCard.Skill source
  ) {
    if (
      target.strength != CandidateCard.IN_ROLE ||
      source.strength != CandidateCard.IN_ROLE
    ) {
      return;
    }
    for (Integer roleIndex : source.roleIndexes) {
      if (!target.roleIndexes.contains(roleIndex)) {
        target.roleIndexes.add(roleIndex);
      }
    }
  }

  // ---------------------------------------------------------------- education

  private void analyzeEducation(List<CvExtraction.EducationItem> items) {
    Integer highestRank = 0;
    for (
      CvExtraction.EducationItem item : items == null
        ? new List<CvExtraction.EducationItem>()
        : items
    ) {
      if (
        item == null ||
        (String.isBlank(item.degree) && String.isBlank(item.institution))
      ) {
        continue;
      }
      if (card.education.size() >= MAX_LIST_ITEMS) {
        break;
      }
      CandidateCard.Education edu = new CandidateCard.Education();
      // Graduation years are an age proxy: they are never stored.
      edu.degree = clip(EducationLevels.withoutYears(item.degree), MAX_TEXT);
      edu.institution = clip(
        EducationLevels.withoutYears(item.institution),
        MAX_TEXT
      );
      edu.level = EducationLevels.fromDegree(edu.degree);
      if (edu.level == null && EducationLevels.normalize(item.level) != null) {
        edu.level = EducationLevels.normalize(item.level);
        edu.levelInferred = true;
        addIssue(
          CandidateCard.ISSUE_INFERRED,
          'education.level',
          CandidateCard.SEVERITY_INFO,
          'Education level of "' +
            (String.isNotBlank(edu.degree) ? edu.degree : edu.institution) +
            '" was inferred by AI as ' +
            edu.level +
            '.',
          item.line
        );
      }
      edu.ref = String.isNotBlank(edu.degree)
        ? verifier.locateOrFind(edu.degree, item.line)
        : null;
      if (edu.ref == null && String.isNotBlank(edu.institution)) {
        edu.ref = verifier.locateOrFind(edu.institution, item.line);
      }
      edu.verified = edu.ref != null;
      recordVerification(
        edu.verified,
        true,
        'education',
        String.isNotBlank(edu.degree) ? edu.degree : edu.institution,
        item.line
      );
      if (edu.verified) {
        highestRank = Math.max(highestRank, EducationLevels.rank(edu.level));
      }
      card.education.add(edu);
    }
    if (highestRank > 0) {
      card.highestEducationLevel = EducationLevels.LADDER[highestRank - 1];
    }
    if (card.education.isEmpty()) {
      addIssue(
        CandidateCard.ISSUE_MISSING,
        'education',
        CandidateCard.SEVERITY_INFO,
        'No education found in the CV.',
        null
      );
    }
  }

  // ---------------------------------------------------------------- review flags

  private void analyzeSuspiciousContent() {
    List<InjectionDetector.Finding> findings = InjectionDetector.scan(text);
    if (findings.isEmpty()) {
      return;
    }
    CandidateCard.Issue issue = addIssue(
      CandidateCard.ISSUE_SUSPICIOUS,
      'cvText',
      CandidateCard.SEVERITY_HIGH,
      'The CV contains text addressed to AI screening tools. Those lines are ignored as evidence and cannot ' +
      'change a score. Review the CV.',
      null
    );
    for (InjectionDetector.Finding finding : findings) {
      addRef(issue, finding.line);
    }
    verifier.ignoreLines(new Set<Integer>(issue.refs));
    card.dataQuality.hasSuspiciousContent = true;
  }

  private void analyzeTruncation(CvExtraction extraction, Context ctx) {
    if (ctx.textTruncated == true) {
      addIssue(
        CandidateCard.ISSUE_TRUNCATED,
        'cvText',
        CandidateCard.SEVERITY_HIGH,
        'The CV text may be incomplete: the transcription stopped before the end of the document.',
        null
      );
    }
    if (extraction.complete != true) {
      addIssue(
        CandidateCard.ISSUE_TRUNCATED,
        'extraction',
        CandidateCard.SEVERITY_HIGH,
        'The extraction may be incomplete: the AI output was cut off.',
        null
      );
    }
  }

  // ---------------------------------------------------------------- data quality

  private void scoreDataQuality(Context ctx) {
    CandidateCard.DataQuality dq = card.dataQuality;
    List<Boolean> checks = new List<Boolean>{
      isPresent(card.person.fullName),
      isPresent(card.person.email),
      isPresent(card.person.phone),
      isPresent(card.person.location),
      isPresent(card.headline),
      !card.experience.isEmpty(),
      card.totalExperience.computedYears != null,
      !card.skills.isEmpty(),
      !card.education.isEmpty()
    };
    Integer present = 0;
    for (Boolean check : checks) {
      present += check ? 1 : 0;
    }
    dq.completenessPct = Math.round(100.0 * present / checks.size());
    dq.verificationRate = evidenceChecked == 0
      ? 0
      : (Decimal.valueOf(evidenceVerified) / evidenceChecked)
          .setScale(2, RoundingMode.HALF_UP);

    Boolean nameMissing = !isPresent(card.person.fullName);
    Boolean truncated = card.hasIssue(CandidateCard.ISSUE_TRUNCATED);
    if (dq.completenessPct < 50 || dq.verificationRate < 0.5 || nameMissing) {
      dq.confidence = 'Low';
    } else if (
      dq.completenessPct < 80 ||
      dq.verificationRate < 0.85 ||
      card.hasIssue(CandidateCard.ISSUE_CONFLICT) ||
      ctx.textSource == TEXT_SOURCE_LLM
    ) {
      // Transcribed text can't be checked against the original PDF, so it never gets High.
      dq.confidence = 'Medium';
    } else {
      dq.confidence = 'High';
    }

    if (nameMissing) {
      dq.reviewReasons.add('The candidate name was not found.');
    }
    if (dq.confidence == 'Low') {
      dq.reviewReasons.add(
        'Low data confidence (completeness ' +
          dq.completenessPct +
          '%, verified evidence ' +
          Math.round(dq.verificationRate * 100) +
          '%).'
      );
    }
    if (dq.hasSuspiciousContent) {
      dq.reviewReasons.add(
        'The CV contains text addressed to AI screening tools.'
      );
    }
    if (truncated) {
      dq.reviewReasons.add('The CV text or the extraction may be incomplete.');
    }
    dq.needsReview = !dq.reviewReasons.isEmpty();
  }

  private void fillProvenance(Context ctx, Date asOf) {
    CandidateCard.Provenance p = card.provenance;
    p.fileName = clip(ctx.fileName, MAX_TEXT);
    p.contentDocumentId = ctx.contentDocumentId;
    p.textSource = ctx.textSource;
    p.extractionVersion = ctx.extractionVersion;
    p.promptTemplate = ctx.promptTemplate;
    p.model = ctx.model;
    p.extractedAt = Datetime.now().formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
    p.asOf = String.valueOf(asOf);
  }

  // ---------------------------------------------------------------- helpers

  private void recordVerification(
    Boolean verified,
    Boolean countIt,
    String field,
    String shown,
    Integer cited
  ) {
    if (countIt != true || verified == null) {
      return;
    }
    evidenceChecked++;
    if (verified) {
      evidenceVerified++;
      return;
    }
    addIssue(
      CandidateCard.ISSUE_UNVERIFIED,
      field,
      CandidateCard.SEVERITY_WARNING,
      noun(field) +
        ' "' +
        String.valueOf(shown).abbreviate(60) +
        '" could not be found in the CV text; ' +
        'it earns no credit.',
      clampLine(cited)
    );
  }

  private Integer findDigits(String phone) {
    String digits = phone == null ? '' : phone.replaceAll('[^0-9]', '');
    if (digits.length() < 7) {
      return null;
    }
    for (Integer lineNumber = 1; lineNumber <= text.lineCount(); lineNumber++) {
      if (text.line(lineNumber).replaceAll('[^0-9]', '').contains(digits)) {
        return lineNumber;
      }
    }
    return null;
  }

  private CandidateCard.Issue addIssue(
    String type,
    String field,
    String severity,
    String message,
    Integer ref
  ) {
    CandidateCard.Issue issue = new CandidateCard.Issue();
    issue.type = type;
    issue.field = field;
    issue.severity = severity;
    issue.message = message;
    addRef(issue, ref);
    card.dataQuality.issues.add(issue);
    return issue;
  }

  private static void addRef(CandidateCard.Issue issue, Integer ref) {
    if (ref != null && !issue.refs.contains(ref)) {
      issue.refs.add(ref);
    }
  }

  private Integer clampLine(Integer line) {
    if (line == null || text.lineCount() == 0) {
      return null;
    }
    return Math.max(1, Math.min(line, text.lineCount()));
  }

  private static Boolean isPresent(CandidateCard.Value v) {
    return v != null &&
      v.status != CandidateCard.MISSING &&
      String.isNotBlank(v.value);
  }

  private static String roleName(CandidateCard.Role role) {
    if (String.isNotBlank(role.title) && String.isNotBlank(role.company)) {
      return role.title + ' at ' + role.company;
    }
    return String.isNotBlank(role.title) ? role.title : role.company;
  }

  private static String describeRange(CandidateCard.Role role) {
    return (String.isBlank(role.startRaw) ? '?' : role.startRaw) +
      ' - ' +
      (String.isBlank(role.endRaw) ? '?' : role.endRaw);
  }

  private static String noun(String field) {
    return NOUNS.containsKey(field) ? NOUNS.get(field) : label(field);
  }

  private static String label(String field) {
    String last = field.substringAfterLast('.');
    String name = String.isBlank(last) ? field : last;
    return name.substring(0, 1).toUpperCase() +
      name.substring(1).replaceAll('([A-Z])', ' $1').toLowerCase();
  }

  private static String clip(String value, Integer max) {
    return String.isBlank(value) ? null : value.trim().abbreviate(max);
  }
}
