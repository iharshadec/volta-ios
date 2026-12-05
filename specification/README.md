# Volta iOS: specification

This folder specifies **Volta for iOS**, a native Swift/SwiftUI port of
[volta-android](https://github.com/irshadm/volta-android). Volta is an app for MG electric cars in India: battery,
range, charging and remote controls, plus trip plans with charging and meal stops. It has no Volta server.

The spec was derived from a full read of the Android source at **v0.1.8 (versionCode 9)**. Where the two platforms
differ, the reason and the iOS choice are stated in place. Every chapter starts by naming the Android files it
specifies, so behaviour can always be checked against the source.

**Delivery model (owner decisions):**
- **Zero cost.**
- **No App Store.**
- **Built entirely on GitHub Actions** from this public repo, as an unsigned `.ipa`.
- Installed by sideloading with AltStore or Sideloadly and a free Apple ID.
- See decisions D11 and D12 in [01](01-architecture.md#12-technology-decisions) and installation in
  [09 §9.3](09-quality-and-delivery.md#93-release-and-installation).

## How to read it

| Reader | Read these chapters |
|---|---|
| Product / owner | [00 Overview](00-overview.md) (scope, parity matrix), [10 Roadmap](10-roadmap.md), [11 Risks & open questions](11-risks-and-open-questions.md) |
| iOS engineer starting the project | [01 Architecture](01-architecture.md) (module graph, **folder structure**), then the chapter for the area being built |
| Designer | [06 UI & design system](06-ui-and-design-system.md) |
| Reviewer / security | [08 Security & privacy](08-security-and-privacy.md), [02 §2.10](02-ismart-protocol.md#210-credentials-and-storage) |

## Chapters

| # | Chapter | Contents |
|---|---|---|
| 00 | [Overview](00-overview.md) | product, promises, supported cars, goals and non-goals, **feature parity matrix**, glossary |
| 01 | [Architecture](01-architecture.md) | principles, technology decisions D1–D10, module graph, **repository folder structure**, runtime composition |
| 02 | [MG i-SMART integration](02-ismart-protocol.md) | hosts, signing, PER codec, TAP frames, login, polling, commands, decoding, errors, Keychain, golden vectors |
| 03 | [Domain & planner](03-domain-and-planner.md) | vehicle profile, energy model, optimal planner, meal planner, re-planning, charger confidence, tariff and energy accounting |
| 04 | [Google Maps Platform](04-google-maps-platform.md) | key restriction on iOS, key check, every endpoint with field masks, caching, corridors, weather, map rendering |
| 05 | [Persistence](05-persistence.md) | Keychain, UserDefaults keys, GRDB schema, data lifecycle |
| 06 | [UI & design system](06-ui-and-design-system.md) | navigation, every screen with copy, colours, type, motion, components, car art, voice, accessibility |
| 07 | [Platform integrations](07-platform-integrations.md) | background refresh, alerts, notifications, smart pre-cool, live trip and Live Activities, Spin BLE, quick actions and App Intents, left-car detection, widgets, permissions (CarPlay deferred) |
| 08 | [Security & privacy](08-security-and-privacy.md) | threat model, invariants, logging, privacy label, licences |
| 09 | [Quality & delivery](09-quality-and-delivery.md) | test strategy, tests to port, CI, release, definition of done |
| 10 | [Roadmap](10-roadmap.md) | milestones M0–M6 with exit criteria and effort |
| 11 | [Risks & open questions](11-risks-and-open-questions.md) | risks, Android quirks with decisions, open questions with defaults |

## Conventions

- **Normative language:** *must* / *never* are requirements. *Should* is a strong default. "**[iOS]**" marks a
  deliberate difference from Android.
- **Copy** in *italics* or quotes is user-facing text. Keep it verbatim unless it is marked [iOS].
- **Numbers** (thresholds, timings, colours) are exact values from the Android source. Changing one is a behaviour
  change and needs an entry in [11 §11.2](11-risks-and-open-questions.md#112-android-quirks-decision-per-item).
- **Identifiers** such as `org.volta.app` are placeholders until OQ1 is resolved.

## Keeping it current

- The spec is a living document, versioned with the code.
- A PR that changes behaviour updates the relevant chapter in the same PR.
- When volta-android ships a new version, diff its changes against chapters 02–07 and record the Android version the
  spec tracks at the top of this file.
