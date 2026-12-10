@IsTest
private class CvTextTest {
  @IsTest
  static void linesAreOneBased() {
    CvText text = new CvText('first\r\nsecond\rthird');

    Assert.areEqual(3, text.lineCount());
    Assert.areEqual('first', text.line(1));
    Assert.areEqual('third', text.line(3));
    Assert.isNull(text.line(0));
    Assert.isNull(text.line(4));
    Assert.isNull(text.line(null));
    Assert.areEqual('L1: first\nL2: second\nL3: third', text.numbered());
    Assert.areEqual('first\nsecond\nthird', text.body());
    Assert.areEqual(0, new CvText(null).lineCount());
  }

  @IsTest
  static void cleanCutsAtTheEndMarkerAndTidiesBlankLines() {
    CvText.Cleaned cleaned = CvText.clean(
      '\n\nName   \n\n\n\nSkills\t\n' + CvText.END_MARKER + '\nignored'
    );

    Assert.isTrue(cleaned.endMarkerFound);
    Assert.isFalse(cleaned.noContent);
    Assert.areEqual('Name\n\nSkills', cleaned.text);
  }

  @IsTest
  static void missingMarkerAndNoContentAreReported() {
    Assert.isFalse(CvText.clean('Name\nSkills').endMarkerFound);
    Assert.isTrue(CvText.clean(CvText.NO_CONTENT_MARKER).noContent);
    Assert.areEqual('', CvText.clean(null).text);
  }

  @IsTest
  static void repeatedBlocksAreRemoved() {
    String raw = String.join(
      new List<String>{
        'Experience',
        '- Built Apex triggers',
        '- Built LWC',
        '- Led a team',
        'Skills',
        '- Built Apex triggers',
        '- built lwc',
        '- Led a team ',
        'Apex',
        '- Led a team',
        CvText.END_MARKER
      },
      '\n'
    );

    CvText.Cleaned cleaned = CvText.clean(raw);

    Assert.areEqual(
      3,
      cleaned.repeatedLinesRemoved,
      'Only the 3-line repeat goes; single repeats stay'
    );
    Assert.areEqual(
      'Experience\n- Built Apex triggers\n- Built LWC\n- Led a team\nSkills\nApex\n- Led a team',
      cleaned.text
    );
  }

  @IsTest
  static void veryLongTextsSkipTheRepeatCheck() {
    List<String> lines = new List<String>();
    for (Integer i = 0; i < 1600; i++) {
      lines.add('same line');
    }

    Assert.areEqual(1600, CvText.removeRepeatedBlocks(lines).size());
  }
}
