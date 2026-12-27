#!/usr/bin/env python3
"""The counts of a Gradle test run, from its JUnit XML results: per class and in total, printed and added to the job's
summary when GITHUB_STEP_SUMMARY is set. Exit 0 always: the test task itself fails the job."""

import glob
import os
import sys
import xml.etree.ElementTree as ET


def counts(folder):
    rows = []
    for path in sorted(glob.glob(os.path.join(folder, "TEST-*.xml"))):
        suite = ET.parse(path).getroot()
        rows.append(
            (
                suite.get("name", "?").rsplit(".", 1)[-1],
                int(suite.get("tests", 0)),
                int(suite.get("failures", 0)),
                int(suite.get("errors", 0)),
                int(suite.get("skipped", 0)),
            )
        )
    return rows


def main(argv):
    folder = argv[1] if len(argv) > 1 else "."
    rows = counts(folder)
    total = [sum(r[i] for r in rows) for i in range(1, 5)]
    lines = ["| class | tests | failures | errors | skipped |", "| --- | --- | --- | --- | --- |"]
    lines += [f"| {r[0]} | {r[1]} | {r[2]} | {r[3]} | {r[4]} |" for r in rows]
    lines.append(f"| total | {total[0]} | {total[1]} | {total[2]} | {total[3]} |")
    text = "\n".join(lines)
    print(text)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write("### Probe JVM tests\n\n" + text + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
