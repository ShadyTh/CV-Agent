/**
 * Test access to the CvAgentTestFixtures static resource: the sample CVs' stored text, an LLM-style extraction for
 * each, their golden expectations and the demo openings. Built by scripts/build-test-fixtures.py from
 * data/sample-cvs, so the Apex tests assert the same expectations as the org-level golden check.
 */
@IsTest
public class CvAgentTestFixtures {
  public static final List<String> CV_KEYS = new List<String>{
    'sara-haddad',
    'daniel-okafor',
    'mei-lin-chen',
    'laura-bianchi',
    'hannah-schmidt'
  };

  private static Map<String, Object> data;

  public static Map<String, Object> data() {
    if (data == null) {
      StaticResource resource = [
        SELECT Body
        FROM StaticResource
        WHERE Name = 'CvAgentTestFixtures'
        LIMIT 1
      ];
      data = (Map<String, Object>) JSON.deserializeUntyped(
        resource.Body.toString()
      );
    }
    return data;
  }

  /** The date "Present" means in the fixtures (December 2026). */
  public static Date asOf() {
    return Date.valueOf((String) data().get('asOf'));
  }

  public static Map<String, Object> cv(String key) {
    for (Object item : (List<Object>) data().get('cvs')) {
      Map<String, Object> cv = (Map<String, Object>) item;
      if (cv.get('key') == key) {
        return cv;
      }
    }
    throw new IllegalArgumentException('Unknown fixture CV: ' + key);
  }

  public static String text(String key) {
    return (String) cv(key).get('text');
  }

  /**
   * @param key fixture CV
   * @return the LLM-style extraction as the extraction template would return it
   */
  public static String extractionJson(String key) {
    return JSON.serialize(cv(key).get('extraction'));
  }

  /**
   * @param name a sample file stored in the fixtures, e.g. "daniel-okafor.docx"
   * @return its bytes
   */
  public static Blob file(String name) {
    Map<String, Object> files = (Map<String, Object>) data().get('files');
    return EncodingUtil.base64Decode((String) files.get(name));
  }

  public static String name(String key) {
    return (String) cv(key).get('name');
  }

  public static Map<String, Object> expected(String key) {
    return (Map<String, Object>) cv(key).get('expected');
  }

  public static CvExtraction extraction(String key) {
    return CvExtraction.parse(JSON.serialize(cv(key).get('extraction')));
  }

  /**
   * @param key fixture CV key
   * @return the Candidate Card the analyzer builds from the fixture extraction, with the real alias metadata
   */
  public static CandidateCard analyze(String key) {
    CandidateCardAnalyzer.Context context = new CandidateCardAnalyzer.Context();
    context.asOf = asOf();
    context.fileName = (String) cv(key).get('file');
    context.textSource = (String) cv(key).get('textSource');
    context.extractionVersion = 'fixture';
    return new CandidateCardAnalyzer(
        SkillNormalizer.get(),
        CvAgentSettings.get()
      )
      .analyze(extraction(key), new CvText(text(key)), context);
  }

  /**
   * @param name demo opening title (from scripts/apex/seed-demo.apex)
   * @return its criteria
   */
  public static RoleCriteria opening(String name) {
    for (Object item : (List<Object>) data().get('openings')) {
      Map<String, Object> opening = (Map<String, Object>) item;
      if (opening.get('name') == name) {
        RoleCriteria criteria = new RoleCriteria();
        criteria.roleTitle = name;
        criteria.mustHaves = RoleCriteria.parseList(
          (String) opening.get('mustHaves')
        );
        criteria.niceToHaves = RoleCriteria.parseList(
          (String) opening.get('niceToHaves')
        );
        criteria.minYears = opening.get('minYears') == null
          ? null
          : Decimal.valueOf(String.valueOf(opening.get('minYears')));
        criteria.educationLevel = (String) opening.get('educationLevel');
        criteria.additionalCriteria = (String) opening.get(
          'additionalCriteria'
        );
        return criteria;
      }
    }
    throw new IllegalArgumentException('Unknown fixture opening: ' + name);
  }

