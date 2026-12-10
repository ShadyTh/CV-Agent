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
Bookmarks can be archived, not deleted. The audit log is visible only with `CV_Agent_Audit_Viewer`.

_TODO_ — Candidate Card JSON schema and data-quality rules.

## Key design decisions and trade-offs

_TODO_

## Assumptions

_TODO_

## Known limitations

_TODO_

## Testing approach

_TODO_ — sample CVs and golden expectations live in [`data/sample-cvs/`](data/sample-cvs/README.md).

## Platform findings

Things learned while building on the org (Agentforce Developer Edition, Winter '27) that shaped the design.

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
# (ingestion jobs run as the recruiter and call prompt templates).
sf org assign permset --name CV_Agent_Recruiter --name CopilotSalesforceUser \
  --name EinsteinGPTPromptTemplateUser --target-org <org>
# Admins and auditors only
sf org assign permset --name CV_Agent_Audit_Viewer --target-org <org>

# Demo openings (idempotent)
sf apex run --file scripts/apex/seed-demo.apex --target-org <org>
```

_TODO_ — agent publish and activation steps.

## Demo

_TODO_

## What I would improve with more time

_TODO_
