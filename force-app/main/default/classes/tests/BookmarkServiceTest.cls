@IsTest
private class BookmarkServiceTest {
  private static final String DEVELOPER = 'Senior Salesforce Developer';

  @TestSetup
  static void setup() {
    Job_Opening__c developer = CvAgentTestFixtures.openingRecord(DEVELOPER);
    insert developer;
    CvAgentTestFixtures.insertCandidates(
      developer.Id,
      new List<String>{ 'sara-haddad', 'mei-lin-chen', 'daniel-okafor' }
    );
  }

  /** Evaluates the opening's candidates as the given user and returns the comparison id. */
  private static String compare(User user) {
    String comparisonId;
    System.runAs(user) {
      EvaluationService.Request request = new EvaluationService.Request();
      request.opening = RecordResolver.opening(DEVELOPER);
      comparisonId = new EvaluationService().evaluate(request).comparisonId;
    }
    return comparisonId;
  }

  private static Candidate_Bookmark__c saved(Id bookmarkId) {
    return [
      SELECT
        Candidate__r.Name,
        Evaluation__c,
        Evaluation__r.Rank__c,
        Job_Opening__r.Name,
        Role_Evaluated_For__c,
        Comparison_Id__c,
        Candidate_Overview__c,
        Score__c,
        Rank__c,
        Fit_Tier__c,
        Evaluation_Reasoning__c,
        Rubric_Version__c,
        Source__c,
        Status__c,
        Recruiter_Notes__c,
        OwnerId
      FROM Candidate_Bookmark__c
      WHERE Id = :bookmarkId
    ];
  }

  @IsTest
  static void bookmarkSnapshotsTheEvaluationOnTheServer() {
    User recruiter = TestDataFactory.recruiter();
    String comparisonId = compare(recruiter);
    BookmarkService.Outcome outcome;
    System.runAs(recruiter) {
      outcome = new BookmarkService()
        .bookmark(
          comparisonId,
          'sara',
          '  Strong on CI/CD; check the 8+ years claim.  ',
          BookmarkService.SOURCE_AGENT
        );
    }
    Assert.isTrue(outcome.created);
    Assert.isTrue(
      outcome.summary.startsWith(
        'Bookmarked Sara Haddad for Senior Salesforce Developer: rank 1 of 3, score '
      ),
      outcome.summary
    );
    Assert.isTrue(
      outcome.summary.contains('Your notes were saved with it.'),
      outcome.summary
    );

    Candidate_Bookmark__c bookmark = saved(outcome.bookmarkId);
    Candidate_Evaluation__c evaluation = [
      SELECT Id, Overall_Score__c, Fit_Tier__c, Rubric_Version__c
      FROM Candidate_Evaluation__c
      WHERE
        Comparison_Id__c = :comparisonId
        AND Candidate__r.Name = 'Sara Haddad'
    ];
    Assert.areEqual(evaluation.Id, bookmark.Evaluation__c);
    Assert.areEqual(evaluation.Overall_Score__c, bookmark.Score__c);
    Assert.areEqual(evaluation.Fit_Tier__c, bookmark.Fit_Tier__c);
    Assert.areEqual(evaluation.Rubric_Version__c, bookmark.Rubric_Version__c);
    Assert.areEqual(1, bookmark.Rank__c);
    Assert.areEqual(DEVELOPER, bookmark.Job_Opening__r.Name);
    Assert.areEqual(DEVELOPER, bookmark.Role_Evaluated_For__c);
    Assert.areEqual(comparisonId, bookmark.Comparison_Id__c);
    Assert.areEqual('Agent', bookmark.Source__c);
    Assert.areEqual('Active', bookmark.Status__c);
    Assert.areEqual(recruiter.Id, bookmark.OwnerId);
    Assert.isTrue(
      bookmark.Candidate_Overview__c.startsWith(
        'Sara Haddad, Senior Salesforce Developer'
      ),
      bookmark.Candidate_Overview__c
    );
    Assert.isTrue(
      bookmark.Candidate_Overview__c.contains(
        'conflicts with the total the CV states'
      ),
      bookmark.Candidate_Overview__c
    );
    Assert.isTrue(
      bookmark.Evaluation_Reasoning__c.startsWith(
        'Rank 1 of 3 for Senior Salesforce Developer (rubric R-'
      ),
      bookmark.Evaluation_Reasoning__c
    );
    Assert.isTrue(
      bookmark.Evaluation_Reasoning__c.contains('Must-haves (50 pts)'),
      bookmark.Evaluation_Reasoning__c
    );
    Assert.isTrue(
      bookmark.Evaluation_Reasoning__c.contains('\nStrengths:\n- '),
      bookmark.Evaluation_Reasoning__c
    );
    Assert.isTrue(
      Pattern.matches(
        '\\[\\d{4}-\\d\\d-\\d\\d \\d\\d:\\d\\d [^\\]]+\\] Strong on CI/CD; check the 8\\+ years claim\\.',
        bookmark.Recruiter_Notes__c
      ),
      bookmark.Recruiter_Notes__c
    );
  }

