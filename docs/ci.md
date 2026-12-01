# Continuous integration

**Verification** runs on pull requests and pushes to `main`. It checks out the requested revision, verifies Flutter 3.50.1 against its upstream commit, and restores packages from the checked-in `pubspec.lock`. The Linux runner analyzes Dart, runs the native source checks and full Flutter suite, checks daylight-saving transitions in New York and Lord Howe, and compiles the Linux release. [Verification workflow](../.github/workflows/verification.yml) · [SDK bootstrap](../.github/scripts/bootstrap-flutter.sh)

An active `main` run can finish while the newest push waits. Each new pull request revision cancels the previous run for that pull request.

**Apple SDK check** is available from the Actions tab through **Run workflow**. It uses the GitHub-hosted `macos-15` image with Xcode 26.3 to compile a debug build for the iOS simulator and an unsigned macOS release. Physical-device testing and distribution signing are separate. [Apple workflow](../.github/workflows/apple-sdk.yml) · [Hosted runner SDK inventory](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md)

Select **Launch the macOS release and verify its private first-run workspace** to run the built desktop app. The check signs a runner-local copy ad hoc with the app's existing release entitlements, starts the app in its own fresh sandbox container, and verifies the private SQLite workspace while the app is running. [macOS smoke script](../tool/benchmark/macos_release_smoke.py)

Select **Launch Easy on an iPhone simulator and capture first-run setup** to also install and open the built app on a disposable iPhone simulator. This option runs on `macos-26` with Xcode 26.4.1, which includes Apple's fix for a simulator disk-image service hang. The smoke check verifies the app's private SQLite store, its first revision and document checksums, and that setup is pending with an empty workspace. The run saves a first-launch screenshot as `easy-iphone-setup` for seven days. [Simulator smoke script](../tool/benchmark/ios_simulator_smoke.py) · [Runner SDK inventory](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md) · [Xcode release notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-26_4-release-notes)

