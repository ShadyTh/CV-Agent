/**
 * Saves and reads candidate evaluations.
 *
 * Evaluations are derived data: recruiters can read every field but edit none (field-level security), so a score can
 * only come from the rubric. The insert is system mode on purpose, after EvaluationService has read every candidate
 * and the opening in user mode. Rows of one comparison share Comparison_Id__c.
 */
public inherited sharing class EvaluationRepository {
  /**
   * @param comparisonId id shared by the rows of this comparison
   * @param criteria what the candidates were scored against
   * @param ranked results in rank order
   * @param rubricVersion hash of the scoring settings
   * @return evaluation id by candidate id
   */
  public static Map<Id, Id> save(
    String comparisonId,
    RoleCriteria criteria,
    List<EvaluationResult> ranked,
    String rubricVersion
  ) {
    List<Candidate_Evaluation__c> rows = new List<Candidate_Evaluation__c>();
    for (EvaluationResult result : ranked) {
      rows.add(
        toRecord(comparisonId, criteria, result, ranked.size(), rubricVersion)
      );
    }
    Database.insert(rows, AccessLevel.SYSTEM_MODE);
    Map<Id, Id> idsByCandidate = new Map<Id, Id>();
    for (Candidate_Evaluation__c row : rows) {
      idsByCandidate.put(row.Candidate__c, row.Id);
    }
    return idsByCandidate;
  }

  /**
   * @param comparisonId a comparison
   * @return its evaluations in rank order, with the candidate fields a bookmark snapshot needs
   */
  public static List<Candidate_Evaluation__c> forComparison(
    String comparisonId
  ) {
    return [
      SELECT
        Id,
        Candidate__c,
        Candidate__r.Name,
        Candidate__r.Headline__c,
        Candidate__r.Current_Company__c,
        Candidate__r.Location__c,
        Candidate__r.Total_Experience_Years__c,
        Candidate__r.Experience_Status__c,
        Candidate__r.Highest_Education_Level__c,
        Candidate__r.Top_Skills__c,
        Candidate__r.Data_Confidence__c,
        Candidate__r.Completeness_Pct__c,
        Candidate__r.Issue_Count__c,
        Candidate__r.Source_File_Name__c,
        Candidate__r.Has_Suspicious_Content__c,
        Job_Opening__c,
        Role_Title__c,
        Comparison_Id__c,
        Compared_Count__c,
        Overall_Score__c,
        Coverage_Pct__c,
        Relevant_Years__c,
        Confidence__c,
        Fit_Tier__c,
        Rank__c,
        Is_Best_Available__c,
        Explanation__c,
        Strengths__c,
        Concerns__c,
        Interview_Focus__c,
        Rubric_Version__c
      FROM Candidate_Evaluation__c
      WHERE Comparison_Id__c = :comparisonId
      WITH USER_MODE
      ORDER BY Rank__c
      LIMIT 50
    ];
  }

  @TestVisible
  private static Candidate_Evaluation__c toRecord(
    String comparisonId,
    RoleCriteria criteria,
    EvaluationResult result,
    Integer comparedCount,
    String rubricVersion
  ) {
    return new Candidate_Evaluation__c(
      Candidate__c = result.candidateId,
      Job_Opening__c = criteria.openingId,
      Role_Title__c = criteria.roleTitle?.left(255),
      Comparison_Id__c = comparisonId,
      Compared_Count__c = comparedCount,
      Criteria_Snapshot__c = criteria.toJson().abbreviate(32768),
      Overall_Score__c = result.score,
      Coverage_Pct__c = result.coveragePct,
      Relevant_Years__c = result.relevantYears,
      Fit_Tier__c = result.tier,
      Confidence__c = result.confidence,
      Rank__c = result.rank,
      Is_Best_Available__c = result.isBestAvailable == true,
      Score_Breakdown__c = JSON.serialize(result.criteria, true)
        .abbreviate(131072),
      Explanation__c = result.explanation?.abbreviate(32768),
      Strengths__c = bullets(result.strengths),
      Concerns__c = bullets(result.concerns),
      Interview_Focus__c = bullets(result.interviewFocus),
      Rubric_Version__c = rubricVersion
    );
  }

  private static String bullets(List<String> items) {
    if (items == null || items.isEmpty()) {
      return null;
    }
    return ('- ' + String.join(items, '\n- ')).abbreviate(5000);
  }
}
