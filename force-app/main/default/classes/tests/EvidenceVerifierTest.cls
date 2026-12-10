@IsTest
private class EvidenceVerifierTest {
  private static final CvText TEXT = new CvText(
    String.join(
      new List<String>{
        'Sara Haddad',
        '• Built “clean” Apex triggers – batch and queueable jobs',
        'Set up GitHub',
        'Actions pipelines for the team.',
        'Led the multi-',
        'cloud migration programme',
        'Wrote | SOQL | queries'
      },
      '\n'
    )
  );

  @IsTest
  static void formattingDifferencesStillVerify() {
    EvidenceVerifier verifier = new EvidenceVerifier(TEXT);

    Assert.areEqual(
      2,
      verifier.locate('built "clean" apex triggers - batch', 2),
      'Quotes, dashes, bullets, case'
    );
    Assert.areEqual(
      2,
      verifier.locate('"Built “clean” Apex triggers."', 2),
      'Wrapping quotes and full stop'
    );
    Assert.areEqual(
      7,
      verifier.locate('Wrote SOQL queries', 7),
      'Table separators'
    );
    Assert.areEqual(
      'built clean apex',
      EvidenceVerifier.normalize('  - Built   CLEAN Apex ')
    );
    Assert.areEqual('', EvidenceVerifier.normalize(null));
  }

  @IsTest
  static void quoteMayBeNearTheCitedLineOrSplitOverTwoLines() {
    EvidenceVerifier verifier = new EvidenceVerifier(TEXT);

    Assert.areEqual(2, verifier.locate('Apex triggers', 3), 'One line off');
    Assert.isNull(
      verifier.locate('Apex triggers', 5),
      'Too far from the cited line'
    );
    Assert.areEqual(
      3,
      verifier.locate('GitHub Actions pipelines', 3),
      'Split over a line break'
    );
    Assert.areEqual(
      5,
      verifier.locate('multi-cloud migration', 5),
      'Hyphenated at the end of a line'
    );
    Assert.areEqual(
      2,
      verifier.locateOrFind('Apex triggers', 6),
      'Falls back to the whole text'
    );
    Assert.areEqual(1, verifier.find('Sara Haddad'));
  }

  @IsTest
  static void ellipsisPartsMustAppearInOrder() {
    EvidenceVerifier verifier = new EvidenceVerifier(TEXT);

    Assert.areEqual(2, verifier.locate('Built … Apex triggers ... jobs', 2));
    Assert.isNull(verifier.locate('jobs ... Built', 2), 'Order matters');
  }

  @IsTest
  static void paraphrasesAndBlanksDoNotVerify() {
    EvidenceVerifier verifier = new EvidenceVerifier(TEXT);

    Assert.isNull(
      verifier.locate('Created Apex triggers', 2),
      'A paraphrase is not evidence'
    );
    Assert.isNull(verifier.locate(' ', 2));
    Assert.isNull(verifier.locate('Apex', null));
    Assert.isNull(verifier.find(null));
    Assert.isNull(verifier.find('Kubernetes'));
  }

  @IsTest
  static void ignoredLinesAreNeverEvidence() {
    EvidenceVerifier verifier = new EvidenceVerifier(TEXT);
    verifier.ignoreLines(new Set<Integer>{ 2, 4 });
    verifier.ignoreLines(null);

    Assert.isNull(verifier.find('Apex triggers'));
    Assert.isNull(
      verifier.locate('GitHub Actions', 3),
      'No joining into an ignored line'
    );
    Assert.areEqual(3, verifier.locate('Set up GitHub', 3));
  }
}
