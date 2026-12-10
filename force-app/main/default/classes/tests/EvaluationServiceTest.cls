@IsTest
private class EvaluationServiceTest {
  private static final String DEVELOPER = 'Senior Salesforce Developer';
  private static final String COMMERCE = 'B2C Commerce Developer';

  @TestSetup
  static void setup() {
    Job_Opening__c developer = CvAgentTestFixtures.openingRecord(DEVELOPER);
    Job_Opening__c commerce = CvAgentTestFixtures.openingRecord(COMMERCE);
    insert new List<Job_Opening__c>{ developer, commerce };
    CvAgentTestFixtures.insertCandidates(
      developer.Id,
      CvAgentTestFixtures.CV_KEYS
    );
  }

  private static EvaluationService.Outcome evaluate(
    String opening,
    String candidates
  ) {
    EvaluationService.Request request = new EvaluationService.Request();
    request.opening = RecordResolver.opening(opening);
    request.candidates = RecordResolver.candidates(candidates, null);
    return new EvaluationService().evaluate(request);
  }

  @IsTest
  static void openingCriteriaRankItsCandidatesAndEveryResultIsSaved() {
    EvaluationService.Outcome outcome;
    System.runAs(TestDataFactory.recruiter()) {
      outcome = evaluate(DEVELOPER, null);
    }
    Assert.areEqual(5, outcome.ranked.size());
    Assert.areEqual(
      'Sara Haddad',
      outcome.ranked[0].candidateName,
      outcome.summary
    );
    Assert.areEqual(EvaluationResult.TIER_STRONG, outcome.ranked[0].tier);
    Assert.isFalse(outcome.noStrongMatch());
    Assert.isTrue(
      outcome.summary.startsWith(
        'Ranking for Senior Salesforce Developer (5 candidates, rubric R-'
      ),
      outcome.summary
    );

    List<Candidate_Evaluation__c> rows = [
      SELECT
        Candidate__r.Name,
        Rank__c,
        Overall_Score__c,
        Fit_Tier__c,
        Job_Opening__r.Name,
        Role_Title__c,
        Compared_Count__c,
        Rubric_Version__c,
        Criteria_Snapshot__c,
        Score_Breakdown__c,
        Explanation__c,
        Strengths__c,
        Coverage_Pct__c,
        Confidence__c
      FROM Candidate_Evaluation__c
      WHERE Comparison_Id__c = :outcome.comparisonId
      ORDER BY Rank__c
    ];
    Assert.areEqual(5, rows.size());
    Assert.areEqual(5, outcome.evaluationIds.size());
    Candidate_Evaluation__c first = rows[0];
    Assert.areEqual('Sara Haddad', first.Candidate__r.Name);
    Assert.areEqual(1, first.Rank__c);
    Assert.areEqual(outcome.ranked[0].score, first.Overall_Score__c);
    Assert.areEqual(DEVELOPER, first.Job_Opening__r.Name);
    Assert.areEqual(DEVELOPER, first.Role_Title__c);
    Assert.areEqual(5, first.Compared_Count__c);
    Assert.areEqual(outcome.rubricVersion, first.Rubric_Version__c);
    Assert.isTrue(
      first.Criteria_Snapshot__c.contains('"mustHaves":["Apex"'),
      first.Criteria_Snapshot__c
    );
    Assert.isTrue(
      first.Score_Breakdown__c.contains('"category":"MUST_HAVE"'),
      first.Score_Breakdown__c
    );
    Assert.isTrue(
      first.Explanation__c.contains('Must-haves (50 pts)'),
      first.Explanation__c
    );
    Assert.isTrue(first.Strengths__c.startsWith('- '), first.Strengths__c);
    Assert.isNotNull(first.Confidence__c);
  }

  @IsTest
  static void nobodyFitsTheCommerceRole() {
    EvaluationService.Outcome outcome;
    System.runAs(TestDataFactory.recruiter()) {
      outcome = evaluate(COMMERCE, 'Sara, Mei, Daniel, Laura, Hannah');
    }
    Assert.isTrue(outcome.noStrongMatch());
    Assert.isTrue(
      outcome.summary.contains(
        'No strong match for B2C Commerce Developer. Best available: '
      ),
      outcome.summary
    );
    Candidate_Evaluation__c best = [
      SELECT Is_Best_Available__c, Job_Opening__r.Name
      FROM Candidate_Evaluation__c
      WHERE Comparison_Id__c = :outcome.comparisonId AND Rank__c = 1
    ];
    Assert.isTrue(best.Is_Best_Available__c);
    Assert.areEqual(
      COMMERCE,
      best.Job_Opening__r.Name,
      'Saved against the opening evaluated for'
    );
  }

