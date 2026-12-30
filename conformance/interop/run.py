#!/usr/bin/env python3
"""Sends the requests of the AuthZEN interop scenarios, and compares the answers.

    run.py <address of the PDP> <folder with the files>

Searches are compared without their order, as the working group's harness does.
"""

import collections
import json
import pathlib
import sys
import urllib.error
import urllib.request

FILES = [
    ("todo, draft 00", "todo-00.json"),
    ("todo, draft 01", "todo-01.json"),
    ("todo, draft 02", "todo-02.json"),
    ("API gateway", "gateway.json"),
    ("search, subject", "search-subject.json"),
    ("search, resource", "search-resource.json"),
    ("search, action", "search-action.json"),
    ("identity provider", "idp.json"),
]


def endpoint(group, request):
    if group == "evaluations":
        return "evaluations"
    if "action" not in request:
        return "search/action"
    for entity in ("subject", "resource"):
        if "id" not in request[entity]:
            return f"search/{entity}"
    return "evaluation"


def answer(endpoint, body):
    if endpoint == "evaluation":
        return body["decision"]
    if endpoint == "evaluations":
        return body["evaluations"]
    return sorted(json.dumps(entity, sort_keys=True) for entity in body["results"])


def same(got, expected):
    # Python treats 1 and True as equal, but their JSON differs.
    return json.dumps(got, sort_keys=True) == json.dumps(expected, sort_keys=True)


def main():
    address, folder = sys.argv[1].rstrip("/"), pathlib.Path(sys.argv[2])
    wrong = 0
    print("| Scenario | Endpoint | Requests | As expected |\n|---|---|---|---|")
    for name, file in FILES:
        sent, right = collections.Counter(), collections.Counter()
        for group, cases in json.loads((folder / file).read_text()).items():
            for case in cases:
                path = endpoint(group, case["request"])
                sent[path] += 1
                request = urllib.request.Request(
                    f"{address}/access/v1/{path}",
                    json.dumps(case["request"]).encode(),
                    {"Content-Type": "application/json"},
                )
                try:
                    with urllib.request.urlopen(request, timeout=10) as response:
                        got = answer(path, json.load(response))
                except urllib.error.HTTPError as error:
                    got = f"{error.code} {error.read()!r}"
                expected = case["expected"]
                if path.startswith("search"):
                    expected = answer(path, expected)
                if same(got, expected):
                    right[path] += 1
                else:
                    wrong += 1
                    print(f"{name}: {json.dumps(case)}\n  got {got}", file=sys.stderr)
        for path in sent:
            print(f"| {name} | `{path}` | {sent[path]} | {right[path]} |")
    sys.exit(1 if wrong else 0)


if __name__ == "__main__":
    main()
