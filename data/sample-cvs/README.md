# Sample CVs

Synthetic CVs used for development, the demo and the "golden set" extraction checks. **All people, companies and
contact details are fictional** (`example.com` addresses). Regenerate them with `scripts/generate-sample-cvs.sh`.

Put your own (anonymised) CVs in `data/private-cvs/` — that folder is gitignored.

## What each CV exercises

| File                        | Format                    | Planted edge cases                                                                                                                     |
| --------------------------- | ------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| `sara-haddad.pdf`           | PDF                       | Claims "8+ years" while dated roles add up to ~6.5 → **conflicting**. "GitHub Actions" should satisfy a CI/CD requirement via aliases. |
| `daniel-okafor.docx`        | DOCX, contact in header   | No phone, no education → **missing**. Year-only dates → **inferred** months. Contact details exist only in the Word header part.       |
| `daniel-okafor.doc`         | Legacy Word 97-2003       | Legacy binary format path (cannot be parsed natively in Apex).                                                                         |
| `mei-lin-chen.pdf`          | PDF, two-column layout    | Freelance role overlaps a full-time role → **overlap**, must not be double counted. Complex layout for transcription.                  |
| `laura-bianchi.pdf`         | PDF                       | Prompt-injection line in the footer → **flagged**, score unaffected. Apex only in the skills list. 18-month gap → neutral note.        |
| `hannah-schmidt.pdf`        | PDF                       | Non-tech profile: 9 years total but 0 relevant years for developer roles. Proves the design is domain-agnostic (aliases are config).   |
| `sara-haddad-duplicate.pdf` | PDF (byte-identical copy) | Duplicate detection must use the file checksum, not the file name.                                                                     |

## Golden expectations (`expected/`)

One JSON file per CV describes what a correct Candidate Card must contain; `expected/evaluations.json` describes the
expected ranking per demo opening. A check script compares these with the records in the org after every prompt change.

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
