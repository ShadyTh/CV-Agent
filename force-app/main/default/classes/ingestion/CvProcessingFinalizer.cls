/**
 * Runs after every CvProcessingJob execution. When the job died from something it couldn't catch (CPU time or
 * heap limits), its work was rolled back, so the candidate would stay "Queued" forever; this marks it Failed with
 * a reason and logs the error.
 */
public with sharing class CvProcessingFinalizer implements Finalizer {
  private final Id candidateId;
  private final String correlationId;

  public CvProcessingFinalizer(Id candidateId, String correlationId) {
    this.candidateId = candidateId;
    this.correlationId = correlationId;
  }

  public void execute(FinalizerContext context) {
    if (context.getResult() != ParentJobResult.UNHANDLED_EXCEPTION) {
      return;
    }
    AuditLogger.continueCorrelation(correlationId);
    AuditLogger.Entry log = AuditLogger.start(
        CvProcessingJob.ACTION,
        AuditLogger.Channel.ASYNC_JOB
      )
      .related(candidateId)
      .summary('job stopped by an unhandled error');
    try {
      CandidateRepository.markFailed(
        candidateId,
        'Processing stopped unexpectedly. Try again; if it keeps failing, the file may be too large or complex: upload it as a smaller PDF.'
      );
      log.failure(context.getException());
    } catch (Exception e) {
      log.failure(e);
    } finally {
      AuditLogger.flush();
    }
  }
}
