/**
 * Turns an uploaded CV file into the plain text that becomes the CV's source of truth (Candidate__c.CV_Text__c).
 *
 * - PDF: transcribed by the CV_Transcribe_Document prompt template, which reads the file itself. The transcription
 *   ends with an end marker, so a cut-off transcription is detected, and it answers a "no content" marker when the
 *   model could only see the file's record details.
 * - DOCX: parsed in Apex (DocxTextExtractor).
 * - TXT: read as UTF-8.
 * Legacy .doc never gets here: intake rejects it with a "convert to PDF or DOCX" message.
 */
public inherited sharing class CvTextExtractor {
  public static final String FILE_INPUT = 'CvFile';
  private static final Integer MIN_CHARACTERS = 80;

  /**
   * The cleaned text and where it came from.
   */
  public class Result {
    public String text;
    /** CandidateCardAnalyzer.TEXT_SOURCE_LLM or TEXT_SOURCE_DETERMINISTIC */
    public String textSource;
    /** True when the transcription stopped before the end marker */
    public Boolean truncated = false;
    public Integer repeatedLinesRemoved = 0;
  }

  /**
   * @param fileType Source_File_Type__c: PDF, DOCX or TXT
   * @param contentDocumentId the uploaded file
   * @return cleaned text
   * @throws CvAgentException with a recruiter-friendly message when no usable text can be read
   * @throws LlmException when the transcription call fails (may be retryable)
   */
  public Result extract(String fileType, Id contentDocumentId) {
    Result result = new Result();
    CvText.Cleaned cleaned;
    if (fileType == 'PDF') {
      result.textSource = CandidateCardAnalyzer.TEXT_SOURCE_LLM;
      cleaned = transcribe(contentDocumentId);
    } else if (fileType == 'DOCX') {
      result.textSource = CandidateCardAnalyzer.TEXT_SOURCE_DETERMINISTIC;
      cleaned = CvText.clean(
        new DocxTextExtractor().extract(latestData(contentDocumentId))
      );
      cleaned.endMarkerFound = true;
    } else if (fileType == 'TXT') {
      result.textSource = CandidateCardAnalyzer.TEXT_SOURCE_DETERMINISTIC;
      cleaned = CvText.clean(readUtf8(latestData(contentDocumentId)));
      cleaned.endMarkerFound = true;
    } else {
      throw new CvAgentException(
        'This file type can\'t be processed. Upload the CV as PDF or DOCX.'
      );
    }
    if (cleaned.text.replaceAll('\\s', '').length() < MIN_CHARACTERS) {
      throw new CvAgentException(
        'No readable text was found in the file. If it is a scan, upload a clearer copy or a text-based PDF.'
      );
    }
    result.text = cleaned.text;
    result.truncated = !cleaned.endMarkerFound;
    result.repeatedLinesRemoved = cleaned.repeatedLinesRemoved;
    return result;
  }

  private CvText.Cleaned transcribe(Id contentDocumentId) {
    LlmGateway.Response response = LlmGateway.generate(
      new LlmGateway.Request(CvAgentSettings.get().transcribeTemplate)
        .withRecord(FILE_INPUT, contentDocumentId)
    );
    CvText.Cleaned cleaned = CvText.clean(response.text);
    // The file's own id in the text means the model transcribed the record details instead of the pages.
    Boolean recordDetailsOnly = cleaned.text.contains(
      String.valueOf(contentDocumentId).left(15)
    );
    if (cleaned.noContent || recordDetailsOnly) {
      throw new CvAgentException(
        'The PDF\'s pages could not be read. Open the file to check it isn\'t protected or empty, then upload it again.'
      );
    }
    if (response.cutOff()) {
      cleaned.endMarkerFound = false;
    }
    return cleaned;
  }

  private static Blob latestData(Id contentDocumentId) {
    List<ContentVersion> versions = [
      SELECT VersionData
      FROM ContentVersion
      WHERE ContentDocumentId = :contentDocumentId AND IsLatest = TRUE
      WITH USER_MODE
      LIMIT 1
    ];
    if (versions.isEmpty()) {
      throw new CvAgentException(
        'The CV file is no longer available. Upload it again.'
      );
    }
    return versions[0].VersionData;
  }

  private static String readUtf8(Blob data) {
    try {
      return data.toString();
    } catch (Exception e) {
      throw new CvAgentException(
        'The text file is not UTF-8 encoded. Save it as UTF-8, PDF or DOCX and upload it again.'
      );
    }
  }
}
