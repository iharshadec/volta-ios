# 09 — Testing, CI/CD and release

## 9.1 Test strategy

| Layer | Framework | What | Where |
|---|---|---|---|
| Pure logic | Swift Testing | Ported Android unit tests (exact numeric oracles), golden vectors, UiState builders | `Packages/VoltaKit/Tests/*` (`swift test`, no simulator) |
| Networking | Swift Testing + `StubURLProtocol` | i-SMART client flows (poll, pending, session-invalid, throttling, commands, indeterminate); Google error parsing; key checker | `VoltaISmartTests`, `VoltaMapsTests` |
| Persistence | Swift Testing + in-memory GRDB | migrations, queries (`kmBetween`, `highestBetween`, `open()`), Keychain wrapper (simulator) | `VoltaDataTests` |
| Services | Swift Testing with fakes and a fixed clock | alert decisions, pre-cool decision chain, learner, battery care, range watch, Spin reply parsing | `VoltaServicesTests` |
| Screens | swift-snapshot-testing | every stateless screen × key states (loading, empty, error, live, reduced motion, AX5 Dynamic Type) | `Tests/VoltaSnapshotTests` |
| Flows | XCUITest | sign-in → PIN skip → key skip → dashboard; send lock (biometrics stubbed); plan a fixture trip | `Tests/VoltaUITests` |

### Rules
- **A fixed clock everywhere.** Inject `Clock`/`now()`; no `Date()` in logic.
- **No real network in tests.** CI fails if a test opens a socket to a non-local host.
- **Coverage target:** ≥ 85 % lines for Domain, Planner, ISmart and Services. There is no target for UI.
- **Golden vectors are the acceptance gate for M1.**

### Kotlin tests to port (complete list)

| Area | Tests |
|---|---|
| `core/ismart` | `GoldenVectorTest`, `ClientFlowTest`, `OtherModelsTest`, `CarDifferencesTest`, `SessionInvalidTest` |
| `core/model` | `BillCycleTest`, `CapacityLearningTest`, `EnergyReportTest`, `TariffTest`, `VehicleProfileTest` |
| `core/planner` | `PlannerTest`, `MealPlannerTest`, `ReplannerTest`, `TerrainTest` |
| `core/maps` | `GoogleErrorParserTest`, `GoogleMapsKeyCheckerTest` |
| `core/domain` | `CheckAndSaveMapsKeyUseCaseTest`, `ObserveStartDestinationUseCaseTest` |
| `core/data` | `SecretMapsKeyRepositoryTest` |
| `feature/onboarding` | `ControlPinViewModelTest`, `MapsKeyViewModelTest`, `MaskKeyTest`, `SignInViewModelTest` |
| `app` | `CarModelsTest` (CarPlay model mapping), `ChargeTrackerTest`, `CarIdentityTest`, `IsDrivingTest`, `SignInErrorMappingTest`, `CarWarningCodesTest`, `JourneyTest`, `PlanUiStateTest` |

### Manual test matrix (before each release)
- **Cars:** Windsor (required); others if testers are available. Use the `car_report` issue template.
- **Devices:** the smallest supported iPhone (SE 3rd gen) and a Pro Max; one with the Dynamic Island.
- **Background:** pre-cool region exit after a force-quit is *not* expected (document it). After a normal background,
  it is expected.
- **Live trip:** a 30 min drive with the screen locked. The Live Activity updates; a re-plan triggers when a fixture
  forces deviation.

## 9.2 CI (`.github/workflows/ci.yml`)

Runs on pushes to `main` and on PRs, with concurrency cancel.

| Job | Runner | Steps |
|---|---|---|
| `lint` | macos-latest | `swiftformat --lint .`, `swiftlint --strict` |
| `package-tests` | macos-latest | `swift test --package-path Packages/VoltaKit --parallel` (with coverage) |
| `app` | macos-latest | `xcodegen generate` → `xcodebuild build-for-testing` → `test-without-building` (snapshots + UI smoke) on an iPhone simulator |
| `gitleaks` | ubuntu-latest | `gitleaks/gitleaks-action@v2`, full history (same as Android) |

- Xcode version pinned via `xcodes` / `maxim-lobanov/setup-xcode`.
- `Secrets.xcconfig` is written with an **empty** Maps SDK key in CI; the app falls back to "Map not included in this
  build".
- Dependabot: weekly, for `swift` and `github-actions`.

## 9.3 Release (`.github/workflows/release.yml`)

Triggered by a `v*` tag:
1. Check that the tag equals `v$(MARKETING_VERSION)` from `Config/Base.xcconfig`.
2. Run the package tests.
3. Import the distribution certificate and provisioning profiles from base64 secrets into a temporary keychain:
   - `IOS_DIST_CERT_P12`
   - `IOS_DIST_CERT_PASSWORD`
   - `IOS_PROFILE_APP`
   - `IOS_PROFILE_WIDGETS`
4. Write `Secrets.xcconfig` with `GOOGLE_MAPS_SDK_KEY`.
5. `xcodebuild archive` → `-exportArchive` (App Store).
6. Upload to **TestFlight** with an App Store Connect API key (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`), via
   `xcrun altool`/`notarytool`-equivalent or fastlane `pilot`.
7. Create a GitHub release with notes, the bundle ID (for users restricting their Google key) and the dSYM zip.

**Versioning:**
- `MARKETING_VERSION` is SemVer, starting at `0.1.0`.
- `CURRENT_PROJECT_VERSION` = the CI run number.

**Distribution:**
- TestFlight (external testers) for beta. App Store for 1.0, subject to R2.
- Sideloading an IPA like Android's APK is not a general option.

## 9.4 Definition of done (per feature PR)

- Logic ported with tests; numbers match the Android oracles.
- Copy matches Android, except strings marked **[iOS]**; all strings are in `Localizable.xcstrings`.
- Snapshot tests for new screens and states, including reduced motion and a large Dynamic Type size.
- VoiceOver labels for custom controls.
- No new dependency without a justification.
- The security invariants in [08 §8.1](08-security-and-privacy.md#81-threat-model-summary) still hold.
