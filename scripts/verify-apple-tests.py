#!/usr/bin/env python3
"""Keep a successful hosted run from masking skipped or absent production-path tests."""
import argparse
import json
from pathlib import Path


def walk(value):
    if isinstance(value, list):
        for child in value:
            yield from walk(child)
    elif isinstance(value, dict):
        yield value
        for child in value.values():
            yield from walk(child)


def verify(payload, required):
    states = {name: [] for name in required}
    for node in walk(payload):
        name = node.get("name", "")
        result = node.get("result")
        if not (isinstance(name, str) and isinstance(result, str)):
            continue
        # XCTest case names are normally shown with trailing ().
        name = name.removesuffix("()")
        if name in states:
            states[name].append(result.casefold())
    for name, results in states.items():
        if results != ["passed"]:
            raise ValueError(f"Expected one actually executed XCTest pass, got {results}: {name}")
        print(f"PASS  executed hosted XCTest {name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("results_json", type=Path)
    parser.add_argument("required", nargs="+")
    args = parser.parse_args()
    try:
        verify(json.loads(args.results_json.read_text()), args.required)
    except (OSError, ValueError) as error:
        raise SystemExit(str(error)) from error
