# 00 — Product overview, scope and parity

## 0.1 What Volta is

Volta is an app for **MG electric cars in India**:
- your car's battery, range and charging on your phone
- remote controls
- trip plans with charging and meal stops worked out for the road ahead

Volta iOS is a native **Swift / SwiftUI** port of [volta-android](https://github.com/irshadm/volta-android) (Kotlin,
Jetpack Compose, Apache-2.0). This specification was written against the Android code at version **0.1.8 (versionCode
9)**.

### Core promises (non-negotiable; carried over unchanged)

1. **No Volta server.** No account, cloud sync, analytics, advertising or crash reporting. The app talks only to:
   - MG i-SMART, with the owner's own login
   - Google Maps Platform, with the user's own key
   - Open-Meteo, for weather; keyless, coarse location only
2. **Data stays on the phone.**
   - Credentials and keys are encrypted (Keychain, this-device-only).
   - Nothing is backed up to iCloud.
   - Deleting the app deletes everything; see [05 §5.5](05-persistence.md#55-data-lifecycle) for how iOS achieves
     this.
3. **No car command without the owner's confirmation:** an on-screen confirmation plus Face ID, Touch ID or passcode,
   every time, from every entry point.
4. **Never hammer MG.**
   - At most 3 logins per hour.
   - A rejected password is never retried.
   - A wrong PIN is never retried.
   - An unconfirmed command is never resent.
5. **Honest about estimates and limits.** The copy says "estimated", "~", "best effort".

> Volta is an independent project. It is not made by, endorsed by or affiliated with MG Motor India or SAIC. "MG" and
> "i-SMART" are their trademarks, used only to say what the app works with.

### Supported cars

| Car | Status | Battery |
|---|---|---|
| MG Windsor EV / Windsor Pro | tested on Android | learned from the car |
| Comet EV, ZS EV | confirmed by owners on Android | 17.3 / 50.3 kWh |
| M9, Cyberster | should work, untested | 90 / 77 kWh |
| Hector Tomahawk EV | should work, untested | user-set |

### Requirements for the user
- An MG EV with an i-SMART **owner** account (India). Shared accounts get no battery data.
- **Multi-factor login turned off** in the MG app. Volta cannot receive MG's SMS code.
- **iPhone on iOS 17 or later** (decision D1).
- A free Apple ID and a Windows PC or Mac running **AltStore** or **Sideloadly**, to install the app (decision D11).
  Volta is not on the App Store.
- A Google Maps Platform key, for trip planning and the map. It stays inside Google's free monthly usage when capped
  as `docs/GOOGLE-API-KEY.md` describes.

---

## 0.2 Goals and non-goals

### Goals (v1.0)
- **G1.** Feature parity with Android 0.1.8 wherever iOS allows it, using the same algorithms, thresholds and copy.
- **G2.** A native iOS experience: Face ID, Live Activities, WidgetKit, App Intents and Siri, Dynamic Type,
  VoiceOver.
- **G3.** Byte-exact i-SMART compatibility, verified by the Android golden vectors.
- **G4.** Pure logic in Swift packages with ported unit tests. Platform code stays thin.

### Non-goals (v1.0)
- **The App Store and TestFlight.** Volta is built on GitHub Actions and sideloaded (decisions D11, D12).
- **Anything that costs money:** the paid Apple Developer Program, paid CI, a bundled Google key.
- **CarPlay.** It needs a paid developer account and Apple's approval.
- A companion server or push notifications from a backend.
- iPad, Mac, Apple Watch or visionOS apps. The UI is iPhone-only; it must not crash on iPad, but it is not optimised
  for it.
- Light theme. **Volta is dark-only.**
- Languages other than English (India).
- Supporting home chargers other than the Exicom Spin.
- Cars or regions other than MG India.
- Any MG API call beyond what the official app makes.

---

## 0.3 Feature parity matrix

Rating: **D** direct · **P** partial/workaround · **N** not possible · **+** iOS improvement.

| # | Feature | Android | iOS v1 | Rating | Spec |
|---|---|---|---|---|---|
| F1 | Sign in to MG i-SMART, session reuse, reconnect | ✓ | ✓ | D | [02](02-ismart-protocol.md) |
| F2 | Control PIN check and hash storage | ✓ | ✓ | D | [02 §2.10](02-ismart-protocol.md#210-credentials-and-storage) |
| F3 | Google key check and storage | ✓ (package + SHA-1) | ✓ (bundle ID) | D | [04 §4.1–4.2](04-google-maps-platform.md) |
| F4 | Dashboard: battery, range, charging, locks, doors, windows, tyres, 12 V | ✓ | ✓ | D | [06 §6.2.3](06-ui-and-design-system.md#623-dashboard-home) |
| F5 | Car hero: per-model photos, Windsor 360°, top-down diagram | ✓ | ✓ (+ manual toggle) | D+ | [06 §6.4](06-ui-and-design-system.md#64-car-art) |
| F6 | Remote lock, unlock, AC, find, windows (PIN + biometrics) | ✓ | ✓ (Face ID) | D | [02 §2.6](02-ismart-protocol.md#commands--commandpinhash) |
| F7 | Tyre sheet: trend, acknowledge, target | ✓ | ✓ | D | [06](06-ui-and-design-system.md) |
| F8 | Trip planner: routes, climb, DC stops with backups, meal stops, advisories | ✓ | ✓ | D | [03](03-domain-and-planner.md), [04](04-google-maps-platform.md) |
| F9 | Journey preview map | ✓ (Google Maps) | ✓ (Google Maps iOS SDK) | D | [04 §4.7](04-google-maps-platform.md#47-map-rendering) |
| F10 | Live trip: polling, re-plan, guard warnings, plug availability, feedback | foreground service + notification | background location + **Live Activity** | D+ | [07 §7.4](07-platform-integrations.md#74-live-trip) |
| F11 | Automatic drive log and real-range estimate | ✓ | ✓ | D | [03 §3.8](03-domain-and-planner.md#drivelogger) |
| F12 | Energy: sessions, home tariff slabs, public prices, monthly chart | ✓ | ✓ | D | [03 §3.8](03-domain-and-planner.md#38-energy-accounting) |
| F13 | Settings (all pages) | ✓ | ✓ (+ Erase all data) | D+ | [06 §6.2.7](06-ui-and-design-system.md#627-settings) |
| F14 | Background car checks every 15/30 min | WorkManager | `BGAppRefreshTask`, **cadence not guaranteed** | **P** | [07 §7.1](07-platform-integrations.md#71-background-refresh) |
| F15 | Parked alerts (unlocked, open, windows, left on, lights, tyre, 12 V, low) | ✓ | ✓ (timing best effort; normal priority, because Time Sensitive needs a paid account) | P | [07 §7.2](07-platform-integrations.md#72-alerts) |
| F16 | Anti-theft "car moved" and "driving fast" | ✓ (~15 min) | best effort only | **P** | [07 §7.2](07-platform-integrations.md#72-alerts) |
| F17 | Pre-trip, by-morning, trend, range watch, battery care alerts | ✓ | ✓ (pre-trip uses a reliable local notification) | P | [07 §7.2](07-platform-integrations.md#72-alerts) |
| F18 | Left-car detection | Bluetooth ACL disconnect | parked-car exit region + CarPlay disconnect + CoreMotion | **N → replaced** | [07 §7.7](07-platform-integrations.md#77-left-car-detection) |
| F19 | Smart pre-cool: geofences, walking, learner, confirm sheet | ✓ (+ Wi-Fi drop) | ✓ (no Wi-Fi trigger) | P | [07 §7.3](07-platform-integrations.md#73-smart-pre-cool) |
| F20 | Cooling progress | 60 s notification | **Live Activity** with countdown | D+ | [07 §7.3](07-platform-integrations.md#73-smart-pre-cool) |
| F21 | On-device AI weekly note | Gemini Nano | Apple Foundation Models (iOS 26+, optional) | P | [07 §7.3](07-platform-integrations.md#narrator-on-device-text) |
| F22 | Exicom Spin home charger over BLE | ✓ (MAC) | ✓ (CoreBluetooth UUID) | D | [07 §7.5](07-platform-integrations.md#75-exicom-spin-home-charger-ble) |
| F23 | Home-screen widgets | small, medium | small, medium + Lock Screen (**the M0 spike must confirm that App Groups work with free signing**) | D+ / P | [07 §7.8](07-platform-integrations.md#78-widgets-widgetkit) |
| F24 | Shortcuts / routines | launcher shortcuts, Samsung Routines | Home-screen quick actions, App Intents, Siri, Shortcuts, Action button | D+ | [07 §7.6](07-platform-integrations.md#76-quick-actions-app-intents-and-shortcuts) |
| F25 | In-car app | Android Auto (POI) | **Not in v1:** CarPlay needs a paid account and Apple's approval | N | [07 §7.9](07-platform-integrations.md#79-carplay-android-auto-equivalent) |
| F26 | Battery-optimisation nudge | ✓ | — (no equivalent; replaced by an explainer) | N | [06](06-ui-and-design-system.md) |
| F27 | Distribution | APK on GitHub Releases | **Unsigned IPA on GitHub Releases**, sideloaded with AltStore or Sideloadly and a free Apple ID; re-signed every 7 days | P | [09 §9.3](09-quality-and-delivery.md#93-release-and-installation) |

---

## 0.4 Glossary

| Term | Meaning |
|---|---|
| i-SMART | MG India's connected-car service. Its servers are polled for status and send commands to the car |
| TAP | MG's hex-framed, PER-encoded message protocol over HTTPS |
| SoC | state of charge, % |
| Control PIN | the 4-digit PIN from the MG app that authorises remote commands |
| Buffer | the minimum SoC on arrival at a charger (default 10 %) or the destination (15 %) |
| Telescopic tariff | slab billing where each slab is charged at its own rate, up to a limit (250 units/month in KSEB LT-1A) |
| CCS2 | the DC fast-charging connector used by MG EVs in India |
| Spin | the Exicom Spin home AC charger, controllable over BLE |
| Act / Check / Tip | the three alert tiers: red / amber / champagne |
