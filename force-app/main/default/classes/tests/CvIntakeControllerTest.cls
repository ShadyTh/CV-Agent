/**
 * Intake as a recruiter (CV_Agent_Recruiter on a Standard User): checks, outcomes per file, duplicates,
 * fan-out to one job per CV, status polling and reprocessing.
 */
@IsTest
private class CvIntakeControllerTest {
  private static final String TRANSCRIBE = 'CV_Transcribe_Document';
  private static final String EXTRACT = 'CV_Extract_Candidate_Card';

  @IsTest
  static void uploadsAreQueuedDuplicatesAndLegacyWordRejected() {
    User recruiter = TestDataFactory.recruiter();
    System.runAs(recruiter) {
      Job_Opening__c opening = opening();
      Blob pdf = Blob.valueOf('%PDF-1.4 sara');
      List<String> ids = new List<String>{
        upload(opening.Id, 'sara-haddad.pdf', pdf),
        upload(opening.Id, 'sara-copy.pdf', pdf),
        upload(opening.Id, 'daniel-okafor.doc', Blob.valueOf('legacy')),
        upload(
          opening.Id,
          'hannah.txt',
          Blob.valueOf(CvAgentTestFixtures.text('hannah-schmidt'))
        )
      };
      MockLlmProvider.install()
        .respond(
          TRANSCRIBE,
          CvAgentTestFixtures.text('sara-haddad') + '\n' + CvText.END_MARKER
        )
        .respond(EXTRACT, CvAgentTestFixtures.extractionJson('sara-haddad'));

      Test.startTest();
      List<CvIngestionService.FileResult> results = CvIntakeController.startIngestion(
        opening.Id,
        ids
      );
      Assert.areEqual(2, Limits.getQueueableJobs(), 'one job per new CV');
      Test.stopTest();

      Assert.areEqual(4, results.size());
      Assert.areEqual(CvIngestionService.QUEUED, results[0].outcome);
      Assert.areEqual('sara-haddad.pdf', results[0].fileName);
      Assert.areEqual(CvIngestionService.DUPLICATE, results[1].outcome);
      Assert.areEqual(
        results[0].candidateId,
        results[1].candidateId,
        'points at the existing candidate'
      );
      Assert.areEqual(
        CvIngestionService.REJECTED_UNSUPPORTED_FORMAT,
        results[2].outcome
      );
      Assert.isTrue(results[2].message.contains('convert'), results[2].message);
      Assert.areEqual(CvIngestionService.QUEUED, results[3].outcome);

      List<CvIntakeController.CandidateStatus> statuses = CvIntakeController.getStatuses(
        opening.Id
      );
      Assert.areEqual(
        2,
        statuses.size(),
        'no candidate for the duplicate or the .doc'
      );
      for (CvIntakeController.CandidateStatus status : statuses) {
        Assert.isTrue(
          new Set<String>{ 'Ready', 'Needs Review' }.contains(status.status),
          status.fileName + ': ' + status.status + ' ' + status.message
        );
        Assert.isTrue(status.canRetry, 'the owner can process again');
      }
      Candidate__c sara = [
        SELECT Name, Source_File_Type__c, Dedupe_Key__c, OwnerId
        FROM Candidate__c
        WHERE Id = :results[0].candidateId
      ];
      Assert.areEqual('Sara Haddad', sara.Name);
      Assert.areEqual('PDF', sara.Source_File_Type__c);
      Assert.isTrue(sara.Dedupe_Key__c.startsWith(String.valueOf(opening.Id)));
      Assert.areEqual(recruiter.Id, sara.OwnerId);
    }
  }

  @IsTest
  static void filesNotAttachedToTheOpeningAreRejected() {
    System.runAs(TestDataFactory.recruiter()) {
      Job_Opening__c opening = opening();
      Job_Opening__c other = opening();
      String elsewhere = upload(other.Id, 'cv.pdf', Blob.valueOf('%PDF'));
      String personal = upload(null, 'mine.pdf', Blob.valueOf('%PDF other'));

      List<CvIngestionService.FileResult> results = CvIntakeController.startIngestion(
        opening.Id,
        new List<String>{ elsewhere, personal }
      );

      for (CvIngestionService.FileResult result : results) {
        Assert.areEqual(
          CvIngestionService.REJECTED_NOT_ATTACHED,
          result.outcome
        );
      }
      Assert.areEqual(0, [SELECT COUNT() FROM Candidate__c]);
    }
  }

