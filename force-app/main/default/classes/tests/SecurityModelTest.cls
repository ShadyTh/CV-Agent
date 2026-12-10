/**
 * The access model a recruiter gets from CV_Agent_Recruiter alone (on a Standard User profile):
 * - scored, AI-derived and snapshot fields are read-only; contact fields and bookmark notes are editable;
 * - evaluations and skills can't be created or changed by users (services write them after their checks);
 * - bookmarks can't be deleted (archive instead), candidates can (erasure requests);
 * - the audit log is invisible.
 */
@IsTest
private class SecurityModelTest {
  @IsTest
  static void recruiterFieldAccessProtectsDerivedData() {
    User recruiter = TestDataFactory.recruiter();

    System.runAs(recruiter) {
      Map<String, Schema.SObjectField> candidate = Schema.SObjectType.Candidate__c.fields.getMap();
      for (
        String field : new List<String>{ 'Email__c', 'Phone__c', 'Location__c' }
      ) {
        Assert.isTrue(
          candidate.get(field).getDescribe().isUpdateable(),
          field + ' should be editable'
        );
      }
      for (
        String field : new List<String>{
          'Total_Experience_Years__c',
          'Card_JSON__c',
          'CV_Text__c',
          'Data_Confidence__c',
          'Has_Suspicious_Content__c',
          'Processing_Status__c',
          'Highest_Education_Level__c'
        }
      ) {
        DescribeFieldResult describe = candidate.get(field).getDescribe();
        Assert.isTrue(describe.isAccessible(), field + ' should be readable');
        Assert.isFalse(describe.isUpdateable(), field + ' must be read-only');
      }

      Map<String, Schema.SObjectField> bookmark = Schema.SObjectType.Candidate_Bookmark__c.fields.getMap();
      Assert.isTrue(
        bookmark.get('Recruiter_Notes__c').getDescribe().isUpdateable()
      );
      Assert.isTrue(bookmark.get('Status__c').getDescribe().isUpdateable());
      for (
        String field : new List<String>{
          'Score__c',
          'Evaluation_Reasoning__c',
          'Candidate_Overview__c'
        }
      ) {
        Assert.isFalse(
          bookmark.get(field).getDescribe().isUpdateable(),
          field + ' is a snapshot'
        );
      }

      Assert.isFalse(Schema.SObjectType.Candidate_Evaluation__c.isCreateable());
      Assert.isFalse(Schema.SObjectType.Candidate_Evaluation__c.isUpdateable());
      Assert.isFalse(Schema.SObjectType.Candidate_Skill__c.isCreateable());
      Assert.isFalse(
        Schema.SObjectType.Candidate__c.isCreateable(),
        'Candidates come from the pipeline'
      );
      Assert.isTrue(Schema.SObjectType.Candidate__c.isDeletable());
      Assert.isTrue(Schema.SObjectType.Candidate_Bookmark__c.isCreateable());
      Assert.isFalse(
        Schema.SObjectType.Candidate_Bookmark__c.isDeletable(),
        'Archive, do not delete'
      );
      Assert.isFalse(Schema.SObjectType.Agent_Audit_Log__c.isAccessible());
      // Without Create, EventBus.publish fails and the audit entry is lost. Salesforce drops Create without Read.
      Assert.isTrue(Schema.SObjectType.CV_Agent_Log__e.isCreateable());
    }
  }

  @IsTest
  static void userModeDmlEnforcesTheModel() {
    User recruiter = TestDataFactory.recruiter();
    Job_Opening__c opening = TestDataFactory.opening('Platform Engineer');
    insert opening;
    Candidate__c candidate = TestDataFactory.candidate(
      opening.Id,
      'Alex Example'
    );
    candidate.OwnerId = recruiter.Id;
    insert candidate;

    System.runAs(recruiter) {
      Candidate__c contactFix = new Candidate__c(
        Id = candidate.Id,
        Email__c = 'alex@example.com'
      );
      Assert.isTrue(
        Database.update(contactFix, false, AccessLevel.USER_MODE).isSuccess(),
        'Contact fixes allowed'
      );

      Candidate__c scoreEdit = new Candidate__c(
        Id = candidate.Id,
        Total_Experience_Years__c = 20
      );
      Assert.isFalse(
        Database.update(scoreEdit, false, AccessLevel.USER_MODE).isSuccess(),
        'Derived data blocked'
      );

      Job_Opening__c own = TestDataFactory.opening('Recruiter opening');
      Assert.isTrue(
        Database.insert(own, false, AccessLevel.USER_MODE).isSuccess(),
        'Recruiters create openings'
      );

      Job_Opening__c others = new Job_Opening__c(
        Id = opening.Id,
        Status__c = 'Closed'
      );
      Assert.isFalse(
        Database.update(others, false, AccessLevel.USER_MODE).isSuccess(),
        'Public read only: only the owner edits'
      );
      Assert.areEqual(
        1,
        [
          SELECT COUNT()
          FROM Job_Opening__c
          WHERE Id = :opening.Id
          WITH USER_MODE
        ],
        'But reads'
      );
    }
  }
}
