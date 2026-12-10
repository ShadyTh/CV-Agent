/**
 * Reads and writes recruiter bookmarks.
 *
 * A bookmark's snapshot (score, tier, reasoning, overview) is read-only for recruiters, so that it always matches the
 * evaluation it was taken from; BookmarkService builds it on the server and inserts it in system mode after checking
 * that the user may create bookmarks and can read the evaluation. What the recruiter writes (notes, status) is
 * updated in user mode: only the owner can change it.
 */
public inherited sharing class BookmarkRepository {
  /**
   * @param uniqueKey evaluation id | user id
   * @return the bookmark, or null
   */
  public static Candidate_Bookmark__c byKey(String uniqueKey) {
    List<Candidate_Bookmark__c> rows = [
      SELECT Id, Name, Recruiter_Notes__c, Status__c, OwnerId
      FROM Candidate_Bookmark__c
      WHERE Unique_Key__c = :uniqueKey
      WITH USER_MODE
      LIMIT 1
    ];
    return rows.isEmpty() ? null : rows[0];
  }

  /**
   * @param bookmark the new bookmark with its snapshot
   * @return the save result (a duplicate key is reported, not thrown)
   */
  public static Database.SaveResult insertSnapshot(
    Candidate_Bookmark__c bookmark
  ) {
    return Database.insert(bookmark, false, AccessLevel.SYSTEM_MODE);
  }

  /**
   * @param changes the bookmark id with new notes and/or status
   */
  public static void updateOwnFields(Candidate_Bookmark__c changes) {
    Database.update(changes, AccessLevel.USER_MODE);
  }
}
