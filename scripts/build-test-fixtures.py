#!/usr/bin/env python3
"""Builds the CvAgentTestFixtures static resource used by the Apex golden tests.

Inputs (all in the repo):
  data/sample-cvs/fixtures/<cv>.txt   CV text as the pipeline stores it (PDF: the spike transcription; DOCX: the
                                      deterministic extractor's layout: header part first, tables as "a | b")
  data/sample-cvs/expected/*.json     golden expectations (copied into the fixture so Apex tests assert them)
  scripts/apex/seed-demo.apex         demo openings (parsed, so tests and the demo use the same criteria)
The extractions below stand in for the CV_Extract_Candidate_Card output. Line numbers are computed from the quotes,
the way the LLM is asked to cite them, so editing a fixture text can't silently break the references.

Usage: python3 scripts/build-test-fixtures.py && npx prettier --write force-app/main/default/staticresources
"""
import base64
import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
SAMPLES = ROOT / "data" / "sample-cvs"
OUT = ROOT / "force-app" / "main" / "default" / "staticresources" / "CvAgentTestFixtures.json"
AS_OF = "2026-12-01"


class Cv:
    def __init__(self, key):
        self.key = key
        self.text = (SAMPLES / "fixtures" / f"{key}.txt").read_text(encoding="utf-8").rstrip("\n")
        self.lines = self.text.split("\n")

    def line(self, quote, after=1):
        """1-based number of the first line at or after `after` that contains the quote (or its first part)."""
        first = quote.split("\n")[0]
        for number, text in enumerate(self.lines, start=1):
            if number >= after and first.lower() in text.lower():
                return number
        raise ValueError(f"{self.key}: quote not found: {quote!r}")

    def item(self, value, quote=None, after=1):
        quote = quote or value
        return {"value": value, "line": self.line(quote, after), "quote": quote}

    def skill(self, name, context, quote=None, category="Technical", after=1, line=None):
        quote = quote or name
        line = line or self.line(quote, after)
        return {"name": name, "category": category, "context": context, "line": line, "quote": quote}

    def role(self, title, company, start, end, first_line_quote, last_line_quote, highlights=()):
        line_start = self.line(first_line_quote)
        return {
            "title": title,
            "company": company,
            "startDate": start,
            "endDate": end,
            "lineStart": line_start,
            "lineEnd": self.line(last_line_quote, line_start),
            "highlights": [self.item(h, after=line_start) for h in highlights],
        }


def sara():
    cv = Cv("sara-haddad")
    role1 = cv.line("Northwind Cloud Solutions")
    role2 = cv.line("Blue Harbor Consulting")
    skills_line = cv.line("SKILLS")
    return cv, {
        "fullName": cv.item("Sara Haddad"),
        "email": cv.item("sara.haddad@example.com"),
        "phone": cv.item("+31 6 1234 5678"),
        "location": cv.item("Amsterdam, Netherlands"),
        # The link is hyphenated over two lines in the transcription.
        "links": [{"value": "linkedin.com/in/sara-haddad-example", "line": cv.line("linkedin.com")}],
        "headline": cv.item("Senior Salesforce Developer"),
        "currentCompany": cv.item("Northwind Cloud Solutions"),
        "summary": "Senior Salesforce developer building Apex, Lightning Web Components and CI pipelines for "
        "order management and partner portals.",
        "claimedExperience": cv.item("8+ years", "8+ years of experience"),
        "experience": [
            cv.role("Senior Salesforce Developer", "Northwind Cloud Solutions", "January 2023", "Present",
                    "Northwind Cloud Solutions", "Mentored 3 junior developers",
                    ["Built 40+ Apex triggers, batch and queueable jobs"]),
            cv.role("Salesforce Developer", "Blue Harbor Consulting", "June 2020", "December 2022",
                    "Blue Harbor Consulting", "Wrote Apex unit tests"),
        ],
        "skills": [
            cv.skill("Apex", "ROLE", "Built 40+ Apex triggers"),
            cv.skill("LWC", "ROLE", "Developed Lightning Web Components"),
            cv.skill("SOQL", "ROLE", "Optimized SOQL queries"),
            cv.skill("GitHub Actions", "ROLE", "Set up GitHub Actions pipelines", "Tool"),
            cv.skill("Salesforce CLI", "ROLE", "deploy metadata with the Salesforce CLI", "Tool"),
            cv.skill("Mentoring", "ROLE", "Mentored 3 junior developers", "Soft Skill"),
            cv.skill("REST API", "ROLE", "Implemented REST integrations with SAP", after=role2),
            cv.skill("Aura", "ROLE", "Built Aura and Lightning Web Components", after=role2),
            cv.skill("Apex", "SKILLS_LIST", "Apex", after=skills_line),
            cv.skill("SOSL", "SKILLS_LIST", "SOSL", after=skills_line),
            cv.skill("JavaScript", "SKILLS_LIST", "JavaScript", after=skills_line),
            # Split over two lines by the transcription: verified through the joined-line check.
            cv.skill("GitHub Actions", "SKILLS_LIST", "GitHub Actions", "Tool", line=skills_line + 1),
            cv.skill("Git", "SKILLS_LIST", "Git", "Tool", after=skills_line + 2),
        ],
        "education": [
            # The LLM is told not to return years; the analyzer strips them anyway.
            {"degree": "BSc Computer Science", "level": "Bachelor",
             "institution": "University of Amsterdam, 2016 - 2020", "line": cv.line("BSc Computer Science")},
        ],
        "certifications": [
            cv.item("Salesforce Certified Platform Developer I"),
            cv.item("Salesforce Certified Platform Developer II"),
        ],
        "languages": [cv.item("English", "English (fluent)"), cv.item("Dutch")],
        "complete": True,
    }


