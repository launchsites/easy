# Native scheduler and workspace performance

Measured on 24 November 2026 on a Debian 13 x86-64 virtual machine with AMD EPYC 9V74, five visible virtual CPUs, a four-CPU cgroup quota and a 16 GiB memory cap. Shared-host measurements include contention and scheduling noise.

## Browser renderer comparison

Fresh Chromium profiles alternated between JavaScript with CanvasKit and WebAssembly with Skwasm. Both bundles came from `1114b86`. Each run opened a sample workspace and navigated to Notes. This shared Linux host performed other build work during the probe. The phone-sized runs used 4× CPU throttling and a 750,000-byte/sec connection with 120 ms latency. [Raw paired results](benchmark-results/web-renderer-1114b86-20261201.json)

| Browser viewport | CanvasKit median first frame | Skwasm median first frame | Samples per version |
| --- | ---: | ---: | ---: |
| 1280 × 800 | 2.67 s | 1.15 s | 3 |
| 390 × 844, throttled | 23.22 s | 9.48 s | 3 |

The WebAssembly bundle includes the JavaScript route for browsers that need it. Its full offline manifest occupied 44.6 MB. The JavaScript build's manifest occupied 26.0 MB. The experiment verified startup and navigation in Chromium. Build a WebAssembly candidate with `python3 tool/build_web.py --wasm --output build/web-wasm`. Checking full offline, media, and Unicode editing journeys across the supported engines is part of evaluating wider release use.

