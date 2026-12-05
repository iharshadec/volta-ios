# 10 — Roadmap and milestones

Each milestone ends with an unsigned `.ipa` built by GitHub Actions and installed on the owner's iPhone with AltStore
or Sideloadly (D11). Nothing is compiled locally. The order is chosen so that the riskiest parts are proven first:
- **free sideload signing**, in the M0 spike
- **the MG protocol**, in M1

| Milestone | Scope | Exit criteria |
|---|---|---|
| **M0 — Foundations + sideload spike** | Repo skeleton per [01 §1.4](01-architecture.md#14-repository-folder-structure); `project.yml`; `VoltaKit` package with empty targets; CI (lint, package tests, gitleaks, unsigned IPA artifact); `VoltaDesign` tokens (colours, DM Sans, motion); asset import script. **Spike:** a minimal app + widget extension sharing an App Group, plus a BG task, background location and a Live Activity | CI green; the IPA installs via AltStore on Windows with a free Apple ID; **the spike reports whether App Groups (widgets), BG refresh, background location and Live Activities work under free signing** |
| **M1 — i-SMART core** | `VoltaISmart`: crypto, PER codec, TAP v1.1/v2.1, login frame, client actor (sessions, throttling, polling, commands), status/charge decoding, CarIdentity, errors; Keychain store | **All golden vectors and ported client tests pass on CI.** A debug screen in the sideloaded app signs in and reads a real Windsor |
| **M2 — Onboarding + dashboard (read-only)** | SignIn, ControlPin, MapsKey (+ key checker, bundle-ID display); RootView gating; ConnectionLost; Dashboard (header, hero photos, panel, alert tiers, tyre sheet, status details); GRDB schema; reading pipeline (SocRepository, ChargeTracker, DriveLogger, CapacityLearning) | A dashboard parity review against Android screenshots on the owner's phone |
| **M3 — Commands + design polish** | Remote commands with PIN sheet + Face ID; slide toggle, AC button, windows, find; Car360Viewer, TopDownCar; splash sequence; Quick action sheet + URL scheme + home-screen quick actions + App Intents | Security invariants S1–S3 verified; the command flow works on a real car |
| **M4 — Trip planner** | `VoltaPlanner` + tests; `VoltaMaps` (Routes, Places, Elevation, caching, corridors); Plan screens (form, loader, route picker, result, timeline, stop sheet, meal chooser); Google Maps SDK map (user's key) + JourneyPreview | Planner tests pass; a fixture trip plans identically to Android (same stops and SoCs ±0.1 %) |
| **M5 — Live trip, energy, settings, background** | Trip tab (history, range hero, live trip) with background location + Trip Live Activity; Energy tab; all Settings pages; BG refresh; alerts + notifications; left-car regions; widgets (if the M0 spike passed) | First public GitHub release (`v0.x`) with INSTALL.md |
| **M6 — Smart features** | Smart pre-cool (regions, CoreMotion, learner, Cooling Live Activity); Spin BLE charger; Foundation Models note | 1.0 release candidate |
| **1.0** | Hardening, accessibility audit, docs | `v1.0.0` GitHub release |

### Effort guide (one experienced iOS engineer)

| Milestone | Estimate |
|---|---|
| M0 | ~1–1.5 weeks |
| M1 | 2–3 weeks |
| M2 | 3 weeks |
| M3 | 2 weeks |
| M4 | 4 weeks |
| M5 | 4 weeks |
| M6 | 2–3 weeks |

That totals roughly **4.5 months**.

### Prerequisites (all free)
- **The public GitHub repo** (already public), so macOS CI minutes are free.
- **A free Apple ID** and an iPhone on iOS 17+.
- **A Windows PC** with iTunes, iCloud and AltServer (or Sideloadly), for installing. **No Mac and no Xcode are needed
  by the owner.**
  - Whoever writes the code still benefits from a Mac for the simulator and debugging, but CI covers build and test.
- **A real MG car and owner account** from M1. The golden vectors cover offline development.
- **A Google Cloud project** with billing enabled. It stays inside Google's free usage when capped with quotas; Maps
  SDK for iOS has no usage charge.
