@IsTest
private class RecommendationFormatterTest {
  @IsTest
  static void explainListsEveryCriterionWithPointsAndEvidence() {
    List<EvaluationResult> ranked = seniorDeveloperRanking();

    String explanation = byName(ranked).get('Sara Haddad').explanation;

    Assert.isTrue(
      explanation.startsWith(
        'score 85.0/100, Strong, coverage 100%, confidence Medium'
      ),
      explanation
    );
    Assert.isTrue(explanation.contains('Must-haves (50 pts)'), explanation);
    Assert.isTrue(
      explanation.contains(
        '- CI/CD: shown in a role (as GitHub Actions), 12.5/12.5 pts (line 19'
      ),
      explanation
    );
    Assert.isTrue(
      explanation.contains('Relevant experience (25 pts)'),
      explanation
    );
    Assert.isTrue(
      explanation.contains('- Team Leadership: not found, 0/7.5 pts'),
      explanation
    );
    Assert.isTrue(explanation.contains('Education (10 pts)'), explanation);
  }

  @IsTest
  static void explainShowsTheTierCapAndUnscoredCriteria() {
    CvAgentTestFixtures.Pool pool = new CvAgentTestFixtures.Pool(
      new List<String>{ 'mei-lin-chen' }
    );
    RoleCriteria criteria = CvAgentTestFixtures.opening(
      'Senior Salesforce Developer'
    );
    criteria.additionalCriteria = 'Has led a release train.';

    String explanation = pool.evaluate(criteria)[0].explanation;

    Assert.isTrue(
      explanation.contains('Capped at Moderate: must-have CI/CD not evidenced'),
      explanation
    );
    Assert.isTrue(
      explanation.contains(
        'Not scored (assess in the interview): Has led a release train.'
      ),
      explanation
    );
  }

  @IsTest
  static void rankingSummaryExplainsTheOrder() {
    List<EvaluationResult> ranked = seniorDeveloperRanking();

    String summary = RecommendationFormatter.rankingSummary(
      ranked,
      CvAgentTestFixtures.opening('Senior Salesforce Developer'),
      'R-1234abcd'
    );

    Assert.isTrue(
      summary.startsWith(
        'Ranking for Senior Salesforce Developer (5 candidates, rubric R-1234abcd):'
      ),
      summary
    );
    Assert.isTrue(
      summary.contains('1. Sara Haddad: score 85.0/100, Strong'),
      summary
    );
    Assert.isTrue(
      summary.contains('2. Mei Lin Chen: score 82.5/100, Moderate'),
      summary
    );
    Assert.isTrue(
      summary.contains(
        '(capped at Moderate: must-have CI/CD not evidenced in the CV)'
      ),
      summary
    );
    Assert.isTrue(
      summary.contains(
        'Why Sara Haddad ranks above Mei Lin Chen: Higher fit tier (Strong vs Moderate); Mei Lin Chen: capped at Moderate'
      ),
      summary
    );
    Assert.isTrue(summary.contains('. 2.5 points ahead'), summary);
    Assert.isTrue(summary.contains('ahead by 17.5 on must-haves'), summary);
    Assert.isTrue(
      summary.contains('CI/CD: shown in a role vs not found'),
      summary
    );
    Assert.isTrue(summary.contains('behind by 15 on nice-to-haves'), summary);
    Assert.isTrue(
      summary.contains(
        'Trade-offs among the top 3: Sara Haddad leads on must-haves'
      ),
      summary
    );
    Assert.isTrue(
      summary.contains('Mei Lin Chen leads on nice-to-haves'),
      summary
    );
    Assert.isFalse(summary.contains('No strong match'), summary);
    Assert.isTrue(summary.contains('decision support'), summary);
  }

  @IsTest
  static void noStrongMatchNamesTheBestAvailableAndTheGaps() {
    CvAgentTestFixtures.Pool pool = new CvAgentTestFixtures.Pool(
      CvAgentTestFixtures.CV_KEYS
    );
    RoleCriteria criteria = CvAgentTestFixtures.opening(
      'B2C Commerce Developer'
    );

    String summary = RecommendationFormatter.rankingSummary(
      pool.evaluate(criteria),
      criteria,
      'R-1'
    );

    Assert.isTrue(
      summary.contains(
        'No strong match for B2C Commerce Developer. Best available: Sara Haddad'
      ),
      summary
    );
    Assert.isTrue(
      summary.contains(
        'Gaps to validate: Ask about hands-on B2C Commerce experience'
      ),
      summary
    );
  }

