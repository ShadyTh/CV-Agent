/**
 * Buffered audit logging for agent actions, UI calls and pipeline jobs.
 *
 * Callers record what happened (action, outcome, related record, counts, duration) and call flush() at the end
 * of the transaction. flush() publishes the buffer as CV_Agent_Log__e events. The event is "Publish Immediately",
 * so entries survive a rollback, and its trigger writes them to Agent_Audit_Log__c.
 *
 * Callers must never pass CV text, prompts or contact details. As a second line of defence, summaries and error
 * messages are redacted (email addresses, phone numbers) and truncated before they leave this class.
 *
 * Usage:
 *   AuditLogger.Entry log = AuditLogger.start('EvaluateCandidates', AuditLogger.Channel.AGENT);
 *   ... work ...
 *   log.related(openingId).summary('5 candidates ranked').success();   // or .failure(e)
 *   AuditLogger.flush();
 */
public inherited sharing class AuditLogger {
  public enum Channel {
    AGENT,
    UI,
    ASYNC_JOB,
    SYSTEM_TASK
  }

  private static final Map<Channel, String> CHANNEL_LABELS = new Map<Channel, String>{
    Channel.AGENT => 'Agent',
    Channel.UI => 'UI',
    Channel.ASYNC_JOB => 'Async Job',
    Channel.SYSTEM_TASK => 'System'
  };
  private static final Pattern EMAIL = Pattern.compile(
    '[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}'
  );
  private static final Pattern PHONE = Pattern.compile(
    '\\+?\\d[\\d ().\\-]{6,}\\d'
  );
  private static final Integer SUMMARY_MAX = 2000;
  private static final Integer MESSAGE_MAX = 255;

  @TestVisible
  private static List<CV_Agent_Log__e> buffer = new List<CV_Agent_Log__e>();
  private static String correlationId;

  /**
   * @return the correlation id of this transaction, created on first use
   */
  public static String correlationId() {
    if (correlationId == null) {
      correlationId = UUID.randomUUID().toString();
    }
    return correlationId;
  }

  /**
   * Continues a correlation started elsewhere (e.g. the controller that enqueued an async job).
   * @param id correlation id to adopt; blank values are ignored
   */
  public static void continueCorrelation(String id) {
    if (String.isNotBlank(id)) {
      correlationId = id.left(40);
    }
  }

  /**
   * Starts a log entry and its timer.
   * @param action what runs, e.g. "EvaluateCandidates" or "CvProcessingJob"
   * @param channel entry point
   * @return the entry to complete with success(), partial() or failure()
   */
  public static Entry start(String action, Channel channel) {
    return new Entry(action, channel);
  }

  /**
   * Publishes all buffered entries. Safe to call more than once; logging problems never throw.
   */
  // When the audit log itself can't be written, the debug log is the only place left to report it.
  @SuppressWarnings('PMD.AvoidDebugStatements')
  public static void flush() {
    if (buffer.isEmpty()) {
      return;
    }
    List<CV_Agent_Log__e> toPublish = buffer;
    buffer = new List<CV_Agent_Log__e>();
    for (Database.SaveResult result : EventBus.publish(toPublish)) {
      if (!result.isSuccess()) {
        System.debug(
          LoggingLevel.ERROR,
          'CV Agent log publish failed: ' + result.getErrors()
        );
      }
    }
  }

  /**
   * Removes email addresses and phone numbers, then truncates.
   * @param text text to clean
   * @param maxLength maximum length of the result
   * @return redacted text, or null for blank input
   */
  @TestVisible
  private static String redact(String text, Integer maxLength) {
    if (String.isBlank(text)) {
      return null;
    }
    String cleaned = EMAIL.matcher(text).replaceAll('[email]');
    cleaned = PHONE.matcher(cleaned).replaceAll('[phone]');
    return cleaned.abbreviate(maxLength);
  }

  private static void add(CV_Agent_Log__e event) {
    buffer.add(event);
  }

  /**
   * One log entry, completed exactly once.
   */
  public class Entry {
    private final String action;
    private final Channel entryChannel;
    private final Long startedAt;
    private Id relatedRecordId;
    private String summaryText;
    private String promptTemplate;
    private String rubricVersion;
    private Boolean completed = false;

    private Entry(String action, Channel entryChannel) {
      this.action = action;
      this.entryChannel = entryChannel;
      this.startedAt = System.currentTimeMillis();
    }

    public Entry related(Id recordId) {
      this.relatedRecordId = recordId;
      return this;
    }

    /**
     * @param text ids, counts and outcomes only; redacted and truncated anyway
     * @return this entry
     */
    public Entry summary(String text) {
      this.summaryText = text;
      return this;
    }

    public Entry template(String templateName) {
      this.promptTemplate = templateName;
      return this;
    }

    public Entry rubric(String version) {
      this.rubricVersion = version;
      return this;
    }

    public void success() {
      complete('INFO', 'Success', null, null);
    }

    public void partial(String reason) {
      complete('WARN', 'Partial', null, reason);
    }

    public void failure(Exception error) {
      complete('ERROR', 'Failure', error, null);
    }

    private void complete(
      String level,
      String outcome,
      Exception error,
      String reason
    ) {
      if (completed) {
        return;
      }
      completed = true;
      String errorMessage = error != null ? error.getMessage() : reason;
      AuditLogger.add(
        new CV_Agent_Log__e(
          Action__c = action?.left(80),
          Level__c = level,
          Outcome__c = outcome,
          Channel__c = AuditLogger.CHANNEL_LABELS.get(entryChannel),
          User_Id__c = UserInfo.getUserId(),
          Correlation_Id__c = AuditLogger.correlationId(),
          Related_Record_Id__c = relatedRecordId,
          Summary__c = AuditLogger.redact(summaryText, AuditLogger.SUMMARY_MAX),
          Duration_Ms__c = Decimal.valueOf(
            System.currentTimeMillis() - startedAt
          ),
          Error_Type__c = error?.getTypeName()?.left(120),
          Error_Message__c = AuditLogger.redact(
            errorMessage,
            AuditLogger.MESSAGE_MAX
          ),
          Prompt_Template__c = promptTemplate?.left(80),
          Rubric_Version__c = rubricVersion?.left(20),
          Event_Timestamp__c = System.now()
        )
      );
    }
  }
}
