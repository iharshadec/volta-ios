# 11 — Risks, Android quirks and open questions

## 11.1 Risks

| # | Risk | Likelihood / impact | Mitigation |
|---|---|---|---|
| R1 | **Unofficial, reverse-engineered MG protocol.** The client sends MG's own iOS app User-Agent and signing scheme. MG may change it, block it, or object | Medium / High | Isolate it in `VoltaISmart`. Golden vectors detect regressions. Clear in-app errors. Keep the protocol identical to Android so fixes can be shared. Disclaimer everywhere |
| R2 | **App Store review rejection** (guideline 5.2: third-party service and trademark use; 4.x: functionality depends on an unofficial API) | Medium / High | Prepare review notes and a demo-mode reviewer path (OQ3). Neutral naming and icon with no MG branding. Fallback: TestFlight-only or EU alternative distribution |
| R3 | **Background execution is not guaranteed.** Anti-theft and parked alerts arrive late or not at all | High / Medium | Honest copy; reliable local notifications where possible (pre-trip, charge-done); region-based wakes; Live Activity during trips |
| R4 | **CarPlay entitlement not granted** | Medium / Low | CarPlay is isolated in M6; the app is complete without it |
| R5 | **Exicom Spin protocol** is reverse-engineered and untested on iOS's BLE stack (no MTU request, no MAC) | Medium / Low | Feature-flagged; "Test connection" in Settings; failures are silent and harmless |
| R6 | **Google Maps Platform cost** to users, and terms on rendering | Low / Medium | Same field masks and caches as Android; key guide with quotas; Google Maps SDK for display (D2) |
| R7 | **Single MG session.** Volta and the official MG app sign each other out; iOS widget and app processes could compete | High / Medium | Login only on demand; the 3/hour limit is persisted and shared across processes; the widget never logs in |
| R8 | **Password stored recoverably** (needed for silent re-login) | — / Medium | Keychain this-device-only; documented in PRIVACY.md; sign-out wipes it |
| R9 | **MFA-enabled accounts are unsupported** | High / Low | Clear sign-in error with the fix (turn MFA off in the MG app) |
| R10 | **iOS 26-only Foundation Models** | — / Low | Optional; template fallback |

## 11.2 Android quirks: decision per item

| # | Android behaviour | iOS v1 decision |
|---|---|---|
| Q1 | Charger detour uses 2 × the straight-line offset; `routingSummaries` is discarded | **Keep** for parity, behind `detourMeters(for:)` (OQ5) |
| Q2 | Many model parameters are not persisted (DC curve, AC/DC efficiencies, DC threshold, night-until, food slack, …) | **Keep** (not user-settable) |
| Q3 | The UI timeline hard-codes a 35 min meal stop; `RouteAdvisor` uses default `MealRules` | **Fix**: use the persisted `mealMinutes` and rules |
| Q4 | Per-step speed uses `staticDuration`; total time uses the traffic-aware duration | **Keep** |
| Q5 | `NotOwnerException` is never thrown; `isSubaccount` is parsed but ignored | **Keep**, but log `isSubaccount` (OQ7) |
| Q6 | The `OpenBoot` command is defined but not in the UI | **Keep defined, not exposed** |
| Q7 | The hero diagram toggle is never wired | **Fix**: add the toggle |
| Q8 | The "VOLTA" wordmark falls back to the system font | **Fix**: DM Sans |
| Q9 | Weather (Open-Meteo) is missing from PRIVACY.md | **Fix** in the iOS PRIVACY.md |
| Q10 | `trip_samples` has no foreign key, so deleting a trip orphans its samples | **Fix**: `ON DELETE CASCADE` |
| Q11 | One-off migrations (backfill, resplit), `demo` columns | **Drop** |
| Q12 | The login rate-limit history is in memory only | **Fix**: persist it (multi-process iOS) |
| Q13 | Non-ASCII passwords are silently truncated by the 7-bit IA5 encoding | **Fix**: reject at input with a message |

## 11.3 Open questions (need an owner decision)

| # | Question | Default if unanswered | Needed by |
|---|---|---|---|
| OQ1 | Final **bundle ID**, Apple team and app name ("Volta" may be taken on the App Store) | `org.volta.app` placeholder | M0 |
| OQ2 | Is this a fork with shared governance with volta-android (same maintainers, shared issues), or an independent project? | Independent repo, credits upstream | M0 |
| OQ3 | **App Review demo mode:** ship a hidden demo account or fixture mode (Android had `demo` columns) so reviewers can see the app without an MG car? | Yes: a fixture-backed demo mode reachable from the sign-in screen with a long-press on the logo | M2 |
| OQ4 | Who provides and pays for the bundled **Google Maps SDK key** (display only)? | The project maintainer, restricted to the bundle ID | M4 |
| OQ5 | Use Google's routing-summary detour distance instead of 2 × the straight-line offset (fixes Q1, changes plans vs Android) | Keep parity in v1 | M4 |
| OQ6 | Expose the currently fixed parameters (Q2) in an "Advanced" settings page? | No | M5 |
| OQ7 | Detect shared (secondary) accounts and show `notOwner` at sign-in? | No (parity); log only | M2 |
| OQ8 | TLS certificate pinning for MG hosts? | No | M1 |
| OQ9 | Support iPad layout? | No; iPhone-only, runs in compatibility mode | 1.0 |
| OQ10 | Keep the Wi-Fi SSID per place (needs the Access WiFi Information entitlement) for a foreground-only "at home" hint? | No | M6 |
| OQ11 | Minimum iOS: stay at 17, or move to 18 for newer SwiftUI APIs? | 17 | M0 |
