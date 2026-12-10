/**
 * What candidates are scored against: taken from a Job_Opening__c or given ad hoc (by the agent).
 */
public inherited sharing class RoleCriteria {
  private static final Integer MAX_SKILLS = 20;
  private static final Decimal MAX_YEARS = 50;

  public Id openingId;
  public String roleTitle;
  public List<String> mustHaves = new List<String>();
  public List<String> niceToHaves = new List<String>();
  /** Minimum relevant years; null or 0 means no minimum */
  public Decimal minYears;
  /** Education ladder value; blank means no requirement */
  public String educationLevel;
  /** Free text the deterministic rubric doesn't assess */
  public String additionalCriteria;

  /**
   * @param opening opening with its requirement fields queried
   * @return criteria for that opening
   */
  public static RoleCriteria fromOpening(Job_Opening__c opening) {
    RoleCriteria criteria = new RoleCriteria();
    criteria.openingId = opening.Id;
    criteria.roleTitle = opening.Name;
    criteria.mustHaves = parseList(opening.Must_Have_Skills__c);
    criteria.niceToHaves = parseList(opening.Nice_To_Have_Skills__c);
    criteria.minYears = opening.Min_Years_Experience__c;
    criteria.educationLevel = opening.Required_Education_Level__c;
    criteria.additionalCriteria = opening.Additional_Criteria__c;
    return criteria;
  }

  /**
   * Splits a skill list written one per line, or separated by commas or semicolons.
   * Bullets are stripped and duplicates (case-insensitive) dropped; at most 20 items are kept.
   * @param raw list text
   * @return skills in their original order
   */
  public static List<String> parseList(String raw) {
    List<String> items = new List<String>();
    if (String.isBlank(raw)) {
      return items;
    }
    Set<String> seen = new Set<String>();
    for (String part : raw.split('[\\n\\r;,]+')) {
      String item = part.replaceAll('^[\\s\\-*•·]+', '').trim();
      if (
        String.isNotBlank(item) &&
        seen.add(item.toLowerCase()) &&
        items.size() < MAX_SKILLS
      ) {
        items.add(item.left(80));
      }
    }
    return items;
  }

  /**
   * @return whether nothing at all can be scored
   */
  public Boolean isEmpty() {
    return mustHaves.isEmpty() &&
      niceToHaves.isEmpty() &&
      (minYears == null ||
      minYears <= 0) &&
      String.isBlank(educationLevel);
  }

  /**
   * @throws CvValidationException when the criteria can't be scored
   */
  public void validate() {
    if (isEmpty()) {
      throw new CvValidationException(
        'Add at least one must-have skill, nice-to-have skill, minimum years or education level.'
      );
    }
    if (minYears != null && (minYears < 0 || minYears > MAX_YEARS)) {
      throw new CvValidationException(
        'Minimum years of experience must be between 0 and 50.'
      );
    }
    if (
      String.isNotBlank(educationLevel) &&
      EducationLevels.normalize(educationLevel) == null
    ) {
      throw new CvValidationException(
        'Education level must be one of: ' +
          String.join(EducationLevels.LADDER, ', ') +
          '.'
      );
    }
    educationLevel = EducationLevels.normalize(educationLevel);
  }

  public Boolean hasMinYears() {
    return minYears != null && minYears > 0;
  }

  public String toJson() {
    return JSON.serialize(this, true);
  }
}
