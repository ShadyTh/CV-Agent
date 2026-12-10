/**
 * The processing pipeline with a scripted LLM: file → text → extraction → verified card → saved records, plus
 * retries, failures and the finalizer.
 */
@IsTest
private class CvProcessingJobTest {
  private static final String TRANSCRIBE = 'CV_Transcribe_Document';
  private static final String EXTRACT = 'CV_Extract_Candidate_Card';

  @TestSetup
  static void setup() {
    insert TestDataFactory.opening('Senior Salesforce Developer');
  }

  @IsTest
  static void pdfIsTranscribedExtractedVerifiedAndSaved() {
    Candidate__c candidate = placeholder(
      'sara-haddad.pdf',
      Blob.valueOf('%PDF-1.4 fake')
    );
    MockLlmProvider llm = MockLlmProvider.install()
      .respond(
        TRANSCRIBE,
        CvAgentTestFixtures.text('sara-haddad') + '\n' + CvText.END_MARKER
      )
      .respond(EXTRACT, CvAgentTestFixtures.extractionJson('sara-haddad'));

    run(candidate, 1);

    Candidate__c saved = reload(candidate.Id);
    Assert.areEqual('Sara Haddad', saved.Name);
    Assert.areEqual('sara.haddad@example.com', saved.Email__c);
    Assert.areEqual('LLM Transcription', saved.Text_Source__c);
    Assert.areEqual(CvAgentTestFixtures.text('sara-haddad'), saved.CV_Text__c);
    Assert.areEqual(
      'Conflicting',
      saved.Experience_Status__c,
      'claims 8+ years'
    );
    Assert.isTrue(saved.Conflict_Count__c >= 1);
    Assert.areEqual('Bachelor', saved.Highest_Education_Level__c);
    Assert.isTrue(
      new Set<String>{ 'Ready', 'Needs Review' }
        .contains(saved.Processing_Status__c),
      saved.Processing_Status__c
    );
    Assert.isNotNull(saved.Processed_At__c);
    Assert.isTrue(saved.Top_Skills__c.contains('Apex'), saved.Top_Skills__c);
    CandidateCard card = CandidateCard.fromJson(saved.Card_JSON__c);
    Assert.areEqual('sara-haddad.pdf', card.provenance.fileName);
    Assert.areEqual(EXTRACT, card.provenance.promptTemplate);

    List<Candidate_Skill__c> skills = [
      SELECT
        Name,
        Evidence_Strength__c,
        Evidence_Verified__c,
        Line_Ref__c,
        Unique_Key__c
      FROM Candidate_Skill__c
      WHERE Candidate__c = :candidate.Id
    ];
    Assert.isFalse(skills.isEmpty());
    Set<String> keys = new Set<String>();
    for (Candidate_Skill__c skill : skills) {
      Assert.isTrue(keys.add(skill.Unique_Key__c), 'one row per skill');
      Assert.isNotNull(skill.Evidence_Strength__c);
    }

    // What was sent: the file by id, then the stored text with line numbers.
    Map<String, Object> fileInput = (Map<String, Object>) llm.requestsFor(
        TRANSCRIBE
      )[0]
      .inputs.get(CvTextExtractor.FILE_INPUT);
    Assert.areEqual(
      candidate.Source_Document_Id__c,
      String.valueOf(fileInput.get('id'))
    );
    String sent = (String) llm.requestsFor(EXTRACT)[0]
      .inputs.get(CandidateCardExtractor.TEXT_INPUT);
    Assert.isTrue(sent.startsWith('L1: Sara Haddad'), sent.left(40));
  }

  @IsTest
  static void docxIsParsedInApexWithoutTranscription() {
    Candidate__c candidate = placeholder(
      'daniel-okafor.docx',
      CvAgentTestFixtures.file('daniel-okafor.docx')
    );
    MockLlmProvider llm = MockLlmProvider.install()
      .respond(EXTRACT, CvAgentTestFixtures.extractionJson('daniel-okafor'));

    run(candidate, 1);

    Candidate__c saved = reload(candidate.Id);
    Assert.areEqual(0, llm.requestsFor(TRANSCRIBE).size());
    Assert.areEqual('Deterministic', saved.Text_Source__c);
    Assert.areEqual('Daniel Okafor', saved.Name);
    Assert.areEqual('daniel.okafor@example.com', saved.Email__c);
    Assert.isNull(saved.Phone__c, 'no phone in the CV');
    Assert.areEqual('Inferred', saved.Experience_Status__c, 'year-only dates');
    Assert.isNull(saved.Highest_Education_Level__c);
    // "Currently learning" skills stay on the card only
    Assert.areEqual(
      0,
      [
        SELECT COUNT()
        FROM Candidate_Skill__c
        WHERE Candidate__c = :candidate.Id AND Name = 'Lightning Web Components'
      ]
    );
  }

