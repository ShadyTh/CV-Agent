/**
 * Plain-text explanations of evaluations, written by Apex so that the agent never re-ranks, recalculates or
 * paraphrases a score: it presents what is returned here.
 *
 * explain()        one candidate's breakdown, criterion by criterion, with points and evidence lines
 * rankingSummary() the ranking, why #1 is above #2 (point differences per category), the trade-offs between the
 *                  top three, and the "no strong match" message with the gaps to validate
 */
public inherited sharing class RecommendationFormatter {
  @TestVisible
  private static final Integer MAX_SUMMARY = 4000;
  private static final Integer MAX_QUOTE = 80;

  private static final List<String> CATEGORY_ORDER = new List<String>{
    EvaluationResult.MUST_HAVE,
    EvaluationResult.EXPERIENCE,
    EvaluationResult.NICE_TO_HAVE,
    EvaluationResult.EDUCATION
  };
  private static final Map<String, String> CATEGORY_LABELS = new Map<String, String>{
    EvaluationResult.MUST_HAVE => 'must-haves',
    EvaluationResult.EXPERIENCE => 'relevant experience',
    EvaluationResult.NICE_TO_HAVE => 'nice-to-haves',
    EvaluationResult.EDUCATION => 'education',
    EvaluationResult.ADDITIONAL => 'additional criteria'
  };
  private static final Map<String, String> SKILL_STATUS_LABELS = new Map<String, String>{
    EvaluationResult.MET => 'shown in a role',
    EvaluationResult.PARTIAL => 'listed only',
    EvaluationResult.INFERRED => 'mentioned in passing',
    EvaluationResult.NOT_FOUND => 'not found',
    EvaluationResult.UNVERIFIED => 'claimed, not verified',
    EvaluationResult.NOT_ASSESSED => 'not assessed'
  };
  private static final Map<String, String> STATUS_LABELS = new Map<String, String>{
    EvaluationResult.MET => 'met',
    EvaluationResult.PARTIAL => 'partly met',
    EvaluationResult.NOT_MET => 'not met',
    EvaluationResult.NOT_ASSESSED => 'not assessed'
  };

  /**
   * @param result one scored candidate
   * @return the breakdown, e.g. "Must-haves (50 pts)\n- Apex: shown in a role, 12.5/12.5 pts (line 14: "...")"
   */
  public static String explain(EvaluationResult result) {
    List<String> lines = new List<String>{ headline(result) };
    if (String.isNotBlank(result.tierCapReason)) {
      lines.add(result.tierCapReason);
    }
    for (String category : CATEGORY_ORDER) {
      List<EvaluationResult.Criterion> items = result.criteriaWith(
        category,
        null
      );
      if (items.isEmpty()) {
        continue;
      }
      lines.add('');
      lines.add(
        capitalize(CATEGORY_LABELS.get(category)) +
          ' (' +
          points(result.maxPointsFor(category)) +
          ' pts)'
      );
      for (EvaluationResult.Criterion c : items) {
        lines.add('- ' + describe(c));
      }
    }
    for (
      EvaluationResult.Criterion c : result.criteriaWith(
        EvaluationResult.ADDITIONAL,
        null
      )
    ) {
      lines.add('');
      lines.add('Not scored (assess in the interview): ' + c.requirement);
    }
    return String.join(lines, '\n');
  }

  /**
   * @param ranked results in rank order
   * @param criteria the criteria they were scored against
   * @param rubricVersion rubric hash
   * @return the ranking summary (at most 4000 characters)
   */
  public static String rankingSummary(
    List<EvaluationResult> ranked,
    RoleCriteria criteria,
    String rubricVersion
  ) {
    String role = String.isBlank(criteria.roleTitle)
      ? 'this role'
      : criteria.roleTitle;
    if (ranked == null || ranked.isEmpty()) {
      return 'No candidates were evaluated for ' + role + '.';
    }
    List<String> lines = new List<String>{
      'Ranking for ' +
      role +
      ' (' +
      ranked.size() +
      ' candidate' +
      (ranked.size() == 1 ? '' : 's') +
      ', rubric ' +
      rubricVersion +
      '):'
    };
    for (EvaluationResult r : ranked) {
      lines.add(r.rank + '. ' + nameOf(r) + ': ' + headline(r) + capNote(r));
    }
    if (ranked.size() >= 2) {
      lines.add('');
      lines.add(whyFirst(ranked[0], ranked[1]));
      String tradeOffs = tradeOffs(ranked);
      if (tradeOffs != null) {
        lines.add(tradeOffs);
      }
    }
    if (ranked[0].isBestAvailable) {
      lines.add('');
      lines.add(noStrongMatch(ranked[0], role));
    }
    lines.add('');
    lines.add(
      'Scores come from verified CV evidence only and are decision support: a recruiter makes the decision.'
    );
    return String.join(lines, '\n').abbreviate(MAX_SUMMARY);
  }

  // ---------------------------------------------------------------- pieces

  private static String headline(EvaluationResult r) {
    return 'score ' +
      r.score.setScale(1).toPlainString() +
      '/100, ' +
      r.tier +
      ', coverage ' +
      r.coveragePct +
      '%, confidence ' +
      r.confidence;
  }

  private static String capNote(EvaluationResult r) {
    if (
      r.tier == EvaluationResult.TIER_MODERATE &&
      String.isNotBlank(r.tierCapReason)
    ) {
      return ' (' + r.tierCapReason.uncapitalize().removeEnd('.') + ')';
    }
    return '';
  }

  private static String describe(EvaluationResult.Criterion c) {
    Boolean isSkill =
      c.category == EvaluationResult.MUST_HAVE ||
      c.category == EvaluationResult.NICE_TO_HAVE;
    String status = (isSkill ? SKILL_STATUS_LABELS : STATUS_LABELS)
      .get(c.status);
    String text = c.requirement + ': ' + (status == null ? c.status : status);
    if (c.matchedVia != null) {
      text += ' (as ' + c.matchedVia + ')';
    }
    text += ', ' + points(c.points) + '/' + points(c.maxPoints) + ' pts';
    if (c.ref != null) {
      text +=
        ' (line ' +
        c.ref +
        (String.isNotBlank(c.quote)
          ? ': "' +
            c.quote.trim()
              .replaceAll('^[-*\u2022]\\s*', '')
              .abbreviate(MAX_QUOTE) +
            '"'
          : '') +
        ')';
    }
    if (!isSkill && String.isNotBlank(c.note)) {
      text += '. ' + c.note;
    }
    return text;
  }

  /**
   * Why #1 is above #2: a higher tier first (with the reason #2 was capped), then the point differences per
   * category, largest first, with the criteria that differ.
   */
  @TestVisible
  private static String whyFirst(
    EvaluationResult first,
    EvaluationResult second
  ) {
    String prefix =
      'Why ' +
      nameOf(first) +
      ' ranks above ' +
      nameOf(second) +
      ': ';
    List<String> reasons = new List<String>();
    if (
      EvaluationResult.tierRank(first.tier) !=
      EvaluationResult.tierRank(second.tier)
    ) {
      String tierReason =
        'higher fit tier (' +
        first.tier +
        ' vs ' +
        second.tier +
        ')';
      if (String.isNotBlank(second.tierCapReason)) {
        tierReason +=
          '; ' +
          nameOf(second) +
          ': ' +
          second.tierCapReason.uncapitalize().removeEnd('.');
      }
      reasons.add(tierReason);
    }
    if (first.score != second.score) {
      reasons.add(pointDifferences(first, second));
    } else if (reasons.isEmpty()) {
      if (first.mustHaveCredit != second.mustHaveCredit) {
        return prefix +
          'tied on score; stronger must-have evidence breaks the tie.';
      }
      if (first.coveragePct != second.coveragePct) {
        return prefix +
          'tied on score and must-haves; more of the criteria could be assessed.';
      }
      return prefix +
        'tied on every measure; the order between them is arbitrary.';
    }
    return prefix + String.join(reasons, '. ').capitalize() + '.';
  }

  private static String pointDifferences(
    EvaluationResult first,
    EvaluationResult second
  ) {
    List<String> gains = new List<String>();
    List<String> losses = new List<String>();
    for (String category : CATEGORY_ORDER) {
      Decimal delta = first.pointsFor(category) - second.pointsFor(category);
      if (delta.setScale(1, RoundingMode.HALF_UP) == 0) {
        continue;
      }
      String detail = differences(category, first, second);
      String part =
        points(delta.abs()) +
        ' on ' +
        CATEGORY_LABELS.get(category) +
        (detail == null ? '' : ' (' + detail + ')');
      if (delta > 0) {
        gains.add(part);
      } else {
        losses.add(part);
      }
    }
    Decimal difference = first.score - second.score;
    String text =
      points(difference.abs()) +
      ' points ' +
      (difference > 0 ? 'ahead' : 'behind on score');
    if (!gains.isEmpty()) {
      text += '; ahead by ' + String.join(gains, ', ');
    }
    if (!losses.isEmpty()) {
      text += '; behind by ' + String.join(losses, ', ');
    }
    return text;
  }

  private static String differences(
    String category,
    EvaluationResult first,
    EvaluationResult second
  ) {
    if (category == EvaluationResult.EXPERIENCE) {
      return yearsLabel(first.relevantYears) +
        ' vs ' +
        yearsLabel(second.relevantYears) +
        ' relevant years';
    }
    Map<String, EvaluationResult.Criterion> others = new Map<String, EvaluationResult.Criterion>();
    for (EvaluationResult.Criterion c : second.criteriaWith(category, null)) {
      others.put(c.requirement, c);
    }
    List<String> parts = new List<String>();
    Boolean isSkill = category != EvaluationResult.EDUCATION;
    Map<String, String> labels = isSkill ? SKILL_STATUS_LABELS : STATUS_LABELS;
    for (EvaluationResult.Criterion c : first.criteriaWith(category, null)) {
      EvaluationResult.Criterion other = others.get(c.requirement);
      if (other != null && other.status != c.status && parts.size() < 3) {
        parts.add(
          c.requirement +
            ': ' +
            labels.get(c.status) +
            ' vs ' +
            labels.get(other.status)
        );
      }
    }
    return parts.isEmpty() ? null : String.join(parts, '; ');
  }

  /** Which categories each of the top three leads on (strictly highest points among them); null when none. */
  @TestVisible
  private static String tradeOffs(List<EvaluationResult> ranked) {
    Integer n = Math.min(3, ranked.size());
    Map<Integer, List<String>> leads = new Map<Integer, List<String>>();
    for (Integer i = 0; i < n; i++) {
      leads.put(i, new List<String>());
    }
    for (String category : CATEGORY_ORDER) {
      Integer leader = null;
      Decimal best = null;
      Boolean tie = false;
      for (Integer i = 0; i < n; i++) {
        if (ranked[i].maxPointsFor(category) == 0) {
          continue;
        }
        Decimal value = ranked[i]
          .pointsFor(category)
          .setScale(1, RoundingMode.HALF_UP);
        if (best == null || value > best) {
          best = value;
          leader = i;
          tie = false;
        } else if (value == best) {
          tie = true;
        }
      }
      if (leader != null && !tie) {
        leads.get(leader).add(CATEGORY_LABELS.get(category));
      }
    }
    List<String> parts = new List<String>();
    for (Integer i = 0; i < n; i++) {
      if (!leads.get(i).isEmpty()) {
        parts.add(nameOf(ranked[i]) + ' leads on ' + joinWords(leads.get(i)));
      }
    }
    if (parts.isEmpty()) {
      return null;
    }
    return parts.size() == 1
      ? parts[0].replace(' leads on ', ' leads the top ' + n + ' on ') + '.'
      : 'Trade-offs among the top ' + n + ': ' + String.join(parts, '; ') + '.';
  }

  private static String noStrongMatch(EvaluationResult best, String role) {
    String text =
      'No strong match for ' +
      role +
      '. Best available: ' +
      nameOf(best) +
      ' (' +
      best.score.setScale(1).toPlainString() +
      ', ' +
      best.tier +
      ').';
    if (!best.interviewFocus.isEmpty()) {
      List<String> gaps = new List<String>();
      for (Integer i = 0; i < Math.min(3, best.interviewFocus.size()); i++) {
        gaps.add(best.interviewFocus[i]);
      }
      text += ' Gaps to validate: ' + String.join(gaps, ' ');
    }
    return text;
  }

  private static String joinWords(List<String> words) {
    if (words.size() <= 1) {
      return String.join(words, '');
    }
    List<String> head = words.clone();
    String last = head.remove(head.size() - 1);
    return String.join(head, ', ') + ' and ' + last;
  }

  private static String nameOf(EvaluationResult r) {
    return String.isBlank(r.candidateName)
      ? 'Candidate ' + r.rank
      : r.candidateName;
  }

  private static String yearsLabel(Decimal years) {
    return years == null ? 'unknown' : years.toPlainString();
  }

  private static String points(Decimal value) {
    Decimal rounded = (value == null ? 0 : value)
      .setScale(1, RoundingMode.HALF_UP);
    return rounded.stripTrailingZeros().toPlainString();
  }

  private static String capitalize(String text) {
    return text.substring(0, 1).toUpperCase() + text.substring(1);
  }
}