  @IsTest
  static void adHocCriteriaReplaceTheOpeningsCriteria() {
    EvaluationService.Outcome outcome;
    System.runAs(TestDataFactory.recruiter()) {
      EvaluationService.Request request = new EvaluationService.Request();
      request.criteria = new RoleCriteria();
      request.criteria.mustHaves = new List<String>{
        'Marketing Automation',
        'CRM'
      };
      request.criteria.minYears = 5;
      request.candidates = RecordResolver.candidates('Hannah, Sara', null);
      outcome = new EvaluationService().evaluate(request);
    }
    Assert.areEqual('the role', outcome.criteria.roleTitle);
    Assert.areEqual(
      'Hannah Schmidt',
      outcome.ranked[0].candidateName,
      outcome.summary
    );
    Assert.isNull(
      [
        SELECT Job_Opening__c
        FROM Candidate_Evaluation__c
        WHERE Comparison_Id__c = :outcome.comparisonId
        LIMIT 1
      ]
      .Job_Opening__c
    );

    System.runAs(TestDataFactory.recruiter()) {
      EvaluationService.Request request = new EvaluationService.Request();
      request.opening = RecordResolver.opening(DEVELOPER);
      request.criteria = new RoleCriteria();
      request.criteria.mustHaves = new List<String>{ 'Agentforce' };
      outcome = new EvaluationService().evaluate(request);
    }
    Assert.areEqual(
      'Senior Salesforce Developer (custom criteria)',
      outcome.criteria.roleTitle
    );
    Assert.areEqual(
      new List<String>{ 'Agentforce' },
      outcome.criteria.mustHaves
    );
    Assert.areEqual(
      'Mei Lin Chen',
      outcome.ranked[0].candidateName,
      outcome.summary
    );
  }

  @IsTest
  static void largePoolsAreShortlistedByRequiredSkillsAndTheSummarySaysSo() {
    CvAgentSettings.useForTest(
      new CV_Agent_Setting__mdt(Max_Candidates_Per_Comparison__c = 2)
    );
    EvaluationService.Outcome outcome;
    System.runAs(TestDataFactory.recruiter()) {
      outcome = evaluate(DEVELOPER, null);
    }
    Assert.areEqual(2, outcome.ranked.size());
    Set<String> kept = new Set<String>{
      outcome.ranked[0].candidateName,
      outcome.ranked[1].candidateName
    };
    Assert.isTrue(kept.contains('Sara Haddad'), outcome.summary);
    Assert.isTrue(kept.contains('Mei Lin Chen'), outcome.summary);
    Assert.isTrue(
      outcome.summary.contains(
        'Shortlisted 2 of 5 candidates by how many of the required skills their CVs show'
      ),
      outcome.summary
    );

    System.runAs(TestDataFactory.recruiter()) {
      try {
        evaluate(DEVELOPER, 'Sara, Mei, Daniel');
        Assert.fail('Three named candidates exceed the limit of 2');
      } catch (CvValidationException e) {
        Assert.areEqual(
          'Compare at most 2 candidates at a time.',
          e.getMessage()
        );
      }
    }
  }

  @IsTest
  static void unprocessedOrUnreadableCandidatesAreLeftOutWithANote() {
    Id openingId = [SELECT Id FROM Job_Opening__c WHERE Name = :DEVELOPER].Id;
    Candidate__c broken = TestDataFactory.candidate(openingId, 'Broken Card');
    broken.Card_JSON__c = '{not json';
    Candidate__c queued = TestDataFactory.candidate(openingId, 'Queued Person');
    queued.Processing_Status__c = 'Queued';
    insert new List<Candidate__c>{ broken, queued };
    EvaluationService.Outcome outcome;
    System.runAs(TestDataFactory.recruiter()) {
      outcome = evaluate(DEVELOPER, 'Sara, Broken Card, Queued Person');
    }
    Assert.areEqual(1, outcome.ranked.size());
    Assert.isTrue(
      outcome.summary.contains(
        'Not evaluated (CV not processed): Queued Person (Queued).'
      ),
      outcome.summary
    );
    Assert.isTrue(
      outcome.summary.contains(
        'Candidate Card missing or unreadable; process the CV again): Broken Card.'
      ),
      outcome.summary
    );
  }

  @IsTest
  static void evaluationsNeedCriteriaAndCandidates() {
    System.runAs(TestDataFactory.recruiter()) {
      try {
        new EvaluationService().evaluate(new EvaluationService.Request());
        Assert.fail('No opening and no criteria');
      } catch (CvValidationException e) {
        Assert.isTrue(
          e.getMessage()
            .startsWith('Name an opening, or give the role\'s criteria'),
          e.getMessage()
        );
      }
      try {
        evaluate(COMMERCE, null);
        Assert.fail('Nobody applied to the commerce opening');
      } catch (CvValidationException e) {
        Assert.areEqual(
          'No processed candidates to evaluate for B2C Commerce Developer. Upload CVs to the opening, or name the candidates to compare.',
          e.getMessage()
        );
      }
    }
  }

  @IsTest
  static void usersWithoutTheRecruiterPermissionSetCannotEvaluate() {
    User outsider = TestDataFactory.outsider();
    System.runAs(outsider) {
      try {
        new EvaluationService().evaluate(new EvaluationService.Request());
        Assert.fail('No access');
      } catch (CvValidationException e) {
        Assert.isTrue(
          e.getMessage()
            .startsWith('You don\'t have access to candidate evaluations.'),
          e.getMessage()
        );
      }
    }
  }
}
