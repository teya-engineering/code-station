#!/usr/bin/env python3
import argparse
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import sys
import tempfile


TIMINGS = Path(__file__).with_name("ci-test-timings.json")


def suite_of(test):
    # Keep nested suites together so their shared fixtures stay in one process.
    return ".".join(test.split("/")[0].split(".")[:2])


def tests_in(tests, suites):
    pattern = "^(?:" + "|".join(re.escape(suite) for suite in sorted(suites)) + r")(?:[./]|$)"
    return pattern, {test for test in tests if re.search(pattern, test)}


def select_tests(tests, shard, count, timings):
    if count < 1 or not 0 <= shard < count:
        raise ValueError("The shard must be between zero and the shard count minus one.")
    tests = set(tests)
    # Timings are keyed by the bare suite name that Swift Testing prints.
    recorded = {suite: timings.get(suite.split(".", 1)[1]) for suite in {suite_of(test) for test in tests}}
    # Shards are packed by recorded run time rather than by name, so adding a
    # suite cannot shift the slow ones onto one runner. A suite with no record
    # yet counts as a typical one.
    known = [value for value in recorded.values() if value is not None]
    typical = statistics.median(known) if known else 1.0
    seconds = {suite: typical if value is None else value for suite, value in recorded.items()}
    suites = seconds.keys()
    loads = [0.0] * count
    shards = [[] for _ in range(count)]
    for suite in sorted(suites, key=lambda suite: (-seconds[suite], suite)):
        lightest = min(range(count), key=lambda index: (loads[index], index))
        shards[lightest].append(suite)
        loads[lightest] += seconds[suite]
    if not shards[shard]:
        raise ValueError("The shard contains no test suites.")
    return tests_in(tests, shards[shard])


def test_batches(tests):
    tests = set(tests)
    suites = sorted({suite_of(test) for test in tests})
    # A fresh process releases AppKit and WebKit state between groups of suites.
    count = (len(suites) + 24) // 25
    return [tests_in(tests, suites[index::count]) for index in range(count)]


def timings_from_logs(paths):
    timings = {}
    for path in paths:
        with open(path, errors="replace") as stream:
            for line in stream:
                match = re.search(r"Suite (\w+) (?:passed|failed) after ([0-9.]+) seconds", line)
                if match:
                    timings[match.group(1)] = round(float(match.group(2)), 1)
    return dict(sorted(timings.items()))


def check_results(path, expected):
    completed = set()
    ended = False
    issues = 0
    last_started = None
    with path.open() as stream:
        for line in stream:
            record = json.loads(line)
            if record["version"] != 0:
                raise ValueError("The test report has an unsupported format.")
            if record["kind"] != "event":
                continue
            event = record["payload"]
            if event["kind"] == "runEnded":
                ended = True
            elif event["kind"] == "testStarted":
                last_started = event["testID"]
            elif event["kind"] == "issueRecorded" and not event["issue"].get("isKnown", False):
                issues += 1
            elif event["kind"] in {"testEnded", "testSkipped"}:
                completed.add(event["testID"].rsplit("/", 1)[0])
    if not ended:
        raise ValueError(f"The test process stopped before the suite finished. Last started: {last_started}")
    if issues:
        raise ValueError(f"The test run recorded {issues} unexpected issues.")
    missing = expected - completed
    if missing:
        raise ValueError("Tests did not finish: " + ", ".join(sorted(missing)))


def test_host(directory):
    developer = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
    platform = developer / "Platforms/MacOSX.platform/Developer"
    frameworks = platform / "Library/Frameworks"
    host = directory / "code-station-test-host"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "Scripts/TestMain.swift", "-o", str(host),
        "-target", os.uname().machine + "-apple-macosx15.0",
        "-module-cache-path", "/private/tmp/code-station-ci-host-module-cache",
        "-F", str(frameworks), "-Xlinker", "-rpath", "-Xlinker", str(frameworks),
    ], check=True)
    bundles = list(Path(".build").glob("**/MenuBarAppTests.xctest/Contents/MacOS/MenuBarAppTests"))
    if len(bundles) != 1:
        raise ValueError(f"Expected one compiled test bundle, found {len(bundles)}.")
    environment = os.environ.copy()
    environment["DYLD_FRAMEWORK_PATH"] = str(frameworks)
    environment["DYLD_LIBRARY_PATH"] = str(platform / "usr/lib")
    environment["CODE_STATION_TEST_HOST"] = "1"
    return [str(host), "--test-bundle-path", str(bundles[0])], environment


def main():
    if sys.argv[1:2] == ["timings"]:
        print(json.dumps(timings_from_logs(sys.argv[2:]), indent=2))
        return
    parser = argparse.ArgumentParser(description="Run one share of the Swift test suites serially.")
    parser.add_argument("shard", type=int)
    parser.add_argument("count", type=int)
    args = parser.parse_args()
    command = [
        "./Scripts/swiftpm.sh", "test", "--disable-sandbox", "--disable-index-store",
        "--force-resolved-versions", "--skip-build",
        "--cache-path", "/private/tmp/teya-swiftpm-cache",
        "--config-path", "/private/tmp/code-station-ci-configuration",
        "--security-path", "/private/tmp/code-station-ci-security",
    ]
    listing = subprocess.run(command + ["list"], check=True, capture_output=True, text=True)
    tests = {line.strip() for line in listing.stdout.splitlines() if line.startswith("MenuBarAppTests.")}
    timings = json.loads(TIMINGS.read_text())
    _, expected = select_tests(tests, args.shard, args.count, timings)
    print(f"Shard {args.shard + 1}/{args.count}: {len(expected)} of {len(tests)} tests", flush=True)
    batches = test_batches(expected)
    with tempfile.TemporaryDirectory(prefix="code-station-ci-tests-", dir="/private/tmp") as scratch:
        host, environment = test_host(Path(scratch))
        for index, (pattern, batch) in enumerate(batches):
            print(f"Batch {index + 1}/{len(batches)}: {len(batch)} tests", flush=True)
            report = Path(scratch) / f"events-{index}.jsonl"
            result = subprocess.run(host + [
                "--no-parallel", "--filter", pattern,
                "--event-stream-output-path", str(report), "--event-stream-version", "0",
            ], env=environment)
            # A process can exit successfully without letting Swift Testing finish its run.
            check_results(report, batch)
            result.check_returncode()
    print(f"Shard {args.shard + 1}/{args.count}: all {len(expected)} tests finished", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
