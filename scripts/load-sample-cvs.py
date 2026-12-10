#!/usr/bin/env python3
"""Upload CV files to a job opening in an org and process them, the same way the cvIntake component does.

Files are attached to the opening as ContentVersion records (REST API), then CvIngestionService.ingest() runs via
anonymous Apex. The script waits until every candidate of the opening has left Queued/Processing and prints the
result per file.

Usage:
  python3 scripts/load-sample-cvs.py                                  # all sample CVs → Senior Salesforce Developer
  python3 scripts/load-sample-cvs.py --opening "Agentforce Architect"
  python3 scripts/load-sample-cvs.py --files data/private-cvs/*.pdf   # your own CVs (folder is gitignored)
  python3 scripts/load-sample-cvs.py --reset                          # delete the opening's candidates and files first
"""

import argparse
import base64
import json
import pathlib
import subprocess
import sys
import tempfile
import time
import urllib.parse

ROOT = pathlib.Path(__file__).resolve().parent.parent
SAMPLES = ROOT / "data" / "sample-cvs"
API = "v68.0"
PENDING = {"Queued", "Processing"}


def sf_json(*args):
    out = subprocess.run(["sf", *args, "--json"], capture_output=True, text=True, cwd=ROOT)
    data = json.loads(out.stdout or "{}")
    if data.get("status") not in (0, None):
        raise SystemExit(f"sf {' '.join(args)} failed: {data.get('message')}")
    return data["result"]


class Org:
    """Talks to the org through the Salesforce CLI, which handles authentication."""

    def __init__(self, alias):
        self.alias = alias

    def request(self, method, path, body=None):
        cmd = ["sf", "api", "request", "rest", f"/services/data/{API}/{path}", "--method", method,
               "--target-org", self.alias]
        if body is not None:
            with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
                json.dump(body, f)
            cmd += ["--body", f"@{f.name}"]
        out = subprocess.run(cmd, capture_output=True, text=True, cwd=ROOT)
        if out.returncode != 0:
            raise SystemExit(f"{method} {path} failed: {out.stderr or out.stdout}")
        return json.loads(out.stdout) if out.stdout.strip() else None

    def query(self, soql):
        return self.request("GET", "query?q=" + urllib.parse.quote(soql))["records"]

    def apex(self, code):
        with tempfile.NamedTemporaryFile("w", suffix=".apex", delete=False) as f:
            f.write(code)
        out = subprocess.run(
            ["sf", "apex", "run", "--file", f.name, "--target-org", self.alias, "--json"],
            capture_output=True, text=True, cwd=ROOT,
        )
        result = json.loads(out.stdout)["result"]
        if not result.get("success"):
            raise SystemExit(f"Apex failed: {result.get('compileProblem') or result.get('exceptionMessage')}")
        return result.get("logs", "")


def default_files():
    # The byte-identical copy goes last, so the original is the one that becomes a candidate.
    files = [p for p in SAMPLES.iterdir() if p.suffix.lower() in {".pdf", ".docx", ".doc", ".txt"}]
    return sorted(files, key=lambda p: ("duplicate" in p.name, p.name))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--org", default="cv-agent")
    parser.add_argument("--opening", default="Senior Salesforce Developer")
    parser.add_argument("--files", nargs="*", type=pathlib.Path)
    parser.add_argument("--reset", action="store_true", help="delete the opening's candidates and files first")
    parser.add_argument("--timeout", type=int, default=600, help="seconds to wait for processing")
    args = parser.parse_args()

    org = Org(args.org)
    name = args.opening.replace("'", "\\'")
    openings = org.query(f"SELECT Id FROM Job_Opening__c WHERE Name = '{name}' LIMIT 1")
    if not openings:
        raise SystemExit(f"No job opening named {args.opening!r}. Run scripts/apex/seed-demo.apex first.")
    opening_id = openings[0]["Id"]

    if args.reset:
        org.apex(
            f"delete [SELECT Id FROM Candidate__c WHERE Job_Opening__c = '{opening_id}'];\n"
            f"Set<Id> docs = new Set<Id>();\n"
            f"for (ContentDocumentLink l : [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = '{opening_id}']) docs.add(l.ContentDocumentId);\n"
            f"delete [SELECT Id FROM ContentDocument WHERE Id IN :docs];\n"
        )
        print(f"Reset {args.opening}: candidates and attached files deleted.")

    files = args.files or default_files()
    doc_ids = []
    for path in files:
        created = org.request("POST", "sobjects/ContentVersion", {
            "Title": path.stem,
            "PathOnClient": path.name,
            "VersionData": base64.b64encode(path.read_bytes()).decode("ascii"),
            "FirstPublishLocationId": opening_id,
        })
        doc = org.query(f"SELECT ContentDocumentId FROM ContentVersion WHERE Id = '{created['id']}'")[0]
        doc_ids.append(doc["ContentDocumentId"])
        print(f"Uploaded {path.name}")

    ids = ", ".join(f"'{d}'" for d in doc_ids)
    logs = org.apex(
        f"for (CvIngestionService.FileResult r : new CvIngestionService().ingest('{opening_id}', new List<Id>{{ {ids} }})) {{\n"
        "  System.debug(LoggingLevel.ERROR, 'RESULT|' + r.fileName + '|' + r.outcome + '|' + r.message);\n"
        "}\n"
        "AuditLogger.flush();\n"
    )
    print("\nIntake:")
    for line in logs.splitlines():
        if "USER_DEBUG" in line and "RESULT|" in line:
            payload = line.split("RESULT|", 1)[1]
            file_name, outcome, message = (payload.split("|", 2) + ["", ""])[:3]
            print(f"  {file_name:32} {outcome:28} {message}")

    print("\nProcessing", end="", flush=True)
    started = time.time()
    while True:
        rows = org.query(
            "SELECT Name, Source_File_Name__c, Processing_Status__c, Processing_Error__c, Data_Confidence__c, "
            f"Completeness_Pct__c, Issue_Count__c FROM Candidate__c WHERE Job_Opening__c = '{opening_id}' "
            "ORDER BY Source_File_Name__c"
        )
        pending = [r for r in rows if r["Processing_Status__c"] in PENDING]
        if not pending or time.time() - started > args.timeout:
            break
        print(".", end="", flush=True)
        time.sleep(5)
    print(f" {int(time.time() - started)} s\n")
    for r in rows:
        print(f"  {r['Source_File_Name__c']:32} {r['Processing_Status__c']:13} {r['Name']:22} "
              f"confidence={r['Data_Confidence__c']} completeness={r['Completeness_Pct__c']} "
              f"issues={r['Issue_Count__c']} {r['Processing_Error__c'] or ''}")
    if pending:
        print(f"\n{len(pending)} CV(s) still processing after {args.timeout} s.")
        sys.exit(1)


if __name__ == "__main__":
    main()