def daniel():
    cv = Cv("daniel-okafor")
    role2 = cv.line("Maple Retail Group")
    table = cv.line("Area | Skills")
    return cv, {
        "fullName": cv.item("Daniel Okafor", after=2),
        "email": cv.item("daniel.okafor@example.com"),
        "phone": None,
        "location": cv.item("Manchester, United Kingdom"),
        "links": [],
        "headline": cv.item("Salesforce Developer"),
        "currentCompany": cv.item("Crestline Insurance"),
        "summary": "Salesforce developer working on Apex, Visualforce and Flow automation for insurance and retail.",
        "claimedExperience": None,
        "experience": [
            cv.role("Salesforce Developer", "Crestline Insurance", "2024", "Present",
                    "Crestline Insurance", "Automate underwriting approvals"),
            cv.role("Junior Salesforce Developer", "Maple Retail Group", "2022", "2024",
                    "Maple Retail Group", "Supported the admin team"),
        ],
        "skills": [
            cv.skill("Apex", "ROLE", "Maintain Apex services and triggers"),
            cv.skill("Visualforce", "ROLE", "Rebuilt legacy Visualforce pages"),
            cv.skill("Aura Components", "ROLE", "as Aura components"),
            cv.skill("Flow", "ROLE", "record-triggered Flows"),
            cv.skill("SOQL", "ROLE", "Wrote SOQL reports", after=role2),
            cv.skill("Apex", "ROLE", "Apex batch jobs", after=role2),
            cv.skill("Flow", "ROLE", "Supported the admin team with Flow", after=role2),
            cv.skill("Process Builder", "SKILLS_LIST", "Process Builder", after=table),
            cv.skill("Lightning Web Components", "LEARNING", "Currently learning | Lightning Web Components"),
        ],
        "education": [],
        "certifications": [cv.item("Salesforce Certified Platform Developer I")],
        "languages": [],
        "complete": True,
    }


def mei():
    cv = Cv("mei-lin-chen")
    principal = cv.line("Vertex Digital Consulting")
    orion = cv.line("Orion Telecom")
    core = cv.line("CORE SKILLS")
    listed = ["Agentforce", "Prompt Builder", "Data Cloud", "Integration Architecture", "MuleSoft", "Apex",
              "Lightning Web Components", "Platform Events"]
    return cv, {
        "fullName": cv.item("Mei Lin Chen"),
        "email": cv.item("meilin.chen@example.com"),
        "phone": cv.item("+65 8123 4567"),
        "location": cv.item("Singapore"),
        "links": [],
        "headline": cv.item("Agentforce Architect"),
        "currentCompany": cv.item("Vertex Digital Consulting"),
        "summary": "Salesforce architect leading Agentforce, Data Cloud and integration programmes, with a "
        "background in Apex development.",
        "claimedExperience": cv.item("11 years", "11 years of experience"),
        "experience": [
            cv.role("Principal Salesforce Architect", "Vertex Digital Consulting", "April 2019", "Present",
                    "Vertex Digital Consulting", "Led a team of 8 developers",
                    ["Led the Data Cloud implementation that unified 12 million customer profiles"]),
            cv.role("Independent Salesforce Consultant", None, "January 2021", "December 2022",
                    "Independent Salesforce Consultant", "Architecture reviews and Apex performance tuning"),
            cv.role("Salesforce Developer", "Orion Telecom", "August 2015", "March 2019",
                    "Orion Telecom", "Wrote complex SOQL"),
        ],
        "skills": [cv.skill(name, "SKILLS_LIST", name, after=core) for name in listed]
        + [
            cv.skill("Agentforce", "ROLE", "Designed Agentforce agents", "Platform"),
            cv.skill("Apex", "ROLE", "custom Apex actions"),
            cv.skill("Prompt Builder", "ROLE", "Prompt Builder templates", "Platform", after=principal),
            cv.skill("Data Cloud", "ROLE", "Led the Data Cloud implementation", "Platform"),
            cv.skill("Integration Architecture", "ROLE", "Defined the integration architecture", "Methodology"),
            cv.skill("MuleSoft", "ROLE", "integration architecture with MuleSoft", "Platform"),
            cv.skill("Platform Events", "ROLE", "MuleSoft, Platform Events", after=principal),
            cv.skill("Led a Team", "ROLE", "Led a team of 8 developers", "Soft Skill"),
            cv.skill("Visualforce", "ROLE", "Visualforce pages", after=orion),
            cv.skill("Apex", "ROLE", "Built Apex integrations", after=orion),
            cv.skill("SOQL", "ROLE", "Wrote complex SOQL", after=orion),
        ],
        "education": [
            {"degree": "MSc Information Systems", "level": "Master", "institution": "National University of Singapore",
             "line": cv.line("MSc Information Systems")},
            {"degree": "BEng Computer Engineering", "level": "Bachelor",
             "institution": "Nanyang Technological University", "line": cv.line("BEng Computer Engineering")},
        ],
        "certifications": [
            cv.item("Salesforce Certified Application Architect"),
            cv.item("Salesforce Certified System Architect"),
            cv.item("Salesforce Certified Agentforce Specialist"),
        ],
        "languages": [],
        "complete": True,
    }


