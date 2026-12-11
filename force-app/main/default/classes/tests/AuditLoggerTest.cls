@IsTest
private class AuditLoggerTest {
  @IsTest
  static void entriesArePublishedAndWrittenToTheLog() {
    Id openingId = CvAgentTestFixtures.fakeId(Job_Opening__c.SObjectType, 7);
    AuditLogger.continueCorrelation('corr-123');

    Test.startTest();
    AuditLogger.start('EvaluateCandidates', AuditLogger.Channel.AGENT)
      .related(openingId)
      .summary(
        '5 candidates ranked for sara.haddad@example.com, call +31 6 1234 5678'
      )
      .rubric('R-1234abcd')
      .template('CV_Answer_Question')
      .success();
    AuditLogger.start('CvProcessingJob', AuditLogger.Channel.ASYNC_JOB)
      .failure(new CvAgentException('Boom'));
    AuditLogger.Entry partial = AuditLogger.start(
      'IngestCvs',
      AuditLogger.Channel.UI
    );
    partial.partial('2 of 3 files queued');
    partial.success(); // ignored: an entry completes once
    AuditLogger.flush();
    AuditLogger.flush(); // nothing left to publish
    Test.stopTest();

    Map<String, Agent_Audit_Log__c> byAction = new Map<String, Agent_Audit_Log__c>();
    for (Agent_Audit_Log__c log : [
      SELECT
        Action__c,
        Level__c,
        Outcome__c,
        Channel__c,
        User__c,
        Correlation_Id__c,
        Related_Record_Id__c,
        Summary__c,
        Error_Type__c,
        Error_Message__c,
        Rubric_Version__c,
        Prompt_Template__c,
        Duration_Ms__c
      FROM Agent_Audit_Log__c
    ]) {
      byAction.put(log.Action__c, log);
    }
    Assert.areEqual(3, byAction.size());

    Agent_Audit_Log__c success = byAction.get('EvaluateCandidates');
    Assert.areEqual('INFO', success.Level__c);
    Assert.areEqual('Success', success.Outcome__c);
    Assert.areEqual('Agent', success.Channel__c);
    Assert.areEqual(
      UserInfo.getUserId(),
      success.User__c,
      'The user travels in the event payload'
    );
    Assert.areEqual('corr-123', success.Correlation_Id__c);
    Assert.areEqual(String.valueOf(openingId), success.Related_Record_Id__c);
    Assert.areEqual(
      '5 candidates ranked for [email], call [phone]',
      success.Summary__c,
      'Contact details are redacted'
    );
    Assert.areEqual('R-1234abcd', success.Rubric_Version__c);
    Assert.areEqual('CV_Answer_Question', success.Prompt_Template__c);
    Assert.isNotNull(success.Duration_Ms__c);

    Agent_Audit_Log__c failure = byAction.get('CvProcessingJob');
    Assert.areEqual('ERROR', failure.Level__c);
    Assert.areEqual('Failure', failure.Outcome__c);
    Assert.areEqual('Async Job', failure.Channel__c);
    Assert.areEqual('CvAgentException', failure.Error_Type__c);
    Assert.areEqual('Boom', failure.Error_Message__c);

    Agent_Audit_Log__c partialLog = byAction.get('IngestCvs');
    Assert.areEqual('Partial', partialLog.Outcome__c);
    Assert.areEqual('WARN', partialLog.Level__c);
    Assert.areEqual('2 of 3 files queued', partialLog.Error_Message__c);
  }

  @IsTest
  static void correlationIdIsStablePerTransaction() {
    String first = AuditLogger.correlationId();

    Assert.areEqual(first, AuditLogger.correlationId());
    Assert.areEqual(36, first.length(), 'UUID');
    AuditLogger.continueCorrelation(' ');
    Assert.areEqual(
      first,
      AuditLogger.correlationId(),
      'Blank ids are ignored'
    );
  }

  @IsTest
  static void redactionAndTruncation() {
    Assert.isNull(AuditLogger.redact(' ', 10));
    Assert.areEqual(
      'Mail [email] now',
      AuditLogger.redact('Mail a.b+c@example.co.uk now', 100)
    );
    Assert.areEqual(
      'Year 2026 and id 12',
      AuditLogger.redact('Year 2026 and id 12', 100),
      'Short numbers stay'
    );
    Assert.areEqual(10, AuditLogger.redact('x'.repeat(50), 10).length());
  }

  // A made-up id: the test only checks that the subscriber copies it.
  @SuppressWarnings('PMD.AvoidHardcodingId')
  @IsTest
  static void subscriberDropsValuesThatDoNotFit() {
    Agent_Audit_Log__c log = AuditLogSubscriber.toLog(
      new CV_Agent_Log__e(
        Action__c = 'X',
        Level__c = 'DEBUG',
        Outcome__c = 'Maybe',
        Channel__c = 'Email',
        User_Id__c = '001000000000001'
      )
    );

    Assert.isNull(log.Level__c);
    Assert.isNull(log.Outcome__c);
    Assert.isNull(log.Channel__c);
    Assert.isNull(log.User__c, 'Only user ids are kept');
    Assert.isNull(
      AuditLogSubscriber.toLog(
          new CV_Agent_Log__e(User_Id__c = '005-not-an-id')
        )
        .User__c
    );
  }
}
