# 08 — Security and privacy

## 8.1 Threat model (summary)

| Asset | Threat | Control |
|---|---|---|
| MG phone and password | theft from the device or backups | Keychain `AfterFirstUnlockThisDeviceOnly`; never in UserDefaults, logs or crash output; excluded from backup and migration |
| MG session token | replay by another app | Keychain; only in TAP and gateway headers over HTTPS |
| Control PIN | disclosure | only `MD5(pin+"00")` is stored; the PIN itself is never persisted |
| Google key | leak → billing abuse | Keychain; masked in UI; user guidance to restrict by bundle ID and cap quota ([04](04-google-maps-platform.md)) |
| Car commands | unintended or unauthorised send | confirm UI + `LAContext(.deviceOwnerAuthentication)` on **every** path; no intent, widget or notification sends directly |
| Location history (trips, samples, places) | disclosure | App Group container with `NSFileProtectionCompleteUntilFirstUserAuthentication`; excluded from backup; never transmitted |
| MG account | lockout from repeated bad credentials | no automatic retry of rejected passwords or PINs; 3 logins per hour, shared across processes |

### Security invariants (must hold; each has a test)

| # | Invariant | Test |
|---|---|---|
| S1 | No code path calls `ISmartClient.command` without a preceding successful `LAContext` evaluation in the same user flow | UI test + code review checklist |
| S2 | A rejected login is never retried automatically | `ClientFlowTests` |
| S3 | `commandIndeterminate` never triggers a resend | `ClientFlowTests` |
| S4 | Secrets never appear in logs (`os.Logger` with `privacy: .private` on every dynamic value from these sources) | lint rule / review |
| S5 | The widget extension never makes a network request | the extension does not link `VoltaISmart` / `VoltaMaps` |
| S6 | Sign-out removes every `mg.*` Keychain item | `KeychainStoreTests` |
| S7 | On first launch after install, stale Keychain items are wiped | `KeychainStoreTests` |

## 8.2 Network

- **ATS:** stays enabled with defaults. Every host is HTTPS:
  - `iov-tap.mgindia.co.in`
  - `iov-gateway.mgindia.co.in`
  - `*.googleapis.com`
  - `api.open-meteo.com`
- **No certificate pinning in v1.** MG's certificate rotation is unknown and a pin failure would brick the app (OQ8).
- **Session configuration:** ephemeral, no cookies, no URL cache. For the MG and Google sessions, set
  `urlCache = nil`.

## 8.3 Logging and diagnostics

- `os.Logger` subsystem `org.volta.app`, one category per module.
- Never log credentials, tokens, PIN hashes, Google keys, full VINs or precise coordinates at default privacy.
- No crash reporting SDK. Users can share an **exported diagnostics bundle** (Settings → About → Export diagnostics,
  **[iOS addition]**). It contains:
  - app and iOS versions
  - last 200 log lines with private values redacted
  - link state
  - last frame result codes
  - **no** credentials

## 8.4 Privacy

### Data flows

| Service | Sent | Purpose |
|---|---|---|
| MG i-SMART | mobile number and password at sign-in, then session token, VIN, PIN hash for commands | read car status, send commands |
| Google Maps Platform | the user's API key, the bundle ID, origins, destinations, route polylines, place IDs | routes, chargers, food, elevation, map tiles |
| Open-Meteo | coarse location (rounded to 0.01°) | cabin temperature estimate for pre-cool |
| Apple | nothing beyond what the OS does; Foundation Models run on-device | — |

### Data collected by the project
None. The project collects nothing; data goes only to third parties that the user chooses (MG, Google). There is no
App Store listing (D11), but the same statement appears in `docs/PRIVACY.md`.

**Privacy manifest** (good practice even when sideloaded) (`PrivacyInfo.xcprivacy`):
- required-reason APIs:
  - UserDefaults `CA92.1`
  - file timestamps, if used
  - system boot time: not used
- `NSPrivacyTracking = false`
- no tracking domains

**Permission strings** (plain, honest, in Volta's voice):

| Key | String |
|---|---|
| `NSLocationWhenInUseUsageDescription` | "Volta uses your location as the start of a trip and to show how far you are from your car." |
| `NSLocationAlwaysAndWhenInUseUsageDescription` | "To suggest cooling the car as you head to it, warn you if you leave it unlocked, and follow a live trip with the screen off, Volta needs your location in the background. It never leaves this iPhone." |
| `NSMotionUsageDescription` | "Volta checks whether you're walking to the car before suggesting AC. Motion data stays on this iPhone." |
| `NSBluetoothAlwaysUsageDescription` | "Volta talks to your Exicom Spin home charger over Bluetooth to start and stop charging." |
| `NSFaceIDUsageDescription` | "Volta asks for Face ID before sending any command to your car." |

### Documentation
- `docs/PRIVACY.md` is ported from Android and updated for:
  - the Keychain
  - the uninstall behaviour
  - Open-Meteo (missing on Android)
  - Google Maps SDK tiles
  - the diagnostics export

## 8.5 Legal and licensing

- **Licence:** Apache-2.0, same as Android. Keep `NOTICE.md` and add the iOS dependencies:
  - GRDB (MIT)
  - swift-collections (Apache-2.0)
  - Google Maps SDK (Google terms)
  - DM Sans (OFL)
  - Lucide (ISC)
  - mg-ismart-india-client (MIT; **credit John Lazarus**)
  - saic-python-mqtt-gateway (tyre and battery handling reference)
- **Trademark disclaimer** in the README, About and release notes.
- **Unofficial API:** the app uses MG's API unofficially and mimics MG's client. See R1.
- **Sideloaded builds** are unsigned on GitHub and signed on each user's device by their own Apple ID.
  - Users should check the `.sha256` published with each release.
  - INSTALL.md says to download only from this repository's Releases page.