def laura():
    cv = Cv("laura-bianchi")
    skills_line = cv.line("SKILLS")
    return cv, {
        "fullName": cv.item("Laura Bianchi"),
        "email": cv.item("laura.bianchi@example.com"),
        "phone": cv.item("+39 320 555 0199"),
        "location": cv.item("Milan, Italy"),
        "links": [],
        "headline": cv.item("Junior Salesforce Administrator"),
        "currentCompany": cv.item("Greenfield Nonprofit Alliance"),
        "summary": "Salesforce administrator automating nonprofit processes with Flow, with a customer support "
        "background.",
        "claimedExperience": None,
        "experience": [
            cv.role("Salesforce Administrator", "Greenfield Nonprofit Alliance", "September 2024", "Present",
                    "Greenfield Nonprofit Alliance", "Ran data imports"),
            cv.role("Customer Support Specialist", "Telvia Communications", "January 2021", "March 2023",
                    "Telvia Communications", "Proposed case-routing improvements"),
        ],
        "skills": [
            cv.skill("User Management", "ROLE", "Manage 120 users", "Platform"),
            cv.skill("Flow", "ROLE", "Built record-triggered Flows", "Platform"),
            cv.skill("Reports & Dashboards", "ROLE", "Created reports and dashboards", "Platform"),
            cv.skill("Data Loader", "ROLE", "clean-up with Data Loader", "Tool"),
            cv.skill("Service Cloud", "ROLE", "in Service Cloud", "Platform"),
            cv.skill("Flow Builder", "SKILLS_LIST", "Flow Builder", "Platform", after=skills_line),
            cv.skill("Apex (basic)", "SKILLS_LIST", "Apex (basic)", after=skills_line),
            cv.skill("SOQL", "SKILLS_LIST", "SOQL", after=skills_line),
        ],
        "education": [
            {"degree": "BA Communication Sciences", "level": "Bachelor", "institution": "University of Bologna",
             "line": cv.line("BA Communication Sciences")},
        ],
        "certifications": [cv.item("Salesforce Certified Administrator")],
        "languages": [],
        "complete": True,
    }


