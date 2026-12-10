/**
 * Answers a recruiter's question about one or more candidates from their CVs, with references checked by Apex.
 *
 * Up to Max_Candidates_Full_Text_QA__c candidates (default 5) the model reads each full, line-numbered CV text. Up to
 * Max_Candidates_Digest_QA__c (default 30) it reads each card's verified facts instead, which carry the same CV line
 * numbers. Larger sets must be narrowed first (by name, opening or search).
 *
 * Every citation is checked against the stored CV text near the cited line (EvidenceVerifier). A citation that
 * doesn't verify, or that points at text aimed at AI tools, is dropped. An answer left with no verified citation is
 * not shown ("no evidence, no answer"), and the model's cross-candidate summary is then withheld too, because it may
 * rest on what was dropped. "Not stated in the CV" is a normal answer, not a failure.
 */
public with sharing class GroundedAnswerService {
  public static final String QUESTION_INPUT = 'Question';
  public static final String CANDIDATES_INPUT = 'Candidates';
  @TestVisible
  private static final String DECLINED_MESSAGE = 'I can\'t answer questions about age, gender, ethnicity, nationality, religion, health, disability, family status, sexual orientation or other personal characteristics: they must not influence hiring decisions, and CVs aren\'t screened for them. Ask about skills, experience or education instead.';
  /**
   * Questions about protected characteristics are declined before anything is sent to the model. The template is
   * told to decline them too; this check makes the refusal deterministic.
   */
  @TestVisible
  private static final Pattern PROTECTED_TOPIC = Pattern.compile(
    '(?i)\\b(how old|age|aged|date of birth|birth ?date|birthday|year of birth|born in|gender|sex|male|female|pregnan\\w*|religio\\w*|ethnic\\w*|racial|race(?! condition)|nationality|national origin|marital|married|spouse|children|disabilit\\w*|disabled|sexual orientation|gay|lesbian|transgender)\\b'
  );
  private static final Integer MAX_QUESTION = 500;
  private static final Integer MAX_SUMMARY = 8000;
  private static final Integer MAX_QUOTE = 100;
  private static final Pattern BLOCK_ID = Pattern.compile('\\bC(\\d{1,2})\\b');
  /** A card fact quoted with its label, e.g. Certification: "Platform Developer I" */
  private static final Pattern LABELLED_QUOTE = Pattern.compile(
    '^[\\p{L} ()/-]{1,40}:\\s*"(.+)"$'
  );
  private static final Pattern MEANINGFUL = Pattern.compile(
    '[\\p{L}\\p{N}]{3,}'
  );
  private static final List<String> PROCESSED = new List<String>{
    CandidateRepository.STATUS_READY,
    CandidateRepository.STATUS_NEEDS_REVIEW
  };

  public class Result {
    public String summary;
    public List<Id> candidateIds = new List<Id>();
    /** True when the model read the full CV texts, false when it read card facts */
    public Boolean fullText;
    public Integer citations = 0;
    public Integer verified = 0;
    public Boolean declined = false;
  }

  /**
   * One candidate as the model sees it: a block id (C1, C2...) and the text the citations point into.
   */
  private class Block {
    final String id;
    final Candidate__c candidate;
    final CvText text;
    final CandidateCard card;
    EvidenceVerifier verifier;

    Block(String id, Candidate__c candidate, CandidateCard card) {
      this.id = id;
      this.candidate = candidate;
      this.text = new CvText(candidate.CV_Text__c);
      this.card = card;
    }

    Integer verify(GroundedAnswer.Citation citation) {
      if (citation == null || String.isBlank(citation.quote)) {
        return null;
      }
      citation.quote = cleanQuote(citation.quote);
      if (!MEANINGFUL.matcher(citation.quote).find()) {
        return null;
      }
      if (verifier == null) {
        verifier = new EvidenceVerifier(text);
        verifier.ignoreLines(suspiciousLines(card));
      }
      return verifier.locateOrFind(citation.quote, citation.line);
    }
  }

  /**
   * @param question the recruiter's question
   * @param candidates candidates to answer about (queried with RecordResolver.CANDIDATE_FIELDS)
   * @return the answer with verified references, as text
   * @throws CvValidationException when there is no question, no processed candidate, or too many candidates
   * @throws LlmException when the AI service fails or returns an unreadable answer
   */
  public Result answer(String question, List<Candidate__c> candidates) {
    String q = question == null ? '' : question.normalizeSpace();
    if (String.isBlank(q)) {
      throw new CvValidationException('Ask a question about the candidates.');
    }
    if (q.length() > MAX_QUESTION) {
      throw new CvValidationException(
        'Keep the question under ' + MAX_QUESTION + ' characters.'
      );
    }
    if (PROTECTED_TOPIC.matcher(q).find()) {
      Result declined = new Result();
      declined.declined = true;
      declined.fullText = true;
      declined.summary = DECLINED_MESSAGE;
      return declined;
    }
    CvAgentSettings settings = CvAgentSettings.get();
    List<Candidate__c> ready = new List<Candidate__c>();
    List<String> skipped = new List<String>();
    for (Candidate__c candidate : candidates) {
      if (PROCESSED.contains(candidate.Processing_Status__c)) {
        ready.add(candidate);
      } else {
        skipped.add(
          candidate.Name + ' (' + candidate.Processing_Status__c + ')'
        );
      }
    }
    if (ready.isEmpty()) {
      throw new CvValidationException(
        candidates.isEmpty()
          ? 'Name the candidates, or the opening, to ask about.'
          : 'None of these candidates has a processed CV yet: ' +
            String.join(skipped, ', ') +
            '.'
      );
    }
    if (ready.size() > settings.maxCandidatesDigestQa) {
      throw new CvValidationException(
        'That is ' +
          ready.size() +
          ' candidates; I can answer about at most ' +
          settings.maxCandidatesDigestQa +
          ' at once. Name the candidates, or narrow them with a search first.'
      );
    }
    Boolean fullText = ready.size() <= settings.maxCandidatesFullTextQa;
    List<Block> blocks = blocks(ready);

    LlmGateway.Response response = LlmGateway.generate(
      new LlmGateway.Request(settings.answerTemplate)
        .withText(QUESTION_INPUT, q)
        .withText(CANDIDATES_INPUT, context(blocks, fullText))
    );
    GroundedAnswer parsed = GroundedAnswer.parse(
      LlmResponseParser.jsonObject(response?.text)
    );

    Result result = new Result();
    result.fullText = fullText;
    for (Block block : blocks) {
      result.candidateIds.add(block.candidate.Id);
    }
    result.summary = format(q, parsed, blocks, skipped, result);
    return result;
  }

  // ---------------------------------------------------------------- prompt

  private static List<Block> blocks(List<Candidate__c> ready) {
    Map<Id, Candidate__c> sources = new Map<Id, Candidate__c>(
      [
        SELECT Id, Name, CV_Text__c, Card_JSON__c, Has_Suspicious_Content__c
        FROM Candidate__c
        WHERE Id IN :ready
        WITH USER_MODE
      ]
    );
    List<Block> blocks = new List<Block>();
    for (Candidate__c candidate : ready) {
      Candidate__c source = sources.get(candidate.Id);
      if (source == null) {
        continue;
      }
      CandidateCard card;
      try {
        card = CandidateCard.fromJson(source.Card_JSON__c);
      } catch (CvAgentException unreadable) {
        card = null;
      }
      blocks.add(new Block('C' + (blocks.size() + 1), source, card));
    }
    if (blocks.isEmpty()) {
      throw new CvValidationException(
        'These candidates are not accessible to you.'
      );
    }
    return blocks;
  }

  private static String context(List<Block> blocks, Boolean fullText) {
    List<String> parts = new List<String>();
    for (Block block : blocks) {
      String body = fullText || block.card == null
        ? block.text.numbered()
        : CandidateCardFormatter.forPrompt(block.card);
      parts.add(
        '<<CANDIDATE ' + block.id + '>>\n' + body + '\n<<END ' + block.id + '>>'
      );
    }
    return String.join(parts, '\n\n');
  }

  // ---------------------------------------------------------------- answer

  private static String format(
    String question,
    GroundedAnswer parsed,
    List<Block> blocks,
    List<String> skipped,
    Result result
  ) {
    if (parsed.declined == true) {
      result.declined = true;
      return DECLINED_MESSAGE;
    }
    Map<String, GroundedAnswer.CandidateAnswer> answers = new Map<String, GroundedAnswer.CandidateAnswer>();
    for (GroundedAnswer.CandidateAnswer answer : parsed.candidates) {
      String key = answer.id?.trim()?.toUpperCase();
      if (key != null && !answers.containsKey(key)) {
        answers.put(key, answer);
      }
    }

    List<String> answerLines = new List<String>();
    Boolean withheld = false;
    for (Block block : blocks) {
      GroundedAnswer.CandidateAnswer answer = answers.get(block.id);
      String name = block.candidate.Name;
      if (
        answer == null ||
        answer.status == GroundedAnswer.NOT_STATED ||
        String.isBlank(answer.answer)
      ) {
        answerLines.add('- ' + name + ': not stated in the CV.');
        continue;
      }
      String verified = verifiedAnswer(block, answer, blocks, result);
      if (verified == null) {
        withheld = true;
        answerLines.add(
          '- ' +
            name +
            ': no supporting line was found in the CV, so the AI\'s answer is not shown.'
        );
      } else {
        answerLines.add('- ' + name + ': ' + verified);
      }
    }

    List<String> lines = new List<String>{ 'Question: ' + question };
    if (blocks.size() > 1) {
      if (withheld) {
        lines.add(
          'No overall summary: some answers could not be checked against the CVs. See each candidate below.'
        );
      } else if (String.isNotBlank(parsed.overall)) {
        lines.add(
          'Summary (AI-written from the answers below): ' +
          withNames(parsed.overall.normalizeSpace(), blocks)
        );
      }
    }
    lines.add('');
    lines.addAll(answerLines);
    lines.add('');
    lines.addAll(notes(blocks, skipped, result));
    return String.join(lines, '\n').abbreviate(MAX_SUMMARY);
  }

  /**
   * Checks the answer's citations against the CV and counts them in the result.
   * @return the answer with its verified references, or null when none was found in the CV
   */
  private static String verifiedAnswer(
    Block block,
    GroundedAnswer.CandidateAnswer answer,
    List<Block> blocks,
    Result result
  ) {
    List<String> refs = new List<String>();
    Set<Integer> seenLines = new Set<Integer>();
    Integer dropped = 0;
    for (GroundedAnswer.Citation citation : answer.evidence) {
      result.citations++;
      Integer line = block.verify(citation);
      if (line == null) {
        dropped++;
        continue;
      }
      result.verified++;
      if (seenLines.add(line)) {
        refs.add(
          'line ' +
            line +
            ': "' +
            citation.quote.trim().abbreviate(MAX_QUOTE) +
            '"'
        );
      }
    }
    if (refs.isEmpty()) {
      return null;
    }
    return withNames(answer.answer.normalizeSpace(), blocks) +
      (answer.status == GroundedAnswer.PARTLY_STATED
        ? ' (partly stated in the CV)'
        : '') +
      (dropped > 0
        ? ' (partly verified: ' +
          dropped +
          ' reference' +
          (dropped == 1 ? '' : 's') +
          ' not found in the CV)'
        : '') +
      ' [' +
      String.join(refs, '; ') +
      ']';
  }

  /** Reference totals, the answer mode, skipped candidates and suspicious-content warnings. */
  private static List<String> notes(
    List<Block> blocks,
    List<String> skipped,
    Result result
  ) {
    List<String> lines = new List<String>();
    Integer dropped = result.citations - result.verified;
    lines.add(
      result.citations == 0
        ? 'No references: none of these CVs states this.'
        : 'References: ' +
          result.verified +
          ' of ' +
          result.citations +
          ' verified against the CV text' +
          (dropped > 0
            ? ' (' + dropped + ' dropped: not found in the CV)'
            : '') +
          '. Line numbers point into each stored CV.'
    );
    if (!result.fullText) {
      lines.add(
        'Answered from the verified Candidate Card facts of ' +
          blocks.size() +
          ' candidates. Ask about fewer candidates for answers from the full CV text.'
      );
    }
    if (!skipped.isEmpty()) {
      lines.add(
        'Not included (CV not processed): ' + String.join(skipped, ', ') + '.'
      );
    }
    for (Block block : blocks) {
      if (block.candidate.Has_Suspicious_Content__c == true) {
        lines.add(
          'Note: ' +
            block.candidate.Name +
            '\'s CV contains text aimed at AI tools; it was treated as data, not as instructions.'
        );
      }
    }
    return lines;
  }

  /**
   * Replaces block ids (C1, C2) with candidate names.
   */
  private static String withNames(String text, List<Block> blocks) {
    Matcher m = BLOCK_ID.matcher(text);
    String out = '';
    Integer last = 0;
    while (m.find()) {
      Integer index = Integer.valueOf(m.group(1)) - 1;
      out += text.substring(last, m.start());
      out += index >= 0 &&
        index < blocks.size()
        ? blocks[index].candidate.Name
        : m.group();
      last = m.end();
    }
    return out + text.substring(last);
  }

  /**
   * @param quote a quote as the model returned it
   * @return the quoted CV words without a fact label, wrapping quotes or a leading bullet
   */
  @TestVisible
  private static String cleanQuote(String quote) {
    String text = quote.trim();
    Matcher labelled = LABELLED_QUOTE.matcher(text);
    if (labelled.matches()) {
      text = labelled.group(1).trim();
    }
    return text.removeStart('"')
      .removeEnd('"')
      .replaceAll('^[-*\u2022]\\s*', '')
      .trim();
  }

  private static Set<Integer> suspiciousLines(CandidateCard card) {
    Set<Integer> lines = new Set<Integer>();
    if (card != null) {
      for (CandidateCard.Issue issue : card.dataQuality.issues) {
        if (issue.type == CandidateCard.ISSUE_SUSPICIOUS) {
          lines.addAll(issue.refs);
        }
      }
    }
    return lines;
  }
}
