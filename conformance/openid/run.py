#!/usr/bin/env python3
"""Runs the AuthZEN plans of the OpenID conformance suite through the suite's API.

    run.py <address of the suite> <targets.json> <folder for the results>

targets.json has a list of PDPs:

    {"name": "...", "auth": "<pdp_auth_type>", "config": {...},
     "metadata": ["static", "discovery"], "support": ["core", "properties"],
     "plans": ["evaluation", ...], "fault": "<found|missed>"}

The last four fields are optional. Every plan runs with every combination of
"metadata" and "support", except the plan "discovery", which runs once. The program
writes results.json, with each test, and summary.md into the folder. Exits with 1 if a
test failed or didn't finish. For a PDP with the fault "found", the reverse applies:
the program exits with 1 unless a test failed or didn't finish.
"""

import concurrent.futures
import json
import pathlib
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

PLANS = [
    "evaluation",
    "evaluations",
    "evaluations-comprehensive",
    "subject-search",
    "resource-search",
    "action-search",
    "discovery",
]
COUNTED = ["PASSED", "WARNING", "FAILED", "SKIPPED"]


class Suite:
    def __init__(self, address):
        self.address = address.rstrip("/")

    def call(self, method, path, query=None, body=None):
        url = self.address + path
        if query:
            url += "?" + urllib.parse.urlencode(query)
        data = None if body is None else json.dumps(body).encode()
        # The suite expects requests that reached a proxy over HTTPS. This program connects to
        # the suite directly, so it sets the proxy's header itself.
        headers = {"Content-Type": "application/json", "X-Forwarded-Proto": "https"}
        request = urllib.request.Request(url, data, headers, method=method)
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.load(response)

    def wait(self, seconds=300):
        end = time.time() + seconds
        while True:
            try:
                return self.call("GET", "/api/runner/available")
            except (OSError, ValueError):
                if time.time() > end:
                    raise
                time.sleep(2)

    def test(self, plan, module):
        query = {"test": module["testModule"], "plan": plan}
        if module.get("variant"):
            query["variant"] = json.dumps(module["variant"])
        test = self.call("POST", "/api/runner", query)["id"]
        end = time.time() + 180
        while True:
            info = self.call("GET", f"/api/info/{test}")
            if info["status"] in ("FINISHED", "INTERRUPTED"):
                break
            if time.time() > end:
                break
            time.sleep(0.1)
        findings, calls = [], []
        for entry in self.call("GET", f"/api/log/{test}"):
            if entry.get("result") in ("WARNING", "FAILURE"):
                findings.append(
                    {
                        "result": entry["result"],
                        "condition": entry.get("src"),
                        "message": entry.get("msg"),
                        "requirements": entry.get("requirements", []),
                    }
                )
            if entry.get("http"):
                calls.append(
                    {
                        name[len(entry["http"]) + 1 :]: value
                        for name, value in entry.items()
                        if name.startswith(entry["http"] + "_")
                    }
                    | {"http": entry["http"]}
                )
        result = info.get("result") if info["status"] == "FINISHED" else info["status"]
        record = {"test": module["testModule"], "result": result, "findings": findings}
        if findings:
            record["http"] = calls
        return record

    def plan(self, target, name, metadata, support):
        variant = {}
        if name != "discovery":
            variant = {
                "pdp_auth_type": target["auth"],
                "pdp_server_metadata": metadata,
                "authzen_support": support,
            }
        query = {"planName": f"authzen-pdp-{name}-test-plan", "variant": json.dumps(variant)}
        run = {"target": target["name"], "plan": name, "variant": variant}
        try:
            plan = self.call("POST", "/api/plan", query, target["config"])
        except urllib.error.HTTPError as error:
            raise SystemExit(f"{name} {variant}: {error} {error.read()[:500]}")
        run["tests"] = [self.test(plan["id"], module) for module in plan["modules"]]
        counts = count(run["tests"])
        print(target["name"], name, metadata, support, counts, flush=True)
        return run


