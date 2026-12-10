/**
 * Finds the openings and candidates that recruiters, and the agent, refer to by name or record id.
 *
 * A name matches exactly (case-insensitive), else as the start of a name, else as the start of a word in it
 * ("Haddad"), else anywhere in it. When several records match at the best level the error lists them, so the agent
 * asks the recruiter instead of guessing. Every query runs in user mode: a record the user can't read is reported as
 * not found.
 */
public with sharing class RecordResolver {
  public static final Integer MAX_NAMES = 15;
  /** Fields every caller of candidates() can rely on; large text fields are never part of it. */
  public static final String CANDIDATE_FIELDS = 'Id, Name, OwnerId, Job_Opening__c, Job_Opening__r.Name, Processing_Status__c, Processing_Error__c, Headline__c, Current_Company__c, Location__c, Total_Experience_Years__c, Experience_Status__c, Highest_Education_Level__c, Top_Skills__c, Data_Confidence__c, Completeness_Pct__c, Issue_Count__c, Conflict_Count__c, Has_Suspicious_Content__c, Source_File_Name__c';

  private static final Integer MAX_CHOICES = 5;
  private static final Pattern ID_SHAPE = Pattern.compile(
    '[a-zA-Z0-9]{15}|[a-zA-Z0-9]{18}'
  );
  private static final Pattern SEPARATORS = Pattern.compile(
    '(?i)\\s*(?:[,;\\n]|&|\\band\\b)\\s*'
  );

  /**
   * @param nameOrId opening title (or part of it) or record id
   * @return the opening with its criteria fields, or null for blank input
   * @throws CvValidationException when nothing or more than one opening matches
   */
  public static Job_Opening__c opening(String nameOrId) {
    if (String.isBlank(nameOrId)) {
      return null;
    }
    String value = nameOrId.normalizeSpace().left(120);
    Id recordId = asId(value, Job_Opening__c.SObjectType);
    List<Job_Opening__c> rows;
    if (recordId != null) {
      rows = [
        SELECT
          Id,
          Name,
          Status__c,
          Must_Have_Skills__c,
          Nice_To_Have_Skills__c,
          Min_Years_Experience__c,
          Required_Education_Level__c,
          Additional_Criteria__c
        FROM Job_Opening__c
        WHERE Id = :recordId
        WITH USER_MODE
      ];
    } else {
      String pattern = likeAnywhere(value);
      rows = [
        SELECT
          Id,
          Name,
          Status__c,
          Must_Have_Skills__c,
          Nice_To_Have_Skills__c,
          Min_Years_Experience__c,
          Required_Education_Level__c,
          Additional_Criteria__c
        FROM Job_Opening__c
        WHERE Name LIKE :pattern
        WITH USER_MODE
        ORDER BY Name
        LIMIT 200
      ];
    }
    List<SObject> best = recordId != null ? rows : bestMatches(rows, value);
    if (best.isEmpty()) {
      throw new CvValidationException(
        'No job opening found for "' + value + '".'
      );
    }
    if (best.size() > 1) {
      throw new CvValidationException(
        'Several job openings match "' +
          value +
          '": ' +
          openingLabels(best) +
          '. Which one?'
      );
    }
    return (Job_Opening__c) best[0];
  }

  /**
   * @param namesOrIds names or record ids, separated by commas, semicolons, new lines, "&" or "and"
   * @param openingId when set, only that opening's candidates match
   * @return the candidates in the order given, without duplicates; empty for blank input
   * @throws CvValidationException when a name matches no candidate or several
   */
  public static List<Candidate__c> candidates(String namesOrIds, Id openingId) {
    return candidates(namesOrIds, openingId, null);
  }

  /**
   * Like candidates(), across all openings; when a name matches several candidates, the one who applied to the
   * preferred opening wins (e.g. evaluating "Sara" for an opening she applied to as well as another).
   * @param namesOrIds names or record ids
   * @param preferredOpeningId opening that settles a tie
   * @return the candidates in the order given, without duplicates
   */
  public static List<Candidate__c> candidatesPreferring(
    String namesOrIds,
    Id preferredOpeningId
  ) {
    return candidates(namesOrIds, null, preferredOpeningId);
  }

  private static List<Candidate__c> candidates(
    String namesOrIds,
    Id openingId,
    Id preferredOpeningId
  ) {
    List<String> tokens = splitNames(namesOrIds);
    if (tokens.isEmpty()) {
      return new List<Candidate__c>();
    }
    if (tokens.size() > MAX_NAMES) {
      throw new CvValidationException(
        'Name at most ' + MAX_NAMES + ' candidates at a time.'
      );
    }
    List<Candidate__c> rows = queryCandidates(tokens, openingId);

    List<Candidate__c> resolved = new List<Candidate__c>();
    Set<Id> seen = new Set<Id>();
    List<String> problems = new List<String>();
    Boolean ambiguous = false;
    for (String token : tokens) {
      List<SObject> matches = matchesFor(rows, token, preferredOpeningId);
      if (matches.isEmpty()) {
        problems.add(
          'No candidate found for "' +
            token +
            '"' +
            (openingId != null ? ' in this opening' : '') +
            '.'
        );
      } else if (matches.size() > 1) {
        ambiguous = true;
        problems.add(
          'Several candidates match "' +
            token +
            '": ' +
            candidateLabels(matches) +
            '.'
        );
      } else if (seen.add(matches[0].Id)) {
        resolved.add((Candidate__c) matches[0]);
      }
    }
    if (!problems.isEmpty()) {
      throw new CvValidationException(
        String.join(problems, ' ') +
        (ambiguous ? ' Use the full name or name the opening.' : '')
      );
    }
    return resolved;
  }

  /** One query for all tokens: ids match exactly, names anywhere; narrowed per token afterwards. */
  private static List<Candidate__c> queryCandidates(
    List<String> tokens,
    Id openingId
  ) {
    Set<Id> ids = new Set<Id>();
    List<String> patterns = new List<String>();
    for (String token : tokens) {
      Id recordId = asId(token, Candidate__c.SObjectType);
      if (recordId != null) {
        ids.add(recordId);
      } else {
        patterns.add(likeAnywhere(token));
      }
    }
    List<String> conditions = new List<String>();
    if (!ids.isEmpty()) {
      conditions.add('Id IN :ids');
    }
    if (!patterns.isEmpty()) {
      conditions.add('Name LIKE :patterns');
    }
    String query =
      'SELECT ' +
      CANDIDATE_FIELDS +
      ' FROM Candidate__c WHERE (' +
      String.join(conditions, ' OR ') +
      ')' +
      (openingId != null ? ' AND Job_Opening__c = :openingId' : '') +
      ' ORDER BY Name, CreatedDate LIMIT 500';
    return Database.queryWithBinds(
      query,
      new Map<String, Object>{
        'ids' => ids,
        'patterns' => patterns,
        'openingId' => openingId
      },
      AccessLevel.USER_MODE
    );
  }

  /** The rows a token refers to: the record with that id, or the best name matches (a tie goes to the preferred opening). */
  private static List<SObject> matchesFor(
    List<Candidate__c> rows,
    String token,
    Id preferredOpeningId
  ) {
    Id recordId = asId(token, Candidate__c.SObjectType);
    if (recordId != null) {
      for (Candidate__c row : rows) {
        if (row.Id == recordId) {
          return new List<SObject>{ row };
        }
      }
      return new List<SObject>();
    }
    List<SObject> matches = bestMatches(rows, token);
    if (matches.size() < 2 || preferredOpeningId == null) {
      return matches;
    }
    List<SObject> preferred = new List<SObject>();
    for (SObject match : matches) {
      if (match.get('Job_Opening__c') == preferredOpeningId) {
        preferred.add(match);
      }
    }
    return preferred.size() == 1 ? preferred : matches;
  }

  /**
   * @param candidate a candidate queried with CANDIDATE_FIELDS
   * @return e.g. "Sara Haddad (Senior Salesforce Developer, sara-haddad.pdf)"
   */
  public static String label(Candidate__c candidate) {
    List<String> context = new List<String>();
    if (candidate.Job_Opening__r?.Name != null) {
      context.add(candidate.Job_Opening__r.Name);
    }
    if (String.isNotBlank(candidate.Source_File_Name__c)) {
      context.add(candidate.Source_File_Name__c);
    }
    return candidate.Name +
      (context.isEmpty() ? '' : ' (' + String.join(context, ', ') + ')');
  }

  /**
   * @param raw a list as typed
   * @return trimmed items, duplicates (case-insensitive) removed
   */
  @TestVisible
  private static List<String> splitNames(String raw) {
    List<String> items = new List<String>();
    if (String.isBlank(raw)) {
      return items;
    }
    Set<String> seen = new Set<String>();
    for (String part : SEPARATORS.split(raw)) {
      String item = part.normalizeSpace().left(120);
      if (String.isNotBlank(item) && seen.add(item.toLowerCase())) {
        items.add(item);
      }
    }
    return items;
  }

  /**
   * Exact name, else start of the name, else start of a word in it, else anywhere in it.
   * @param names names to choose from
   * @param value what was typed
   * @return indexes into names of the best matches (empty when none matches)
   */
  public static List<Integer> bestMatchIndexes(
    List<String> names,
    String value
  ) {
    String target = value.normalizeSpace().toLowerCase();
    List<List<Integer>> levels = new List<List<Integer>>{
      new List<Integer>(),
      new List<Integer>(),
      new List<Integer>(),
      new List<Integer>()
    };
    for (Integer i = 0; i < names.size(); i++) {
      String name = names[i] == null
        ? ''
        : names[i].normalizeSpace().toLowerCase();
      if (name.equals(target)) {
        levels[0].add(i);
      } else if (name.startsWith(target)) {
        levels[1].add(i);
      } else if ((' ' + name).contains(' ' + target)) {
        levels[2].add(i);
      } else if (name.contains(target)) {
        levels[3].add(i);
      }
    }
    for (List<Integer> level : levels) {
      if (!level.isEmpty()) {
        return level;
      }
    }
    return new List<Integer>();
  }

  private static List<SObject> bestMatches(List<SObject> rows, String value) {
    List<String> names = new List<String>();
    for (SObject row : rows) {
      names.add((String) row.get('Name'));
    }
    List<SObject> matches = new List<SObject>();
    for (Integer i : bestMatchIndexes(names, value)) {
      matches.add(rows[i]);
    }
    return matches;
  }

  private static Id asId(String value, SObjectType type) {
    if (!ID_SHAPE.matcher(value).matches()) {
      return null;
    }
    try {
      Id recordId = Id.valueOf(value);
      return recordId.getSObjectType() == type ? recordId : null;
    } catch (Exception notAnId) {
      return null;
    }
  }

  private static String likeAnywhere(String value) {
    return '%' +
      value.replace('\\', '\\\\').replace('%', '\\%').replace('_', '\\_') +
      '%';
  }

  private static String candidateLabels(List<SObject> rows) {
    List<String> labels = new List<String>();
    for (Integer i = 0; i < Math.min(rows.size(), MAX_CHOICES); i++) {
      labels.add(label((Candidate__c) rows[i]));
    }
    return String.join(labels, '; ') + more(rows.size());
  }

  private static String openingLabels(List<SObject> rows) {
    List<String> labels = new List<String>();
    for (Integer i = 0; i < Math.min(rows.size(), MAX_CHOICES); i++) {
      Job_Opening__c opening = (Job_Opening__c) rows[i];
      labels.add(
        opening.Name +
        (String.isBlank(opening.Status__c)
          ? ''
          : ' (' + opening.Status__c + ')')
      );
    }
    return String.join(labels, '; ') + more(rows.size());
  }

  private static String more(Integer total) {
    return total > MAX_CHOICES ? ' and ' + (total - MAX_CHOICES) + ' more' : '';
  }
}
