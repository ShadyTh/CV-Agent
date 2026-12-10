@IsTest
private class RecordResolverTest {
  @TestSetup
  static void setup() {
    Job_Opening__c developer = TestDataFactory.opening(
      'Senior Salesforce Developer'
    );
    Job_Opening__c architect = TestDataFactory.opening('Agentforce Architect');
    Job_Opening__c junior = TestDataFactory.opening(
      'Salesforce Developer (Junior)'
    );
    insert new List<Job_Opening__c>{ developer, architect, junior };
    insert new List<Candidate__c>{
      TestDataFactory.candidate(developer.Id, 'Sara Haddad'),
      TestDataFactory.candidate(architect.Id, 'Sara Haddad'),
      TestDataFactory.candidate(developer.Id, 'Daniel Okafor'),
      TestDataFactory.candidate(developer.Id, 'Mei Lin Chen')
    };
  }

  private static Id openingId(String name) {
    return [SELECT Id FROM Job_Opening__c WHERE Name = :name].Id;
  }

  @IsTest
  static void openingIsFoundByExactNamePartOfItOrId() {
    System.runAs(TestDataFactory.recruiter()) {
      Assert.areEqual(
        'Agentforce Architect',
        RecordResolver.opening('agentforce architect').Name
      );
      Assert.areEqual(
        'Agentforce Architect',
        RecordResolver.opening('Agentforce').Name
      );
      Id architect = openingId('Agentforce Architect');
      Assert.areEqual(architect, RecordResolver.opening(architect).Id);
      Assert.isNull(RecordResolver.opening('  '));
      // The exact title wins over a title that merely starts with it.
      Assert.areEqual(
        'Senior Salesforce Developer',
        RecordResolver.opening('Senior Salesforce Developer').Name
      );
    }
  }

  @IsTest
  static void ambiguousOrUnknownOpeningsAskInsteadOfGuessing() {
    System.runAs(TestDataFactory.recruiter()) {
      try {
        RecordResolver.opening('Developer');
        Assert.fail('Two openings contain "Developer"');
      } catch (CvValidationException e) {
        Assert.isTrue(
          e.getMessage().contains('Several job openings match'),
          e.getMessage()
        );
        Assert.isTrue(
          e.getMessage().contains('Senior Salesforce Developer (Open)'),
          e.getMessage()
        );
      }
      try {
        RecordResolver.opening('Pastry Chef');
        Assert.fail('No such opening');
      } catch (CvValidationException e) {
        Assert.areEqual(
          'No job opening found for "Pastry Chef".',
          e.getMessage()
        );
      }
    }
  }

  @IsTest
  static void candidatesResolveByFullNameFirstNameSurnameOrId() {
    Id developer = openingId('Senior Salesforce Developer');
    Candidate__c mei = [
      SELECT Id
      FROM Candidate__c
      WHERE Name = 'Mei Lin Chen'
    ];
    System.runAs(TestDataFactory.recruiter()) {
      List<Candidate__c> found = RecordResolver.candidates(
        'daniel okafor, Okafor; ' + mei.Id + ' and Sara',
        developer
      );
      Assert.areEqual(
        3,
        found.size(),
        'Duplicates are dropped and the order is kept'
      );
      Assert.areEqual('Daniel Okafor', found[0].Name);
      Assert.areEqual('Mei Lin Chen', found[1].Name);
      Assert.areEqual('Sara Haddad', found[2].Name);
      Assert.areEqual(
        developer,
        found[2].Job_Opening__c,
        'Scoped to the opening'
      );
      Assert.areEqual(
        'Senior Salesforce Developer',
        found[2].Job_Opening__r.Name
      );
      Assert.isTrue(RecordResolver.candidates(null, null).isEmpty());
    }
  }

