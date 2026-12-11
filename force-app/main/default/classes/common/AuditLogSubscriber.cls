/**
 * Writes CV_Agent_Log__e events to Agent_Audit_Log__c.
 *
 * Runs in the event trigger as the Automated Process user, which is why the triggering user travels in the
 * payload. Values that don't fit the log's restricted picklists are dropped rather than failing the insert:
 * losing one field is better than losing the entry.
 */
public inherited sharing class AuditLogSubscriber {
  private static final Set<String> LEVELS = new Set<String>{
    'INFO',
    'WARN',
    'ERROR'
  };
  private static final Set<String> OUTCOMES = new Set<String>{
    'Success',
    'Partial',
    'Failure'
  };
  private static final Set<String> CHANNELS = new Set<String>{
    'Agent',
    'UI',
    'Async Job',
    'System'
  };

  /**
   * @param events delivered events
   */
  // When the audit log itself can't be written, the debug log is the only place left to report it.
  @SuppressWarnings('PMD.AvoidDebugStatements')
  public static void write(List<CV_Agent_Log__e> events) {
    List<Agent_Audit_Log__c> logs = new List<Agent_Audit_Log__c>();
    for (CV_Agent_Log__e event : events) {
      logs.add(toLog(event));
    }
    // System mode: the subscriber is the Automated Process user and the log object is admin-only by design;
    // the entries were produced by our own code, not by user input.
    for (
      Database.SaveResult result : Database.insert(
        logs,
        false,
        AccessLevel.SYSTEM_MODE
      )
    ) {
      if (!result.isSuccess()) {
        System.debug(
          LoggingLevel.ERROR,
          'CV Agent audit log insert failed: ' + result.getErrors()
        );
      }
    }
  }

  @TestVisible
  private static Agent_Audit_Log__c toLog(CV_Agent_Log__e event) {
    return new Agent_Audit_Log__c(
      Action__c = event.Action__c,
      Level__c = allowed(event.Level__c, LEVELS),
      Outcome__c = allowed(event.Outcome__c, OUTCOMES),
      Channel__c = allowed(event.Channel__c, CHANNELS),
      User__c = userIdOrNull(event.User_Id__c),
      Correlation_Id__c = event.Correlation_Id__c,
      Related_Record_Id__c = event.Related_Record_Id__c,
      Summary__c = event.Summary__c,
      Duration_Ms__c = event.Duration_Ms__c,
      Error_Type__c = event.Error_Type__c,
      Error_Message__c = event.Error_Message__c,
      Prompt_Template__c = event.Prompt_Template__c,
      Rubric_Version__c = event.Rubric_Version__c,
      Event_Timestamp__c = event.Event_Timestamp__c
    );
  }

  private static String allowed(String value, Set<String> values) {
    return values.contains(value) ? value : null;
  }

  private static Id userIdOrNull(String value) {
    if (String.isBlank(value) || !value.startsWith('005')) {
      return null;
    }
    try {
      return Id.valueOf(value);
    } catch (StringException e) {
      return null;
    }
  }
}
