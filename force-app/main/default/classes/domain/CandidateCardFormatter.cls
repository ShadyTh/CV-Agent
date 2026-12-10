/**
 * Plain-text views of a Candidate Card, written by Apex so that the agent presents facts instead of re-deriving them.
 *
 * digest()     what a recruiter sees in the agent: every fact with its line and how it was established, then the
 *              data-quality issues
 * forPrompt()  only the verified facts, as "L<n>: ..." lines that point into the original CV: the compact form used
 *              to answer a question about more candidates than fit in one prompt as full CVs
 */
public inherited sharing class CandidateCardFormatter {
  @TestVisible
  private static final Integer MAX_DIGEST = 6000;
  private static final Integer MAX_ISSUES = 10;
  private static final Integer MAX_SKILLS_PER_GROUP = 25;
  private static final Integer MAX_PROMPT_DIGEST = 4000;

  private static final Map<String, String> SKILL_GROUPS = new Map<String, String>{
    CandidateCard.IN_ROLE => 'Skills shown in a role',
    CandidateCard.LISTED_ONLY => 'Skills listed only',
    CandidateCard.LEARNING => 'Currently learning (earns no credit)'
  };

  /**
   * @param candidate the candidate record (Name, Processing_Status__c and Job_Opening__r.Name are used)
   * @param card its Candidate Card
   * @return the card as text, at most 6000 characters
   */
  public static String digest(Candidate__c candidate, CandidateCard card) {
    List<String> lines = new List<String>();
    lines.add(
      candidate.Name +
      (candidate.Job_Opening__r?.Name == null
        ? ''
        : ' (applied to ' + candidate.Job_Opening__r.Name + ')')
    );
    CandidateCard.DataQuality quality = card.dataQuality;
    lines.add(
      'Status: ' +
        candidate.Processing_Status__c +
        '; data confidence ' +
        quality.confidence +
        '; completeness ' +
        quality.completenessPct +
        '%; ' +
        plural(quality.issues.size(), 'data-quality issue')
    );
    if (quality.needsReview == true && !quality.reviewReasons.isEmpty()) {
      lines.add('Needs review: ' + String.join(quality.reviewReasons, ' '));
    }

    lines.add('');
    lines.add('Headline: ' + describe(card.headline));
    lines.add('Current company: ' + describe(card.currentCompany));
    lines.add('Email: ' + describe(card.person.email));
    lines.add('Phone: ' + describe(card.person.phone));
    lines.add('Location: ' + describe(card.person.location));
    if (!card.person.links.isEmpty()) {
      lines.add('Links: ' + describeAll(card.person.links));
    }

    lines.add('');
    lines.add(experience(card.totalExperience));
    for (CandidateCard.Role role : card.experience) {
      lines.add('- ' + role(role));
    }

    lines.add('');
    for (String strength : SKILL_GROUPS.keySet()) {
      String skills = skills(card, strength);
      if (skills != null) {
        lines.add(SKILL_GROUPS.get(strength) + ': ' + skills);
      }
    }
    lines.add(
      'Education: ' +
      (card.education.isEmpty() ? 'not stated in the CV' : education(card))
    );
    if (!card.certifications.isEmpty()) {
      lines.add('Certifications: ' + describeAll(card.certifications));
    }
    if (!card.languages.isEmpty()) {
      lines.add('Languages: ' + describeAll(card.languages));
    }

    if (!quality.issues.isEmpty()) {
      lines.add('');
      lines.add('Data-quality issues:');
      for (
        Integer i = 0; i < Math.min(quality.issues.size(), MAX_ISSUES); i++
      ) {
        lines.add('- ' + issue(quality.issues[i]));
      }
      if (quality.issues.size() > MAX_ISSUES) {
        lines.add('- and ' + (quality.issues.size() - MAX_ISSUES) + ' more');
      }
    }

    if (card.summary != null && String.isNotBlank(card.summary.value)) {
      lines.add('');
      lines.add('AI-written summary (not a quote): ' + card.summary.value);
    }
    lines.add('');
    lines.add(source(card.provenance));
    return String.join(lines, '\n').abbreviate(MAX_DIGEST);
  }

  /**
   * @param card a Candidate Card
   * @return its verified facts as "L<n>: label: "words from the CV"" lines, section by section
   */
  public static String forPrompt(CandidateCard card) {
    List<String> lines = new List<String>();
    addPromptLine(lines, 'Name', card.person.fullName);
    addPromptLine(lines, 'Headline', card.headline);
    addPromptLine(lines, 'Location', card.person.location);
    addPromptLine(
      lines,
      'Stated total experience',
      card.totalExperience.claimed
    );
    for (CandidateCard.Role role : card.experience) {
      if (role.verified == true && role.lineStart != null) {
        lines.add(
          'L' +
            role.lineStart +
            ': Role: "' +
            role.title +
            '" at "' +
            role.company +
            '", ' +
            dates(role)
        );
      }
      for (CandidateCard.Value highlight : role.highlights) {
        addPromptLine(lines, 'Role highlight', highlight);
      }
    }
    for (CandidateCard.Skill skill : card.skills) {
      if (skill.verified == true && skill.ref != null) {
        lines.add(
          'L' +
            skill.ref +
            ': Skill (' +
            strengthLabel(skill.strength) +
            '): ' +
            skill.name +
            (String.isBlank(skill.quote)
              ? ''
              : ' "' + stripBullet(skill.quote) + '"')
        );
      }
    }
    for (CandidateCard.Education education : card.education) {
      if (education.verified == true && education.ref != null) {
        lines.add(
          'L' +
            education.ref +
            ': Education: "' +
            education.degree +
            '"' +
            (String.isBlank(education.institution)
              ? ''
              : ', "' + education.institution + '"')
        );
      }
    }
    for (CandidateCard.Value certification : card.certifications) {
      addPromptLine(lines, 'Certification', certification);
    }
    for (CandidateCard.Value language : card.languages) {
      addPromptLine(lines, 'Language', language);
    }
    return String.join(lines, '\n').abbreviate(MAX_PROMPT_DIGEST);
  }

  // ---------------------------------------------------------------- digest pieces

  /**
   * @return e.g. "Senior Salesforce Developer (line 2)", "not stated in the CV" or
   *         "8+ years (line 8, conflicting)"
   */
  @TestVisible
  private static String describe(CandidateCard.Value v) {
    if (
      v == null ||
      v.status == CandidateCard.MISSING ||
      String.isBlank(v.value)
    ) {
      return 'not stated in the CV';
    }
    List<String> marks = new List<String>();
    if (v.ref != null) {
      marks.add('line ' + v.ref);
    }
    if (v.status == CandidateCard.INFERRED) {
      marks.add('inferred');
    } else if (v.status == CandidateCard.CONFLICTING) {
      marks.add('conflicting');
    }
    if (v.verified == false) {
      marks.add('not verified');
    }
    String text =
      v.value + (marks.isEmpty() ? '' : ' (' + String.join(marks, ', ') + ')');
    return String.isBlank(v.note) ? text : text + ': ' + v.note;
  }

  private static String describeAll(List<CandidateCard.Value> values) {
    List<String> parts = new List<String>();
    for (CandidateCard.Value v : values) {
      parts.add(describe(v));
    }
    return String.join(parts, '; ');
  }

  @TestVisible
  private static String experience(CandidateCard.TotalExperience total) {
    if (total == null || total.status == CandidateCard.MISSING) {
      return 'Total experience: unknown' +
        (total?.note == null ? '' : ' (' + total.note + ')');
    }
    String text =
      'Total experience: ' +
      years(total.computedYears) +
      ' computed from the role dates';
    if (total.claimed != null && String.isNotBlank(total.claimed.value)) {
      text +=
        '; the CV states "' +
        total.claimed.value +
        '"' +
        (total.claimed.ref == null ? '' : ' (line ' + total.claimed.ref + ')');
    }
    if (total.status == CandidateCard.CONFLICTING) {
      text += '. Conflict: the stated and computed totals differ; check in the interview';
    } else if (total.status == CandidateCard.INFERRED) {
      text += ' (some dates are imprecise, so the total is estimated)';
    }
    return String.isBlank(total.note) ? text + '.' : text + '. ' + total.note;
  }

  private static String role(CandidateCard.Role role) {
    List<String> parts = new List<String>{
      (String.isBlank(role.title) ? 'Untitled role' : role.title) +
      (String.isBlank(role.company) ? '' : ', ' + role.company)
    };
    parts.add(
      dates(role) +
      (role.months == null ? '' : ' (' + duration(role.months) + ')')
    );
    if (role.lineStart != null) {
      parts.add(
        role.lineEnd == null ||
          role.lineEnd == role.lineStart
          ? 'line ' + role.lineStart
          : 'lines ' + role.lineStart + '-' + role.lineEnd
      );
    }
    if (role.precision == 'YEAR') {
      parts.add('months estimated from year-only dates');
    } else if (role.precision == 'UNKNOWN') {
      parts.add('dates unclear');
    }
    if (role.verified == false) {
      parts.add('not verified');
    }
    if (!role.skills.isEmpty()) {
      parts.add('skills: ' + String.join(role.skills, ', '));
    }
    return String.join(parts, '; ');
  }

  private static String dates(CandidateCard.Role role) {
    return (String.isBlank(role.startRaw) ? '?' : role.startRaw) +
      ' to ' +
      (String.isBlank(role.endRaw) ? '?' : role.endRaw);
  }

  private static String skills(CandidateCard card, String strength) {
    List<String> names = new List<String>();
    Integer total = 0;
    for (CandidateCard.Skill skill : card.skills) {
      if (skill.strength != strength) {
        continue;
      }
      total++;
      if (names.size() < MAX_SKILLS_PER_GROUP) {
        names.add(
          skill.name +
            (String.isBlank(skill.qualifier)
              ? ''
              : ' [' + skill.qualifier + ']') +
            (skill.ref == null ? '' : ' (line ' + skill.ref + ')') +
            (skill.verified == false ? ' (not verified)' : '')
        );
      }
    }
    if (names.isEmpty()) {
      return null;
    }
    return String.join(names, ', ') +
      (total > names.size() ? ' and ' + (total - names.size()) + ' more' : '');
  }

  private static String education(CandidateCard card) {
    List<String> parts = new List<String>();
    for (CandidateCard.Education e : card.education) {
      String text = String.isBlank(e.degree) ? 'Degree' : e.degree;
      if (String.isNotBlank(e.institution)) {
        text += ', ' + e.institution;
      }
      List<String> marks = new List<String>();
      if (String.isNotBlank(e.level)) {
        marks.add(
          e.level + (e.levelInferred == true ? ' level, inferred' : ' level')
        );
      }
      if (e.ref != null) {
        marks.add('line ' + e.ref);
      }
      if (e.verified == false) {
        marks.add('not verified');
      }
      parts.add(
        text + (marks.isEmpty() ? '' : ' (' + String.join(marks, ', ') + ')')
      );
    }
    return String.join(parts, '; ');
  }

  private static String issue(CandidateCard.Issue issue) {
    String refs = issue.refs.isEmpty()
      ? ''
      : (issue.refs.size() == 1 ? ' (line ' : ' (lines ') +
        String.join(issue.refs, ', ') +
        ')';
    return issue.type +
      (issue.severity == null ? '' : ', ' + issue.severity.toLowerCase()) +
      ': ' +
      issue.message +
      refs;
  }

  private static String source(CandidateCard.Provenance provenance) {
    List<String> parts = new List<String>();
    if (String.isNotBlank(provenance?.fileName)) {
      parts.add(provenance.fileName);
    }
    if (String.isNotBlank(provenance?.textSource)) {
      parts.add('text: ' + provenance.textSource);
    }
    if (String.isNotBlank(provenance?.extractionVersion)) {
      parts.add('extraction: ' + provenance.extractionVersion);
    }
    return 'Source: ' +
      (parts.isEmpty() ? 'unknown' : String.join(parts, '; ')) +
      '. Line numbers point into the stored CV text.';
  }

  // ---------------------------------------------------------------- prompt pieces

  private static void addPromptLine(
    List<String> lines,
    String label,
    CandidateCard.Value v
  ) {
    if (
      v == null ||
      v.verified != true ||
      v.ref == null ||
      String.isBlank(v.value)
    ) {
      return;
    }
    lines.add(
      'L' +
        v.ref +
        ': ' +
        label +
        ': "' +
        stripBullet(String.isBlank(v.quote) ? v.value : v.quote) +
        '"'
    );
  }

  private static String stripBullet(String text) {
    return text.trim().replaceAll('^[-*\u2022]\\s*', '');
  }

  private static String strengthLabel(String strength) {
    if (strength == CandidateCard.IN_ROLE) {
      return 'used in a role';
    }
    return strength == CandidateCard.LEARNING ? 'being learned' : 'listed';
  }

  // ---------------------------------------------------------------- formatting

  private static String years(Decimal value) {
    return value == null
      ? 'unknown'
      : value.setScale(1, RoundingMode.HALF_UP)
          .stripTrailingZeros()
          .toPlainString() + ' years';
  }

  @TestVisible
  private static String duration(Integer months) {
    Integer y = months / 12;
    Integer m = Math.mod(months, 12);
    List<String> parts = new List<String>();
    if (y > 0) {
      parts.add(y + (y == 1 ? ' yr' : ' yrs'));
    }
    if (m > 0 || y == 0) {
      parts.add(m + (m == 1 ? ' mo' : ' mos'));
    }
    return String.join(parts, ' ');
  }

  private static String plural(Integer n, String noun) {
    return n + ' ' + noun + (n == 1 ? '' : 's');
  }
}