  @IsTest
  static void bookmarkingAgainAddsNewNotesOnceAndReactivates() {
    User recruiter = TestDataFactory.recruiter();
    String comparisonId = compare(recruiter);
    BookmarkService service = new BookmarkService();
    BookmarkService.Outcome first;
    BookmarkService.Outcome second;
    BookmarkService.Outcome repeated;
    System.runAs(recruiter) {
      first = service.bookmark(
        comparisonId,
        'Mei Lin Chen',
        null,
        BookmarkService.SOURCE_UI
      );
      update new Candidate_Bookmark__c(
        Id = first.bookmarkId,
        Status__c = 'Archived'
      );
      second = service.bookmark(
        comparisonId,
        'Mei',
        'Ask about the CI/CD gap.',
        BookmarkService.SOURCE_AGENT
      );
      repeated = service.bookmark(
        comparisonId,
        'Mei',
        'Ask about the CI/CD gap.',
        BookmarkService.SOURCE_AGENT
      );
    }
    Assert.isTrue(
      first.summary.contains('No notes were added.'),
      first.summary
    );
    Assert.isFalse(second.created);
    Assert.areEqual(first.bookmarkId, second.bookmarkId);
    Assert.isTrue(
      second.summary.contains('is already bookmarked for this evaluation'),
      second.summary
    );
    Assert.isTrue(
      second.summary.contains(
        'Your new notes were added to it. It was archived and is active again.'
      ),
      second.summary
    );
    Assert.isTrue(
      repeated.summary.contains('These notes were already on it.'),
      repeated.summary
    );

    Candidate_Bookmark__c bookmark = saved(first.bookmarkId);
    Assert.areEqual(
      'UI',
      bookmark.Source__c,
      'The first bookmark\'s snapshot is kept'
    );
    Assert.areEqual('Active', bookmark.Status__c);
    Assert.areEqual(
      1,
      bookmark.Recruiter_Notes__c.countMatches('Ask about the CI/CD gap.')
    );
    Assert.areEqual(1, [SELECT COUNT() FROM Candidate_Bookmark__c]);
  }

  @IsTest
  static void eachRecruiterKeepsTheirOwnBookmark() {
    User first = TestDataFactory.recruiter();
    User second = TestDataFactory.recruiter();
    String comparisonId = compare(first);
    System.runAs(first) {
      new BookmarkService()
        .bookmark(comparisonId, 'Daniel', 'Mine', BookmarkService.SOURCE_AGENT);
    }
    System.runAs(second) {
      Assert.isTrue(
        new BookmarkService()
          .bookmark(
            comparisonId,
            'Daniel',
            'Theirs',
            BookmarkService.SOURCE_AGENT
          )
          .created,
        'Another recruiter can read the comparison and bookmark the same candidate'
      );
    }
    Assert.areEqual(
      2,
      [
        SELECT COUNT()
        FROM Candidate_Bookmark__c
        WHERE Candidate__r.Name = 'Daniel Okafor'
      ]
    );
  }

  @IsTest
  static void snapshotFieldsCannotBeEditedLater() {
    User recruiter = TestDataFactory.recruiter();
    String comparisonId = compare(recruiter);
    Id bookmarkId;
    System.runAs(recruiter) {
      bookmarkId = new BookmarkService()
        .bookmark(comparisonId, 'Sara', null, BookmarkService.SOURCE_AGENT)
        .bookmarkId;
      try {
        Database.update(
          new Candidate_Bookmark__c(Id = bookmarkId, Score__c = 99),
          AccessLevel.USER_MODE
        );
        Assert.fail('Recruiters have read-only access to the score');
      } catch (Exception e) {
        Assert.isNotNull(e.getMessage());
      }
      update as user new Candidate_Bookmark__c(
        Id = bookmarkId,
        Recruiter_Notes__c = 'Edited by hand'
      );
    }
    try {
      update new Candidate_Bookmark__c(Id = bookmarkId, Score__c = 99);
      Assert.fail(
        'The validation rule locks the snapshot even for system-mode writes'
      );
    } catch (DmlException e) {
      Assert.isTrue(
        e.getMessage().contains('snapshot can\'t be changed'),
        e.getMessage()
      );
    }
  }