Select **Verify EventKit reads and reviewed writes on disposable local simulator calendars** to test the native bridge. The fixture checks full Calendar access on a fresh simulator, then seeds two synthetic local calendars. It verifies calendar selection, recurrence, reviewed copy and update, rejection of stale or unconfirmed writes, and replay without duplicates. Missing permission or a local calendar source fails the check. The workflow retains `easy-iphone-eventkit` for seven days. [EventKit smoke script](../tool/benchmark/ios_eventkit_smoke.py) · [Verified run](https://github.com/launchsites/easy/actions/runs/46580858923)

**Android emulator smoke** is a separate manual workflow on GitHub’s Ubuntu 24.04 x64 runner. It validates KVM, builds and checks a development-signed, non-debuggable release APK, and launches it on a disposable Android 36 AOSP emulator. The emulator’s root shell reads copies of the app’s private SQLite database and write-ahead log for the same empty setup verification. The workflow saves `easy-android-setup` for seven days. [Android workflow](../.github/workflows/android-smoke.yml) · [Hardware acceleration](https://github.blog/changelog/2024-04-02-github-actions-hardware-accelerated-android-virtualization-now-available/) · [Android smoke script](../tool/benchmark/android_emulator_smoke.py)

Select **Replay a synthetic saved meal photo through two cold starts** to exercise the image picker's saved-result recovery on that emulator after first-launch setup. The check uses a generated 3 × 2 PNG and verifies one local meal draft, the resized attachment checksum, and an unchanged revision on duplicate replay. [Meal recovery script](../tool/benchmark/android_meal_recovery_smoke.py)

Select **Review the sample workspace with Android touch input and a saved event** to exercise the bottom-corner controls and the Calendar day swipe. The run keeps six PNG checkpoints and the JSON result for seven days. [Touch review script](../tool/benchmark/android_touch_review.py)

The workflows request read-only repository contents and use GitHub's checkout action at its exact release commit. The Linux verification job on `main` retains an extracted-and-checked review archive and its SHA-256 checksum for 14 days. Flutter comes directly from its upstream repository. [Checkout v6.0.2](https://github.com/actions/checkout/releases/tag/v6.0.2) · [Flutter 3.50.1](https://github.com/flutter/flutter/releases/tag/3.50.1)

| Hosted check | Revision | Result |
| --- | --- | --- |
| Linux review | `59e0383` | The full run passed 1,225 Dart tests, browser workspace and TLS media checks, both daylight-saving suites, and the web and Linux release builds. The exact extracted package passed 38 native checks, and an unauthenticated download matched the checksum. [Build](https://github.com/launchsites/easy/actions/runs/46578763977) · [Package smoke](https://github.com/launchsites/easy/actions/runs/46579124460) · [Public download verification](https://github.com/launchsites/easy/actions/runs/46581079740) |
| Linux review | `b0db2ec` | The full suite passed 1,224 Dart tests, both daylight-saving suites, the browser checks and both release builds. The exact extracted package passed 38 native checks. The public archive matched the checksum when downloaded without credentials. [Build](https://github.com/launchsites/easy/actions/runs/46577340625) · [Package smoke](https://github.com/launchsites/easy/actions/runs/46577412104) · [Public download verification](https://github.com/launchsites/easy/actions/runs/46578922435) |
| Linux review | `9b49c1c` | Analysis, 1,217 Dart tests, browser storage and TLS media, daylight-saving transitions, and web and Linux builds passed. The extracted archive passed 38 native checks, and a separate unauthenticated download matched its checksum. [Build](https://github.com/launchsites/easy/actions/runs/46572718228) · [Package smoke](https://github.com/launchsites/easy/actions/runs/46574393387) · [Public download verification](https://github.com/launchsites/easy/actions/runs/46574759030) |
| Linux review | `fc188ee` | Analysis, 1,172 Dart tests, browser storage and TLS media, New York and Lord Howe, and web and Linux builds passed. The extracted archive passed 38 desktop, mobile, onboarding, workout, and reopen checks. An unauthenticated download matched the package checksum. [Build](https://github.com/launchsites/easy/actions/runs/46565971656) · [Package smoke](https://github.com/launchsites/easy/actions/runs/46566376386) · [Public download verification](https://github.com/launchsites/easy/actions/runs/46567890386) |
| Android review | `aff641a` | ARM64, ARMv7 and x86-64 packages passed release lint, signature, alignment and compiled-policy checks. An independent runner checked all uploaded package hashes, installed the original x86-64 APK on AOSP 36 and completed a touch navigation and Calendar save. [Packages](https://github.com/launchsites/easy/actions/runs/46575180084) · [Uploaded APK smoke](https://github.com/launchsites/easy/actions/runs/46575252189) |
| Apple runtime | `aff641a` | The macOS release and iPhone 17 simulator launched and verified private SQLite. The iPhone granted EventKit access and the native bridge verified two unchanged disposable local calendars. [Apple SDK check](https://github.com/launchsites/easy/actions/runs/46574812490) |
| Apple and Android runtime | `0775b90` | The Mac app and iPhone simulator verified first-launch private storage. A separate iPhone check read two disposable EventKit calendars. Android verified photo recovery across two cold starts and a touch journey from navigation through Calendar save. [Apple](https://github.com/launchsites/easy/actions/runs/46565906980) · [Android](https://github.com/launchsites/easy/actions/runs/46565907202) |
| Linux | `dd7d40d` | Analysis, Python checks, the full Flutter suite, both DST runs, release compilation, and archive extraction passed. [Run](https://github.com/launchsites/easy/actions/runs/45374941201) |
| Linux package startup | `dd7d40d` | The downloadable package passed checksum, source, and library checks and launched in disposable X11 profiles for the native smoke suite. [Run](https://github.com/launchsites/easy/actions/runs/45375530947) |
| Apple SDK | `f8c14fc` | The iOS simulator debug build and unsigned macOS release compiled with Xcode 26.3. [Run](https://github.com/launchsites/easy/actions/runs/45334132108) |
| iPhone simulator | `b20417a` | Xcode 26.4.1 compiled iOS and macOS. The iPhone 17 simulator on iOS 26.4 launched Easy, verified the private empty workspace, and captured the 1206 × 2622 setup screen. [Run](https://github.com/launchsites/easy/actions/runs/45341653863) |
| macOS startup | `3f56109` | Easy's ARM64 release launched on macOS 15.8.2 with Xcode 26.3. A runner-local ad hoc copy passed strict signature and release-entitlement checks. The live app created its sandboxed workspace, where a read-only probe verified the empty pending setup, SQLite integrity, and document checksums. [Run](https://github.com/launchsites/easy/actions/runs/45345576521) |
| Android emulator | `93bdea7` | The non-debuggable x86-64 release launched on AOSP API 36, verified the private workspace, and captured the 1080 × 2400 setup screen. [Run](https://github.com/launchsites/easy/actions/runs/45337863946) |
| Android setup and meal replay | `975c6e8` | AOSP API 36 verified first launch, 17.27:1 clock and 3.01:1 navigation glyph contrast, one recovered draft at revision 3, and unchanged workspace revision and attachment checksum after replay. [Run](https://github.com/launchsites/easy/actions/runs/45343142083) |
| Android simplified system theme | `5c4bd85` | The AOSP API 36 first-launch check passed and the photographed clock and navigation glyph contrast matched the previous run. [Run](https://github.com/launchsites/easy/actions/runs/45344251920) |
| Android touch journey | `3832097` | The Android 36 release completed sample setup, selected Calendar with a held drag, swiped to the next day, and saved a timed event using the two floating controls. [Run](https://github.com/launchsites/easy/actions/runs/45347390357) |

## Review builds

The public Linux review build comes from `59e0383` and includes a SHA-256 checksum. Extract the archive and run `./easy` from the extracted `easy` directory. The Android ZIPs come from `aff641a`, require GitHub sign-in, and contain development-signed APKs.

- [Linux x86-64](https://github.com/launchsites/easy/releases/download/linux-review-59e0383/easy-linux-x64.tar.gz) · [SHA-256 checksum](https://github.com/launchsites/easy/releases/download/linux-review-59e0383/SHA256SUMS)
- [Android ARM64](https://github.com/launchsites/easy/actions/runs/46575180084/artifacts/15451989330)
- [Android ARMv7](https://github.com/launchsites/easy/actions/runs/46575180084/artifacts/15453025030)
- [Android x86-64](https://github.com/launchsites/easy/actions/runs/46575180084/artifacts/15452273984)

## Run the checks locally

Run the Linux checks from a clone with the build packages in the README.

```sh
flutter pub get --enforce-lockfile
git diff --exit-code -- pubspec.lock
flutter analyze --no-pub
python3 -m unittest discover -s test -p 'test_*.py'
TZ=Europe/London flutter test --no-pub --concurrency=2
TZ=America/New_York flutter test --no-pub --concurrency=2 \
  test/capture_text_test.dart test/calendar_page_test.dart \
  test/calendar_record_editor_test.dart test/workspace_calendar_persistence_test.dart \
  test/review_test.dart
TZ=Australia/Lord_Howe flutter test --no-pub --concurrency=2 \
  test/capture_text_test.dart test/calendar_page_test.dart
flutter build linux --release --no-pub
```