  @IsTest
  static void sameNameInTwoOpeningsIsAmbiguousUnlessScopedOrPreferred() {
    Id architect = openingId('Agentforce Architect');
    System.runAs(TestDataFactory.recruiter()) {
      try {
        RecordResolver.candidates('Sara Haddad', null);
        Assert.fail('Sara applied to two openings');
      } catch (CvValidationException e) {
        Assert.isTrue(
          e.getMessage().contains('Several candidates match "Sara Haddad"'),
          e.getMessage()
        );
        Assert.isTrue(
          e.getMessage().contains('Agentforce Architect'),
          e.getMessage()
        );
        Assert.isTrue(
          e.getMessage().endsWith('Use the full name or name the opening.'),
          e.getMessage()
        );
      }
      Assert.areEqual(
        architect,
        RecordResolver.candidatesPreferring('Sara Haddad', architect)[0]
          .Job_Opening__c
      );
      Assert.areEqual(
        'Daniel Okafor',
        RecordResolver.candidatesPreferring('Daniel', architect)[0].Name,
        'The preference only settles ties'
      );
    }
  }

  @IsTest
  static void unknownNamesAreListedTogether() {
    System.runAs(TestDataFactory.recruiter()) {
      try {
        RecordResolver.candidates('Zoe, Daniel, Quentin', null);
        Assert.fail('Two names match nobody');
      } catch (CvValidationException e) {
        Assert.areEqual(
          'No candidate found for "Zoe". No candidate found for "Quentin".',
          e.getMessage()
        );
      }
      try {
        RecordResolver.candidates('Mei', openingId('Agentforce Architect'));
        Assert.fail('Mei did not apply to that opening');
      } catch (CvValidationException e) {
        Assert.areEqual(
          'No candidate found for "Mei" in this opening.',
          e.getMessage()
        );
      }
    }
  }

  @IsTest
  static void likeWildcardsInNamesAreLiteral() {
    System.runAs(TestDataFactory.recruiter()) {
      try {
        RecordResolver.candidates('%', null);
        Assert.fail('"%" must not match every candidate');
      } catch (CvValidationException e) {
        Assert.areEqual('No candidate found for "%".', e.getMessage());
      }
    }
  }

  @IsTest
  static void tooManyNamesAreRejected() {
    List<String> names = new List<String>();
    for (Integer i = 0; i <= RecordResolver.MAX_NAMES; i++) {
      names.add('Person ' + i);
    }
    try {
      RecordResolver.candidates(String.join(names, ', '), null);
      Assert.fail('Too many names');
    } catch (CvValidationException e) {
      Assert.areEqual('Name at most 15 candidates at a time.', e.getMessage());
    }
  }

  @IsTest
  static void bestMatchPrefersExactThenPrefixThenWordThenAnywhere() {
    List<String> names = new List<String>{
      'Annabel Lee',
      'Ann Smith',
      'Joanne Ann',
      'Ann'
    };
    Assert.areEqual(
      new List<Integer>{ 3 },
      RecordResolver.bestMatchIndexes(names, 'ann')
    );
    Assert.areEqual(
      new List<Integer>{ 0, 1 },
      RecordResolver.bestMatchIndexes(
        new List<String>{ 'Annabel Lee', 'Ann Smith', 'Joanne Ann' },
        'Ann'
      )
    );
    Assert.areEqual(
      new List<Integer>{ 1 },
      RecordResolver.bestMatchIndexes(
        new List<String>{ 'Joanne Smith', 'Mary Ann' },
        'Ann'
      ),
      'A word that starts with the text beats a match inside a word'
    );
    Assert.areEqual(
      new List<Integer>{ 0 },
      RecordResolver.bestMatchIndexes(new List<String>{ 'Joanne Smith' }, 'ann')
    );
    Assert.isTrue(RecordResolver.bestMatchIndexes(names, 'Zed').isEmpty());
  }

  @IsTest
  static void splitNamesUnderstandsListsWrittenInWords() {
    Assert.areEqual(
      new List<String>{ 'Sara Haddad', 'Mei', 'Daniel', 'Alexandra Anderson' },
      RecordResolver.splitNames(
        'Sara Haddad, Mei and Daniel & Alexandra Anderson\nmei'
      )
    );
  }
}
