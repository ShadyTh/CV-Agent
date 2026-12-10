/**
 * Bookmarks a candidate from a comparison, with the recruiter's notes.
 *
 * The bookmark is one self-contained record: who was evaluated for which role, the score, tier, rank and reasoning,
 * and an overview of the candidate, all copied on the server from the saved evaluation (never retyped by the agent),
 * plus the recruiter's notes. One bookmark per evaluation and recruiter (Unique_Key__c): bookmarking again adds the new
 * notes, time-stamped, instead of creating a copy. A later evaluation is a new comparison, so it gets its own
 * bookmark and the earlier snapshot stays as it was.
 */
public with sharing class BookmarkService {
  public static final String SOURCE_AGENT = 'Agent';
  public static final String SOURCE_UI = 'UI';
  public static final String STATUS_ACTIVE = 'Active';
  public static final String STATUS_ARCHIVED = 'Archived';
  @TestVisible
  private static final Integer MAX_NOTE = 2000;
  private static final Integer MAX_NOTES_TOTAL = 32768;

  public class Outcome {
    public Id bookmarkId;
    public Boolean created = false;
    public String summary;
  }

  /**
   * @param comparisonId the comparison the candidate was evaluated in
   * @param candidate the candidate's name or id (or the evaluation id); may be blank when only one was compared
   * @param notes the recruiter's notes (optional)
   * @param source SOURCE_AGENT or SOURCE_UI
   * @return what was saved
   * @throws CvValidationException when the comparison or the candidate in it can't be found, or notes are too long
   */
  public Outcome bookmark(
    String comparisonId,
    String candidate,
    String notes,
    String source
  ) {
    if (String.isBlank(comparisonId)) {
      throw new CvValidationException(
        'Evaluate the candidates first: a bookmark records a candidate\'s evaluation for a role.'
      );
    }
    if (!Schema.SObjectType.Candidate_Bookmark__c.isCreateable()) {
      throw new CvValidationException(
        'You don\'t have permission to bookmark candidates.'
      );
    }
    String note = String.isBlank(notes) ? null : notes.trim();
    if (note != null && note.length() > MAX_NOTE) {
      throw new CvValidationException(
        'Keep notes under ' + MAX_NOTE + ' characters.'
      );
    }
    List<Candidate_Evaluation__c> evaluations = EvaluationRepository.forComparison(
      comparisonId.trim()
    );
    if (evaluations.isEmpty()) {
      throw new CvValidationException(
        'That comparison was not found. Evaluate the candidates again, then bookmark.'
      );
    }
    Candidate_Evaluation__c evaluation = pick(evaluations, candidate);
    String key = evaluation.Id + '|' + UserInfo.getUserId();

    Candidate_Bookmark__c existing = BookmarkRepository.byKey(key);
    if (existing != null) {
      return addNotes(existing, note, evaluation);
    }
    Candidate_Bookmark__c row = snapshot(evaluation, note, source, key);
    Database.SaveResult saved = BookmarkRepository.insertSnapshot(row);
    if (!saved.isSuccess()) {
      if (isDuplicate(saved)) {
        // Saved a moment ago by a parallel request: treat it as "already bookmarked".
        return addNotes(BookmarkRepository.byKey(key), note, evaluation);
      }
      throw new CvValidationException(
        'The bookmark could not be saved: ' + saved.getErrors()[0].getMessage()
      );
    }
    Outcome outcome = new Outcome();
    outcome.bookmarkId = saved.getId();
    outcome.created = true;
    outcome.summary =
      'Bookmarked ' +
      evaluation.Candidate__r.Name +
      ' for ' +
      evaluation.Role_Title__c +
      ': ' +
      standing(evaluation) +
      '. ' +
      (note == null
        ? 'No notes were added.'
        : 'Your notes were saved with it.') +
      ' Find it in Candidate Bookmarks, list view My Bookmarks.';
    return outcome;
  }

  private static Candidate_Evaluation__c pick(
    List<Candidate_Evaluation__c> evaluations,
    String candidate
  ) {
    List<String> names = new List<String>();
    for (Candidate_Evaluation__c evaluation : evaluations) {
      names.add(evaluation.Candidate__r.Name);
    }
    if (String.isBlank(candidate)) {
      if (evaluations.size() == 1) {
        return evaluations[0];
      }
      throw new CvValidationException(
        'Which candidate? This comparison has: ' +
          String.join(names, ', ') +
          '.'
      );
    }
    String value = candidate.normalizeSpace();
    for (Candidate_Evaluation__c evaluation : evaluations) {
      if (
        value.equalsIgnoreCase(String.valueOf(evaluation.Candidate__c)) ||
        value.equalsIgnoreCase(
          String.valueOf(evaluation.Candidate__c).left(15)
        ) ||
        value.equalsIgnoreCase(String.valueOf(evaluation.Id)) ||
        value.equalsIgnoreCase(String.valueOf(evaluation.Id).left(15))
      ) {
        return evaluation;
      }
    }
    List<Integer> matches = RecordResolver.bestMatchIndexes(names, value);
    if (matches.size() == 1) {
      return evaluations[matches[0]];
    }
    if (matches.isEmpty()) {
      throw new CvValidationException(
        '"' +
          value +
          '" was not part of this comparison. Candidates in it: ' +
          String.join(names, ', ') +
          '.'
      );
    }
    List<String> choices = new List<String>();
    for (Integer i : matches) {
      choices.add(
        names[i] + ' (rank ' + evaluations[i].Rank__c?.intValue() + ')'
      );
    }
    throw new CvValidationException(
      'Several candidates in this comparison match "' +
        value +
        '": ' +
        String.join(choices, ', ') +
        '. Which one?'
    );
  }

  private static Outcome addNotes(
    Candidate_Bookmark__c existing,
    String note,
    Candidate_Evaluation__c evaluation
  ) {
    Candidate_Bookmark__c changes = new Candidate_Bookmark__c(Id = existing.Id);
    Boolean changed = false;
    Boolean repeated =
      note != null &&
      existing.Recruiter_Notes__c != null &&
      existing.Recruiter_Notes__c.contains('] ' + note);
    if (note != null && !repeated) {
      String combined =
        (String.isBlank(existing.Recruiter_Notes__c)
          ? ''
          : existing.Recruiter_Notes__c + '\n\n') + stamp(note);
      if (combined.length() > MAX_NOTES_TOTAL) {
        throw new CvValidationException(
          'This bookmark\'s notes are full. Edit them on the bookmark record.'
        );
      }
      changes.Recruiter_Notes__c = combined;
      changed = true;
    }
    Boolean reactivated = existing.Status__c == STATUS_ARCHIVED;
    if (reactivated) {
      changes.Status__c = STATUS_ACTIVE;
      changed = true;
    }
    if (changed) {
      BookmarkRepository.updateOwnFields(changes);
    }
    Outcome outcome = new Outcome();
    outcome.bookmarkId = existing.Id;
    outcome.summary =
      evaluation.Candidate__r.Name +
      ' is already bookmarked for this evaluation (' +
      standing(evaluation) +
      ').' +
      (note == null
        ? ''
        : repeated
            ? ' These notes were already on it.'
            : ' Your new notes were added to it.') +
      (reactivated ? ' It was archived and is active again.' : '');
    return outcome;
  }

  @TestVisible
  private static Candidate_Bookmark__c snapshot(
    Candidate_Evaluation__c evaluation,
    String note,
    String source,
    String key
  ) {
    return new Candidate_Bookmark__c(
      Candidate__c = evaluation.Candidate__c,
      Evaluation__c = evaluation.Id,
      Job_Opening__c = evaluation.Job_Opening__c,
      Role_Evaluated_For__c = evaluation.Role_Title__c?.left(255),
      Comparison_Id__c = evaluation.Comparison_Id__c,
      Candidate_Overview__c = overview(evaluation.Candidate__r)
        .abbreviate(5000),
      Score__c = evaluation.Overall_Score__c,
      Rank__c = evaluation.Rank__c,
      Fit_Tier__c = evaluation.Fit_Tier__c,
      Evaluation_Reasoning__c = reasoning(evaluation).abbreviate(32768),
      Rubric_Version__c = evaluation.Rubric_Version__c,
      Source__c = source == SOURCE_UI ? SOURCE_UI : SOURCE_AGENT,
      Status__c = STATUS_ACTIVE,
      Recruiter_Notes__c = note == null ? null : stamp(note),
      Unique_Key__c = key
    );
  }

  private static String overview(Candidate__c c) {
    List<String> lines = new List<String>();
    String first = c.Name;
    if (String.isNotBlank(c.Headline__c)) {
      first += ', ' + c.Headline__c;
    }
    if (String.isNotBlank(c.Current_Company__c)) {
      first += ' at ' + c.Current_Company__c;
    }
    if (String.isNotBlank(c.Location__c)) {
      first += ' (' + c.Location__c + ')';
    }
    lines.add(first);
    lines.add(
      'Total experience: ' +
        (c.Total_Experience_Years__c == null
          ? 'unknown'
          : c.Total_Experience_Years__c.stripTrailingZeros().toPlainString() +
            ' years computed from the role dates') +
        (c.Experience_Status__c == 'Conflicting'
          ? ' (conflicts with the total the CV states)'
          : '')
    );
    lines.add(
      'Highest education: ' +
      (String.isBlank(c.Highest_Education_Level__c)
        ? 'not stated'
        : c.Highest_Education_Level__c)
    );
    if (String.isNotBlank(c.Top_Skills__c)) {
      lines.add('Top skills: ' + c.Top_Skills__c);
    }
    lines.add(
      'CV data: confidence ' +
        c.Data_Confidence__c +
        ', completeness ' +
        (c.Completeness_Pct__c == null
          ? '?'
          : String.valueOf(c.Completeness_Pct__c.intValue())) +
        '%, ' +
        (c.Issue_Count__c == null ? 0 : c.Issue_Count__c.intValue()) +
        ' data-quality issue(s)' +
        (c.Has_Suspicious_Content__c == true
          ? ', contains text aimed at AI tools'
          : '') +
        (String.isBlank(c.Source_File_Name__c)
          ? ''
          : '; file ' + c.Source_File_Name__c)
    );
    return String.join(lines, '\n');
  }

  private static String reasoning(Candidate_Evaluation__c e) {
    List<String> lines = new List<String>{
      'Rank ' +
      e.Rank__c?.intValue() +
      ' of ' +
      e.Compared_Count__c?.intValue() +
      ' for ' +
      e.Role_Title__c +
      ' (rubric ' +
      e.Rubric_Version__c +
      ', comparison ' +
      e.Comparison_Id__c +
      ').'
    };
    if (e.Is_Best_Available__c == true) {
      lines.add(
        'No candidate in this comparison was a strong match; this was the best available.'
      );
    }
    if (String.isNotBlank(e.Explanation__c)) {
      lines.add(e.Explanation__c);
    }
    addSection(lines, 'Strengths', e.Strengths__c);
    addSection(lines, 'Concerns', e.Concerns__c);
    addSection(lines, 'Interview focus', e.Interview_Focus__c);
    return String.join(lines, '\n');
  }

  private static String standing(Candidate_Evaluation__c e) {
    return 'rank ' +
      e.Rank__c?.intValue() +
      ' of ' +
      e.Compared_Count__c?.intValue() +
      ', score ' +
      (e.Overall_Score__c == null
        ? '?'
        : e.Overall_Score__c.setScale(1).toPlainString()) +
      '/100, ' +
      e.Fit_Tier__c;
  }

  private static void addSection(
    List<String> lines,
    String title,
    String body
  ) {
    if (String.isNotBlank(body)) {
      lines.add('');
      lines.add(title + ':');
      lines.add(body);
    }
  }

  private static String stamp(String note) {
    return '[' + System.now().format('yyyy-MM-dd HH:mm z') + '] ' + note;
  }

  private static Boolean isDuplicate(Database.SaveResult result) {
    for (Database.Error error : result.getErrors()) {
      if (error.getStatusCode() == StatusCode.DUPLICATE_VALUE) {
        return true;
      }
    }
    return false;
  }
}
