/**
 * The invocable actions the agent calls: thin wrappers, so these tests cover the contract (inputs parsed, summary
 * returned, errors returned as messages, requests capped, each call logged) and leave the logic to the service tests.
 */
@IsTest
private class AgentActionsTest {
  private static final String DEVELOPER = 'Senior Salesforce Developer';
  private static final String COMMERCE = 'B2C Commerce Developer';

  @TestSetup
  static void setup() {
    Job_Opening__c developer = CvAgentTestFixtures.openingRecord(DEVELOPER);
    insert new List<Job_Opening__c>{
      developer,
      CvAgentTestFixtures.openingRecord(COMMERCE)
    };
    CvAgentTestFixtures.insertCandidates(
      developer.Id,
      new List<String>{ 'sara-haddad', 'mei-lin-chen', 'daniel-okafor' }
    );
  }

  @IsTest
  static void evaluateThenBookmarkThroughTheActions() {
    System.runAs(TestDataFactory.recruiter()) {
      EvaluateCandidatesAction.Request evaluate = new EvaluateCandidatesAction.Request();
      evaluate.opening = 'senior salesforce';
      EvaluateCandidatesAction.Response ranking = EvaluateCandidatesAction.run(
        new List<EvaluateCandidatesAction.Request>{ evaluate }
      )[0];
      Assert.isTrue(
        ranking.summary.startsWith(
          'Ranking for Senior Salesforce Developer (3 candidates'
        ),
        ranking.summary
      );
      Assert.isNotNull(ranking.comparisonId);

      BookmarkCandidateAction.Request bookmark = new BookmarkCandidateAction.Request();
      bookmark.comparisonId = ranking.comparisonId;
      bookmark.candidate = 'Sara';
      bookmark.notes = 'Shortlist for the tech interview.';
      BookmarkCandidateAction.Response saved = BookmarkCandidateAction.run(
        new List<BookmarkCandidateAction.Request>{ bookmark }
      )[0];
      Assert.isTrue(
        saved.summary.startsWith('Bookmarked Sara Haddad'),
        saved.summary
      );
      Assert.areEqual(
        saved.bookmarkId,
        [
          SELECT Id
          FROM Candidate_Bookmark__c
          WHERE Comparison_Id__c = :ranking.comparisonId
        ]
        .Id
      );

      GetCandidateCardAction.Request card = new GetCandidateCardAction.Request();
      card.candidate = 'Sara';
      card.comparisonId = ranking.comparisonId;
      GetCandidateCardAction.Response shown = GetCandidateCardAction.run(
        new List<GetCandidateCardAction.Request>{ card }
      )[0];
      Assert.isTrue(
        shown.summary.contains(
          'Evaluation for Senior Salesforce Developer (rank 1 of 3'
        ),
        shown.summary
      );
    }
    // Logs are flushed by each action; the buffer is empty afterwards and the events were published.
    Assert.isTrue(AuditLogger.buffer.isEmpty());
  }

  @IsTest
  static void evaluateAcceptsCriteriaTypedInTheConversation() {
    System.runAs(TestDataFactory.recruiter()) {
      EvaluateCandidatesAction.Request request = new EvaluateCandidatesAction.Request();
      request.candidates = 'Sara, Mei, Daniel';
      request.roleTitle = 'Platform Engineer';
      request.mustHaveSkills = 'Apex; SOQL';
      request.minYears = '5+ years';
      request.educationLevel = 'bachelor';
      EvaluateCandidatesAction.Response response = EvaluateCandidatesAction.run(
        new List<EvaluateCandidatesAction.Request>{ request }
      )[0];
      Assert.isTrue(
        response.summary.startsWith(
          'Ranking for Platform Engineer (3 candidates'
        ),
        response.summary
      );

      request.minYears = 'many';
      response = EvaluateCandidatesAction.run(
        new List<EvaluateCandidatesAction.Request>{ request }
      )[0];
      Assert.areEqual(
        'Minimum years must be a number, for example 5.',
        response.summary
      );
      Assert.isNull(response.comparisonId);
    }
  }

  @IsTest
  static void findCandidatesReturnsMatchesAndTheirIds() {
    System.runAs(TestDataFactory.recruiter()) {
      FindCandidatesAction.Request request = new FindCandidatesAction.Request();
      request.opening = DEVELOPER;
      request.skills = 'Apex, CI/CD';
      request.minYears = '5';
      request.educationLevel = 'Bachelor';
      request.keywords = 'pairing';
      FindCandidatesAction.Response response = FindCandidatesAction.run(
        new List<FindCandidatesAction.Request>{ request }
      )[0];
      Assert.isTrue(
        response.summary.startsWith('Found 1 candidate'),
        response.summary
      );
      Assert.areEqual(
        String.valueOf(
          [SELECT Id FROM Candidate__c WHERE Name = 'Sara Haddad'].Id
        ),
        response.candidateIds
      );
    }
  }

