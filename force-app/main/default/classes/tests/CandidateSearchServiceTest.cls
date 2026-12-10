@IsTest
private class CandidateSearchServiceTest {
  private static final String OPENING = 'Senior Salesforce Developer';

  @TestSetup
  static void setup() {
    Job_Opening__c opening = CvAgentTestFixtures.openingRecord(OPENING);
    insert opening;
    CvAgentTestFixtures.insertCandidates(
      opening.Id,
      CvAgentTestFixtures.CV_KEYS
    );
    insert new Candidate__c(
      Name = 'Still Processing',
      Job_Opening__c = opening.Id,
      Processing_Status__c = 'Processing',
      Dedupe_Key__c = opening.Id + '|pending'
    );
  }

  private static Job_Opening__c opening() {
    return RecordResolver.opening(OPENING);
  }

  private static List<String> names(CandidateSearchService.Result result) {
    List<String> names = new List<String>();
    for (CandidateSearchService.Match m : result.matches) {
      names.add(m.candidate.Name);
    }
    return names;
  }

  @IsTest
  static void skillsMatchThroughAliasesAndImplicationsAndAllMustMatch() {
    System.runAs(TestDataFactory.recruiter()) {
      CandidateSearchService.Filters filters = new CandidateSearchService.Filters();
      filters.opening = opening();
      filters.skills = new List<String>{ 'Apex', 'CI/CD' };
      CandidateSearchService.Result result = new CandidateSearchService()
        .find(filters);

      Assert.areEqual(new List<String>{ 'Sara Haddad' }, names(result));
      String evidence = String.join(result.matches[0].evidence, '\n');
      Assert.isTrue(
        evidence.contains('Apex: shown in a role (line '),
        evidence
      );
      Assert.isTrue(
        evidence.contains('CI/CD: shown in a role, as GitHub Actions (line '),
        evidence
      );
      Assert.isTrue(
        result.summary.startsWith(
          'Found 1 candidate matching skills Apex, CI/CD'
        ),
        result.summary
      );
      Assert.isTrue(
        result.summary.contains(
          '1 CV of this opening is still being processed'
        ),
        result.summary
      );
      Assert.isTrue(result.summary.contains('not ranked'), result.summary);
      Assert.areEqual(1, result.pending);
    }
  }

  @IsTest
  static void yearsAndEducationFilterOnComputedFields() {
    System.runAs(TestDataFactory.recruiter()) {
      CandidateSearchService.Filters filters = new CandidateSearchService.Filters();
      filters.minYears = 9;
      CandidateSearchService.Result result = new CandidateSearchService()
        .find(filters);
      Assert.areEqual(
        new List<String>{ 'Hannah Schmidt', 'Mei Lin Chen' },
        names(result),
        'Alphabetical; computed totals are about 9.6 and 11.3 years'
      );

      filters = new CandidateSearchService.Filters();
      filters.educationLevel = 'master';
      result = new CandidateSearchService().find(filters);
      Assert.isTrue(names(result).contains('Hannah Schmidt'), result.summary);
      Assert.isFalse(
        names(result).contains('Sara Haddad'),
        'A Bachelor is below a Master'
      );
      Assert.isTrue(
        result.summary.contains('education Master or higher'),
        result.summary
      );
    }
  }

  @IsTest
  static void keywordsFindOtherWordFormsWithTheirLines() {
    System.runAs(TestDataFactory.recruiter()) {
      CandidateSearchService.Filters filters = new CandidateSearchService.Filters();
      filters.keywords = new List<String>{ 'mentoring' };
      CandidateSearchService.Result result = new CandidateSearchService()
        .find(filters);
      Assert.isTrue(names(result).contains('Sara Haddad'), result.summary);
      Assert.isTrue(
        result.summary.contains(
          '"mentoring": line 20 "Mentored 3 junior developers'
        ),
        result.summary
      );
    }
  }

  @IsTest
  static void noMatchesExplainWhyAndHowToWiden() {
    System.runAs(TestDataFactory.recruiter()) {
      CandidateSearchService.Filters filters = new CandidateSearchService.Filters();
      filters.opening = opening();
      filters.skills = new List<String>{ 'COBOL' };
      CandidateSearchService.Result result = new CandidateSearchService()
        .find(filters);
      Assert.isTrue(result.matches.isEmpty());
      Assert.isTrue(
        result.summary.startsWith(
          'No candidates match skills COBOL (opening Senior Salesforce Developer).'
        ),
        result.summary
      );
      Assert.isTrue(
        result.summary.contains('search the CV text with keywords'),
        result.summary
      );
    }
  }

  @IsTest
  static void invalidFiltersAreRejectedWithAReason() {
    CandidateSearchService service = new CandidateSearchService();
    CandidateSearchService.Filters empty = new CandidateSearchService.Filters();
    CandidateSearchService.Filters years = new CandidateSearchService.Filters();
    years.minYears = 80;
    CandidateSearchService.Filters education = new CandidateSearchService.Filters();
    education.educationLevel = 'Wizardry';
    CandidateSearchService.Filters shortWord = new CandidateSearchService.Filters();
    shortWord.keywords = new List<String>{ 'a' };
    Map<String, CandidateSearchService.Filters> cases = new Map<String, CandidateSearchService.Filters>{
      'Say what to search for' => empty,
      'between 0 and 50' => years,
      'Education level must be one of' => education,
      'at least two characters' => shortWord
    };
    for (String expected : cases.keySet()) {
      try {
        service.find(cases.get(expected));
        Assert.fail('Expected: ' + expected);
      } catch (CvValidationException e) {
        Assert.isTrue(e.getMessage().contains(expected), e.getMessage());
      }
    }
  }