  /**
   * @param name demo opening title
   * @return an unsaved Job_Opening__c with that opening's criteria
   */
  public static Job_Opening__c openingRecord(String name) {
    RoleCriteria criteria = opening(name);
    return new Job_Opening__c(
      Name = name,
      Status__c = 'Open',
      Must_Have_Skills__c = String.join(criteria.mustHaves, '\n'),
      Nice_To_Have_Skills__c = String.join(criteria.niceToHaves, '\n'),
      Min_Years_Experience__c = criteria.minYears,
      Required_Education_Level__c = criteria.educationLevel,
      Additional_Criteria__c = criteria.additionalCriteria
    );
  }

  /**
   * Saves processed candidates for fixture CVs as the pipeline would: CV text, the analyzer's card, the header
   * fields and the skill rows (Ready, or Needs Review for the CV with text aimed at AI tools).
   * @param openingId opening they applied to
   * @param keys fixture CV keys
   * @return the saved candidates by fixture key
   */
  public static Map<String, Candidate__c> insertCandidates(
    Id openingId,
    List<String> keys
  ) {
    List<Candidate__c> rows = new List<Candidate__c>();
    for (String key : keys) {
      rows.add(
        new Candidate__c(
          Name = name(key),
          Job_Opening__c = openingId,
          Processing_Status__c = 'Processing',
          Dedupe_Key__c = openingId + '|' + key,
          Source_File_Name__c = (String) cv(key).get('file'),
          Source_File_Type__c = ((String) cv(key).get('file'))
            .substringAfterLast('.')
            .toUpperCase(),
          Text_Source__c = (String) cv(key).get('textSource'),
          CV_Text__c = text(key)
        )
      );
    }
    insert rows;
    Map<String, Candidate__c> byKey = new Map<String, Candidate__c>();
    for (Integer i = 0; i < keys.size(); i++) {
      CandidateRepository.saveCard(rows[i], analyze(keys[i]));
      byKey.put(keys[i], rows[i]);
    }
    return byKey;
  }

  public static Map<String, Object> evaluations() {
    return (Map<String, Object>) data().get('evaluations');
  }

  /**
   * Well-formed record ids for tests that need no DML.
   * @param type object type
   * @param n sequence number
   * @return an id such as a01000000000001AAA
   */
  public static Id fakeId(SObjectType type, Integer n) {
    String num = String.valueOf(n);
    return Id.valueOf(
      type.getDescribe().getKeyPrefix() + '0'.repeat(12 - num.length()) + num
    );
  }

  /**
   * Scoring inputs for every fixture CV, with ids in fixture order.
   */
  public class Pool implements ScoringEngine.CvTextSource {
    public List<ScoringEngine.CandidateInput> inputs = new List<ScoringEngine.CandidateInput>();
    public Map<Id, String> keyById = new Map<Id, String>();
    public Integer loads = 0;

    public Pool(List<String> keys) {
      Integer n = 0;
      for (String key : keys) {
        Id candidateId = fakeId(Candidate__c.SObjectType, ++n);
        keyById.put(candidateId, key);
        inputs.add(
          new ScoringEngine.CandidateInput(candidateId, name(key), analyze(key))
        );
      }
    }

    public CvText load(Id candidateId) {
      loads++;
      return keyById.containsKey(candidateId)
        ? new CvText(text(keyById.get(candidateId)))
        : null;
    }

    public List<EvaluationResult> evaluate(RoleCriteria criteria) {
      return new ScoringEngine(
          CvAgentSettings.get(),
          SkillNormalizer.get(),
          this
        )
        .evaluate(criteria, inputs);
    }
  }

  /**
   * In-memory CV text source for unit tests.
   */
  public class TextSource implements ScoringEngine.CvTextSource {
    public Map<Id, String> texts = new Map<Id, String>();
    public Integer loads = 0;

    public CvText load(Id candidateId) {
      loads++;
      return texts.containsKey(candidateId)
        ? new CvText(texts.get(candidateId))
        : null;
    }
  }
}