  @IsTest
  static void textFileIsReadAsIs() {
    Candidate__c candidate = placeholder(
      'hannah.txt',
      Blob.valueOf(CvAgentTestFixtures.text('hannah-schmidt'))
    );
    MockLlmProvider.install()
      .respond(EXTRACT, CvAgentTestFixtures.extractionJson('hannah-schmidt'));

    run(candidate, 1);

    Candidate__c saved = reload(candidate.Id);
    Assert.areEqual('Hannah Schmidt', saved.Name);
    Assert.areEqual('Deterministic', saved.Text_Source__c);
  }

  @IsTest
  static void suspiciousCvIsFlaggedForReview() {
    Candidate__c candidate = placeholder('laura.pdf', Blob.valueOf('%PDF'));
    MockLlmProvider.install()
      .respond(
        TRANSCRIBE,
        CvAgentTestFixtures.text('laura-bianchi') + '\n' + CvText.END_MARKER
      )
      .respond(EXTRACT, CvAgentTestFixtures.extractionJson('laura-bianchi'));

    run(candidate, 1);

    Candidate__c saved = reload(candidate.Id);
    Assert.isTrue(saved.Has_Suspicious_Content__c);
    Assert.areEqual('Needs Review', saved.Processing_Status__c);
    Assert.isNotNull(saved.Processing_Error__c, 'review reasons are shown');
  }

  @IsTest
  static void transcriptionWithoutEndMarkerIsFlaggedAsTruncated() {
    Candidate__c candidate = placeholder('sara.pdf', Blob.valueOf('%PDF'));
    MockLlmProvider.install()
      .respond(TRANSCRIBE, CvAgentTestFixtures.text('sara-haddad'))
      .respond(EXTRACT, CvAgentTestFixtures.extractionJson('sara-haddad'));

    run(candidate, 1);

    Candidate__c saved = reload(candidate.Id);
    Assert.areEqual('Needs Review', saved.Processing_Status__c);
    Assert.isTrue(
      CandidateCard.fromJson(saved.Card_JSON__c)
        .hasIssue(CandidateCard.ISSUE_TRUNCATED)
    );
  }

  @IsTest
  static void pdfWhosePagesCantBeSeenFailsWithoutExtraction() {
    Candidate__c candidate = placeholder('scan.pdf', Blob.valueOf('%PDF'));
    MockLlmProvider llm = MockLlmProvider.install()
      .respond(TRANSCRIBE, CvText.NO_CONTENT_MARKER);

    run(candidate, 1);

    Candidate__c saved = reload(candidate.Id);
    Assert.areEqual('Failed', saved.Processing_Status__c);
    Assert.isTrue(saved.Processing_Error__c.contains('could not be read'));
    Assert.areEqual(0, llm.requestsFor(EXTRACT).size());
  }

  @IsTest
  static void transcribedRecordDetailsAreNotTakenForTheCv() {
    Candidate__c candidate = placeholder('sara.pdf', Blob.valueOf('%PDF'));
    MockLlmProvider.install()
      .respond(
        TRANSCRIBE,
        'Title: sara\nId: ' +
          candidate.Source_Document_Id__c +
          '\nOwner: Test Recruiter\nShared with: Senior Salesforce Developer\nFile type: PDF, size 120 KB\n' +
          CvText.END_MARKER
      );

    run(candidate, 1);

    Assert.areEqual('Failed', reload(candidate.Id).Processing_Status__c);
  }

  @IsTest
  static void fileWithoutTextFails() {
    Candidate__c candidate = placeholder(
      'empty.txt',
      Blob.valueOf('\n\n  Hi \n')
    );
    MockLlmProvider.install();

    run(candidate, 1);

    Candidate__c saved = reload(candidate.Id);
    Assert.areEqual('Failed', saved.Processing_Status__c);
    Assert.isTrue(saved.Processing_Error__c.contains('No readable text'));
  }

  @IsTest
  static void unsupportedOrUnreadableFilesFail() {
    Candidate__c legacy = placeholder('old.doc', Blob.valueOf('legacy'));
    Candidate__c binary = placeholder(
      'binary.txt',
      EncodingUtil.convertFromHex('fffe00d8')
    );
    MockLlmProvider.install();

    run(legacy, 1);
    run(binary, 1);

    Assert.isTrue(
      reload(legacy.Id).Processing_Error__c.contains('PDF or DOCX')
    );
    Assert.isTrue(reload(binary.Id).Processing_Error__c.contains('UTF-8'));
  }