  @IsTest
  static void largePoolsAreNarrowedWithTheSearchIndex() {
    Id openingId = [SELECT Id FROM Job_Opening__c LIMIT 1].Id;
    List<Candidate__c> extra = new List<Candidate__c>();
    for (Integer i = 0; i < CandidateSearchService.SCAN_LIMIT; i++) {
      Candidate__c c = TestDataFactory.candidate(openingId, 'Filler ' + i);
      c.CV_Text__c = 'Filler CV ' + i;
      extra.add(c);
    }
    insert extra;
    Candidate__c sara = [
      SELECT Id
      FROM Candidate__c
      WHERE Name = 'Sara Haddad'
    ];
    Test.setFixedSearchResults(new List<Id>{ sara.Id });
    System.runAs(TestDataFactory.recruiter()) {
      CandidateSearchService.Filters filters = new CandidateSearchService.Filters();
      filters.keywords = new List<String>{ 'pairing sessions' };
      CandidateSearchService.Result result = new CandidateSearchService()
        .find(filters);
      Assert.areEqual(new List<String>{ 'Sara Haddad' }, names(result));
    }
  }

  @IsTest
  static void keywordPatternsCoverWordFormsButNotOtherWords() {
    Pattern mentoring = CandidateSearchService.keywordPattern('mentoring');
    for (
      String text : new List<String>{
        'Mentored 3 juniors',
        'a mentor',
        'mentorship program',
        'Mentoring'
      }
    ) {
      Assert.isTrue(mentoring.matcher(text).find(), text);
    }
    Assert.isFalse(mentoring.matcher('Mentorlab Inc').find());
    Pattern sales = CandidateSearchService.keywordPattern('sales');
    Assert.isTrue(sales.matcher('B2B sales').find());
    Assert.isFalse(
      sales.matcher('Salesforce').find(),
      'A word form, not a longer word'
    );
    Pattern phrase = CandidateSearchService.keywordPattern('code review');
    Assert.isTrue(phrase.matcher('Led code reviews').find());
    Pattern acronym = CandidateSearchService.keywordPattern('SOQL');
    Assert.isFalse(
      acronym.matcher('soql').find(),
      'Acronyms are matched exactly'
    );
  }

  @IsTest
  static void cardShowsTheDigestAndTheEvaluationFromAComparison() {
    Candidate__c sara = [
      SELECT Id
      FROM Candidate__c
      WHERE Name = 'Sara Haddad'
    ];
    insert new Candidate_Evaluation__c(
      Candidate__c = sara.Id,
      Comparison_Id__c = 'cmp-1',
      Role_Title__c = OPENING,
      Rank__c = 1,
      Compared_Count__c = 5,
      Rubric_Version__c = 'R-test',
      Explanation__c = 'score 85/100, Strong',
      Strengths__c = '- Must-haves shown in a role'
    );
    System.runAs(TestDataFactory.recruiter()) {
      Candidate__c candidate = RecordResolver.candidates('Sara', null)[0];
      String card = new CandidateSearchService().card(candidate, 'cmp-1');
      Assert.isTrue(
        card.startsWith('Sara Haddad (applied to Senior Salesforce Developer)'),
        card
      );
      Assert.isTrue(
        card.contains(
          'Evaluation for Senior Salesforce Developer (rank 1 of 5, rubric R-test):\nscore 85/100, Strong'
        ),
        card
      );
      Assert.isTrue(
        card.contains('Strengths:\n- Must-haves shown in a role'),
        card
      );
      Assert.isTrue(
        new CandidateSearchService()
          .card(candidate, null)
          .endsWith(
            'Not evaluated here: a score, strengths and concerns come from evaluating Sara Haddad for a role.'
          )
      );
      Assert.isTrue(
        new CandidateSearchService()
          .card(candidate, 'other')
          .endsWith(
            'Sara Haddad was not part of the latest evaluation, so there is no score, strengths or concerns for them yet: evaluate them for the role first.'
          )
      );
    }
  }

  @IsTest
  static void candidatesWithoutACardReportTheirStatus() {
    System.runAs(TestDataFactory.recruiter()) {
      Candidate__c pending = RecordResolver.candidates(
        'Still Processing',
        null
      )[0];
      Assert.areEqual(
        'Still Processing\'s CV is still being processed (Processing). Ask again in a minute.',
        new CandidateSearchService().card(pending, null)
      );
    }
    Candidate__c failed = new Candidate__c(
      Name = 'Broken File',
      Processing_Status__c = 'Failed',
      Processing_Error__c = 'No readable text was found.'
    );
    Assert.areEqual(
      'Broken File: no Candidate Card (status Failed). No readable text was found. The owner can process the CV again from the opening\'s page.',
      CandidateSearchService.notReady(failed)
    );
  }
}
