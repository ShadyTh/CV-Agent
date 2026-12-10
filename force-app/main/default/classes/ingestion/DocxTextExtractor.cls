/**
 * Reads the text of a Word (.docx) file in Apex, with no AI involved.
 *
 * Prompt Builder can't read Word files (it only sees their record details, see README "Platform findings"), so
 * DOCX is parsed here: a .docx is a zip of XML parts. Output, one line per paragraph:
 * - page header parts first (often hold the name and contact details), then the body, then footer parts;
 *   identical header or footer lines are written once;
 * - list paragraphs start with "- ";
 * - each table row becomes one line with its cells joined by " | ";
 * - text boxes become their own lines after the paragraph that anchors them; the legacy copy of a text box
 *   (mc:Fallback) is skipped so nothing is read twice;
 * - deleted revisions, field codes, comments and images are ignored.
 */
public inherited sharing class DocxTextExtractor {
  private static final String W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
  private static final String MC = 'http://schemas.openxmlformats.org/markup-compatibility/2006';
  private static final String DOCUMENT_PART = 'word/document.xml';
  private static final Pattern HEADER_PART = Pattern.compile(
    'word/header\\d*\\.xml'
  );
  private static final Pattern FOOTER_PART = Pattern.compile(
    'word/footer\\d*\\.xml'
  );

  private List<String> lines;

  /**
   * @param docx the file's bytes
   * @return the document text, one line per paragraph or table row
   * @throws CvAgentException when the file is not a readable .docx
   */
  public String extract(Blob docx) {
    Compression.ZipReader reader;
    Map<String, Compression.ZipEntry> entries;
    try {
      reader = new Compression.ZipReader(docx);
      entries = reader.getEntriesMap();
    } catch (Exception e) {
      throw new CvAgentException(
        'The file is not a valid Word document (.docx). Save it again as DOCX or PDF and upload it.'
      );
    }
    if (!entries.containsKey(DOCUMENT_PART)) {
      throw new CvAgentException(
        'The Word document has no main text part. Save it again as DOCX or PDF and upload it.'
      );
    }
    List<String> out = new List<String>();
    out.addAll(distinct(readParts(reader, entries, HEADER_PART)));
    out.addAll(readPart(reader, entries.get(DOCUMENT_PART)));
    out.addAll(distinct(readParts(reader, entries, FOOTER_PART)));
    return String.join(out, '\n');
  }

  private List<String> readParts(
    Compression.ZipReader reader,
    Map<String, Compression.ZipEntry> entries,
    Pattern partName
  ) {
    List<String> names = new List<String>();
    for (String name : entries.keySet()) {
      if (partName.matcher(name).matches()) {
        names.add(name);
      }
    }
    names.sort();
    List<String> out = new List<String>();
    for (String name : names) {
      out.addAll(readPart(reader, entries.get(name)));
    }
    return out;
  }

  private List<String> readPart(
    Compression.ZipReader reader,
    Compression.ZipEntry entry
  ) {
    Dom.Document doc = new Dom.Document();
    try {
      doc.load(reader.extract(entry).toString());
    } catch (Exception e) {
      throw new CvAgentException(
        'Part of the Word document could not be read. Save it again as DOCX or PDF and upload it.'
      );
    }
    lines = new List<String>();
    readBlocks(doc.getRootElement());
    return lines;
  }

  /**
   * Walks block-level content: paragraphs, tables and containers that hold them (body, content controls...).
   */
  private void readBlocks(Dom.XmlNode node) {
    for (Dom.XmlNode child : node.getChildElements()) {
      String name = child.getName();
      Boolean isWord = child.getNamespace() == W;
      if (isWord && name == 'p') {
        readParagraph(child);
      } else if (isWord && name == 'tbl') {
        readTable(child);
      } else if (!isSkipped(child)) {
        readBlocks(child);
      }
    }
  }

  private void readParagraph(Dom.XmlNode paragraph) {
    List<String> textBoxes = new List<String>();
    String text = normalize(inlineText(paragraph, textBoxes));
    if (String.isNotBlank(text)) {
      lines.add(isListItem(paragraph) ? '- ' + text : text);
    }
    lines.addAll(textBoxes);
  }

  private void readTable(Dom.XmlNode table) {
    for (Dom.XmlNode row : table.getChildElements()) {
      if (row.getName() != 'tr') {
        continue;
      }
      List<String> cells = new List<String>();
      List<String> nested = new List<String>();
      for (Dom.XmlNode cell : row.getChildElements()) {
        if (cell.getName() == 'tc') {
          cells.add(cellText(cell, nested));
        }
      }
      String line = String.join(cells, ' | ').trim();
      if (String.isNotBlank(line.replace('|', ''))) {
        lines.add(line);
      }
      lines.addAll(nested);
    }
  }

  /**
   * @return the cell's paragraphs joined with spaces; nested tables and text boxes go to their own lines
   */
  private String cellText(Dom.XmlNode cell, List<String> nested) {
    List<String> parts = new List<String>();
    for (Dom.XmlNode child : cell.getChildElements()) {
      if (child.getName() == 'p') {
        String text = normalize(inlineText(child, nested));
        if (String.isNotBlank(text)) {
          parts.add(text);
        }
      } else if (child.getName() == 'tbl') {
        List<String> saved = lines;
        lines = nested;
        readTable(child);
        lines = saved;
      }
    }
    return String.join(parts, ' ');
  }

  /**
   * Text of one paragraph's runs. Text boxes anchored in the paragraph are read as separate lines.
   */
  private String inlineText(Dom.XmlNode node, List<String> textBoxes) {
    String text = '';
    for (Dom.XmlNode child : node.getChildElements()) {
      String name = child.getName();
      if (isSkipped(child) || name == 'pPr' || name == 'rPr') {
        continue;
      }
      if (name == 't') {
        text += child.getText();
      } else if (name == 'tab' || name == 'br' || name == 'cr') {
        text += ' ';
      } else if (name == 'noBreakHyphen') {
        text += '-';
      } else if (name == 'txbxContent') {
        List<String> saved = lines;
        lines = textBoxes;
        readBlocks(child);
        lines = saved;
      } else {
        text += inlineText(child, textBoxes);
      }
    }
    return text;
  }

  /**
   * Deleted revisions, field instructions, the legacy copy of drawings, and comment/footnote references.
   */
  private static Boolean isSkipped(Dom.XmlNode node) {
    String name = node.getName();
    if (node.getNamespace() == MC) {
      return name == 'Fallback';
    }
    return name == 'del' ||
      name == 'delText' ||
      name == 'instrText' ||
      name == 'sectPr' ||
      name == 'commentReference' ||
      name == 'footnoteReference' ||
      name == 'endnoteReference';
  }

  private static Boolean isListItem(Dom.XmlNode paragraph) {
    Dom.XmlNode properties = paragraph.getChildElement('pPr', W);
    return properties != null && properties.getChildElement('numPr', W) != null;
  }

  private static String normalize(String text) {
    return text == null
      ? ''
      : text.replace(' ', ' ').replaceAll('[ \\t]+', ' ').trim();
  }

  private static List<String> distinct(List<String> input) {
    Set<String> seen = new Set<String>();
    List<String> out = new List<String>();
    for (String line : input) {
      if (seen.add(line)) {
        out.add(line);
      }
    }
    return out;
  }
}