  @IsTest
  static void answerQuestionCoversTheOpeningWhenNoNamesAreGiven() {
    MockLlmProvider llm = MockLlmProvider.install()
      .respond(
        'CV_Answer_Question',
        '{"declined":false,"overall":"","candidates":[{"id":"C2","status":"STATED","answer":"Led a team of 8.","evidence":[{"line":33,"quote":"Led a team of 8"}]}],"complete":true}'
      );
    System.runAs(TestDataFactory.recruiter()) {
      AnswerCandidateQuestionAction.Request request = new AnswerCandidateQuestionAction.Request();
      request.opening = DEVELOPER;
      request.question = 'Who has led a team?';
      AnswerCandidateQuestionAction.Response response = AnswerCandidateQuestionAction.run(
        new List<AnswerCandidateQuestionAction.Request>{ request }
      )[0];
      Assert.isTrue(
        response.summary.contains('- Mei Lin Chen: Led a team of 8. [line 33'),
        response.summary
      );
      Assert.areEqual(3, response.candidateIds.split(',').size());
    }
    String context = (String) llm.requests[0]
      .inputs.get(GroundedAnswerService.CANDIDATES_INPUT);
    Assert.isTrue(
      context.contains('<<CANDIDATE C3>>'),
      'All three candidates of the opening'
    );
  }

  @IsTest
  static void failuresComeBackAsMessagesAndAreLogged() {
    MockLlmProvider.install()
      .fail(
        'CV_Answer_Question',
        new LlmException('The AI service could not process the request.')
          .markRetryable()
      );
    System.runAs(TestDataFactory.recruiter()) {
      AnswerCandidateQuestionAction.Request request = new AnswerCandidateQuestionAction.Request();
      request.candidates = 'Sara';
      request.question = 'Who knows Apex?';
      Assert.areEqual(
        'The AI service could not process the request. Try again in a moment.',
        AnswerCandidateQuestionAction.run(
            new List<AnswerCandidateQuestionAction.Request>{ request }
          )[0]
          .summary
      );

      MockLlmProvider.install()
        .fail('CV_Answer_Question', new DmlException('boom'));
      Assert.areEqual(
        AgentActionSupport.GENERIC_ERROR,
        AnswerCandidateQuestionAction.run(
            new List<AnswerCandidateQuestionAction.Request>{ request }
          )[0]
          .summary,
        'Unexpected errors never leak details'
      );

      request.candidates = null;
      Assert.areEqual(
        'Which candidates, or which job opening, is the question about?',
        AnswerCandidateQuestionAction.run(
            new List<AnswerCandidateQuestionAction.Request>{ request }
          )[0]
          .summary
      );

      GetCandidateCardAction.Request card = new GetCandidateCardAction.Request();
      card.candidate = 'Nobody Known';
      Assert.areEqual(
        'No candidate found for "Nobody Known".',
        GetCandidateCardAction.run(
            new List<GetCandidateCardAction.Request>{ card }
          )[0]
          .summary
      );
      card.candidate = 'Sara, Mei';
      Assert.areEqual(
        'Ask about one candidate at a time.',
        GetCandidateCardAction.run(
            new List<GetCandidateCardAction.Request>{ card }
          )[0]
          .summary
      );

      BookmarkCandidateAction.Request bookmark = new BookmarkCandidateAction.Request();
      bookmark.candidate = 'Sara';
      Assert.isTrue(
        BookmarkCandidateAction.run(
            new List<BookmarkCandidateAction.Request>{ bookmark }
          )[0]
          .summary.startsWith('Evaluate the candidates first')
      );
    }
  }

  @IsTest
  static void moreRequestsThanTheCapAreAnsweredWithAMessage() {
    System.runAs(TestDataFactory.recruiter()) {
      List<CheckIngestionStatusAction.Request> requests = new List<CheckIngestionStatusAction.Request>();
      for (Integer i = 0; i <= AgentActionSupport.MAX_REQUESTS; i++) {
        CheckIngestionStatusAction.Request request = new CheckIngestionStatusAction.Request();
        request.opening = DEVELOPER;
        requests.add(request);
      }
      Test.startTest();
      List<CheckIngestionStatusAction.Response> responses = CheckIngestionStatusAction.run(
        requests
      );
      Test.stopTest();
      Assert.areEqual(requests.size(), responses.size());
      for (Integer i = 0; i < AgentActionSupport.MAX_REQUESTS; i++) {
        Assert.isTrue(
          responses[i]
            .summary.startsWith('CVs for Senior Salesforce Developer: '),
          responses[i].summary
        );
        Assert.isTrue(
          responses[i]
            .summary.contains(
              'Sara Haddad (Senior Salesforce Developer, sara-haddad.pdf)'
            ),
          responses[i].summary
        );
      }
      Assert.areEqual(
        AgentActionSupport.TOO_MANY_REQUESTS,
        responses[AgentActionSupport.MAX_REQUESTS].summary
      );
    }
    Assert.areEqual(
      AgentActionSupport.MAX_REQUESTS,
      [
        SELECT COUNT()
        FROM Agent_Audit_Log__c
        WHERE Action__c = 'CheckIngestionStatus'
      ],
      'One audit entry per handled request'
    );
  }