The `2a6c7a1` candidate includes 63 verified assets totaling 57.4 MB with bundled fonts. Skwasm in Chromium saved and reopened a note through ordinary pointer and keyboard input, recorded and reopened a synthetic WAV, and reopened PNG and JPEG originals with matching digests. WebKit used CanvasKit and reopened the saved workspace during an origin outage. Firefox used CanvasKit and activated the candidate service worker in a separate persistent-profile check. [Browser recovery evidence](TEST_EVIDENCE.md#browser-recovery-and-release-checks)

## Bundled font delivery

Fresh Chromium profiles opened the phone layout at 390 × 844 with 4× CPU throttling, 750,000 bytes/sec and 120 ms latency. Before `98aa068`, all 21 fallback WOFF2 downloads finished before the first frame on every run. With deferred registration, none had started before the first frame. A separate held-response test verified that the app opened a note while the font requests waited, repainted its text when they finished, and reopened it during a real offline reload. All font requests stayed on the app's origin.

| Release | First-frame samples | Median | Fallback WOFF2 bytes before first frame |
| --- | --- | ---: | ---: |
| `c8561b6` | 39.46 s, 34.69 s, 33.86 s | 34.69 s | 12,609,200 |
| `98aa068` | 20.60 s, 16.93 s, 13.82 s | 16.93 s | 0 |

These were consecutive runs on the shared host. Other builds ran during both sets of samples.

## Scheduler

The Dart AOT runner timed only `proposeSchedule` on one permitted virtual CPU. Synthetic workloads use seed 20261124 with fragmented category availability, calendar commitments and buffers, deadlines, varying durations and prerequisites.

| Workload | Tasks | Commitments | Scheduled | Unscheduled | p50 | p95 | Max |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Two-week mix | 160 | 28 | 109 | 41 | 0.96 ms | 2.10 ms | 2.22 ms |
| Crowded horizon | 1250 | 360 | 442 | 734 | 19.93 ms | 26.02 ms | 28.01 ms |
| Oversubscribed | 3000 | 540 | 683 | 2140 | 48.46 ms | 64.11 ms | 218.45 ms |

Each of the 31 timed repetitions returned the same schedule and unscheduled reasons as its verified baseline. The checks cover horizon and category availability, durations, split minimums, release times and deadlines, buffered commitments, dependencies, and overlaps. Completed tasks account for the difference between input tasks and decisions. Process peak RSS across all three workloads was 41.1 MiB. The two larger workloads exceeded the 16.67 ms frame budget at p95 on this host.

```sh
flutter pub get
dart compile exe tool/benchmark/scheduler_stress.dart -o /tmp/easy-scheduler-stress
taskset -c 4 /tmp/easy-scheduler-stress 31
```

Use any single permitted CPU on another host. Raw evidence contains every timed sample and the Dart version. [Scheduler timings](benchmark-results/scheduler-aot-epyc-20261124.json)

## Linux profile-mode workspace

The native Easy process used Flutter 3.50.1 profile mode in Xvfb with software OpenGL. Its synthetic legacy preference snapshot contains 7,320 calendar events across 3,660 days, 3,100 tasks and 1,301 notes. On the first open, an independent read of SQLite revision 1 confirmed all 11,721 records were present. The mixed sequence selected Today, Calendar, Tasks and Notes, sent wheel events, resized through 390, 320, 760 and 1280 logical pixels five times, then used the mobile orbit and scrolled the day timeline. Input and rendering ran in the real Linux window.

| Affinity | Span | Samples | p50 | p95 | Above 16.67 ms |
| --- | --- | ---: | ---: | ---: | ---: |
| Four CPUs | Flutter UI `Frame` | 201 | 2.62 ms | 86.32 ms | 31 |
| Four CPUs | `Rasterizer::DoDraw` | 201 | 21.48 ms | 64.28 ms | 126 |
| One CPU | Flutter UI `Frame` | 94 | 7.70 ms | 238.19 ms | 26 |
| One CPU | `Rasterizer::DoDraw` | 95 | 48.05 ms | 153.24 ms | 88 |

The one-CPU raster trace had one unmatched event at a trace boundary. Span counts differ between passes because the engine coalesces work and renders at its own pace. These are completed engine spans and a 60 Hz budget reference. Display cadence and dropped-frame counts require separate instrumentation. Process RSS after each replay was approximately 470 and 468 MiB. The same process reached about 553 MiB peak RSS across startup and both profiles.

Software GL raster times describe this headless Linux setup. Actual GPU, Android, iPhone and macOS timings require separate device runs. [Native UI timings](benchmark-results/native-ui-epyc-20261124.json)

A four-CPU diagnostic separated steady mobile Calendar scrolling from resize work. Four groups of 12 alternating wheel events produced UI p95 of 8.18 ms over 95 spans and raster p95 of 55.04 ms over 94 spans. Twenty Notes resizes through the four viewport sizes produced UI p95 of 169.22 ms and raster p95 of 62.97 ms over 77 spans each. The desktop Calendar wheel diagnostic produced only three timings, which gives too little evidence for a steady-scroll p95. [Native UI phase timings](benchmark-results/native-ui-phases-epyc-20261124.json)

After tracing, mobile Quick Capture committed a synthetic task on this same migrated workspace. An independent SQLite query confirmed revision 2 with exactly one added task, 7,320 events and 1,301 notes.

The Linux release build reopened that workspace, and desktop search returned the saved task. Previewing a day plan held SQLite revision 2. Selecting one result and confirming committed a single event at revision 3. The new event occupied the verified free window from 10:00 to 11:29 local time.

To reproduce on Linux, use a disposable X11 display with one visible Easy window, Python 3 with `websockets` 16.0, `taskset` and `xdotool`. Keep the machine log in a temporary directory because it contains the local VM Service access URI.

```sh
easy_ui_dir=$(mktemp -d)
python3 tool/benchmark/native_ui_fixture.py "$easy_ui_dir/data"
XDG_DATA_HOME="$easy_ui_dir/data" LIBGL_ALWAYS_SOFTWARE=1 \
  flutter run --profile -d linux --machine > "$easy_ui_dir/app.log" 2>&1
```

Once the desktop window has loaded, run the following from another shell on the same display. Substitute the temporary directory from the launch.

```sh
python3 tool/benchmark/native_ui_trace.py \
  --machine-log "$easy_ui_dir/app.log" \
  --output "$easy_ui_dir/native-ui-results.json"
```

## Calendar history index

The Calendar now indexes a snapshot once per event revision and caches up to 64 queried days. Its start-ordered maximum-end tree prunes history outside the requested window. Overnight and all-day spans retain exclusive end boundaries. Empty and reversed spans appear on their local start day. The focused tests also compare 180 dates and weekly windows against a full-history predicate, including a centuries-long event.

The Dart AOT microbenchmark reused exactly the 7,320 event records from the workspace fixture. Each sample queried the last 30 seeded dates and found 60 events. All 31 repetitions per method returned the same counts, and the ordered IDs matched the original scan on each date before timing.

| CPU affinity | Build p50 / p95 | Scan p50 / p95 | Uncached index p50 / p95 | Cached day p50 / p95 |
| --- | ---: | ---: | ---: | ---: |
| Four CPUs | 0.80 / 21.34 ms | 10.43 / 28.14 ms | 0.082 / 0.167 ms | 0.075 / 0.101 ms |
| One CPU | 0.76 / 24.73 ms | 6.82 / 34.01 ms | 0.083 / 0.095 ms | 0.077 / 0.142 ms |

The query columns are complete 30-query batches. The build column is one index rebuild. The fixture rows are already ordered by start, and the host was shared. [Four-CPU AOT results](benchmark-results/calendar-index-aot-four-cpu-20261124.json) · [One-CPU AOT results](benchmark-results/calendar-index-aot-one-cpu-20261124.json)

The native profile comparison used two frozen copies of the same app and fixture, with the Calendar indexing changes applied to the second copy. Each active 390×844 Calendar replay sent six alternating batches of 16 wheel inputs. Viewport setup completed before recording. UI and software raster p95 results were:

| Affinity | UI before | UI after | Software raster before | Software raster after |
| --- | ---: | ---: | ---: | ---: |
| Four CPUs | 17.17 ms | 18.86 ms | 38.60 ms | 30.63 ms |
| One CPU | 97.08 ms | 61.72 ms | 84.82 ms | 76.12 ms |

The one-CPU UI median increased from 21.49 to 26.45 ms. The four-CPU UI median moved from 2.58 to 2.50 ms. Both variants rendered the same visible Calendar records after the replay. These shared-host results show a lookup improvement and mixed frame timing. [Native scan profile](benchmark-results/calendar-index-native-before-epyc-20261124.json) · [Native indexed profile](benchmark-results/calendar-index-native-after-epyc-20261124.json)

To repeat the query benchmark, supply the legacy fixture generated by `native_ui_fixture.py`. Run the existing native trace driver with `--calendar-only` on each app variant to repeat the UI measurement.

```sh
dart compile exe tool/benchmark/calendar_index_bench.dart -o /tmp/easy-calendar-index
taskset -c 0 /tmp/easy-calendar-index "$easy_ui_dir/data/app.launchsites.easy/shared_preferences.json"
taskset -c 0,1,2,3 /tmp/easy-calendar-index "$easy_ui_dir/data/app.launchsites.easy/shared_preferences.json"
```

## Native offline navigation audit

The Linux release at `8670be647657925862931c2b3b58683656ca2ef7` opened an isolated synthetic workspace while a test-only seccomp filter denied IPv4 and IPv6 socket creation. A separate guard probe verified that both IP families failed with `EAFNOSUPPORT` and that a UNIX socket still opened. X11 and D-Bus used local UNIX sockets.

The one-CPU audit ran four cycles in 39.79 seconds, with 16 matching desktop checks and three successful mobile hold-and-drag switches to Calendar. The syscall trace recorded 77 network-related calls from the app and its descendants, including zero IPv4 or IPv6 calls. Read-only SQLite checks reported the same workspace digest and revision at both ends, with 7,320 events, 3,100 tasks and 1,301 notes. This verifies the observed default navigation and storage paths. [Raw offline audit](benchmark-results/native-offline-audit-epyc-20261124.json)

To repeat the guard on Linux x86-64, launch a built release bundle with an isolated X11 display and a disposable profile. Use the checked synthetic fixture and record only syscall counts in any published report.

```sh
cc -std=c17 -O2 -Wall -Wextra -Werror tool/benchmark/deny_ip_sockets.c -o /tmp/easy-deny-ip-sockets
strace -ff -qq -e trace=socket,connect,sendto,sendmsg,sendmmsg \
  -o "$easy_ui_dir/network.trace" /tmp/easy-deny-ip-sockets "$easy_bundle/easy"
```

## Sustained Linux navigation

The same frozen release completed 269 navigation cycles in 1,801 seconds on one virtual CPU. Each cycle switched desktop sections, issued scroll inputs and resized to one of five phone or tablet layouts. The sampled mobile hold-and-drag gesture opened Calendar 24 times out of 24. The original desktop probe found the expected heading in 127 of 156 samples. All 29 misses were on Today. A screenshot during a miss showed Today selected with the task list scrolled below the heading. Later observations record selected sidebar state independently of heading visibility.

The 11,721-record synthetic workspace had the same revision and digest at both ends and both SQLite integrity checks passed. Process RSS moved from 294 to 449 MiB and peak RSS was 487 MiB. Sampled RSS was 385 to 394 MiB in the middle and last third of the loop. These measurements describe this run, with software rendering on a shared host. [Original navigation soak](benchmark-results/native-soak-heading-probes-epyc-20261124.json)

A second release frozen at `2890b145f7781e59aa4a0e8d3bd285a9418465fc` completed 270 cycles in 1,801.75 seconds on one virtual CPU. All 156 sampled desktop sections showed the expected selected sidebar state on the first click. All 24 sampled mobile orbit gestures opened Calendar. The Today heading was outside the sampled image in 38 checks. The workspace used chunked storage and retained all 11,721 records, the same logical digest and the same revision. Both SQLite integrity checks passed. [Selected-route navigation soak](benchmark-results/native-soak-route-probes-epyc-20261124.json)

Process RSS moved from 320 to 470 MiB with a 479 MiB peak. The third of samples nearest the end ranged from 371 to 445 MiB. The shared cgroup recorded allocation pressure and zero OOM kills. The tested viewports ranged from 320×568 to 1280×900. [Selected-route memory samples](benchmark-results/native-soak-route-probes-epyc-20261124.json)

On a disposable X11 display, launch the release with one permitted CPU and an isolated synthetic workspace. Run the probe in the same display after the window appears. It requires `xdotool`, ImageMagick and Tesseract.

```sh
python3 tool/benchmark/native_ui_soak.py \
  --seconds 1800 --minimum-cycles 100 --check-every 7 \
  --app-revision 2890b145f7781e59aa4a0e8d3bd285a9418465fc \
  --workspace-database "$easy_ui_dir/data/app.launchsites.easy/easy/workspace.sqlite3" \
  --output "$easy_ui_dir/native-soak.json"
```

## Large workspace startup and navigation baseline

Two fresh Linux release launches compared verified legacy workspace migrations under one virtual CPU. The standard fixture serialized 3.07 MB of data. The larger fixture serialized 21.37 MB and included 30,000 calendar events, 100,000 tasks and 3,001 notes. Both launches used isolated X11 displays. Sharing the host with other work adds timing variance.

| Fixture | Visible window | Verified Today | Calendar check | Tasks check | Notes check | Peak RSS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 11,721 records | 2.13 s | 8.58 s | 1.90 s | 0.69 s | 0.85 s | 404 MiB |
| 133,001 records | 1.93 s | 19.50 s | 17.45 s | 16.26 s | 7.75 s | 1,006 MiB |

The window column measures appearance of a blank or rendered window from process launch. The Today column adds the selected-route and OCR heading checks. Each navigation column measures a new click and its selected-route and heading checks. Both runs rendered the expected heading on all four routes and kept the same SQLite digest and revision between checks. A separate large-workspace observation found a verified database at 7.69 seconds and a blank shell at 18.32 seconds, with Today visible by 23.46 seconds. [Workspace scale baseline](benchmark-results/native-workspace-scale-before-epyc-20261124.json)

The scale probe creates two disposable profiles and isolated displays. It uses the frozen release palette to sample sidebar selection. It requires Xvfb, `xdotool`, ImageMagick and Tesseract.

```sh
dbus-run-session -- python3 tool/benchmark/native_workspace_scale.py \
  --binary "$easy_bundle/easy" \
  --app-revision 8670be647657925862931c2b3b58683656ca2ef7 \
  --today 2026-11-24 --output "$easy_ui_dir/workspace-scale.json"
```

## Large workspace after lazy agenda rendering

Six fresh sessions compared the baseline, lazy agenda release and integrated lazy-list release in reversed order. Each profile used the same seed data, one virtual CPU and software-rendered X11. Other workspace processes and loopback model inference shared the CPU quota. The app reported the same workspace digest and record counts across all six runs, including both storage representations. [Full ordered comparison](benchmark-results/native-workspace-scale-comparison-epyc-20261124.json)

| Release and 133,001-record fixture | Verified Today from launch | Calendar click | Tasks click | Notes click | Peak RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| Baseline `8670be6`, first run | 21.90 s | 17.97 s | 19.71 s | 11.99 s | 1,027 MiB |
| Baseline `8670be6`, last run | 41.45 s | Probe missed | Probe missed | Probe missed | 1,031 MiB |
| Lazy agenda `3b0e345`, both runs | 17.78–23.70 s | 2.21–3.20 s | 1.82–2.14 s | 1.94–2.10 s | 574–591 MiB |
| Integrated `819ab9c`, both runs | 15.37–27.09 s | 2.32–2.48 s | 1.53–1.93 s | 1.76–2.08 s | 580–595 MiB |

The four updated large profiles passed all 16 route and heading checks. During the last baseline run, Calendar, Tasks and Notes missed the driver’s selected-route deadline. The database still passed its integrity check. The updated profiles consistently navigated faster and used less peak memory in this comparison. Startup ranges overlapped the baseline’s first run, and these build-to-build measurements include migration and other changes alongside UI rendering.

The smaller 11,721-record profile passed all 24 route checks. Its time to verified Today ranged from 4.55 to 11.31 seconds across the six sessions. Variable shared load had a larger visible effect on startup than the selected revision in this profile.

## Dense calendar overlaps

The probe mounts a week or mobile day with every synthetic event scheduled from 09:00 to 10:00. It pins Flutter's native debug widget runner to one logical EPYC CPU and times three remounts per profile. The baseline uses `395a593`. The candidate changes only the calendar lane allocator and how overlapping cards are displayed and opened. The shared host ran other work during the comparison. [Raw samples and source fingerprints](benchmark-results/calendar-overlap-widget-epyc-20261201.json)

| Viewport | Simultaneous events | Baseline cards mounted | Candidate cards and summary | Baseline median | Candidate median |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1110 × 844 | 250 | 250 | 2 + 1 | 1.447 s | 0.558 s |
| 1110 × 844 | 1,500 | 1,500 | 2 + 1 | 6.399 s | 0.140 s |
| 1110 × 844 | 5,000 | 5,000 | 2 + 1 | 18.940 s | 0.078 s |
| 390 × 844 | 1,500 | 1,500 | 4 + 1 | 7.667 s | 0.170 s |

The summary opens a lazy list of the full overlap group, using the current calendar filter and normal event details. Separate widget checks preserve an isolated card's full width, reuse the lowest free lane, open the last row on a 320 px viewport, and distinguish both occurrences of a repeated hour. [Overlap tests](../test/calendar_overlap_density_test.dart)

```sh
TZ=America/New_York taskset -c "$easy_calendar_probe_cpu" \
  flutter test --concurrency=1 tool/benchmark/calendar_overlap_probe_test.dart
```

## Hosted 45-minute navigation soak

An Ubuntu 24.04 runner built the exact `5d2ef90` release and pinned the X11 session and app to one logical CPU. The launch guard verified that IPv4 and IPv6 socket creation failed and that a local UNIX socket opened. The run completed 487 navigation cycles over 2,700.57 seconds with 280 verified desktop selections and 42 verified hold-and-drag gestures. The 11,721-record synthetic workspace retained its exact revision, digest and counts. Peak app RSS was 720.7 MiB and final RSS was 623.0 MiB. [Hosted run](https://github.com/launchsites/easy/actions/runs/45347131526) · [Summary](benchmark-results/native-soak-hosted-5d2ef90-20261124.json) · [Raw artifacts](https://github.com/launchsites/easy/actions/runs/45347131526/artifacts/14902691184)
