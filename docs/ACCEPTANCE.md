# Acceptance status

| Requirement | Development evidence | Remaining release gate |
|---|---|---|
| P01 Device-first start and preferences | Native Linux first-run choices, empty and sample workspaces, presets, display-name tool and restart. Hosted Android 36, iPhone 17, and ARM64 macOS launches verified the private empty workspace awaiting setup. | First-run checks on physical devices. |
| P02 Today and navigation | Linux at twelve sizes, thumb orbit, Calendar swipe, keyboard search, focus surfaces and compact lists with large text. | Physical touch, assistive technology and device sign-off. |
| P03 Tasks and notes | Due times, nesting, repeats, reminders, prerequisites, Markdown and workspace links. Fault tests verify completion and revision-bound Undo. | Physical reminder delivery and broader platform accessibility. |
| P04 Calendar and deterministic planning | Mobile day and desktop week, DST, iCalendar, local repeats, saved travel, verified timing suggestions, and reviewed day and week blocks. Hosted iPhone EventKit verified reads, reviewed copy and linked update against two disposable local calendars. It rejected stale and unconfirmed writes and kept other events unchanged. Free availability is covered by Dart mocks and iCalendar tests. [EventKit run](https://github.com/launchsites/easy/actions/runs/46580858923) | Physical Apple device permissions and synced calendar account interoperability. |
| P05 Focus and actual activity | Cross-focus capture, opt-in switches from confirmed events, and separate elapsed and planned time. | Physical timer and permission interruption tests. |
| P06 Review and habits | Daily availability, reflections, weekly and monthly history, local recurrence and reviewed rollover. | Long-session device history and notification checks. |
| P07 Workouts and health | Linux live workout including exact set actuals, synthetic audio, history, repeat plans and health visibility after restart. A rejected native Finish kept the workout open and retained the draft. | Physical Gym and microphone journey on phones. |
| P08 Nutrition | Manual and photo drafts, checked units, recipes, offline food data and separate provider image review. Linux retained an imported photo and measured portion across restart. Android recovered one private draft from a replayed picker result. | Live image models, a physical camera and weighed meal evaluation. |
| P09 Statistics and learning | Activity union, comparable outcomes, exact recent timing evidence, device ledger and aggregate exports have property and scale tests. | Live account spend and broader independent outcome evaluation. |
| P10 Capture and integrations | Reviewable text and speech, optional local or paid models, recent timing history, adaptive spending and local follow-up rules. | Real microphone use, paid billing, and broader model and device coverage. |
| Data integrity and recovery | SQLite migration, bounded history, authenticated original media, selected restores and real process interruption and write error recovery. | Wider file system and device interruption checks before release. |
| Device sharing | Encrypted selected change files, independent approvals, a native two-profile file transfer, paired journal reopen, conflicts, revocation and five-device ordering tests. | Physical peer interoperability. |
| Platform distribution | Linux native review builds, Android review APKs and lint for ARMv7, ARM64 and x86-64, hosted Android 36 and iPhone 17 first launches, and sandboxed ARM64 macOS startup. | Android and Apple devices and distribution signing. |

[Reproducible checks and measured results](TEST_EVIDENCE.md)
