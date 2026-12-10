/**
 * Processes one uploaded CV: file → CV text → raw extraction → verified Candidate Card → saved records.
 *
 * One execution does both stages (prompt template calls are not callouts and work after uncommitted DML, see
 * README "Platform findings"):
 *   TEXT       PDF → transcription template; DOCX → Apex parser; TXT → as is. Saved to CV_Text__c first, so a
 *              retry never transcribes again.
 *   STRUCTURE  numbered text → extraction template → JSON → CandidateCardAnalyzer → candidate fields + skills.
 * AI failures that may pass on a second try (service errors, cut-off or malformed JSON) re-enqueue this job while
 * the chain budget lasts (Developer Edition allows a chain depth of 5). Anything else marks the candidate Failed
 * with a reason a recruiter can act on. A Finalizer catches what can't be caught here (CPU or heap limits).
 */
public with sharing class CvProcessingJob implements Queueable, Database.AllowsCallouts {
  public static final String ACTION = 'ProcessCv';

  private final Id candidateId;
  private final String correlationId;
  private final Integer attempt;
  /** Remembered across retries: the transcription stopped before its end marker */
  private Boolean textTruncated;

  /**
   * @param candidateId placeholder candidate created at intake
   * @param correlationId correlation id of the intake request, for the audit log
   */
  public CvProcessingJob(Id candidateId, String correlationId) {
    this(candidateId, correlationId, 1, false);
  }

  @TestVisible
  private CvProcessingJob(
    Id candidateId,
    String correlationId,
    Integer attempt,
    Boolean textTruncated
  ) {
    this.candidateId = candidateId;
    this.correlationId = correlationId;
    this.attempt = attempt;
    this.textTruncated = textTruncated;
  }

  /**
   * @param context queueable context; null when a test runs the job directly (no finalizer then)
   */
  public void execute(QueueableContext context) {
    AuditLogger.continueCorrelation(correlationId);
    if (context != null) {
      System.attachFinalizer(
        new CvProcessingFinalizer(candidateId, correlationId)
      );
    }
    AuditLogger.Entry log = AuditLogger.start(
        ACTION,
        AuditLogger.Channel.ASYNC_JOB
      )
      .related(candidateId)
      .template(CvAgentSettings.get().extractTemplate);
    try {
      process(log);
    } catch (LlmException e) {
      if (
        e.isRetryable() &&
        attempt < CvAgentSettings.get().chainBudget &&
        queueRetry()
      ) {
        log.summary('attempt=' + attempt + ' retry queued')
          .partial(e.getMessage());
      } else {
        fail(e.getMessage(), e, log);
      }
    } catch (CvAgentException e) {
      fail(e.getMessage(), e, log);
    } catch (Exception e) {
      fail(
        'Processing failed unexpectedly. Try again; if it keeps failing, contact your administrator.',
        e,
        log
      );
    } finally {
      AuditLogger.flush();
    }
  }

  private void process(AuditLogger.Entry log) {
    Candidate__c candidate = CandidateRepository.forProcessing(candidateId);
    if (candidate == null || !isPending(candidate.Processing_Status__c)) {
      log.summary('skipped: candidate deleted or already processed').success();
      return;
    }
    CandidateRepository.markProcessing(candidateId);

    if (String.isBlank(candidate.CV_Text__c)) {
      CvTextExtractor.Result text = new CvTextExtractor()
        .extract(
          candidate.Source_File_Type__c,
          candidate.Source_Document_Id__c
        );
      CandidateRepository.saveText(candidate, text);
      textTruncated = text.truncated;
    }

    CvText cvText = new CvText(candidate.CV_Text__c);
    CvExtraction extraction = new CandidateCardExtractor().extract(cvText);
    CandidateCard card = new CandidateCardAnalyzer(
        SkillNormalizer.get(),
        CvAgentSettings.get()
      )
      .analyze(extraction, cvText, context(candidate));

    Savepoint beforeSave = Database.setSavepoint();
    try {
      CandidateRepository.saveCard(candidate, card);
    } catch (Exception e) {
      Database.rollback(beforeSave);
      throw e;
    }
    log.summary(
        'attempt=' +
          attempt +
          ' status=' +
          card.processingStatus() +
          ' lines=' +
          cvText.lineCount() +
          ' skills=' +
          card.skills.size() +
          ' issues=' +
          card.dataQuality.issues.size()
      )
      .success();
  }

  /**
   * @return false when the platform refuses another job in this chain (its stack depth limit was reached)
   */
  private Boolean queueRetry() {
    try {
      System.enqueueJob(
        new CvProcessingJob(
          candidateId,
          correlationId,
          attempt + 1,
          textTruncated
        )
      );
      return true;
    } catch (AsyncException e) {
      return false;
    }
  }

  private CandidateCardAnalyzer.Context context(Candidate__c candidate) {
    CandidateCardAnalyzer.Context ctx = new CandidateCardAnalyzer.Context();
    ctx.fileName = candidate.Source_File_Name__c;
    ctx.contentDocumentId = candidate.Source_Document_Id__c;
    ctx.textSource = candidate.Text_Source__c;
    ctx.promptTemplate = CvAgentSettings.get().extractTemplate;
    ctx.extractionVersion =
      'card v' +
      CandidateCard.SCHEMA_VERSION +
      ' / ' +
      ctx.promptTemplate;
    ctx.textTruncated = textTruncated == true;
    return ctx;
  }

  private void fail(String reason, Exception error, AuditLogger.Entry log) {
    CandidateRepository.markFailed(candidateId, reason);
    log.summary('attempt=' + attempt).failure(error);
  }

  private static Boolean isPending(String status) {
    return status == CandidateRepository.STATUS_QUEUED ||
      status == CandidateRepository.STATUS_PROCESSING;
  }
}
