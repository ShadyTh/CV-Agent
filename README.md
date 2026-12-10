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
7. [Setup and deployment](#setup-and-deployment)
8. [Demo](#demo)
9. [What I would improve with more time](#what-i-would-improve-with-more-time)

## Architecture overview

_TODO_

## Data model and Candidate Card design

_TODO_

## Key design decisions and trade-offs

_TODO_

## Assumptions

_TODO_

## Known limitations

_TODO_

## Testing approach

_TODO_ — sample CVs and golden expectations live in [`data/sample-cvs/`](data/sample-cvs/README.md).

## Setup and deployment

Prerequisites: Salesforce CLI (`sf`), Node.js 22+, an org with Agentforce and Einstein generative AI enabled.

```bash
npm install                       # dev tooling (Prettier, ESLint, LWC Jest, Husky)
scripts/generate-sample-cvs.sh    # optional: regenerate the synthetic sample CVs (macOS: pandoc, Chrome, textutil)
```

_TODO_ — deploy, permission set assignment, seed data and agent activation steps.

## Demo

_TODO_

## What I would improve with more time

_TODO_
