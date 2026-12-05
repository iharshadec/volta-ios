# 01 — Architecture and repository structure

## 1.1 Principles

Carried over from Android `docs/ARCHITECTURE.md` and adapted to iOS:

1. **Dependencies point inwards.** UI depends on the domain. Pure-logic modules depend on nothing Apple-specific
   beyond `Foundation`. Platform code sits at the edge.
2. **Pure logic lives in Swift packages** with fast unit tests that run on macOS without a simulator:
   - `VoltaDomain`
   - `VoltaPlanner`
   - `VoltaISmart`
   - `VoltaMaps`'s parsing and logic
3. **Unidirectional data flow.**
   - One `@Observable` view model per screen exposes an immutable `UiState` and intent methods.
   - Views are split into a *route*, which owns the view model, and a stateless *screen*, which takes state and
     closures.
4. **Protocols at boundaries.** View models see repository protocols. The app's composition root wires the real
   implementations; tests use the fakes in `VoltaTesting`.
5. **Errors as types.** `ISmartError` → `SignInError`; Google errors → `KeyProblem`. The UI maps each case to a
   specific message and fix.
6. **Structured concurrency.**
   - `async/await` and actors throughout.
   - Swift 6 language mode with strict concurrency checking.
   - No Combine except where an Apple API requires it.

---

## 1.2 Technology decisions

