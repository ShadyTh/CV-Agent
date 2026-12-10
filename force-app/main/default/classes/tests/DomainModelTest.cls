/**
 * Education ladder, role criteria and LLM output parsing.
 */
@IsTest
private class DomainModelTest {
  @IsTest
  static void degreesMapToTheLadder() {
    Map<String, String> cases = new Map<String, String>{
      'PhD in Physics' => 'Doctorate',
      'MSc Information Systems' => 'Master',
      'MBA' => 'Master',
      'M.Sc. after a BSc' => 'Master',
      'BSc Computer Science' => 'Bachelor',
      'B.A. Media Management' => 'Bachelor',
      'BEng Computer Engineering' => 'Bachelor',
      'Associate of Science' => 'Associate',
      'High School Diploma' => 'High School',
      'Diplom-Informatiker' => null,
      'Salesforce Certified Administrator' => null,
      '' => null
    };
    for (String degree : cases.keySet()) {
      Assert.areEqual(
        cases.get(degree),
        EducationLevels.fromDegree(degree),
        degree
      );
    }
    Assert.areEqual(3, EducationLevels.rank('Bachelor'));
    Assert.areEqual(0, EducationLevels.rank(null));
    Assert.areEqual('Master', EducationLevels.normalize(' master '));
    Assert.isNull(EducationLevels.normalize('Diploma'));
    Assert.isNull(EducationLevels.normalize(null));
  }

  @IsTest
  static void yearsAreStrippedFromEducation() {
    Assert.areEqual(
      'University of Amsterdam',
      EducationLevels.withoutYears('University of Amsterdam, 2016 – 2020')
    );
    Assert.areEqual(
      'BSc Computing',
      EducationLevels.withoutYears('BSc Computing (2019)')
    );
    Assert.areEqual('MBA', EducationLevels.withoutYears('MBA 2021 - present'));
    Assert.isNull(EducationLevels.withoutYears(null));
  }

  @IsTest
  static void criteriaListsAreParsed() {
    Assert.areEqual(
      new List<String>{ 'Apex', 'LWC', 'SOQL', 'CI/CD' },
      RoleCriteria.parseList('- Apex\n• LWC; SOQL, soql\n\n* CI/CD')
    );
    Assert.isTrue(RoleCriteria.parseList(null).isEmpty());
    List<String> many = new List<String>();
    for (Integer i = 0; i < 30; i++) {
      many.add('Skill ' + i);
    }
    Assert.areEqual(20, RoleCriteria.parseList(String.join(many, ',')).size());
  }

  @IsTest
  static void criteriaComeFromAnOpening() {
    Job_Opening__c opening = TestDataFactory.opening('Senior Developer');

    RoleCriteria criteria = RoleCriteria.fromOpening(opening);
    criteria.validate();

    Assert.areEqual('Senior Developer', criteria.roleTitle);
    Assert.areEqual(
      new List<String>{ 'Apex', 'Lightning Web Components' },
      criteria.mustHaves
    );
    Assert.isTrue(criteria.hasMinYears());
    Assert.isTrue(criteria.toJson().contains('"educationLevel":"Bachelor"'));
  }

  @IsTest
  static void invalidCriteriaAreRejected() {
    RoleCriteria years = new RoleCriteria();
    years.minYears = 60;
    RoleCriteria education = new RoleCriteria();
    education.educationLevel = 'Diploma';
    for (
      RoleCriteria criteria : new List<RoleCriteria>{
        new RoleCriteria(),
        years,
        education
      }
    ) {
      try {
        criteria.validate();
        Assert.fail('Expected a validation error');
      } catch (CvValidationException e) {
        Assert.isNotNull(e.getMessage());
      }
    }
    RoleCriteria lowerCase = new RoleCriteria();
    lowerCase.educationLevel = 'master';
    lowerCase.validate();
    Assert.areEqual('Master', lowerCase.educationLevel);
    Assert.isFalse(lowerCase.hasMinYears());
  }

  @IsTest
  static void extractionJsonIsParsedStrictly() {
    CvExtraction extraction = CvExtraction.parse(
      '{"fullName":{"value":"A","line":1},"skills":[{"name":"Apex","context":"ROLE","line":2}],"complete":true}'
    );
    Assert.areEqual('A', extraction.fullName.value);
    Assert.areEqual('Apex', extraction.skills[0].name);
    Assert.isTrue(extraction.complete);

    for (
      String bad : new List<String>{
        '{"fullName": ',
        '{"skills": "Apex"}',
        'null'
      }
    ) {
      try {
        CvExtraction.parse(bad);
        Assert.fail('Expected a parse error for ' + bad);
      } catch (CvAgentException e) {
        Assert.isTrue(
          e.getMessage().startsWith('The CV extraction'),
          e.getMessage()
        );
      }
    }
  }

  @IsTest
  static void evaluationResultSumsByCategory() {
    EvaluationResult result = new EvaluationResult();
    for (Decimal points : new List<Decimal>{ 10, 2.5 }) {
      EvaluationResult.Criterion c = new EvaluationResult.Criterion();
      c.category = EvaluationResult.MUST_HAVE;
      c.status = points == 10 ? EvaluationResult.MET : EvaluationResult.PARTIAL;
      c.points = points;
      c.maxPoints = 10;
      result.criteria.add(c);
    }

    Assert.isTrue(result.pointsFor(EvaluationResult.MUST_HAVE) == 12.5);
    Assert.isTrue(result.maxPointsFor(EvaluationResult.MUST_HAVE) == 20);
    Assert.isTrue(result.pointsFor(EvaluationResult.EDUCATION) == 0);
    Assert.areEqual(
      1,
      result.criteriaWith(EvaluationResult.MUST_HAVE, EvaluationResult.MET)
        .size()
    );
    Assert.areEqual(
      2,
      result.criteriaWith(EvaluationResult.MUST_HAVE, null).size()
    );
  }
}
