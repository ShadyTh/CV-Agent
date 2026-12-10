@IsTest
private class CvAgentSettingsTest {
  @IsTest
  static void shippedRecordMatchesTheCodeDefaults() {
    CvAgentSettings shipped = CvAgentSettings.get();
    CvAgentSettings.useForTest(new CV_Agent_Setting__mdt());
    CvAgentSettings defaults = CvAgentSettings.get();

    Assert.areEqual(
      defaults.rubricVersion(),
      shipped.rubricVersion(),
      'CMDT Default record and code defaults agree'
    );
    Assert.areEqual(defaults.maxFilesPerBatch, shipped.maxFilesPerBatch);
    Assert.areEqual(defaults.chainBudget, shipped.chainBudget);
    Assert.areEqual(defaults.extractTemplate, shipped.extractTemplate);
    Assert.isTrue(
      defaults.weightMustHave +
      defaults.weightExperience +
      defaults.weightNiceToHave + defaults.weightEducation == 100
    );
    Assert.areEqual('CV_Transcribe_Document', defaults.transcribeTemplate);
  }

  @IsTest
  static void rubricVersionTracksScoringValuesOnly() {
    CvAgentSettings.useForTest(
      new CV_Agent_Setting__mdt(Listed_Only_Credit__c = 0.6)
    );
    String base = CvAgentSettings.get().rubricVersion();
    CvAgentSettings.useForTest(
      new CV_Agent_Setting__mdt(
        Listed_Only_Credit__c = 0.60,
        Max_Files_Per_Batch__c = 5
      )
    );
    String sameScoring = CvAgentSettings.get().rubricVersion();
    CvAgentSettings.useForTest(
      new CV_Agent_Setting__mdt(Listed_Only_Credit__c = 0.7)
    );
    String changed = CvAgentSettings.get().rubricVersion();

    Assert.isTrue(Pattern.matches('R-[0-9a-f]{8}', base), base);
    Assert.areEqual(
      base,
      sameScoring,
      '0.6 and 0.60 hash the same; file limits are not part of the rubric'
    );
    Assert.areNotEqual(base, changed);
    Assert.areEqual(
      20,
      CvAgentSettings.get().maxFilesPerBatch,
      'Each override replaces the previous one'
    );
  }
}
