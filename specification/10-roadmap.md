# 10 — Roadmap and milestones

Each milestone ends with a working build on TestFlight (internal from M2). The order is chosen so that the riskiest
part, the MG protocol, is proven first and in isolation.

| Milestone | Scope | Exit criteria |
|---|---|---|
| **M0 — Foundations** | Repo skeleton per [01 §1.4](01-architecture.md#14-repository-folder-structure); `project.yml`; `VoltaKit` package with empty targets; CI (lint, package tests, gitleaks); `VoltaDesign` tokens (colours, DM Sans, motion); asset import script | CI green; app launches to a placeholder with the Volta theme |
| **M1 — i-SMART core** | `VoltaISmart`: crypto, PER codec, TAP v1.1/v2.1, login frame, client actor (sessions, throttling, polling, commands), status/charge decoding, CarIdentity, errors; Keychain store | **All golden vectors and ported client tests pass.** A CLI/debug screen signs in and reads a real Windsor |
| **M2 — Onboarding + dashboard (read-only)** | SignIn, ControlPin, MapsKey (+ key checker); RootView gating; ConnectionLost; Dashboard (header, hero photos, panel, alerts tiers, tyre sheet, status details); GRDB schema; reading pipeline (SocRepository, ChargeTracker, DriveLogger, CapacityLearning) | Internal TestFlight; a dashboard parity review against Android screenshots |
| **M3 — Commands + design polish** | Remote commands with PIN sheet + Face ID; slide toggle, AC button, windows, find; Car360Viewer, TopDownCar; splash sequence; Quick action sheet + URL scheme + home-screen quick actions + App Intents | Security invariants S1–S3 verified; the command flow works on a real car |
| **M4 — Trip planner** | `VoltaPlanner` + tests; `VoltaMaps` (Routes, Places, Elevation, caching, corridors); Plan screens (form, loader, route picker, result, timeline, stop sheet, meal chooser); Google Maps SDK map header + JourneyPreview | Planner tests pass; a fixture trip plans identically to Android (same stops and SoCs ±0.1 %) |
| **M5 — Live trip, energy, settings, background** | Trip tab (history, range hero, live trip) with background location + Trip Live Activity; Energy tab; all Settings pages; BG refresh; alerts + notifications; left-car regions; widgets | External TestFlight beta |
| **M6 — Smart features + in-car** | Smart pre-cool (regions, CoreMotion, learner, Cooling Live Activity); Spin BLE charger; Foundation Models note; **CarPlay** (only if the entitlement is granted; otherwise deferred) | 1.0 release candidate |
| **1.0** | Hardening, accessibility audit, App Store submission | App Store approval (see R2) |

### Effort guide (one experienced iOS engineer)

| Milestone | Estimate |
|---|---|
| M0 | ~1 week |
| M1 | 2–3 weeks |
| M2 | 3 weeks |
| M3 | 2 weeks |
| M4 | 4 weeks |
| M5 | 4 weeks |
| M6 | 3–4 weeks |

That totals roughly **4.5–5 months**. M1 and M4 parallelise well with a second engineer.

### Prerequisites to start
- A Mac with the current Xcode. **iOS development cannot be done on Windows.** The Swift packages can be edited
  anywhere, but builds, tests and signing need macOS.
- An Apple Developer Program membership (Time Sensitive Notifications, App Groups and, later, the CarPlay request).
- A real MG car and owner account for M1 onward. The golden vectors cover offline development.
- The open questions in [11](11-risks-and-open-questions.md) answered, at least OQ1–OQ3, before M2.
