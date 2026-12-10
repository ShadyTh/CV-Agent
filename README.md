# CV Review Agent on Salesforce

An Agentforce employee agent, backed by Apex and Lightning Web Components, that helps recruiters review CVs:

- **Ingest** multiple PDF/DOCX CVs into structured **Candidate Cards** that make missing, inferred and conflicting
  information explicit.
- **Answer** natural-language questions about one or many candidates, grounded in the CV text with verified references.
- **Compare and recommend** candidates for a role with a transparent, deterministic scoring rubric.
- **Bookmark** a candidate with the evaluation snapshot and the recruiter's notes.

> Status: work in progress. Sections marked _TODO_ are completed as the build progresses.

## Contents

1. [Architecture overview](#architecture-overview)
2. [Data model and Candidate Card design](#data-model-and-candidate-card-design)
3. [Key design decisions and trade-offs](#key-design-decisions-and-trade-offs)
4. [Assumptions](#assumptions)
5. [Known limitations](#known-limitations)
6. [Testing approach](#testing-approach)
7. [Platform findings](#platform-findings)
8. [Setup and deployment](#setup-and-deployment)
9. [Demo](#demo)
10. [What I would improve with more time](#what-i-would-improve-with-more-time)

## Architecture overview

_TODO_

## Data model and Candidate Card design

| Object                    | Sharing                   | Purpose                                                                                                                                                                                                                 |
| ------------------------- | ------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `Job_Opening__c`          | Public Read Only          | A role and its scoring criteria: must-have and nice-to-have skills (one per line), minimum relevant years, required education, free-text additional criteria.                                                           |
| `Candidate__c`            | Public Read Only          | Candidate Card header, one per CV submitted to an opening: queryable summary fields, data-quality counters, processing status, the versioned card JSON and the plain CV text (the source of truth for line references). |
| `Candidate_Skill__c`      | Master-detail → Candidate | One canonical skill with its evidence: line ref, quote, verified flag, strength (in a role / listed only).                                                                                                              |
| `Candidate_Evaluation__c` | Master-detail → Candidate | One candidate in one comparison run: score, coverage, relevant years, tier, rank, breakdown and explanation. Rows of a run share `Comparison_Id__c`.                                                                    |
| `Candidate_Bookmark__c`   | Public Read Only          | A recruiter's bookmark: a self-contained snapshot of the evaluation plus notes. Required lookups to the candidate and the evaluation, with restrict delete.                                                             |
| `Agent_Audit_Log__c`      | Private                   | Audit trail written from the `CV_Agent_Log__e` platform event (ids, counts and outcomes only).                                                                                                                          |
| `CV_Agent_Setting__mdt`   | Custom metadata           | Rubric weights, tier thresholds, partial-credit factors and limits. Validation rules keep them consistent (weights add up to 100).                                                                                      |
| `Skill_Alias__mdt`        | Custom metadata           | Skill synonyms and implications (e.g. `LWC` → Lightning Web Components; GitHub Actions implies CI/CD). A new hiring domain needs rows, not code.                                                                        |

**Derived vs human-authored data.** Data produced by the system (skills, evaluations) is master-detail: it lives and
dies with the candidate. Bookmarks are authored by a person, so they have an owner and block deletion of the candidate
and evaluation they point to; their snapshot fields are locked by a validation rule after insert, while notes and
status stay editable.

**Access model.** One persona, the recruiter (`CV_Agent_Recruiter`). Everything is readable by every recruiter,
because recruiters hand candidates to interviewers; edits are limited to the record owner. Recruiters can correct a
candidate's contact details (history-tracked, never used in scoring) but can't edit anything that is scored or
snapshotted: only the ingestion, evaluation and bookmark services write those fields, after their own access checks.
A recruiter can delete a candidate they uploaded (say, a CV sent to the wrong opening) unless someone has bookmarked
it. Bookmarks can be archived, not deleted, and a validation rule checks that a bookmark's candidate and opening match
its evaluation. Audit log entries are append-only and visible only with `CV_Agent_Audit_Viewer`.

### Candidate Card

The card is JSON (schema v1, class `CandidateCard`) stored in `Candidate__c.Card_JSON__c`, with the fields people
filter on copied to the record. The LLM only reads: it returns values, line numbers, short quotes and raw date strings
(`CvExtraction`). `CandidateCardAnalyzer` then decides everything else in Apex:

- **Every value has a status and evidence.** `EXTRACTED`, `INFERRED` (with how), `MISSING` or `CONFLICTING`, plus the
  line in `CV_Text__c` and a quote. `EvidenceVerifier` checks each quote at the cited line (±1 line, a quote split over
  a line break, formatting differences ignored, paraphrases rejected). A value or skill whose quote isn't found is kept
  but marked unverified, and earns no points.
- **Experience is computed, not read.** Dates are parsed in Apex; overlapping roles are merged so concurrent work
  counts once (`OVERLAP` note); year-only dates count from July to June (`INFERRED`). A claimed total ("8+ years")
  that differs from the dated roles by more than the tolerance is a `CONFLICT`: both values are kept, neither wins.
  Gaps of 6+ months are a neutral `GAP_NOTE`, never scored and never raised as a concern.
- **Skill strength comes from where the evidence is.** A verified mention inside a role's lines is `IN_ROLE`; a
  verified mention elsewhere is `LISTED_ONLY`; "currently learning" is `LEARNING`. Names are canonicalised through
  `Skill_Alias__mdt` ("LWC" → Lightning Web Components, "Apex (basic)" → Apex with qualifier "basic", plurals of
  known skills such as "Flows" → Flow). The LLM sometimes reports a skill only from the skills list although a job
  description uses it, so Apex also searches each role's lines for listed skills (whole words, aliases included) and
  promotes a hit to `IN_ROLE` with that line as evidence. A role's range is extended over the bullet points that
  follow the LLM's last line, because the LLM sometimes stops a line early.
- **CV text is untrusted.** Lines addressed to AI tools ("ignore all previous instructions", "note to AI screening
  systems") are flagged `SUSPICIOUS_CONTENT`, can never serve as evidence and send the card to review. Wording can't
  move a score: only verified evidence scores.
- **No age proxies.** Graduation years are stripped from education; names are never used in scoring.
- **Data quality is explicit.** Completeness (9 checks), verification rate and confidence (High / Medium / Low; capped
  at Medium for PDF text, which is an LLM transcription we can't check against the original). A missing name, low
  confidence, suspicious content or a cut-off extraction sets the status to `Needs Review` with the reasons.

### Scoring rubric

`ScoringEngine` is deterministic: the same cards and criteria always give the same ranking.

| Category            | Weight | How it is scored                                                                                                               |
| ------------------- | -----: | ------------------------------------------------------------------------------------------------------------------------------ |
| Must-have skills    |     50 | Per skill: in a role 1.0 · listed only 0.6 · found only by whole-word text search 0.5 · claimed but unverified 0 · not found 0 |
| Relevant experience |     25 | Merged months of the roles that show a must-have, divided by the minimum                                                       |
| Nice-to-have skills |     15 | As must-haves                                                                                                                  |
| Education           |     10 | Highest verified level vs the required level; no education in the CV = not assessed                                            |

- Weights (and credits and thresholds) live in `CV_Agent_Setting__mdt`, and are normalised over the categories an
  opening uses: a role with no education requirement is still scored out of 100. Every evaluation stores a rubric
  version (a hash of these values).
- Implications count: GitHub Actions satisfies CI/CD, HubSpot satisfies Marketing Automation and CRM.
- A missing skill is `NOT_FOUND` ("validate in interview"), never "not met": absence from a CV isn't absence of the
  skill. Free-text additional criteria are listed as not assessed.
- **Coverage** is the share of the weight that could be assessed. Below 50% the tier is `Insufficient Data`.
- **Tier:** Strong ≥ 75, Moderate ≥ 55, else Weak, but a must-have that is not found or unverified caps the tier
  at Moderate. Candidates are ranked by tier, then score, must-have credit, coverage and record id (never by name).
- If nobody is Strong, the summary says so and names the best available candidate with the gaps to validate.
- `RecommendationFormatter` writes the explanation in Apex (per-criterion points with line references, why #1 is
  above #2, trade-offs among the top three), so the agent presents a ranking instead of computing one.

### Ingestion pipeline

```
cvIntake (Job Opening page) ─ lightning-file-upload ─▶ CvIntakeController.startIngestion
  CvIngestionService (sync, as the recruiter)
    checks: opening readable · every file attached to that opening · PDF/DOCX/TXT · size · ≤ 20 files
    one placeholder Candidate__c per file (status Queued), Dedupe_Key__c = opening|checksum (unique → duplicates
    are rejected by the database, even when uploaded at the same moment)
    one CvProcessingJob per file (parallel; one bad CV can't hold up the others)
  CvProcessingJob (Queueable + Finalizer, one execution per CV)
    TEXT       PDF  → CV_Transcribe_Document (file input) → CvText.clean (end marker, repeated blocks)
               DOCX → DocxTextExtractor (Apex, no AI)        TXT → as is
               saved to CV_Text__c first, so a retry never transcribes again
    STRUCTURE  numbered text → CV_Extract_Candidate_Card → LlmResponseParser → CandidateCardAnalyzer
               → CandidateRepository: card JSON, header fields, Candidate_Skill__c rows → Ready / Needs Review
    retry      service errors and cut-off or malformed JSON re-enqueue the job (chain budget 4, under the
               Developer Edition depth limit of 5); anything else → Failed with an actionable reason
    finalizer  marks the candidate Failed when the job dies from an uncatchable limit error
cvIntake polls getStatuses every 3 s (backing off to 15 s) until no CV is Queued or Processing.
candidateCard (Candidate page) shows the card, its issues, the line references and the CV text they point into.
```

- **Legacy `.doc`** is rejected at intake with "save it as PDF or DOCX": it can't be parsed in Apex, and Prompt
  Builder only sees a Word file's record details (see Platform findings).
- **A transcribed PDF that is really the file's record details** (the model couldn't see the pages) is caught by the
  `<<NO_DOCUMENT_CONTENT>>` marker or by the file's own id appearing in the text, and fails instead of becoming a card.
- **Reprocessing** (owner only) starts again from the file; recruiters can't edit the CV text or the card directly.
- **Writes of derived data are system mode** after the intake checks; recruiters have no Create permission on
  `Candidate__c` and read-only access to every derived field.

## Key design decisions and trade-offs

_TODO_

## Assumptions

_TODO_

## Known limitations

- **Model variance.** Skill names and which lines the model cites vary between runs (e.g. "SOQL optimization" as a
  separate skill). Apex canonicalises, verifies and promotes, and the golden check passes on repeated runs, but
  rarer skills may appear under slightly different names.
- **PDF text is an LLM transcription**, so card confidence is capped at Medium and the card links to the original
  file. Very long CVs depend on the model's output limit; a missing end marker marks the card as possibly incomplete.
- **DOCX parsing runs in a Queueable with a 12 MB heap**: very large Word files with embedded images may fail
  (they get a "save as PDF" message via the finalizer).
- **Polling, not push**, for processing status (simple and reliable on a record page; Platform Events are listed
  under improvements).
- `PromptTemplateGateway`'s success path can't run in Apex tests; it is covered by the org golden check instead.

_More limitations are added as the remaining phases land._

## Testing approach

- **Golden set.** Five synthetic CVs in [`data/sample-cvs/`](data/sample-cvs/README.md), each with planted edge cases
  and a JSON file of expectations (key values, computed years, issues, tiers per demo opening).
  `scripts/build-test-fixtures.py` packs their stored text, an LLM-style extraction and the expectations into the
  `CvAgentTestFixtures` static resource. `CandidateCardAnalyzerTest` and `ScoringEngineTest` assert the same
  expectations that the org-level golden check uses after prompt changes.
- **Table-driven unit tests** for dates, evidence matching, injection rules (positives and look-alikes that must not
  match), aliases, scoring edge cases (ties, caps, coverage, implications, lazy CV text loading) and explanations.
- **Security tests** run as a Standard User with only `CV_Agent_Recruiter`: derived fields are read-only, contact
  fields and bookmark notes are editable, other owners' records are read-only, the audit log is invisible.
- **Audit logging** is tested end to end through the platform event (`Test.getEventBus()`), including redaction.
- **Ingestion** runs against a scripted LLM (`MockLlmProvider`; Prompt Builder can't run in Apex tests): PDF, DOCX
  and TXT paths, truncation, "no content" and record-details transcriptions, retries and the chain budget, generic
  errors, the finalizer, duplicates, files not attached to the opening, limits, and reprocessing rights, as a
  recruiter. `DocxTextExtractorTest` parses the real sample `.docx` (stored in the fixtures) and must produce exactly
  the stored-text fixture, plus a synthetic file with headers, a text box, tracked deletions, a table and a footer.
- **LWC Jest** covers the Candidate Card view model (statuses, unverified values, skill groups, issue order).
- **Org golden check.** `scripts/load-sample-cvs.py` uploads the sample CVs (including the `.doc` and the duplicate)
  through the same service as the UI; `scripts/golden-check.py` compares the resulting cards with
  `data/sample-cvs/expected/` (93 assertions, all passing with prompt version 3).

```bash
sf apex run test --target-org cv-agent --test-level RunLocalTests --code-coverage --wait 20
npm run test:unit
python3 scripts/build-test-fixtures.py   # after changing a sample CV, its expectations or the demo openings
python3 scripts/load-sample-cvs.py       # upload and process the sample CVs in the org
python3 scripts/golden-check.py          # after every prompt change
```

## Platform findings

Things learned while building on the org (Agentforce Developer Edition, Winter '27) that shaped the design.

**Prompt Builder with a file input** (`CV_Transcribe_Document`, `sfdc_ai__DefaultGPT5Mini`)

- **PDF works; DOCX and DOC don't.** For a PDF the model gets the pages. For Word files it gets only the file's
  record details, and without a guard it transcribed those (title, owner, sharing) as if they were the CV. So DOCX
  is parsed in Apex (`Compression.ZipReader`), legacy `.doc` is reported as "convert to PDF or DOCX", and the prompt
  tells the model to answer `<<NO_DOCUMENT_CONTENT>>` when it can't see pages; Apex treats that marker as a failure.
- **The file arrives wrapped in its record snapshot** (title, owner, sharing, versions) and sometimes both as text and
  as an image. Early prompt versions copied record details into the CV text and repeated a page section. Explicit
  rules ("transcribe only the document", "every part exactly once") fixed both in repeated runs; Apex still checks
  for repeated blocks as a safety net.
- **Published template versions are immutable.** Deploying changed content under the same `versionIdentifier`
  succeeds but changes nothing. Each prompt change bumps the suffix (`…=_2`, `_3`) in both `versionIdentifier` and
  `activeVersionIdentifier`. Without `activeVersionIdentifier` the call fails with "No active template version".
  Identifiers are chosen by the deployer but must look like `<base64 of 32 bytes>_<n>` (a readable id is rejected);
  a random well-formed id deployed and activated in one step, so the committed template also deploys to a new org.
- **Latency and limits:** 5–12 s per one-page PDF. The call doesn't count as a callout (`Limits.getCallouts()` stays 0) and works after uncommitted DML, so one Queueable execution can transcribe, save, extract and save. Two calls in
  one Queueable took about 14 s and used about 1.3 s of CPU.
- **Contact details come back unmasked** with the org's default Einstein Trust Layer settings, so extraction sees
  real emails and phone numbers. CV text and prompts are never written to logs.
- **An instruction hidden in a CV is transcribed, not obeyed** ("ignore all previous instructions…" came back
  verbatim), which lets Apex flag it deterministically.

- **A text input works the same way.** `CV_Extract_Candidate_Card` takes the numbered CV text as a
  `primitive://String` input; extraction takes 13–18 s and returns 5–6 KB of JSON for a one-page CV, so a CV is
  ready about 30 s after upload.
- **Apex tests can't chain Queueables** (the stack depth is 1), and the platform also refuses jobs past the chain
  depth limit in production. The processing job catches that refusal and marks the CV Failed instead of crashing.

**Agent Script and Apex actions**

- Typed action I/O works: Apex `Integer` and `Boolean` inputs and outputs use `object` with
  `lightning__integerType` / `lightning__booleanType`. An Apex `Decimal` must be `lightning__numberType`:
  `lightning__doubleType` passes `sf agent validate` but is rejected when the session starts.
- `sf agent preview start --authoring-bundle … --use-live-actions` runs real Apex without publishing, which makes
  iteration fast. Actions run as the chatting user.
- `sf agent publish authoring-bundle` also retrieves the generated `AiAgentDefinition` and the Apex classes the
  agent references into the default package folder.
- To delete an agent: remove the permission set that grants access to it, then delete the versioned authoring bundle
  (`<Agent>_1`); the bot, planner and agent definition go with it. Deleting the bot or planner directly fails with
  "in use".

**Permissions**

- **Licence-bound standard permission sets can't go in a permission set group via metadata.** Adding
  `CopilotSalesforceUser` and `EinsteinGPTPromptTemplateUser` to a group fails with "permission set names are
  invalid", so recruiters get three permission sets assigned directly (see setup).

## Setup and deployment

Prerequisites: Salesforce CLI (`sf`), Node.js 22+, an org with Agentforce and Einstein generative AI enabled.

```bash
npm install                       # dev tooling (Prettier, ESLint, LWC Jest, Husky)
scripts/generate-sample-cvs.sh    # optional: regenerate the synthetic sample CVs (macOS: pandoc, Chrome, textutil)
```

Deploy and configure (replace `<org>` with your org alias):

```bash
sf project deploy start --source-dir force-app --target-org <org>

# Recruiter access: the app's permission set, Agentforce agent access, and Prompt Template User
# (ingestion jobs run as the recruiter and call prompt templates). The two standard permission sets
# need the user to hold the matching Agentforce / Prompt Template permission set licences.
sf org assign permset --name CV_Agent_Recruiter --name CopilotSalesforceUser \
  --name EinsteinGPTPromptTemplateUser --target-org <org>
# Admins and auditors only
sf org assign permset --name CV_Agent_Audit_Viewer --target-org <org>

# Demo openings (idempotent)
sf apex run --file scripts/apex/seed-demo.apex --target-org <org>

# Optional: upload and process the sample CVs, then check the cards against the golden expectations
python3 scripts/load-sample-cvs.py --org <org>
python3 scripts/golden-check.py --org <org>
```

The Job Opening and Candidate record pages (`flexipages/`) are assigned as org defaults through the objects' View
overrides.

_TODO_ — agent publish and activation steps.

## Demo

_TODO_

## What I would improve with more time

_TODO_