  @IsTest
  static void batchAndSizeLimitsAreEnforced() {
    System.runAs(TestDataFactory.recruiter()) {
      Job_Opening__c opening = opening();
      List<String> ids = new List<String>{
        upload(opening.Id, 'a.pdf', Blob.valueOf('%PDF a')),
        upload(opening.Id, 'b.pdf', Blob.valueOf('%PDF b'))
      };

      CvAgentSettings.useForTest(
        new CV_Agent_Setting__mdt(Max_Files_Per_Batch__c = 1)
      );
      assertAuraError(opening.Id, ids, 'at most 1');

      CvAgentSettings.useForTest(
        new CV_Agent_Setting__mdt(Max_File_Size_MB__c = 0)
      );
      List<CvIngestionService.FileResult> results = CvIntakeController.startIngestion(
        opening.Id,
        ids
      );
      Assert.areEqual(
        CvIngestionService.REJECTED_TOO_LARGE,
        results[0].outcome
      );
      Assert.areEqual(0, [SELECT COUNT() FROM Candidate__c]);
    }
  }

  // The assertions are in the assert* helper.
  @SuppressWarnings('PMD.ApexUnitTestClassShouldHaveAsserts')
  @IsTest
  static void badInputGetsActionableErrors() {
    System.runAs(TestDataFactory.recruiter()) {
      Job_Opening__c opening = opening();

      assertAuraError(
        opening.Id,
        new List<String>{ 'not-an-id' },
        'Only CV files'
      );
      assertAuraError(
        opening.Id,
        new List<String>{ opening.Id },
        'Only CV files'
      );
      assertAuraError(opening.Id, new List<String>(), 'at least one');
      assertAuraError(
        CvAgentTestFixtures.fakeId(Job_Opening__c.SObjectType, 1),
        new List<String>{ upload(opening.Id, 'a.pdf', Blob.valueOf('%PDF')) },
        'not found'
      );
    }
  }

  @IsTest
  static void attachedFilesWithoutACandidateAreIngested() {
    System.runAs(TestDataFactory.recruiter()) {
      MockLlmProvider.install();
      Job_Opening__c opening = opening();
      String first = upload(opening.Id, 'a.pdf', Blob.valueOf('%PDF a'));
      String second = upload(opening.Id, 'b.txt', Blob.valueOf('plain text b'));
      CvIntakeController.startIngestion(opening.Id, new List<String>{ first });

      List<CvIngestionService.FileResult> results = CvIntakeController.ingestAttached(
        opening.Id
      );

      Assert.areEqual(1, results.size());
      Assert.areEqual(second, results[0].contentDocumentId);
      Assert.areEqual(CvIngestionService.QUEUED, results[0].outcome);
      Assert.isTrue(
        CvIntakeController.ingestAttached(opening.Id).isEmpty(),
        'nothing new'
      );
    }
  }

  @IsTest
  static void ownerCanProcessAFailedCvAgain() {
    User owner = TestDataFactory.recruiter();
    User colleague = TestDataFactory.recruiter();
    Id candidateId;
    System.runAs(owner) {
      Job_Opening__c opening = opening();
      String docId = upload(opening.Id, 'a.pdf', Blob.valueOf('%PDF a'));
      candidateId = CvIntakeController.startIngestion(
          opening.Id,
          new List<String>{ docId }
        )[0]
        .candidateId;
    }
    update new Candidate__c(
      Id = candidateId,
      Processing_Status__c = 'Failed',
      Processing_Error__c = 'The AI service could not process the request.',
      CV_Text__c = 'old text'
    );

    System.runAs(colleague) {
      try {
        CvIntakeController.retry(candidateId);
        Assert.fail('Only the owner may reprocess');
      } catch (AuraHandledException e) {
        Assert.isTrue(e.getMessage().contains('owner'), e.getMessage());
      }
    }
    System.runAs(owner) {
      MockLlmProvider.install()
        .fail(TRANSCRIBE, new LlmException('The AI service is switched off.'));
      Test.startTest();
      CvIntakeController.retry(candidateId);
      Assert.areEqual(1, Limits.getQueueableJobs());
      Test.stopTest();
    }

    Candidate__c saved = [
      SELECT Processing_Status__c, Processing_Error__c, CV_Text__c
      FROM Candidate__c
      WHERE Id = :candidateId
    ];
    // The job ran again from the file (the old text was cleared) and failed with the new reason.
    Assert.areEqual('Failed', saved.Processing_Status__c);
    Assert.areEqual(
      'The AI service is switched off.',
      saved.Processing_Error__c
    );
    Assert.isNull(saved.CV_Text__c);
  }

