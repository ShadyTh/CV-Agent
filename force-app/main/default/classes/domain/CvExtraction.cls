/**
 * Raw output of the CV_Extract_Candidate_Card prompt template: what the LLM read, with the line numbers and short
 * quotes it cites. Nothing here is trusted. CandidateCardAnalyzer verifies every reference against the CV text and
 * derives the Candidate Card; the LLM never computes totals, statuses or scores.
 *
 * Field names avoid Apex reserved words ("startDate"/"endDate" rather than "start"/"end").
 */
public inherited sharing class CvExtraction {
  public Item fullName;
  public Item email;
  public Item phone;
  public Item location;
  public List<Item> links;
  public Item headline;
  public Item currentCompany;
  /** Two or three neutral sentences written by the LLM */
  public String summary;
  /** Total experience as the CV states it, e.g. "8+ years" */
  public Item claimedExperience;
  public List<RoleItem> experience;
  public List<SkillItem> skills;
  public List<EducationItem> education;
  public List<Item> certifications;
  public List<Item> languages;
  /** Must be the last key and true; anything else means the output was cut off */
  public Boolean complete;

  // Skill mention contexts
  public static final String CONTEXT_ROLE = 'ROLE';
  public static final String CONTEXT_SKILLS_LIST = 'SKILLS_LIST';
  public static final String CONTEXT_SUMMARY = 'SUMMARY';
  public static final String CONTEXT_LEARNING = 'LEARNING';

  public class Item {
    public String value;
    public Integer line;
    public String quote;
  }

  public class RoleItem {
    public String title;
    public String company;
    public String startDate;
    public String endDate;
    public Integer lineStart;
    public Integer lineEnd;
    public List<Item> highlights;
  }

  public class SkillItem {
    public String name;
    public String category;
    /** ROLE, SKILLS_LIST, SUMMARY or LEARNING */
    public String context;
    public Integer line;
    public String quote;
  }

  public class EducationItem {
    public String degree;
    public String level;
    public String institution;
    public Integer line;
  }

  /**
   * @param json JSON object text (fences and surrounding prose already removed)
   * @return the extraction
   * @throws CvAgentException when the JSON doesn't match the schema
   */
  public static CvExtraction parse(String json) {
    try {
      CvExtraction extraction = (CvExtraction) System.JSON.deserialize(
        json,
        CvExtraction.class
      );
      if (extraction == null) {
        throw new CvAgentException('The CV extraction was empty.');
      }
      return extraction;
    } catch (JSONException e) {
      throw new CvAgentException(
        'The CV extraction was not valid JSON for the expected schema.'
      );
    } catch (TypeException e) {
      throw new CvAgentException(
        'The CV extraction had values of the wrong type.'
      );
    }
  }
}
