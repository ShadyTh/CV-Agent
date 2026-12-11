@IsTest
private class DocxTextExtractorTest {
  private static final String NAMESPACES = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape" xmlns:v="urn:schemas-microsoft-com:vml"';

  @IsTest
  static void sampleDocxMatchesTheStoredTextFixture() {
    String text = new DocxTextExtractor()
      .extract(CvAgentTestFixtures.file('daniel-okafor.docx'));

    Assert.areEqual(CvAgentTestFixtures.text('daniel-okafor'), text);
  }

  @IsTest
  static void readsHeadersBodyTablesTextBoxesAndFootersInOrder() {
    String body =
      p('Jane Doe') +
      '<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>' +
      '<w:r><w:t>Built</w:t></w:r><w:r><w:t xml:space="preserve"> Apex  triggers</w:t></w:r></w:p>' +
      // tracked deletion and field code are not text
      '<w:p><w:r><w:t>Kept</w:t></w:r><w:del><w:r><w:delText>Removed</w:delText></w:r></w:del>' +
      '<w:r><w:instrText>HYPERLINK "x"</w:instrText></w:r><w:r><w:tab/><w:t>link</w:t></w:r></w:p>' +
      // text box: the modern copy is read, the legacy fallback copy is skipped
      '<w:p><w:r><w:t>Anchor</w:t></w:r><w:r><mc:AlternateContent><mc:Choice Requires="wps"><w:drawing><wps:txbx>' +
      '<w:txbxContent>' +
      p('Sidebar: Flow') +
      '</w:txbxContent></wps:txbx></w:drawing></mc:Choice>' +
      '<mc:Fallback><w:pict><v:textbox><w:txbxContent>' +
      p('Sidebar: Flow') +
      '</w:txbxContent></v:textbox></w:pict></mc:Fallback></mc:AlternateContent></w:r></w:p>' +
      '<w:tbl><w:tr><w:tc>' +
      p('Area') +
      '</w:tc><w:tc>' +
      p('Skills') +
      '</w:tc></w:tr>' +
      '<w:tr><w:tc>' +
      p('Dev') +
      '</w:tc><w:tc>' +
      p('Apex,') +
      p('SOQL') +
      '</w:tc></w:tr><w:tr><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc></w:tr></w:tbl>' +
      '<w:p/><w:sdt><w:sdtContent>' +
      p('In a content control') +
      '</w:sdtContent></w:sdt>' +
      '<w:sectPr><w:headerReference/></w:sectPr>';
    Compression.ZipWriter zip = new Compression.ZipWriter();
    zip.addEntry(
      'word/document.xml',
      part('document', '<w:body>' + body + '</w:body>')
    );
    zip.addEntry(
      'word/header1.xml',
      part('hdr', p('jane@example.com · Berlin'))
    );
    zip.addEntry(
      'word/header2.xml',
      part('hdr', p('jane@example.com · Berlin'))
    );
    zip.addEntry('word/footer1.xml', part('ftr', p('Page footer')));
    zip.addEntry(
      'word/styles.xml',
      Blob.valueOf('<w:styles ' + NAMESPACES + '/>')
    );

    String text = new DocxTextExtractor().extract(zip.getArchive());

    Assert.areEqual(
      String.join(
        new List<String>{
          'jane@example.com · Berlin',
          'Jane Doe',
          '- Built Apex triggers',
          'Kept link',
          'Anchor',
          'Sidebar: Flow',
          'Area | Skills',
          'Dev | Apex, SOQL',
          'In a content control',
          'Page footer'
        },
        '\n'
      ),
      text
    );
  }

  // The assertions are in the assert* helper.
  @SuppressWarnings('PMD.ApexUnitTestClassShouldHaveAsserts')
  @IsTest
  static void notADocxGetsAnActionableMessage() {
    assertRejected(Blob.valueOf('plain text, not a zip'), 'DOCX');
  }

  // The assertions are in the assert* helper.
  @SuppressWarnings('PMD.ApexUnitTestClassShouldHaveAsserts')
  @IsTest
  static void docxWithoutMainPartIsRejected() {
    Compression.ZipWriter zip = new Compression.ZipWriter();
    zip.addEntry('word/styles.xml', Blob.valueOf('<x/>'));
    assertRejected(zip.getArchive(), 'no main text part');
  }

  // The assertions are in the assert* helper.
  @SuppressWarnings('PMD.ApexUnitTestClassShouldHaveAsserts')
  @IsTest
  static void malformedXmlIsRejected() {
    Compression.ZipWriter zip = new Compression.ZipWriter();
    zip.addEntry('word/document.xml', Blob.valueOf('<w:document><w:body>'));
    assertRejected(zip.getArchive(), 'could not be read');
  }

  private static String p(String text) {
    return '<w:p><w:r><w:t xml:space="preserve">' +
      text.escapeXml() +
      '</w:t></w:r></w:p>';
  }

  private static Blob part(String root, String content) {
    return Blob.valueOf(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:' +
        root +
        ' ' +
        NAMESPACES +
        '>' +
        content +
        '</w:' +
        root +
        '>'
    );
  }

  private static void assertRejected(Blob data, String messagePart) {
    try {
      new DocxTextExtractor().extract(data);
      Assert.fail('Expected a CvAgentException');
    } catch (CvAgentException e) {
      Assert.isTrue(e.getMessage().contains(messagePart), e.getMessage());
    }
  }
}