def count(tests):
    results = [test["result"] for test in tests]
    counts = {name: results.count(name) for name in COUNTED}
    counts["OTHER"] = len(results) - sum(counts.values())
    return counts


def summary(runs):
    lines = [
        "| PDP | Plan | Authentication | Metadata | Support | Tests | Passed | Warning | Failed | Skipped |",
        "|---|---|---|---|---|---|---|---|---|---|",
    ]
    findings = {}
    for run in runs:
        counts = count(run["tests"])
        failed = str(counts["FAILED"])
        if counts["OTHER"]:
            failed += f" (and {counts['OTHER']} unfinished)"
        variant = run["variant"]
        cells = [
            run["target"],
            run["plan"],
            variant.get("pdp_auth_type", "-"),
            variant.get("pdp_server_metadata", "-"),
            variant.get("authzen_support", "-"),
            len(run["tests"]),
            counts["PASSED"],
            counts["WARNING"],
            failed,
            counts["SKIPPED"],
        ]
        lines.append("| " + " | ".join(map(str, cells)) + " |")
        for test in run["tests"]:
            for finding in test["findings"]:
                key = (finding["result"], finding["condition"], test["test"])
                findings.setdefault(key, [0, finding["message"]])[0] += 1
    lines += ["", "| Result | Condition | Test | Times | Message |", "|---|---|---|---|---|"]
    for (result, condition, test), (times, message) in sorted(findings.items()):
        message = str(message).replace("|", "\\|").replace("\n", " ")
        lines.append(f"| {result} | {condition} | {test} | {times} | {message} |")
    return "\n".join(lines) + "\n"


def faults(runs):
    """Returns a table with the number of tests that failed or didn't finish, out of all
    tests, for each faulty PDP and plan."""
    plans = list(dict.fromkeys(run["plan"] for run in runs))
    lines = ["| Fault | " + " | ".join(plans) + " |", "|---" * (len(plans) + 1) + "|"]
    for name in dict.fromkeys(run["target"] for run in runs):
        cells = []
        for plan in plans:
            of = [r for r in runs if (r["target"], r["plan"]) == (name, plan)]
            found = [[t["result"] not in ("PASSED", "WARNING", "SKIPPED") for t in r["tests"]] for r in of]
            cells.append(", ".join(f"{sum(tests)} of {len(tests)}" for tests in found))
        lines.append(f"| `{name}` | " + " | ".join(cells) + " |")
    return "\n".join(lines) + "\n\n"


def main():
    address, targets, folder = sys.argv[1:]
    targets = json.loads(pathlib.Path(targets).read_text())
    folder = pathlib.Path(folder)
    folder.mkdir(exist_ok=True)
    suite = Suite(address)
    suite.wait()
    work = []
    for target in targets:
        for name in target.get("plans", PLANS):
            for metadata in target.get("metadata", ["static", "discovery"]):
                for support in target.get("support", ["core", "properties"]):
                    # The plan for discovery has no variants, so each PDP runs
                    # it once.
                    if name != "discovery" or (target, name, "", "") not in work:
                        only = name == "discovery"
                        work.append((target, name, *(("", "") if only else (metadata, support))))
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        runs = list(pool.map(lambda plan: suite.plan(*plan), work))
    (folder / "results.json").write_text(json.dumps(runs, indent=1))
    faulty = [target["name"] for target in targets if target.get("fault")]
    text = faults([run for run in runs if run["target"] in faulty]) if faulty else ""
    (folder / "summary.md").write_text(text + summary(runs))
    print(text, end="")
    totals = {}
    for target in targets:
        tests = [t for run in runs if run["target"] == target["name"] for t in run["tests"]]
        totals[target["name"]] = count(tests)
    print(len(runs), "plans", count([test for run in runs for test in run["tests"]]))
    failed = {name for name, total in totals.items() if total["FAILED"] or total["OTHER"]}
    expected = {target["name"] for target in targets if target.get("fault") == "found"}
    if failed != expected:
        sys.exit(f"unexpected: {', '.join(sorted(failed ^ expected))}")


if __name__ == "__main__":
    main()
