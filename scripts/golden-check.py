#!/usr/bin/env python3
"""Check the Candidate Cards in an org against the golden expectations in data/sample-cvs/expected/.

Run after loading the sample CVs (scripts/load-sample-cvs.py) and after every prompt change. Prints one line per
assertion and exits with 1 when any fails. Expectation keys are documented in data/sample-cvs/README.md.

Usage:
  python3 scripts/golden-check.py [--org cv-agent] [--opening "Senior Salesforce Developer"]
"""

import argparse
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
EXPECTED = ROOT / "data" / "sample-cvs" / "expected"
YEAR = re.compile(r"\b(19|20)\d{2}\b")


def query(org, soql):
    out = subprocess.run(
        ["sf", "data", "query", "--query", soql, "--target-org", org, "--json"],
        capture_output=True, text=True, cwd=ROOT,
    )
    data = json.loads(out.stdout)
    if data.get("status") != 0:
        raise SystemExit(f"Query failed: {data.get('message')}")
    return data["result"]["records"]


class Checker:
    def __init__(self):
        self.passed = 0
        self.failed = 0

    def check(self, label, ok, detail=""):
        if ok:
            self.passed += 1
            print(f"  PASS  {label}")
        else:
            self.failed += 1
            print(f"  FAIL  {label}  {detail}")


def same(a, b):
    return (a or "").strip().lower() == (b or "").strip().lower()


def value_of(v):
    return (v or {}).get("value")


def check_card(c, exp, row):
    card = json.loads(row["Card_JSON__c"]) if row.get("Card_JSON__c") else None
    status = row["Processing_Status__c"]
    c.check(f"status {status} in {exp['processingStatus']}", status in exp["processingStatus"], row.get("Processing_Error__c") or "")
    if "textSource" in exp:
        c.check(f"text source {exp['textSource']}", row["Text_Source__c"] == exp["textSource"], row["Text_Source__c"])
    if card is None:
        c.check("card present", False, "no Card_JSON__c")
        return
    person = card.get("person", {})
    for field, want in exp.get("person", {}).items():
        if field == "locationContains":
            got = value_of(person.get("location")) or ""
            c.check(f"location contains {want!r}", want.lower() in got.lower(), got)
            continue
        v = person.get(field) or {"status": "MISSING"}
        if want in ("EXTRACTED", "MISSING"):
            c.check(f"{field} is {want}", v.get("status") == want, json.dumps(v))
        else:
            c.check(f"{field} = {want!r}", same(value_of(v), want), value_of(v))
    total = card.get("totalExperience", {})
    xp = exp.get("experience", {})
    if "computedYears" in xp:
        low, high = xp["computedYears"]
        got = total.get("computedYears")
        c.check(f"computed years in [{low}, {high}]", got is not None and low <= got <= high, got)
    if "status" in xp:
        c.check(f"experience status {xp['status']}", total.get("status") == xp["status"], total.get("status"))
    if "claimedContains" in xp:
        got = value_of(total.get("claimed")) or ""
        c.check(f"claimed contains {xp['claimedContains']!r}", xp["claimedContains"] in got, got)
    if "highestEducationLevel" in exp:
        got = card.get("highestEducationLevel")
        c.check(f"highest education {exp['highestEducationLevel']}", got == exp["highestEducationLevel"], got)
    if exp.get("educationHasNoYear"):
        texts = [f"{e.get('degree', '')} {e.get('institution', '')}" for e in card.get("education", [])]
        c.check("no graduation year in education", not any(YEAR.search(t) for t in texts), texts)
    names = {s.get("name", "").lower() for s in card.get("skills", [])}
    for skill in exp.get("skillsInclude", []):
        c.check(f"skill {skill}", skill.lower() in names, sorted(names))
    certs = [value_of(v) or "" for v in card.get("certifications", [])]
    for cert in exp.get("certificationsInclude", []):
        c.check(f"certification {cert}", any(cert.lower() in x.lower() for x in certs), certs)
    issues = {i.get("type") for i in card.get("dataQuality", {}).get("issues", [])}
    for issue in exp.get("issuesInclude", []):
        c.check(f"issue {issue} raised", issue in issues, sorted(issues))
    for issue in exp.get("issuesExclude", []):
        c.check(f"issue {issue} not raised", issue not in issues, sorted(issues))
    if "dataConfidence" in exp:
        got = row["Data_Confidence__c"]
        c.check(f"confidence in {exp['dataConfidence']}", got in exp["dataConfidence"], got)
    if "hasSuspiciousContent" in exp:
        got = row["Has_Suspicious_Content__c"]
        c.check(f"suspicious content = {exp['hasSuspiciousContent']}", got == exp["hasSuspiciousContent"], got)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--org", default="cv-agent")
    parser.add_argument("--opening", default="Senior Salesforce Developer")
    args = parser.parse_args()

    name = args.opening.replace("'", "\\'")
    rows = query(
        args.org,
        "SELECT Name, Source_File_Name__c, Processing_Status__c, Processing_Error__c, Text_Source__c, "
        "Data_Confidence__c, Has_Suspicious_Content__c, Card_JSON__c FROM Candidate__c "
        f"WHERE Job_Opening__c IN (SELECT Id FROM Job_Opening__c WHERE Name = '{name}')",
    )
    by_file = {r["Source_File_Name__c"]: r for r in rows}
    c = Checker()
    for path in sorted(EXPECTED.glob("*.json")):
        if path.name == "evaluations.json":
            continue
        exp = json.loads(path.read_text(encoding="utf-8"))
        print(f"\n{exp['file']}")
        row = by_file.get(exp["file"])
        if exp.get("candidateCreated") is False:
            c.check("no candidate created", row is None)
            continue
        if row is None:
            c.check("candidate exists", False, "not loaded? run scripts/load-sample-cvs.py")
            continue
        check_card(c, exp, row)

    print("\nsara-haddad-duplicate.pdf")
    c.check("duplicate rejected (no candidate)", "sara-haddad-duplicate.pdf" not in by_file)

    print(f"\n{c.passed} passed, {c.failed} failed")
    sys.exit(1 if c.failed else 0)


if __name__ == "__main__":
    main()