  @IsTest
  static void cvBeingProcessedCantBeQueuedAgain() {
    User owner = TestDataFactory.recruiter();
    System.runAs(owner) {
      MockLlmProvider.install();
      Job_Opening__c opening = opening();
      String docId = upload(opening.Id, 'a.pdf', Blob.valueOf('%PDF a'));
      Id candidateId = CvIntakeController.startIngestion(
          opening.Id,
          new List<String>{ docId }
        )[0]
        .candidateId;
      try {
        CvIntakeController.retry(candidateId);
        Assert.fail('Expected an error');
      } catch (AuraHandledException e) {
        Assert.isTrue(
          e.getMessage().contains('already being processed'),
          e.getMessage()
        );
      }
    }
  }

  @IsTest
  static void cardViewShowsStatusFileAndCard() {
    User recruiter = TestDataFactory.recruiter();
    System.runAs(recruiter) {
      Job_Opening__c opening = opening();
      String docId = upload(
        opening.Id,
        'hannah.txt',
        Blob.valueOf(CvAgentTestFixtures.text('hannah-schmidt'))
      );
      MockLlmProvider.install()
        .respond(EXTRACT, CvAgentTestFixtures.extractionJson('hannah-schmidt'));
      Test.startTest();
      Id candidateId = CvIntakeController.startIngestion(
          opening.Id,
          new List<String>{ docId }
        )[0]
        .candidateId;
      Test.stopTest();

      CandidateCardController.CardView view = CandidateCardController.getCard(
        candidateId
      );

      Assert.areEqual('Hannah Schmidt', view.name);
      Assert.areEqual(docId, view.sourceDocumentId);
      Assert.areEqual('TXT', view.fileType);
      Assert.areEqual('Deterministic', view.textSource);
      Assert.areEqual(
        'Hannah Schmidt',
        CandidateCard.fromJson(view.cardJson).person.fullName.value
      );
      Assert.isTrue(view.canRetry);
      try {
        CandidateCardController.getCard(
          CvAgentTestFixtures.fakeId(Candidate__c.SObjectType, 1)
        );
        Assert.fail('Expected an error');
      } catch (AuraHandledException e) {
        Assert.isTrue(e.getMessage().contains('not found'));
      }
    }
  }

  @IsTest
  static void dedupeKeyCombinesOpeningAndChecksum() {
    Id openingId = CvAgentTestFixtures.fakeId(Job_Opening__c.SObjectType, 1);
    Assert.areEqual(
      String.valueOf(openingId) + '|abc',
      CvIngestionService.dedupeKey(openingId, 'abc')
    );
  }

  // ---------------------------------------------------------------- helpers

  private static Job_Opening__c opening() {
    Job_Opening__c opening = TestDataFactory.opening(
      'Senior Salesforce Developer'
    );
    insert opening;
    return opening;
  }

  /**
   * @param openingId record to attach to, or null for the user's own library
   * @return ContentDocument id
   */
  private static String upload(Id openingId, String fileName, Blob data) {
    ContentVersion version = new ContentVersion(
      Title = fileName.substringBeforeLast('.'),
      PathOnClient = fileName,
      VersionData = data,
      FirstPublishLocationId = openingId
    );
    insert version;
    return [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :version.Id]
    .ContentDocumentId;
  }

  private static void assertAuraError(
    Id openingId,
    List<String> ids,
    String messagePart
  ) {
    try {
      CvIntakeController.startIngestion(openingId, ids);
      Assert.fail('Expected an AuraHandledException');
    } catch (AuraHandledException e) {
      Assert.isTrue(e.getMessage().contains(messagePart), e.getMessage());
    }
  }
}
