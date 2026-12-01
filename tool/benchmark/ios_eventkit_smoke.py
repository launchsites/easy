#!/usr/bin/env python3
"""Read synthetic local EventKit calendars on a disposable iPhone simulator."""

import argparse
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import subprocess
import tempfile
import uuid

from ios_simulator_smoke import select_iphone, simctl, xcrun_command


def grant_calendar_access(device, bundle_id):
    help_result = subprocess.run(
        [*xcrun_command(), "simctl", "help", "privacy"],
        check=False, capture_output=True, text=True, timeout=30,
    )
    advertised = {
        token.lower(): token
        for token in re.findall(r"[A-Za-z0-9-]+", help_result.stdout + help_result.stderr)
    }
    services = ("calendar-full-access", "calendarfullaccess", "calendar")
    for service in services:
        if service in advertised:
            result = simctl("privacy", device, "grant", advertised[service],
                            bundle_id, check=False, timeout=30)
            if result.returncode == 0:
                return advertised[service]
    raise RuntimeError(
        "CoreSimulator did not grant an advertised calendar permission. "
        "EventKit reads were not verified."
    )


def verify_device(device, repository, derived, result):
    destination = ["-destination", f"platform=iOS Simulator,id={device}",
                   "-parallel-testing-enabled", "NO"]
    products = derived / "Build" / "Products"
    result["stage"] = "build native RunnerTests"
    subprocess.run(
        ["xcodebuild", "build-for-testing",
         "-workspace", str(repository / "ios" / "Runner.xcworkspace"),
         "-scheme", "Runner", "-configuration", "Debug",
         "-derivedDataPath", str(derived), *destination, "CODE_SIGNING_ALLOWED=NO"],
        check=True, timeout=540,
    )
    test_runs = list(products.glob("*.xctestrun"))
    if len(test_runs) != 1:
        raise RuntimeError("Expected one generated iPhone test plan.")

    result["stage"] = "install app and request simulator calendar permission"
    app = products / "Debug-iphonesimulator" / "Runner.app"
    with (app / "Info.plist").open("rb") as file:
        bundle_id = plistlib.load(file)["CFBundleIdentifier"]
    simctl("install", device, str(app), timeout=120)
    result["calendar_grant_service"] = grant_calendar_access(device, bundle_id)

    result["stage"] = "verify full EventKit permission, isolated local reads and reviewed writes"
    test = subprocess.run(
        ["xcodebuild", "test-without-building", "-xctestrun", str(test_runs[0]),
         *destination, "-only-testing:RunnerTests/EventKitSimulatorReadTests"],
        check=False, timeout=360,
        env={**os.environ, "TEST_RUNNER_EASY_EVENTKIT_FIXTURE_DEVICE": device},
    )
    data = Path(simctl("get_app_container", device, bundle_id, "data").stdout.strip())
    evidence = data / "tmp" / "easy-eventkit-smoke-result.json"
    outcome = json.loads(evidence.read_text()) if data.is_absolute() and evidence.is_file() else {}
    if outcome:
        result["native"] = outcome
    if test.returncode:
        raise RuntimeError(outcome.get("failure") or f"Xcode EventKit test failed ({test.returncode}).")
    if not outcome:
        raise RuntimeError("No native EventKit result was returned by the tested app.")
    if (outcome.get("permission") != "full" or outcome.get("localCalendars") != 2
            or outcome.get("fixtureUnchanged") is not True):
        raise RuntimeError("The native EventKit result did not verify a full read.")
    if (outcome.get("configuredCalendarAccounts") != 0
            or not all(outcome.get(key) is True for key in (
                "reviewedCreateVerified", "reviewedUpdateVerified",
                "writeReplayVerified", "otherFixtureEventsUnchanged"))):
        raise RuntimeError("The native EventKit result did not verify the isolated reviewed writes.")
    result["stage"] = "complete"


def verify_simulator(repository, result):
    if platform.system() != "Darwin":
        raise RuntimeError("EventKit verification requires macOS and the iPhone SDK.")
    sdk = subprocess.check_output(
        [*xcrun_command(), "--sdk", "iphonesimulator", "--show-sdk-version"],
        text=True, timeout=30,
    ).strip()
    available = json.loads(simctl("list", "--json", "devices", "available").stdout)
    name, kind, runtime = select_iphone(available, sdk)
    result.update(simulator=name, ios_sdk=sdk)
    created = simctl("create", "Easy EventKit fixture", kind, runtime, timeout=90)
    device = str(uuid.UUID(created.stdout.strip())).upper()
    try:
        simctl("bootstatus", device, "-b", timeout=300)
        with tempfile.TemporaryDirectory(prefix="easy-eventkit-") as temporary:
            verify_device(device, repository, Path(temporary), result)
    finally:
        for action in ("shutdown", "delete"):
            try:
                simctl(action, device, check=False, timeout=30)
            except subprocess.TimeoutExpired:
                print(f"CoreSimulator {action} timed out during cleanup.", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    result = {"status": "failed", "stage": "prepare disposable simulator"}
    if "GITHUB_SHA" in os.environ:
        result["commit"] = os.environ["GITHUB_SHA"]
    try:
        verify_simulator(Path(__file__).resolve().parents[2], result)
        result["status"] = "passed"
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        result["failure"] = str(error)
        raise SystemExit(f"EventKit check failed during {result['stage']}. {error}") from error
    finally:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    main()
