@IsTest
private class CandidateCardFormatterTest {
  private static Candidate__c header(String key, String status) {
    return new Candidate__c(
      Name = CvAgentTestFixtures.name(key),
      Processing_Status__c = status,
      Job_Opening__r = new Job_Opening__c(Name = 'Senior Salesforce Developer')
    );
  }

  @IsTest
  static void digestShowsEveryFactWithItsLineAndStatus() {
    String digest = CandidateCardFormatter.digest(
      header('sara-haddad', 'Ready'),
      CvAgentTestFixtures.analyze('sara-haddad')
    );
    Assert.isTrue(
      digest.startsWith('Sara Haddad (applied to Senior Salesforce Developer)'),
      digest
    );
    Assert.isTrue(digest.contains('Status: Ready; data confidence '), digest);
    Assert.isTrue(
      digest.contains('Headline: Senior Salesforce Developer (line '),
      digest
    );
    // The claimed total conflicts with the dates: both sides are shown, nothing is resolved silently.
    Assert.isTrue(digest.contains('the CV states "8+ years"'), digest);
    Assert.isTrue(
      digest.contains('Conflict: the stated and computed totals differ'),
      digest
    );
    Assert.isTrue(digest.contains('Skills shown in a role: '), digest);
    Assert.isTrue(digest.contains('Apex (line '), digest);
    Assert.isTrue(digest.contains('Data-quality issues:\n- CONFLICT'), digest);
    Assert.isTrue(
      digest.contains('AI-written summary (not a quote): '),
      digest
    );
    Assert.isTrue(
      digest.contains('Source: sara-haddad.pdf; text: LLM Transcription'),
      digest
    );
    Assert.isTrue(digest.length() <= CandidateCardFormatter.MAX_DIGEST);
  }

  @IsTest
  static void digestSaysWhatIsMissingOrBeingLearned() {
    String digest = CandidateCardFormatter.digest(
      header('daniel-okafor', 'Ready'),
      CvAgentTestFixtures.analyze('daniel-okafor')
    );
    Assert.isTrue(digest.contains('Phone: not stated in the CV'), digest);
    Assert.isTrue(digest.contains('Education: not stated in the CV'), digest);
    Assert.isTrue(
      digest.contains('months estimated from year-only dates'),
      digest
    );
    Assert.isTrue(
      digest.contains(
        'Currently learning (earns no credit): Lightning Web Components'
      ),
      digest
    );
  }

  @IsTest
  static void promptFactsAreVerifiedLinesWithCvLineNumbers() {
    CandidateCard card = CvAgentTestFixtures.analyze('sara-haddad');
    String facts = CandidateCardFormatter.forPrompt(card);
    for (String line : facts.split('\n')) {
      Assert.isTrue(Pattern.matches('L\\d+: [^:]+: .+', line), line);
    }
    Assert.isTrue(facts.contains(': Name: "Sara Haddad"'), facts);
    Assert.isTrue(facts.contains('Skill (used in a role): Apex'), facts);
    Assert.isFalse(
      facts.contains('sara.haddad@'),
      'Contact details stay out of the compact form'
    );

    // An unverified value never reaches the model as a fact.
    card.headline.verified = false;
    Assert.isFalse(CandidateCardFormatter.forPrompt(card).contains('Headline'));
  }

  @IsTest
  static void valuesDescribeTheirStatus() {
    CandidateCard.Value v = new CandidateCard.Value();
    Assert.areEqual(
      'not stated in the CV',
      CandidateCardFormatter.describe(null)
    );
    v.value = 'Amsterdam';
    v.ref = 3;
    v.status = CandidateCard.INFERRED;
    v.verified = false;
    v.note = 'Taken from the address block.';
    Assert.areEqual(
      'Amsterdam (line 3, inferred, not verified): Taken from the address block.',
      CandidateCardFormatter.describe(v)
    );
    v.status = CandidateCard.MISSING;
    Assert.areEqual('not stated in the CV', CandidateCardFormatter.describe(v));
  }

  @IsTest
  static void totalExperienceWithoutDatesIsUnknown() {
    CandidateCard.TotalExperience total = new CandidateCard.TotalExperience();
    total.status = CandidateCard.MISSING;
    total.note = 'No dated roles.';
    Assert.areEqual(
      'Total experience: unknown (No dated roles.)',
      CandidateCardFormatter.experience(total)
    );
  }

  @IsTest
  static void durationsReadNaturally() {
    Assert.areEqual('2 yrs 6 mos', CandidateCardFormatter.duration(30));
    Assert.areEqual('1 yr', CandidateCardFormatter.duration(12));
    Assert.areEqual('1 mo', CandidateCardFormatter.duration(1));
    Assert.areEqual('0 mos', CandidateCardFormatter.duration(0));
  }
}