def hannah():
    cv = Cv("hannah-schmidt")
    lumen = cv.line("Lumen Retail")
    skills_line = cv.line("SKILLS")
    return cv, {
        "fullName": cv.item("Hannah Schmidt"),
        "email": cv.item("hannah.schmidt@example.com"),
        "phone": cv.item("+49 151 2345 6789"),
        "location": cv.item("Berlin, Germany"),
        "links": [],
        "headline": cv.item("Marketing Operations Manager"),
        "currentCompany": cv.item("Brightwave Media"),
        "summary": "Marketing operations manager running HubSpot and Marketo, campaign analytics and CRM alignment.",
        "claimedExperience": cv.item("9 years", "9 years of experience"),
        "experience": [
            cv.role("Marketing Operations Manager", "Brightwave Media", "February 2021", "Present",
                    "Brightwave Media", "Aligned sales, product and finance stakeholders"),
            cv.role("Marketing Automation Specialist", "Lumen Retail", "March 2018", "January 2021",
                    "Lumen Retail", "Ran A/B tests"),
            cv.role("Marketing Coordinator", "Atlas Events", "June 2017", "February 2018",
                    "Atlas Events", "Coordinated trade-show logistics"),
        ],
        "skills": [
            cv.skill("HubSpot", "ROLE", "Own the HubSpot and Marketo instances", "Tool"),
            cv.skill("Marketo", "ROLE", "Own the HubSpot and Marketo instances", "Tool"),
            cv.skill("Campaign Attribution", "ROLE", "Built campaign attribution dashboards", "Domain"),
            cv.skill("Google Analytics", "ROLE", "dashboards in Google Analytics", "Tool"),
            cv.skill("Tableau", "ROLE", "Google Analytics and Tableau", "Tool"),
            cv.skill("Budget Management", "ROLE", "Managed a €1.2M annual campaign budget", "Domain"),
            cv.skill("Salesforce CRM", "ROLE", "Integrated HubSpot with Salesforce CRM", "Platform"),
            cv.skill("Stakeholder Management", "ROLE", "Aligned sales, product and finance stakeholders",
                     "Soft Skill"),
            cv.skill("Marketo", "ROLE", "nurture programmes in Marketo", "Tool", after=lumen),
            cv.skill("A/B Testing", "ROLE", "Ran A/B tests", "Methodology", after=lumen),
            cv.skill("SQL (basic)", "SKILLS_LIST", "SQL (basic)", after=skills_line),
        ],
        "education": [
            {"degree": "MBA", "level": "Master", "institution": "HWR Berlin School of Economics and Law",
             "line": cv.line("MBA")},
            {"degree": "BA Media Management", "level": "Bachelor", "institution": "University of Cologne",
             "line": cv.line("BA Media Management")},
        ],
        "certifications": [],
        "languages": [],
        "complete": True,
    }


def openings():
    seed = (ROOT / "scripts" / "apex" / "seed-demo.apex").read_text(encoding="utf-8")
    result = []
    for block in re.findall(r"new Job_Opening__c\((.*?)\n    \)", seed, re.S):
        def text(field):
            m = re.search(field + r"\s*=\s*'((?:[^'\\]|\\.)*)'", block)
            return m.group(1).replace("\\n", "\n").replace("\\'", "'") if m else None

        def number(field):
            m = re.search(field + r"\s*=\s*([\d.]+)", block)
            return float(m.group(1)) if m else None

        result.append({
            "name": text("Name"),
            "mustHaves": text("Must_Have_Skills__c"),
            "niceToHaves": text("Nice_To_Have_Skills__c"),
            "minYears": number("Min_Years_Experience__c"),
            "educationLevel": text("Required_Education_Level__c"),
            "additionalCriteria": text("Additional_Criteria__c"),
        })
    if len(result) != 4:
        raise ValueError(f"expected 4 openings in seed-demo.apex, found {len(result)}")
    return result


def main():
    cvs = []
    for build, source in [(sara, "LLM Transcription"), (daniel, "Deterministic"), (mei, "LLM Transcription"),
                          (laura, "LLM Transcription"), (hannah, "LLM Transcription")]:
        cv, extraction = build()
        expected = json.loads((SAMPLES / "expected" / f"{cv.key}.json").read_text(encoding="utf-8"))
        cvs.append({
            "key": cv.key,
            "name": expected["person"]["fullName"],
            "file": expected["file"],
            "textSource": source,
            "text": cv.text,
            "extraction": extraction,
            "expected": expected,
        })
    fixture = {
        "asOf": AS_OF,
        "cvs": cvs,
        "openings": openings(),
        "evaluations": json.loads((SAMPLES / "expected" / "evaluations.json").read_text(encoding="utf-8")),
        # The real DOCX, so DocxTextExtractorTest can check the parser's output against the stored-text fixture.
        "files": {"daniel-okafor.docx": base64.b64encode((SAMPLES / "daniel-okafor.docx").read_bytes()).decode("ascii")},
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(fixture, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    meta = OUT.with_name("CvAgentTestFixtures.resource-meta.xml")
    meta.write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<StaticResource xmlns="http://soap.sforce.com/2006/04/metadata">\n'
        "    <cacheControl>Private</cacheControl>\n"
        "    <contentType>application/json</contentType>\n"
        "    <description>Test fixtures: sample CV texts, extractions and golden expectations. Built by "
        "scripts/build-test-fixtures.py.</description>\n"
        "</StaticResource>\n",
        encoding="utf-8",
    )
    print(f"Wrote {OUT.relative_to(ROOT)} ({OUT.stat().st_size} bytes, {len(cvs)} CVs)")


if __name__ == "__main__":
    main()
