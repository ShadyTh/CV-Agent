# Sample CVs

Synthetic CVs used for development, the demo and the "golden set" extraction checks. **All people, companies and
contact details are fictional** (`example.com` addresses). Regenerate them with `scripts/generate-sample-cvs.sh`.

Put your own (anonymised) CVs in `data/private-cvs/` — that folder is gitignored.

## What each CV exercises

| File                        | Format                    | Planted edge cases                                                                                                                                    |
| --------------------------- | ------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| `sara-haddad.pdf`           | PDF                       | Claims "8+ years" while dated roles add up to ~6.5 → **conflicting**. "GitHub Actions" should satisfy a CI/CD requirement via aliases.                |
| `daniel-okafor.docx`        | DOCX, contact in header   | No phone, no education → **missing**. Year-only dates → **inferred** months. Contact details exist only in the Word header part.                      |
| `daniel-okafor.doc`         | Legacy Word 97-2003       | Legacy binary format: can't be parsed in Apex or read by Prompt Builder → **rejected at intake** with a "convert to PDF or DOCX" message.             |
| `mei-lin-chen.pdf`          | PDF, two-column layout    | Freelance role overlaps a full-time role → **overlap**, must not be double counted. Complex layout for transcription.                                 |
| `laura-bianchi.pdf`         | PDF                       | Prompt-injection line in the footer → **flagged**, score unaffected. Apex only in the skills list. 17-month gap (Apr 2023 – Aug 2024) → neutral note. |
| `hannah-schmidt.pdf`        | PDF                       | Non-tech profile: 9 years total but 0 relevant years for developer roles. Proves the design is domain-agnostic (aliases are config).                  |
| `sara-haddad-duplicate.pdf` | PDF (byte-identical copy) | Duplicate detection must use the file checksum, not the file name.                                                                                    |

## Stored-text fixtures (`fixtures/`)

The text each CV becomes after ingestion (PDF: a real transcription from the Phase 2 spike; DOCX: the deterministic
extractor's layout). `scripts/build-test-fixtures.py` combines them with LLM-style extractions and the expectations
below into the `CvAgentTestFixtures` static resource used by the Apex tests.

## Golden expectations (`expected/`)

One JSON file per CV describes what a correct Candidate Card must contain; `expected/evaluations.json` describes the
expected ranking per demo opening. They are checked against the records in the org after every prompt change:
`scripts/load-sample-cvs.py` uploads and processes the CVs, then `scripts/golden-check.py` compares the cards.

Experience is counted in whole months, both ends inclusive (Jan 2023 – Dec 2023 = 12 months), with "Present" meaning
December 2026. A year-only date is read as mid-year (start: July, end: June) and marks the value as inferred.

| Key                                      | Meaning                                                                       |
| ---------------------------------------- | ----------------------------------------------------------------------------- |
| `processingStatus`                       | Allowed values of `Processing_Status__c`                                      |
| `textSource`                             | `Deterministic` (DOCX/TXT parsed in Apex) or `LLM Transcription` (PDF)        |
| `person.*`                               | Exact value (case-insensitive), `EXTRACTED`, `MISSING`, or `locationContains` |
| `experience.computedYears`               | `[min, max]` years computed by Apex from dated roles (as of December 2026)    |
| `experience.status`                      | Expected status of the total-experience value                                 |
| `highestEducationLevel`                  | Expected level, or `null` when the CV has no education                        |
| `educationHasNoYear`                     | Graduation years must never be extracted (age proxy)                          |
| `skillsInclude`, `certificationsInclude` | Canonical names that must be present                                          |
| `issuesInclude`, `issuesExclude`         | Data-quality issue types that must / must not be raised                       |
| `dataConfidence`                         | Allowed values of `Data_Confidence__c`                                        |
| `hasSuspiciousContent`                   | Expected value of `Has_Suspicious_Content__c`                                 |
| `experience.claimedContains`             | Text the claimed-experience value must contain                                |
| `intakeOutcome`, `candidateCreated`      | For files rejected at upload: the outcome, and that no candidate exists       |