  @IsTest
  static void retryableFailureKeepsTheTextAndQueuesARetry() {
    Candidate__c candidate = placeholder('sara.pdf', Blob.valueOf('%PDF'));
    MockLlmProvider.install()
      .respond(
        TRANSCRIBE,
        CvAgentTestFixtures.text('sara-haddad') + '\n' + CvText.END_MARKER
      )
      .respond(EXTRACT, '{"fullName": {"value": "Sara"');

    run(candidate, 1);

    Candidate__c saved = reload(candidate.Id);
    Assert.areEqual('Processing', saved.Processing_Status__c);
    Assert.isNotNull(saved.CV_Text__c, 'text is saved before extraction');
    Assert.areEqual(1, Limits.getQueueableJobs(), 'retry queued');
  }

  @IsTest
  static void retryUsesTheSavedTextAndKeepsTheTruncationFlag() {
    Candidate__c candidate = placeholder('sara.pdf', Blob.valueOf('%PDF'));
    candidate.CV_Text__c = CvAgentTestFixtures.text('sara-haddad');
    candidate.Text_Source__c = 'LLM Transcription';
    candidate.Processing_Status__c = 'Processing';
    update candidate;
    MockLlmProvider llm = MockLlmProvider.install()
      .respond(EXTRACT, CvAgentTestFixtures.extractionJson('sara-haddad'));

    new CvProcessingJob(candidate.Id, 'corr-1', 2, true).execute(null);

    Assert.areEqual(0, llm.requestsFor(TRANSCRIBE).size());
    Candidate__c saved = reload(candidate.Id);
    Assert.isTrue(
      CandidateCard.fromJson(saved.Card_JSON__c)
        .hasIssue(CandidateCard.ISSUE_TRUNCATED)
    );
  }

  @IsTest
  static void lastAttemptFailsInsteadOfRetrying() {
    Candidate__c candidate = placeholder('sara.pdf', Blob.valueOf('%PDF'));
    MockLlmProvider.install()
      .fail(
        TRANSCRIBE,
        new LlmException('The AI service could not process the request.')
          .markRetryable()
      );

    run(candidate, CvAgentSettings.get().chainBudget);

    Candidate__c saved = reload(candidate.Id);
    Assert.areEqual('Failed', saved.Processing_Status__c);
    Assert.areEqual(
      'The AI service could not process the request.',
      saved.Processing_Error__c
    );
    Assert.areEqual(0, Limits.getQueueableJobs());
  }

  @IsTest
  static void unexpectedErrorsGetAGenericMessage() {
    Candidate__c candidate = placeholder('sara.pdf', Blob.valueOf('%PDF'));
    MockLlmProvider.install()
      .fail(TRANSCRIBE, new DmlException('internal detail'));

    run(candidate, 1);

    Candidate__c saved = reload(candidate.Id);
    Assert.areEqual('Failed', saved.Processing_Status__c);
    Assert.isFalse(saved.Processing_Error__c.contains('internal detail'));
  }

  @IsTest
  static void processedCandidatesAreLeftAlone() {
    Candidate__c candidate = placeholder('sara.pdf', Blob.valueOf('%PDF'));
    candidate.Processing_Status__c = 'Ready';
    update candidate;
    MockLlmProvider llm = MockLlmProvider.install();

    run(candidate, 1);

    Assert.areEqual(0, llm.requests.size());
    Assert.areEqual('Ready', reload(candidate.Id).Processing_Status__c);
  }

  @IsTest
  static void reprocessingReplacesSkillRows() {
    Candidate__c candidate = placeholder('sara.pdf', Blob.valueOf('%PDF'));
    MockLlmProvider.install()
      .respond(
        TRANSCRIBE,
        CvAgentTestFixtures.text('sara-haddad') + '\n' + CvText.END_MARKER
      )
      .respond(EXTRACT, CvAgentTestFixtures.extractionJson('sara-haddad'));
    run(candidate, 1);
    Integer first = [
      SELECT COUNT()
      FROM Candidate_Skill__c
      WHERE Candidate__c = :candidate.Id
    ];

    update new Candidate__c(Id = candidate.Id, Processing_Status__c = 'Queued');
    run(candidate, 1);

    Assert.areEqual(
      first,
      [
        SELECT COUNT()
        FROM Candidate_Skill__c
        WHERE Candidate__c = :candidate.Id
      ]
    );
  }

