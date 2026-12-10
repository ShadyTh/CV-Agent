/**
 * Persists CV Agent log events. All logic lives in AuditLogSubscriber.
 */
trigger CvAgentLogTrigger on CV_Agent_Log__e(after insert) {
  AuditLogSubscriber.write(Trigger.new);
}