  @IsTest
  static void tiesAndEdgeCasesAreWordedPlainly() {
    EvaluationResult a = result('A', 50, 1, 100);
    EvaluationResult b = result('B', 50, 0.5, 100);
    EvaluationResult c = result('C', 50, 0.5, 80);
    EvaluationResult d = result('D', 50, 0.5, 80);

    Assert.isTrue(
      RecommendationFormatter.whyFirst(a, b)
        .contains('stronger must-have evidence')
    );
    Assert.isTrue(
      RecommendationFormatter.whyFirst(b, c)
        .contains('more of the criteria could be assessed')
    );
    Assert.isTrue(RecommendationFormatter.whyFirst(c, d).contains('arbitrary'));
    Assert.isNull(
      RecommendationFormatter.tradeOffs(new List<EvaluationResult>{ a, b }),
      'No category leader'
    );

    RoleCriteria criteria = new RoleCriteria();
    Assert.areEqual(
      'No candidates were evaluated for this role.',
      RecommendationFormatter.rankingSummary(
        new List<EvaluationResult>(),
        criteria,
        'R-1'
      )
    );
    String single = RecommendationFormatter.rankingSummary(
      new List<EvaluationResult>{ a },
      criteria,
      'R-1'
    );
    Assert.isTrue(single.contains('(1 candidate,'), single);
    Assert.isFalse(single.contains('Why'), single);
  }

  @IsTest
  static void aHigherTierExplainsAnOrderAgainstTheScore() {
    EvaluationResult strong = result('Strong One', 88, 1, 100);
    strong.tier = EvaluationResult.TIER_STRONG;
    EvaluationResult capped = result('Capped One', 90, 1, 100);
    capped.tier = EvaluationResult.TIER_MODERATE;
    capped.tierCapReason = 'Capped at Moderate: must-have Kotlin not evidenced in the CV.';

    String why = RecommendationFormatter.whyFirst(strong, capped);

    Assert.isTrue(
      why.contains(
        'Higher fit tier (Strong vs Moderate); Capped One: capped at Moderate: must-have Kotlin not evidenced'
      ),
      why
    );
    Assert.isTrue(why.contains('2 points behind on score'), why);
  }

  @IsTest
  static void summaryIsCappedForTheAgent() {
    List<EvaluationResult> many = new List<EvaluationResult>();
    for (Integer i = 1; i <= 60; i++) {
      EvaluationResult r = result(
        'Candidate with a deliberately long name number ' + i,
        100 - i,
        1,
        100
      );
      r.rank = i;
      many.add(r);
    }

    String summary = RecommendationFormatter.rankingSummary(
      many,
      new RoleCriteria(),
      'R-1'
    );

    Assert.areEqual(RecommendationFormatter.MAX_SUMMARY, summary.length());
  }

  private static List<EvaluationResult> seniorDeveloperRanking() {
    CvAgentTestFixtures.Pool pool = new CvAgentTestFixtures.Pool(
      CvAgentTestFixtures.CV_KEYS
    );
    return pool.evaluate(
      CvAgentTestFixtures.opening('Senior Salesforce Developer')
    );
  }

  private static Map<String, EvaluationResult> byName(
    List<EvaluationResult> results
  ) {
    Map<String, EvaluationResult> byName = new Map<String, EvaluationResult>();
    for (EvaluationResult r : results) {
      byName.put(r.candidateName, r);
    }
    return byName;
  }

  private static EvaluationResult result(
    String name,
    Decimal score,
    Decimal mustHaveCredit,
    Integer coverage
  ) {
    EvaluationResult r = new EvaluationResult();
    r.candidateName = name;
    r.score = score;
    r.mustHaveCredit = mustHaveCredit;
    r.coveragePct = coverage;
    r.tier = EvaluationResult.TIER_WEAK;
    r.confidence = 'Medium';
    r.rank = 1;
    EvaluationResult.Criterion c = new EvaluationResult.Criterion();
    c.category = EvaluationResult.MUST_HAVE;
    c.requirement = 'Apex';
    c.status = EvaluationResult.MET;
    c.maxPoints = 100;
    c.points = score;
    r.criteria.add(c);
    return r;
  }
}
