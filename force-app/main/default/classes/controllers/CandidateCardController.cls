/**
 * Backs the candidateCard component on the Candidate page.
 */
public with sharing class CandidateCardController {
  /**
   * What the card component shows: processing state, the source file and the card JSON.
   */
  public class CardView {
    @AuraEnabled
    public Id candidateId;
    @AuraEnabled
    public String name;
    @AuraEnabled
    public String status;
    @AuraEnabled
    public String message;
    @AuraEnabled
    public String fileName;
    @AuraEnabled
    public String fileType;
    @AuraEnabled
    public String sourceDocumentId;
    @AuraEnabled
    public String textSource;
    @AuraEnabled
    public Datetime processedAt;
    /** Candidate Card JSON (schema v1); null until processing finishes */
    @AuraEnabled
    public String cardJson;
    /** The stored CV text every line reference points into */
    @AuraEnabled
    public String cvText;
    @AuraEnabled
    public Boolean canRetry;
  }

  /**
   * Not cacheable: the card changes when processing finishes or the CV is processed again.
   * @param candidateId candidate
   * @return the card view
   */
  @AuraEnabled
  public static CardView getCard(Id candidateId) {
    List<Candidate__c> rows = [
      SELECT
        Id,
        Name,
        OwnerId,
        Processing_Status__c,
        Processing_Error__c,
        Source_File_Name__c,
        Source_File_Type__c,
        Source_Document_Id__c,
        Text_Source__c,
        Processed_At__c,
        Card_JSON__c,
        CV_Text__c
      FROM Candidate__c
      WHERE Id = :candidateId
      WITH USER_MODE
    ];
    if (rows.isEmpty()) {
      AuraHandledException error = new AuraHandledException(
        'Candidate not found or not accessible.'
      );
      error.setMessage('Candidate not found or not accessible.');
      throw error;
    }
    Candidate__c candidate = rows[0];
    CardView view = new CardView();
    view.candidateId = candidate.Id;
    view.name = candidate.Name;
    view.status = candidate.Processing_Status__c;
    view.message = candidate.Processing_Error__c;
    view.fileName = candidate.Source_File_Name__c;
    view.fileType = candidate.Source_File_Type__c;
    view.sourceDocumentId = candidate.Source_Document_Id__c;
    view.textSource = candidate.Text_Source__c;
    view.processedAt = candidate.Processed_At__c;
    view.cardJson = candidate.Card_JSON__c;
    view.cvText = candidate.CV_Text__c;
    view.canRetry =
      candidate.OwnerId == UserInfo.getUserId() &&
      candidate.Processing_Status__c != CandidateRepository.STATUS_QUEUED &&
      candidate.Processing_Status__c != CandidateRepository.STATUS_PROCESSING;
    return view;
  }
}