  @IsTest
  static void statusListsWhatIsPendingOrFailedWithReasons() {
    Id openingId = [SELECT Id FROM Job_Opening__c WHERE Name = :DEVELOPER].Id;
    Candidate__c failed = TestDataFactory.candidate(openingId, 'Broken File');
    failed.Processing_Status__c = 'Failed';
    failed.Processing_Error__c = 'No readable text was found.';
    Candidate__c queued = TestDataFactory.candidate(
      openingId,
      'Waiting Person'
    );
    queued.Processing_Status__c = 'Queued';
    insert new List<Candidate__c>{ failed, queued };
    System.runAs(TestDataFactory.recruiter()) {
      CheckIngestionStatusAction.Request request = new CheckIngestionStatusAction.Request();
      request.opening = DEVELOPER;
      String text = CheckIngestionStatusAction.run(
          new List<CheckIngestionStatusAction.Request>{ request }
        )[0]
        .summary;
      Assert.isTrue(
        text.startsWith('CVs for Senior Salesforce Developer: '),
        text
      );
      Assert.isTrue(text.contains(' 1 failed, 1 queued.'), text);
      Assert.isTrue(
        text.contains('Processing takes about a minute per CV.'),
        text
      );
      Assert.isTrue(
        text.contains(
          'Failed:\n- Broken File (Senior Salesforce Developer): No readable text was found.'
        ),
        text
      );

      request.opening = null;
      request.candidates = 'Waiting Person';
      text = CheckIngestionStatusAction.run(
          new List<CheckIngestionStatusAction.Request>{ request }
        )[0]
        .summary;
      Assert.isTrue(text.startsWith('CV processing: 1 queued.'), text);

      request.candidates = null;
      Assert.areEqual(
        'Which job opening, or which candidates, should I check?',
        CheckIngestionStatusAction.run(
            new List<CheckIngestionStatusAction.Request>{ request }
          )[0]
          .summary
      );
    }
  }

  @IsTest
  static void ingestReportsWhenThereIsNothingNewToProcess() {
    System.runAs(TestDataFactory.recruiter()) {
      IngestCvsAction.Request request = new IngestCvsAction.Request();
      request.opening = DEVELOPER;
      IngestCvsAction.Response response = IngestCvsAction.run(
        new List<IngestCvsAction.Request>{ request }
      )[0];
      Assert.areEqual(
        'No new CV files are attached to Senior Salesforce Developer. Upload them on the opening\'s page (CV Intake), then ask again.',
        response.summary
      );
      Assert.isNull(response.candidateIds);
      request.opening = null;
      Assert.areEqual(
        'Which job opening are the CVs for?',
        IngestCvsAction.run(new List<IngestCvsAction.Request>{ request })[0]
          .summary
      );
    }
  }

  @IsTest
  static void ingestSummarizesEachFileOutcome() {
    Job_Opening__c opening = new Job_Opening__c(Name = DEVELOPER);
    List<CvIngestionService.FileResult> results = (List<CvIngestionService.FileResult>) JSON.deserialize(
      '[{"fileName":"a.pdf","outcome":"QUEUED"},{"fileName":"b.pdf","outcome":"DUPLICATE"},' +
      '{"fileName":"c.doc","outcome":"REJECTED_UNSUPPORTED_FORMAT","message":"Save it as PDF or DOCX."}]',
      List<CvIngestionService.FileResult>.class
    );
    Assert.areEqual(
      'Started processing 1 CV for Senior Salesforce Developer: a.pdf. Each takes about a minute; ask me for the status.\n' +
        'Already processed for this opening (same file): b.pdf.\n' +
        'Not processed:\n- c.doc: Save it as PDF or DOCX.',
      IngestCvsAction.summarize(opening, results)
    );
  }

  @IsTest
  static void namedCandidatesAreFoundWhicheverOpeningTheAgentPasses() {
    System.runAs(TestDataFactory.recruiter()) {
      GetCandidateCardAction.Request card = new GetCandidateCardAction.Request();
      card.candidate = 'Sara';
      card.opening = COMMERCE; // the role being discussed; Sara applied to the developer opening
      String shown = GetCandidateCardAction.run(
          new List<GetCandidateCardAction.Request>{ card }
        )[0]
        .summary;
      Assert.isTrue(
        shown.startsWith(
          'Sara Haddad (applied to Senior Salesforce Developer)'
        ),
        shown
      );

      AnswerCandidateQuestionAction.Request question = new AnswerCandidateQuestionAction.Request();
      question.question = 'How old is Sara?';
      question.candidates = 'Sara';
      question.opening = COMMERCE;
      Assert.areEqual(
        GroundedAnswerService.DECLINED_MESSAGE,
        AnswerCandidateQuestionAction.run(
            new List<AnswerCandidateQuestionAction.Request>{ question }
          )[0]
          .summary,
        'Resolved Sara, then declined before any model call'
      );
    }
  }
}