  @IsTest
  static void candidatesOutsideTheComparisonAreRejected() {
    User recruiter = TestDataFactory.recruiter();
    String comparisonId = compare(recruiter);
    System.runAs(recruiter) {
      BookmarkService service = new BookmarkService();
      Map<String, List<String>> cases = new Map<String, List<String>>{
        '"Hannah" was not part of this comparison. Candidates in it: Sara Haddad, ' => new List<String>{
          comparisonId,
          'Hannah'
        },
        'Which candidate? This comparison has: Sara Haddad, ' => new List<String>{
          comparisonId,
          ''
        },
        'That comparison was not found.' => new List<String>{
          'no-such-comparison',
          'Sara'
        },
        'Evaluate the candidates first' => new List<String>{ '', 'Sara' },
        'Several candidates in this comparison match "e": ' => new List<String>{
          comparisonId,
          'e'
        }
      };
      for (String expected : cases.keySet()) {
        try {
          service.bookmark(
            cases.get(expected)[0],
            cases.get(expected)[1],
            null,
            BookmarkService.SOURCE_AGENT
          );
          Assert.fail('Expected: ' + expected);
        } catch (CvValidationException e) {
          Assert.isTrue(e.getMessage().startsWith(expected), e.getMessage());
        }
      }
      try {
        service.bookmark(
          comparisonId,
          'Sara',
          'x'.repeat(BookmarkService.MAX_NOTE + 1),
          BookmarkService.SOURCE_AGENT
        );
        Assert.fail('Notes too long');
      } catch (CvValidationException e) {
        Assert.areEqual('Keep notes under 2000 characters.', e.getMessage());
      }
    }
  }

  @IsTest
  static void theCandidateCanBeNamedByIdAndASingleCandidateNeedsNoName() {
    User recruiter = TestDataFactory.recruiter();
    Candidate__c sara = [
      SELECT Id
      FROM Candidate__c
      WHERE Name = 'Sara Haddad'
    ];
    String single;
    String comparisonId = compare(recruiter);
    System.runAs(recruiter) {
      EvaluationService.Request request = new EvaluationService.Request();
      request.opening = RecordResolver.opening(DEVELOPER);
      request.candidates = RecordResolver.candidates('Daniel', null);
      single = new EvaluationService().evaluate(request).comparisonId;
      BookmarkService service = new BookmarkService();
      Assert.isTrue(
        service.bookmark(comparisonId, sara.Id, null, null)
          .summary.startsWith('Bookmarked Sara Haddad')
      );
      Assert.isTrue(
        service.bookmark(single, null, null, null)
          .summary.startsWith('Bookmarked Daniel Okafor')
      );
    }
  }

  @IsTest
  static void notesStopGrowingBeforeTheFieldIsFull() {
    User recruiter = TestDataFactory.recruiter();
    String comparisonId = compare(recruiter);
    System.runAs(recruiter) {
      BookmarkService service = new BookmarkService();
      Integer saved = 0;
      try {
        for (Integer i = 0; i < 20; i++) {
          service.bookmark(
            comparisonId,
            'Sara',
            'Note ' + i + ' ' + 'x'.repeat(BookmarkService.MAX_NOTE - 10),
            BookmarkService.SOURCE_UI
          );
          saved++;
        }
        Assert.fail('Expected the notes to fill up');
      } catch (CvValidationException e) {
        Assert.isTrue(
          e.getMessage().startsWith('This bookmark\'s notes are full.'),
          e.getMessage()
        );
      }
      Assert.isTrue(saved > 10, 'Many full-length notes fit first: ' + saved);
      Assert.areEqual(1, [SELECT COUNT() FROM Candidate_Bookmark__c]);
    }
  }

  @IsTest
  static void usersWithoutTheRecruiterPermissionSetCannotBookmark() {
    String comparisonId = compare(TestDataFactory.recruiter());
    System.runAs(TestDataFactory.outsider()) {
      try {
        new BookmarkService()
          .bookmark(comparisonId, 'Sara', null, BookmarkService.SOURCE_UI);
        Assert.fail('No access');
      } catch (CvValidationException e) {
        Assert.areEqual(
          'You don\'t have permission to bookmark candidates.',
          e.getMessage()
        );
      }
    }
  }
}
