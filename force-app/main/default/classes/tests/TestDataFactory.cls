/**
 * Records and users for tests that need the database.
 */
@IsTest
public class TestDataFactory {
  public static final String RECRUITER_PERMISSION_SET = 'CV_Agent_Recruiter';

  /**
   * A Standard User with only the CV_Agent_Recruiter permission set (no admin rights), inserted in a setup context
   * so callers can keep inserting regular records.
   * @return the inserted user
   */
  public static User recruiter() {
    User user = standardUser('Recruiter');
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert user;
      PermissionSet permissionSet = [
        SELECT Id
        FROM PermissionSet
        WHERE Name = :RECRUITER_PERMISSION_SET
      ];
      insert new PermissionSetAssignment(
        AssigneeId = user.Id,
        PermissionSetId = permissionSet.Id
      );
    }
    return user;
  }

  /**
   * A Standard User without any CV Agent permission set.
   * @return the inserted user
   */
  public static User outsider() {
    User user = standardUser('Outsider');
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert user;
    }
    return user;
  }

  private static User standardUser(String lastName) {
    Profile standardUser = [
      SELECT Id
      FROM Profile
      WHERE Name = 'Standard User'
      LIMIT 1
    ];
    String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
    return new User(
      ProfileId = standardUser.Id,
      LastName = lastName,
      FirstName = 'Test',
      Alias = lastName.left(4).toLowerCase() + unique.left(4),
      Email = lastName.toLowerCase() + unique + '@example.com',
      Username = 'cv-agent-' +
        lastName.toLowerCase() +
        '-' +
        unique +
        '@example.com.test',
      TimeZoneSidKey = 'Europe/Amsterdam',
      LocaleSidKey = 'en_US',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'en_US'
    );
  }

  /**
   * @param title opening title
   * @return an unsaved opening with Senior Salesforce Developer style criteria
   */
  public static Job_Opening__c opening(String title) {
    return new Job_Opening__c(
      Name = title,
      Status__c = 'Open',
      Must_Have_Skills__c = 'Apex\nLightning Web Components',
      Nice_To_Have_Skills__c = 'Agentforce',
      Min_Years_Experience__c = 3,
      Required_Education_Level__c = 'Bachelor'
    );
  }

  /**
   * @param openingId the opening applied to
   * @param name candidate name
   * @return an unsaved, processed candidate
   */
  public static Candidate__c candidate(Id openingId, String name) {
    return new Candidate__c(
      Name = name,
      Job_Opening__c = openingId,
      Processing_Status__c = 'Ready',
      Total_Experience_Years__c = 5,
      Dedupe_Key__c = openingId + '|' + name.replaceAll('\\s', '').toLowerCase()
    );
  }
}