| # | Decision | Choice | Why |
|---|---|---|---|
| D1 | Minimum OS | **iOS 17.0**, iPhone | Needs `@Observable`, `CLMonitor`, `CLBackgroundActivitySession`, interactive Live Activities, `scrollPosition`, String Catalogs. Foundation Models (iOS 26) are used only when available |
| D2 | Map rendering | **Google Maps SDK for iOS**, behind a `MapRenderer` protocol | Google terms on displaying Places/Routes data; parity with Android ([04 §4.7](04-google-maps-platform.md#47-map-rendering)) |
| D3 | i-SMART device-id prefix | `volta-ios-` | Distinguishes the platform; vectors stay valid because the prefix is a parameter |
| D4 | Local database | **GRDB** (SQLite) | Verbatim SQL, observation, App Group sharing ([05](05-persistence.md)) |
| D5 | UI architecture | SwiftUI + Observation, no third-party architecture framework | Mirrors Android's ViewModel + UiState; small dependency surface |
| D6 | Project generation | **XcodeGen** (`project.yml`); `.xcodeproj` is git-ignored | Avoids pbxproj merge conflicts across app + 2 extensions + packages |
| D7 | Dependency injection | A hand-written `AppContainer` (composition root), passed via `@Environment` | No DI framework needed at this size |
| D8 | Tests | **Swift Testing** for units; XCTest for UI tests; `swift-snapshot-testing` for screens | |
| D9 | Lint and format | SwiftLint + SwiftFormat | Equivalent of detekt + spotless/ktlint |
| D10 | Third-party dependencies | GRDB, swift-collections, GoogleMaps; tests only: swift-snapshot-testing | Each needs a written justification in the PR that adds it |
| D11 | Distribution | **Unsigned `.ipa` built on GitHub Actions**, attached to GitHub Releases. Users install it with **AltStore** or **Sideloadly** (both run on Windows) and a **free Apple ID** | Zero cost; no Mac needed by the owner; no App Store |
| D12 | Cost | **Zero.** Public repo, so macOS runners are free. No paid Apple Developer Program. No bundled Google key: the user's own key is used for everything, within Google's free usage | Owner requirement |

### What free signing means for the design

| Constraint | Consequence |
|---|---|
| Apps expire after 7 days and must be re-signed | AltStore refreshes in the background when the phone and the PC are on the same Wi-Fi. All data survives a refresh, because it is the same app, re-signed |
| At most 3 sideloaded apps per device; 10 App IDs per 7 days | Volta uses only **2** App IDs: the app and the widget extension. No more extensions may be added without a good reason |
| **No** CarPlay, Time Sensitive notifications, push, iCloud or Associated Domains | CarPlay is out of v1. Alerts use the `.active` interruption level. No server push |
| The sideloading tool **rewrites the bundle ID** (it appends the signer's team ID) | Never hard-code the bundle ID at runtime: always read `Bundle.main.bundleIdentifier`. The App Group ID is derived from it at runtime, via an Info.plist key that the signing tool also rewrites |
| App Groups with free signing: AltStore says it supports them, but this is **unverified** | **The M0 spike must verify it.** Without App Groups, widgets are dropped and the app keeps its data in its own container |
| Keychain sharing between targets is not needed | Only the app process reads the Keychain. The widget reads only the App Group snapshot. No `keychain-access-groups` entitlement is required |

**Bundle identifiers** (base values before the sideloading tool rewrites them):

| Target | Identifier |
|---|---|
| App | `org.volta.app` |
| Widgets extension | `org.volta.app.widgets` |
| App Group | `group.org.volta.app` |

---

## 1.3 Module graph

```
                         ┌───────────────────────────┐
                         │         Volta (app)        │  SwiftUI features, composition root,
                         │                            │  BG tasks, regions, notifications,
                         │                            │  App Intents               
                         └───┬─────────┬──────────┬───┘
                             │         │          │
          ┌──────────────────┘         │          └─────────────────┐
          ▼                            ▼                            ▼
 ┌─────────────────┐        ┌────────────────────┐        ┌──────────────────┐
 │  VoltaServices  │        │    VoltaDesign     │        │ VoltaWidgets     │ (extension:
 │ alerts, precool,│        │ tokens, type,      │◄───────┤ widgets + Live   │  WidgetKit +
 │ battery care,   │        │ motion, components │        │ Activity UI)     │  ActivityKit)
 │ Spin BLE        │        └─────────┬──────────┘        └────────┬─────────┘
 └───────┬─────────┘                  │                            │
         ▼                            ▼                            ▼
 ┌─────────────────────────────────────────────────────────────────────────┐
 │                                VoltaData                                 │
 │   Keychain, SettingsStore (UserDefaults), GRDB database, repositories    │
 └──────┬──────────────────┬──────────────────┬───────────────────┬────────┘
        ▼                  ▼                  ▼                   ▼
 ┌─────────────┐   ┌──────────────┐   ┌──────────────┐    ┌──────────────┐
 │ VoltaISmart │   │  VoltaMaps   │   │ VoltaPlanner │    │ VoltaShared  │
 │ crypto, PER,│   │ Google REST, │──►│ energy model,│    │ App Group    │
 │ TAP, client │   │ key checker, │   │ geo, planner,│    │ paths, widget│
 └──────┬──────┘   │ corridors,   │   │ meals, replan│    │ snapshot,    │
        │          │ weather      │   └──────┬───────┘    │ activity     │
        │          └──────┬───────┘          │            │ attributes   │
        ▼                 ▼                  ▼            └──────────────┘
 ┌─────────────────────────────────────────────────────────────────────────┐
 │                       VoltaDomain (pure Swift)                           │
 │  VehicleProfile, VehicleStatus, Tariff, EnergyReport, TripSettings,      │
 │  CapacityLearning, repository protocols, use cases                       │
 └─────────────────────────────────────────────────────────────────────────┘

 VoltaTesting (fakes, URLProtocol stub, fixtures) is used only by test targets.
```

| Package target | Depends on | Platform APIs allowed |
|---|---|---|
| `VoltaDomain` | — | Foundation only |
| `VoltaPlanner` | Domain, swift-collections | Foundation only |
| `VoltaISmart` | Domain | Foundation, CryptoKit, CommonCrypto |
| `VoltaMaps` | Domain, Planner | Foundation, CryptoKit |
| `VoltaShared` | Domain | Foundation, ActivityKit (attributes only) |
| `VoltaData` | Domain, ISmart, Maps, Shared, GRDB | Security (Keychain), Foundation |
| `VoltaServices` | Data, Planner | CoreBluetooth, CoreLocation, CoreMotion, UserNotifications, FoundationModels (`#if canImport`) |
| `VoltaDesign` | Shared | SwiftUI |
| `VoltaTesting` | Domain, ISmart, Maps, Data | — |

### Android → iOS module mapping

| Android | iOS |
|---|---|
| `:core:model` | `VoltaDomain` |
| `:core:planner` | `VoltaPlanner` |
| `:core:ismart` | `VoltaISmart` |
| `:core:maps` + `app/data/maps`, `data/weather` | `VoltaMaps` |
| `:core:domain` | `VoltaDomain` (protocols, use cases) |
| `:core:data` + `app/data/*` (repositories, Room, DataStore) | `VoltaData` |
| `:core:designsystem` + `app/ui/components` | `VoltaDesign` |
| `:core:testing` | `VoltaTesting` |
| `:feature:onboarding` | `App/Features/Onboarding` |
| `app/service/*`, `data/charger` | `VoltaServices` + `App/Background` |
| `app/widget` | `Extensions/VoltaWidgets` |
| `app/car` (Android Auto) | — not in v1 (CarPlay needs a paid account; [07 §7.9](07-platform-integrations.md#79-carplay-android-auto-equivalent)) |

---

## 1.4 Repository folder structure

```
volta-ios/
├── README.md                      # What it is, requirements, first run, build, credits
├── LICENSE                        # Apache-2.0 (same as Android)
├── NOTICE.md                      # Third-party licences: mg-ismart-india-client (MIT), Lucide (ISC),
│                                  #   DM Sans (OFL), GRDB (MIT), Google Maps SDK terms, …
├── SECURITY.md  CONTRIBUTING.md  CODE_OF_CONDUCT.md
├── project.yml                    # XcodeGen spec: targets, schemes, entitlements, Info.plist keys
├── .swiftlint.yml  .swiftformat  .gitleaks.toml  .editorconfig  .gitignore
│
├── Config/
│   ├── Base.xcconfig              # bundle ids, deployment target, Swift settings, MARKETING_VERSION
│   └── Debug.xcconfig  Release.xcconfig   # no secrets anywhere: the user enters the Google key in the app
│
├── App/                           # "Volta" iOS app target
│   ├── VoltaApp.swift             # @main, scene setup, AppDelegate adaptor
│   ├── AppDelegate.swift          # BGTask registration, UNUserNotificationCenter delegate
│   ├── AppContainer.swift         # composition root (D7)
│   ├── RootView.swift             # start-destination gating, splash, connection-lost overlay
│   ├── MainTabView.swift  VoltaTabBar.swift
│   ├── Features/
│   │   ├── Splash/                # SplashIntro
│   │   ├── Onboarding/
│   │   │   ├── SignIn/            # SignInRoute, SignInScreen, SignInViewModel
│   │   │   ├── ControlPin/        # ControlPinScreen, ControlPinSheet, ControlPinForm, VM
│   │   │   └── MapsKey/           # MapsKeyScreen, VM, KeyProblemText
│   │   ├── Home/                  # HomeScreen, HomeViewModel, DashboardSections, TyreSheet,
│   │   │                          #   TyreCare, CarAlerts (UI mapping), DashboardSkeleton
│   │   ├── Plan/                  # PlanScreen, PlanViewModel, PlanTimeline, StopSheet,
│   │   │                          #   MealChooser, JourneyPreview, PlanningLoader, RouteCards
│   │   ├── Trip/                  # TripScreen, TripViewModel, RangeHero, DriveHistory, LiveTrip
│   │   ├── Energy/                # EnergyScreen, EnergyViewModel, BillCard, MonthChart, Sessions
│   │   ├── Settings/              # SettingsScreen + one file per page
│   │   ├── Account/               # ConnectionLostScreen
│   │   └── QuickAction/           # QuickActionSheet (confirm-then-send), deep-link router
│   ├── Map/                       # MapRenderer protocol, GoogleMapView (UIViewRepresentable)
│   ├── Background/
│   │   ├── BackgroundRefresh.swift   # BGAppRefreshTask scheduling and handler
│   │   ├── CheckIns.swift            # one-shot check-ins (left-car, charge-done, pre-trip)
│   │   ├── RegionMonitor.swift       # CLMonitor: places, car approach, parked-car exit
│   │   ├── LiveTripSession.swift     # CLBackgroundActivitySession + tick loop
│   │   └── NotificationRouter.swift  # categories, actions, deep links
│   ├── LiveActivities/            # starts and updates TripActivity, CoolingActivity
│   ├── Intents/                   # App Intents + AppShortcutsProvider
│   ├── Resources/
│   │   ├── Assets.xcassets        # app icon, colours (Colors), accent
│   │   ├── CarArt.xcassets        # car photos, 360° frames, top-down layers, splash layers
│   │   ├── Icons.xcassets         # Lucide icons (template, vector)
│   │   ├── Fonts/DMSans.ttf
│   │   ├── Sounds/alert_act.wav  alert_check.wav
│   │   ├── map_dark.json
│   │   └── Localizable.xcstrings
│   ├── Info.plist
│   └── Volta.entitlements
│
├── Extensions/
│   └── VoltaWidgets/              # WidgetKit + ActivityKit UI extension
│       ├── VoltaWidgetsBundle.swift
│       ├── StatusWidget.swift     # systemSmall / systemMedium / accessory families
│       ├── TripLiveActivity.swift  CoolingLiveActivity.swift
│       ├── Info.plist  VoltaWidgets.entitlements
│
├── Packages/
│   └── VoltaKit/
│       ├── Package.swift
│       ├── Sources/
│       │   ├── VoltaDomain/       # Models/, Energy/ (Tariff, EnergyReport, CapacityLearning,
│       │   │                      #   ChargeTracker logic, CabinModel), Protocols/, UseCases/
│       │   ├── VoltaPlanner/      # EnergyModel, Geo, Terrain, TripPlanner, OptimalPlanner,
│       │   │                      #   MealPlanner, Replanner, ChargerConfidence, RouteSuggestion,
│       │   │                      #   RouteAdvisor, Journey, Schedule
│       │   ├── VoltaISmart/       # Crypto/, PER/ (BitWriter, BitReader, FixedBits), TAP/
│       │   │                      #   (Dispatcher v1.1/v2.1, LoginFrame, frames), ISmartClient,
│       │   │                      #   Models (Vehicle, Snapshot, ChargeStatus, RemoteCommand),
│       │   │                      #   CarIdentity, ISmartError
│       │   ├── VoltaMaps/         # GoogleAPI transport, GoogleErrorParser, KeyChecker,
│       │   │                      #   PlacesClient, RoutesClient, ElevationClient, PlanRepository,
│       │   │                      #   Corridors (+ Resources/corridors.json), WeatherClient
│       │   ├── VoltaData/         # Keychain/, Settings/ (SettingsStore), Database/ (GRDB schema,
│       │   │                      #   records, DAOs), Repositories/ (ISmartRepository,
│       │   │                      #   SocRepository, TripRepository, ChargeRepository), DriveLogger
│       │   ├── VoltaServices/     # Alerts/ (CarAlerts, SmartAlerts, RangeWatch, BatteryCare),
│       │   │                      #   Precool/ (SmartPrecool, Cooling, Learner, Routine, Narrator),
│       │   │                      #   Charger/ (SpinCharger BLE)
│       │   ├── VoltaShared/       # AppGroup, WidgetSnapshot, TripActivityAttributes,
│       │   │                      #   CoolingActivityAttributes
│       │   ├── VoltaDesign/       # Tokens/ (VoltaColor, VoltaFont, VoltaMotion), Components/,
│       │   │                      #   Car/ (CarHero, Car360Viewer, TopDownCar), Charts/
│       │   └── VoltaTesting/      # fakes, StubURLProtocol, fixtures loader
│       └── Tests/
│           ├── VoltaDomainTests/
│           ├── VoltaPlannerTests/
│           ├── VoltaISmartTests/  (Resources/ismart_vectors.json)
│           ├── VoltaMapsTests/
│           ├── VoltaDataTests/
│           └── VoltaServicesTests/
│
├── Tests/
│   ├── VoltaSnapshotTests/        # screen snapshots from stateless screens + fixtures
│   └── VoltaUITests/              # smoke flows with a stubbed environment (launch arguments)
│
├── docs/
│   ├── ARCHITECTURE.md            # a short living version of this chapter
│   ├── INSTALL.md                 # download the IPA, install with AltStore or Sideloadly, 7-day refresh
│   ├── BUILD.md                   # how CI builds; optional local build on a Mac (`brew bundle`, `xcodegen`)
│   ├── GOOGLE-API-KEY.md          # iOS version: restrict to iOS apps → bundle id
│   └── PRIVACY.md                 # iOS version, incl. Open-Meteo and the privacy manifest
│
├── scripts/
│   ├── bootstrap.sh               # (optional local Mac build) brew bundle, xcodegen generate
│   └── import-android-assets.sh   # copy/convert car art, sounds, font, map style, vectors
├── Brewfile                       # xcodegen, swiftlint, swiftformat, gitleaks
│
├── specification/                 # ← this specification
│
└── .github/
    ├── workflows/ci.yml  release.yml
    ├── dependabot.yml
    ├── ISSUE_TEMPLATE/  (bug_report, car_report, feature_request)
    └── PULL_REQUEST_TEMPLATE.md
```

### Conventions
- **One type per file.** Name the file after the type.
- **Feature folder layout:** `<Feature>Route.swift` (gets the view model from the container), `<Feature>Screen.swift`
  (stateless), `<Feature>ViewModel.swift`, `<Feature>UiState.swift`, and sub-views.
- Package targets expose only what the app needs (`public`); everything else stays `internal`.
- **No business logic in views.** If a value is computed from state, it belongs in the `UiState` builder. That builder
  is unit-tested, like Android's `PlanUiStateTest`.

---

## 1.5 Runtime composition

```
VoltaApp (@main)
 └─ AppContainer (created once per process; the widget extension builds a read-only variant)
     ├─ keychain: KeychainStore
     ├─ settings: SettingsStore            (UserDefaults suite = App Group)
     ├─ db: AppDatabase                    (GRDB DatabasePool in App Group)
     ├─ ismartClient: ISmartClient (actor) (URLSession, session store = keychain)
     ├─ ismart: ISmartRepository           (LinkState stream, refresh(), send(), reading pipeline)
     ├─ maps: GoogleMapsClient, planRepo: PlanRepository, weather: WeatherClient
     ├─ trips: TripRepository, charges: ChargeRepository, soc: SocRepository
     ├─ services: CarAlerts, SmartAlerts, RangeWatch, BatteryCare, SmartPrecool, SpinCharger
     └─ platform: BackgroundRefresh, RegionMonitor, LiveTripSession, NotificationRouter, LiveActivities
```

- **State streams.** Repositories expose `AsyncStream`s or `@Observable` state. GRDB `ValueObservation` drives lists.
- **The reading pipeline** ([07 §7.0](07-platform-integrations.md#70-facts-that-do-not-change)) runs inside
  `ISmartRepository.refresh()`. It is the **single** entry point for car reads, whether from the foreground, a
  background task or a live trip.

### Process model

| Process | Reads | Writes | Calls MG / Google |
|---|---|---|---|
| App (foreground and background-launched) | all | all | yes |
| Widget extension | App Group snapshot, settings | — | **no** |
| Live Activity UI (widget extension) | ActivityKit content state | — | no |
