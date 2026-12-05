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
| `app` | `CarModelsTest` (in-car model mapping; only if CarPlay is ever added), `ChargeTrackerTest`, `CarIdentityTest`, `IsDrivingTest`, `SignInErrorMappingTest`, `CarWarningCodesTest`, `JourneyTest`, `PlanUiStateTest` |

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
- **No secrets are needed for any build.** There is no signing certificate and no bundled key.
- **Cost:** the repo is public, so GitHub-hosted macOS runners are free with unlimited minutes (D12). If the repo ever
  becomes private, macOS minutes count 10× against the 2,000 free minutes, which is about 200 Mac minutes a month.
  CI would then have to shrink, for example to package tests on Linux only.
- **Every push to `main`** also uploads an unsigned `Volta.ipa` as a workflow artifact (kept 14 days), so the latest
  build can be installed without waiting for a release.
- Dependabot: weekly, for `swift` and `github-actions`.

## 9.3 Release and installation

The owner does not compile anything locally. **GitHub Actions builds everything** (D11, D12).

### Release workflow (`.github/workflows/release.yml`)
Triggered by a `v*` tag, or manually with `workflow_dispatch`:
1. Check that the tag equals `v$(MARKETING_VERSION)` from `Config/Base.xcconfig`.
2. Run the package tests.
3. `xcodegen generate`.
4. Build the app for a device, unsigned:

   ```
   xcodebuild -scheme Volta -configuration Release -sdk iphoneos \
     -destination 'generic/platform=iOS' -derivedDataPath build \
     CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
   ```

5. Package it: `mkdir Payload && cp -R build/Build/Products/Release-iphoneos/Volta.app Payload/ && zip -qry
   Volta.ipa Payload`. The widget extension is embedded in `Volta.app/PlugIns`.
6. `shasum -a 256 Volta.ipa > Volta.ipa.sha256`.
7. `gh release create` with `Volta.ipa`, `Volta.ipa.sha256`, the dSYMs zip, and release notes that link to
   `docs/INSTALL.md` and `docs/GOOGLE-API-KEY.md`.

### Installing on an iPhone (`docs/INSTALL.md`)
Zero cost; Windows works.

| Step | AltStore (recommended) | Sideloadly |
|---|---|---|
| 1 | Install **iTunes** and **iCloud** for Windows (the non-Microsoft-Store versions), then **AltServer** | Install iTunes + iCloud, then **Sideloadly** |
| 2 | Connect the iPhone by USB once, install AltStore onto it with your free Apple ID | Connect by USB |
| 3 | Download `Volta.ipa` from GitHub Releases on the phone and open it in AltStore | Drag `Volta.ipa` into Sideloadly, enter your Apple ID, Start |
| 4 | On the iPhone: Settings → General → VPN & Device Management → trust your Apple ID; turn on **Developer Mode** (Settings → Privacy & Security) | same |
| Refresh | Automatic, every few days, while AltServer runs on the PC on the same Wi-Fi | Reinstall at least every 7 days; data is kept |

**Updates:** install the newer `.ipa` over the existing app with the same tool and Apple ID. Data is kept.

**Warning in INSTALL.md:** using a different Apple ID or tool changes the bundle ID. That installs a second copy with
empty data, and the Google key's iOS-app restriction must be updated ([04 §4.1](04-google-maps-platform.md#41-key-restriction-on-ios-differs-from-android)).

**Versioning:**
- `MARKETING_VERSION` is SemVer, starting at `0.1.0`.
- `CURRENT_PROJECT_VERSION` = the CI run number.

**Not used:** the App Store, TestFlight, the paid Apple Developer Program, or any signing secrets.

## 9.4 Definition of done (per feature PR)

- Logic ported with tests; numbers match the Android oracles.
- Copy matches Android, except strings marked **[iOS]**; all strings are in `Localizable.xcstrings`.
- Snapshot tests for new screens and states, including reduced motion and a large Dynamic Type size.
- VoiceOver labels for custom controls.
- No new dependency without a justification.
- The security invariants in [08 §8.1](08-security-and-privacy.md#81-threat-model-summary) still hold.