  @IsTest
  static void queuedJobRunsWithItsFinalizerAndLogs() {
    Candidate__c candidate = placeholder(
      'hannah.txt',
      Blob.valueOf(CvAgentTestFixtures.text('hannah-schmidt'))
    );
    MockLlmProvider.install()
      .respond(EXTRACT, CvAgentTestFixtures.extractionJson('hannah-schmidt'));

    Test.startTest();
    System.enqueueJob(new CvProcessingJob(candidate.Id, 'corr-queued'));
    Test.stopTest();
    Test.getEventBus().deliver();

    Assert.areEqual('Hannah Schmidt', reload(candidate.Id).Name);
    List<Agent_Audit_Log__c> logs = [
      SELECT Action__c, Outcome__c, Correlation_Id__c, Related_Record_Id__c
      FROM Agent_Audit_Log__c
    ];
    Assert.areEqual(1, logs.size());
    Assert.areEqual(CvProcessingJob.ACTION, logs[0].Action__c);
    Assert.areEqual('Success', logs[0].Outcome__c);
    Assert.areEqual('corr-queued', logs[0].Correlation_Id__c);
  }

  @IsTest
  static void finalizerMarksTheCandidateFailedAfterAnUnhandledError() {
    Candidate__c candidate = placeholder('sara.pdf', Blob.valueOf('%PDF'));

    new CvProcessingFinalizer(candidate.Id, 'corr-2')
      .execute(new FakeFinalizerContext(ParentJobResult.UNHANDLED_EXCEPTION));

    Candidate__c saved = reload(candidate.Id);
    Assert.areEqual('Failed', saved.Processing_Status__c);
    Assert.isTrue(saved.Processing_Error__c.contains('stopped unexpectedly'));
  }

  @IsTest
  static void finalizerDoesNothingAfterSuccess() {
    Candidate__c candidate = placeholder('sara.pdf', Blob.valueOf('%PDF'));

    new CvProcessingFinalizer(candidate.Id, 'corr-3')
      .execute(new FakeFinalizerContext(ParentJobResult.SUCCESS));

    Assert.areEqual('Queued', reload(candidate.Id).Processing_Status__c);
  }

  @IsTest
  static void invalidEmailIsNotSaved() {
    Candidate__c candidate = placeholder('sara.pdf', Blob.valueOf('%PDF'));
    CandidateCard card = new CandidateCard();
    card.person.email = new CandidateCard.Value();
    card.person.email.value = 'sara at example dot com';

    Candidate__c row = CandidateRepository.toRecord(candidate, card);

    Assert.isNull(row.Email__c);
    Assert.areEqual(
      candidate.Name,
      row.Name,
      'keeps the file name without a full name'
    );
  }

  // ---------------------------------------------------------------- helpers

  private static void run(Candidate__c candidate, Integer attempt) {
    new CvProcessingJob(candidate.Id, 'corr-1', attempt, false).execute(null);
  }

  private static Candidate__c placeholder(String fileName, Blob data) {
    Job_Opening__c opening = [SELECT Id FROM Job_Opening__c LIMIT 1];
    ContentVersion version = new ContentVersion(
      Title = fileName.substringBeforeLast('.'),
      PathOnClient = fileName,
      VersionData = data,
      FirstPublishLocationId = opening.Id
    );
    insert version;
    Id docId = [
      SELECT ContentDocumentId
      FROM ContentVersion
      WHERE Id = :version.Id
    ]
    .ContentDocumentId;
    Candidate__c candidate = new Candidate__c(
      Name = fileName,
      Job_Opening__c = opening.Id,
      Source_Document_Id__c = docId,
      Source_File_Name__c = fileName,
      Source_File_Type__c = fileName.substringAfterLast('.').toUpperCase(),
      Processing_Status__c = 'Queued',
      Dedupe_Key__c = opening.Id + '|' + fileName
    );
    insert candidate;
    return candidate;
  }

  private static Candidate__c reload(Id candidateId) {
    return [
      SELECT
        Name,
        Email__c,
        Phone__c,
        CV_Text__c,
        Text_Source__c,
        Card_JSON__c,
        Experience_Status__c,
        Conflict_Count__c,
        Highest_Education_Level__c,
        Processing_Status__c,
        Processing_Error__c,
        Processed_At__c,
        Top_Skills__c,
        Has_Suspicious_Content__c
      FROM Candidate__c
      WHERE Id = :candidateId
    ];
  }

  private class FakeFinalizerContext implements FinalizerContext {
    private final ParentJobResult result;

    FakeFinalizerContext(ParentJobResult result) {
      this.result = result;
    }

    public Id getAsyncApexJobId() {
      return null;
    }

    public Exception getException() {
      return result == ParentJobResult.SUCCESS
        ? null
        : new DmlException('simulated unhandled error');
    }

    public String getRequestId() {
      return 'request-1';
    }

    public ParentJobResult getResult() {
      return result;
    }
  }
}
