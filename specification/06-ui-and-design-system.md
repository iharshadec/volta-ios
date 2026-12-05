# 06 — UI, navigation and design system

> Source of truth: `core/designsystem/`, `app/.../MainActivity.kt`, `app/.../ui/**`, `feature/onboarding/**`,
> `res/values/strings.xml` in volta-android.

**Goal:** the iOS app is recognisably the same product: the same dark, champagne-accented look, the same screens and
the same copy. It should still feel native: native navigation, sheets, swipe-back, Dynamic Type and Face ID.

UI is SwiftUI only (iOS 17+). Each screen has an `@Observable` view model exposing one immutable `UiState` plus
intent methods. Views are split into a **route** (owns or obtains the view model) and a **stateless screen** (state in,
closures out), so every screen has `#Preview`s and snapshot tests without a view model. This mirrors the Android
route/screen split.

---

## 6.1 App structure and navigation

### Root gating
```
RootView (ZStack)
 ├─ switch startDestination
 │    .signIn     → SignInScreen
 │    .controlPin → ControlPinScreen        (skippable)
 │    .mapsKey    → MapsKeyScreen(.firstRun)(skippable)
 │    .home       → MainTabView
 ├─ ConnectionLostScreen  if link == .needsReconnect && !reconnectDismissed   (full-screen overlay)
 └─ SplashIntro           once per cold launch                                (topmost overlay)
```

`startDestination` is computed by `AppStartUseCase` from (account, pinStepDone, mapsKeyStepDone) — see
[02 §2.10](02-ismart-protocol.md#210-credentials-and-storage).

**When the app comes to the foreground** (`scenePhase == .active`):
- Call `refresh()` if the last auto-refresh is more than 2 min old.
- Close stale trips.

### Tabs (`MainTabView`)

| Tab | Label | Icon (Lucide → SF Symbol fallback) | Screen |
|---|---|---|---|
| battery (start) | Dashboard | layout-dashboard / `square.grid.2x2` | `HomeScreen` |
| plan | Plan | map-pin / `mappin` | `PlanScreen` |
| trip | Trip | route / `point.topleft.down.to.point.bottomright.curvepath` | `TripScreen` |
| energy | Energy | chart-column / `chart.bar` | `EnergyScreen` |
| settings | Settings | settings / `gearshape` | `SettingsScreen` |

- State is kept per tab.
- **Custom tab bar:** `Bg` at 94 %, a top hairline in `Border`, 22 pt icons with `labelSmall`, selected Champagne,
  unselected Dim, a 220 ms colour animation, 70 pt plus the safe area, 0.97 press scale.

### Inside tabs
- **Plan:** one view with a phase enum `form | working | routes | plan`, crossfaded at 260/160 ms. A toolbar
  **Edit** button returns to the form; Android has no back from the route picker.
- **Settings:** a `NavigationStack` with pushed pages. This replaces Android's `Page` enum and gives native
  swipe-back. Pages: Account, Planning, Chargers, Efficiency, Pre-cool, Places, Alerts, Electricity, Prices, About,
  Maps key.
- **JourneyPreview:** `.fullScreenCover`.

### Sheets and dialogs (Android → iOS)

| Android | iOS |
|---|---|
| `ModalBottomSheet` (TyreSheet, ControlPinSheet, StopSheet) | `.sheet` with `.presentationDetents([.large])`, `.presentationBackground(Surface)`, drag indicator |
| TripSettingsSheet (Leave / Battery / Buffers) | `.sheet` with `[.medium, .large]` |
| AlertDialog with a text field (Name place, Add place) | `.alert` with a `TextField` |
| TargetDialog (tyre psi 24–45) | small sheet with a `Stepper` |
| TariffDialog | sheet with a `Form` |
| Material TimePicker | `DatePicker(.hourAndMinute)` in a sheet |
| DateRangePicker | sheet with From/To `DatePicker`s (no native range picker) |
| CategoryDialog | `.confirmationDialog` |
| Long-press actions | `.contextMenu` (e.g. "Name this place", "Change type"); tap keeps the primary action |
| PullToRefreshBox | `.refreshable` |
| SwipeToDismissBox (tip line) | custom `DragGesture` |
| HorizontalPager | `ScrollView(.horizontal)` + `.scrollTargetBehavior(.viewAligned)` + `.scrollPosition(id:)` |
| FlowRow | custom `Layout` |
| BackHandler | native back / Close buttons / sheet swipe-down |

### Deep links
- Custom scheme: `volta://action/{precool|lock|find}`.
- Each opens the **Quick action sheet** ([07 §7.6](07-platform-integrations.md#76-quick-actions-app-intents-and-shortcuts)).
- There are no other deep links into tabs.

---

## 6.2 Screens

Copy is reproduced from Android; keep it verbatim unless marked **[iOS]**. Replace "fingerprint" everywhere with the
biometry name from `LAContext.biometryType` ("Face ID", "Touch ID"), falling back to "your passcode".

### 6.2.1 Splash (`SplashIntro`)
A 3.4 s timeline. Easing is cubic ease-out unless stated.

| t (ms) | Event |
|---|---|
| 0–1300 | Light lines trace in left → right, with a 36 pt champagne glow edge at 45 % alpha |
| 1100–1800 | The car body (lights off) fades in; the lines dim to 15 % |
| 1600–2300 | The bolt drops from −60 pt with a damped bounce, `exp(−6t)·cos(9t)`; alpha `min(2t, 1)` |
| 2300–2650 | Light bar and headlights switch on |
| 2700–3300 | "VOLTA" (Champagne, DM Sans, 10 pt tracking) rises 12 pt and fades in |

Then:
1. **Wait** for the car fetch, at most 6 s more. Meanwhile the lights breathe (1 → 0.45 over 900 ms), a 120×2 pt bar
   slides, and the status dots animate.
2. **Reveal** (850 ms, linear): the real hero image sharpens from a 6 pt blur over the drawing. The drawing fades
   only after 45 %.
3. Pause 150 ms, then release the dashboard's staggered entrance.
4. **Rise:** a spring (`response ≈ 0.64 s, dampingFraction 0.78`) moves the photo to the dashboard hero frame. The
   frame is shared via `anchorPreference` or `matchedGeometryEffect`. A ground-shadow ellipse lives while it is in the
   air. The `#292B30` background clears over the first 60 %.
5. **Land:** `UINotificationFeedbackGenerator.success`, a champagne sheen sweep (650 ms), and the location line fades
   in.

**Reduced motion:** the timeline snaps, the reveal takes 200 ms and the rise is a 200 ms tween.

**Status text**

| State | Text |
|---|---|
| signed out | Showing your saved readings |
| needs reconnect | Sign in again to get live data |
| early fetch | Connecting to your car… |
| later fetch | Reading battery, location and locks… |
| error | Couldn't reach the car — showing the last reading |
| success | Updated just now |

The trailing "…" animates through 1–3 dots.

The launch screen (`UILaunchScreen`) is a plain `#292B30` background, matching Android's system splash.

### 6.2.2 Onboarding
Detailed in [02 §2.9–2.10](02-ismart-protocol.md#29-errors) and [04 §4.2](04-google-maps-platform.md#42-key-check-onboarding-and-settings).

**Sign in**
- Header: car art (hidden on error), "VOLTA", "Your MG EV, live on your phone".
- Phone field: "+91 " prefix, `.phonePad`. Keep digits; if more than 10 digits start with 91, drop it; take 10.
- Password: "MG i-SMART password", with a show/hide toggle.
  - **[iOS]** Reject non-ASCII characters with *"Use only letters, numbers and standard symbols."*
  - Set `.textContentType(.password)` so iCloud Keychain can autofill.
- Enabled when not busy, the phone has 10 digits and the password has ≥ 6 characters.
- Button: "Continue" / "Signing in…" / "Try again".
- On rejection:
  - Clear the password.
  - Hint: *"Forgot it? Reset it in the MG i-SMART app, then sign in here. Volta never retries a rejected password."*
- Otherwise, a caution note: *"Signing in here signs the official MG app out. Only one can be signed in at a time,
  and wrong passwords count against MG's daily limit."*
- Footer: *"Your password goes to MG only and is kept encrypted on this phone."*

**Control PIN**
- Title: "Your MG control PIN".
- Body: *"The 4-digit PIN from the MG app. Volta needs it to lock, unlock, open windows and start the AC."*
- `VoltaPinField`, auto-focused.
- Note: *"Only a hash is kept, encrypted on this phone. Each command also asks for <Face ID>."*
- Button: "Check with MG" / "Checking with MG…" / "Try again".
- "Skip for now", with *"Battery, range and trips work without it."*
- Errors:
  - Wrong: *"MG says that PIN is wrong"* + *"Check it in the MG app before trying again. Wrong PINs count against MG's
    limit."*
  - Offline: *"Can't reach MG"*.
  - Other: *"MG couldn't check the PIN"*.
- The same form appears as `ControlPinSheet` ("Not now"; on success the pending command continues) and inline in
  Settings → Account.

**Google Maps key** (modes `.firstRun` / `.settings`)
- Phases: editing, badFormat, checking, checked(report).
- Field: monospaced, no autocorrect or autocapitalisation, trimmed on change.
- Per-API progress rows: "checking…" / "waiting" → "OK" / short label.
- Shows the first failure's explanation, plus Google's raw message for `other`.
- Help link: the iOS version of `GOOGLE-API-KEY.md`.
- Copy: *"Trip plans, charger search and food stops use Google's Routes, Places and Elevation APIs. Volta has no
  server and no key of its own, so you bring yours…"*. Footer: *"Stored encrypted on this phone. Sent only to
  Google."*
- First run: "Skip for now"; after success, "Open Volta".
- Settings: masked saved key, "Remove key".

### 6.2.3 Dashboard (Home)
- `ScrollView` + `.refreshable`. Refresh is live mode only.
- A 30 s ticking clock for relative times.
- Weather for the car's location every 15 min.

Top to bottom:

**1. Dusk backdrop**
- A gradient `Bg → #2A241A (42 %) → #5C4A30 (60 %) → #0F0D0B → Bg`.
- A champagne radial glow at 34 % (centre 0.58w, 0.62h, radius 0.62w).
- Two ridge polygons, `#17140F` and `#0F0D0B`.
- Extends under the status bar.

**2. Header**
- Car name in `headlineLarge`.
- **Status chip:** activity colour at 14 % fill and 35 % border, with a 7 pt dot.

| Activity | Colour | Text |
|---|---|---|
| Charging | Green, dot pulses 1 ↔ 0.35 over 900 ms | "Charging · full by ~7:45 pm" or "Charging · 6.5 kW" |
| Plugged in | BlueSoft | |
| Driving | Gold | "Driving · 54 km/h" |
| Parked | Muted | "Parked since 7:45 pm" / "Parked · cooling" / "Parked · AC on" |

- **Charging ETA:** `(100 − soc)% × cap ÷ (kW × 0.92)`, plus 15 min if below 95 %, else plus 5 min.
- **Time format:**
  - today: `h:mm a`
  - within 6 days: `EEE h:mm a`
  - otherwise: `d MMM`
  - am/pm is lowercase

**Source line** (dot + Muted text)

| State | Dot | Text |
|---|---|---|
| Waiting | Gold | "Reading your car…"; after 20 s, "Waking your car, this can take a minute" |
| No reading | Dim | "No battery reading yet" |
| Manual reading | Gold | "Manual · 5 min ago" |
| Live, ≤ 60 min old | Green | "Live · updated just now / N min ago" |
| Live, older | Amber | "Car data from N h ago" |

**3. Link banner**
- Needs reconnect: an Amber card with *"Car connection lost"* / *"Signed out by another app. Live data is paused."*
  and a Gold **Reconnect** button.
- Connected with an error: the error in Amber `bodySmall`.

**4. Car hero** (250 pt) — [§6.4](#64-car-art)
- Skeleton car while waiting.
- **AttentionBanner** for act-now alerts:
  - Pill: radius 22, background `#F22A1414`, Red border at 45 %.
  - Text, e.g. "Unlocked for 2 h 5 min · +1 more".
  - Red fix button (e.g. "Lock", "Close windows").
  - Slides in from the top (200 ms) and out (180 ms).

**5. Location line** (34 pt)
- Pin, then "Primary · Area, City", then a chevron.
- The primary name is the saved place, else "Home", else "Near <landmark>" (Places, once per parking spot), else the
  geocoded address.
- Tap → walking directions.
- Context menu → "Name this place". Body: *"Shown on the dashboard whenever the car is parked within about 150 m of
  here."* Placeholder: "Apartment".

**6. Home panel** (`Panel`, radius 28)

- **Range / battery row**
  - Range: the average of city and highway range at 46 pt (regular, −1.5 tracking, monospaced digits), then " km"
    20 pt Muted. Sub: "120–160 realistic".
  - Right: "62 %". Counts up over 1200 ms; Amber below 20 %. Sub: "Odometer 12,345 km".
- **Charge bar**
  - **Not plugged (`SinceChargeBar`, 8 pt):**
    - Accent fill.
    - A dashed segment (accent at 35 %) from the current SoC to the "charged to" level.
    - Labels: "63 km used" and "charged to 85 %".
  - **Plugged (`ChargeBar`, 10 pt):**
    - Champagne up to the plug-in SoC, then pulsing Green for what was added.
    - A dotted run to 100 %.
    - Footer: "+12 % since 6:10 pm" / "Plugged in at 40 %" | "6.5 kW" / "Full".
  - **Home-charger knob** (Exicom Spin connected) — [07 §7.5](07-platform-integrations.md#75-exicom-spin-home-charger-ble):
    - 32 pt bolt knob.
    - Slide right ≥ 40 pt (or to 100 %) to start; slide left to ≤ 4 % to stop.
    - `selectionChanged` haptic when the slide arms.
    - Face ID confirm: *"Confirm: start charging. Sends the command to your home charger."*
    - Footer prompts: "Slide right to start" / "Release to start" / "Slide all the way left to stop" /
      "Release to stop" / "Starting…" / "Stopping…".
- **Tip line** (swipe to dismiss for today): "Charge soon", "Plug in tonight?", "Sitting full in the heat",
  "Time for a full charge".
- **Live controls** (signed in, with a reading):
  - **AC button** (52 pt circle):
    - Snowflake + "~34°" (`~` means estimated).
    - BlueSoft when on; the temperature is Amber at ≥ 35°.
    - Spinner while busy; Amber on failure.
  - **Slide toggle** (52 pt pill, 40 pt thumb):
    - Champagne when locked, Amber when unlocked, Dim when disabled.
    - Acts past 80 %; springs back (`dampingFraction 0.7`).
    - Text: "Slide to unlock" / "Slide to lock" / "Unlocking…" / "Locking…" / "Didn't go through" /
      "Not while driving".
    - **[iOS]** Add a `selectionChanged` haptic when it arms.
  - **Panel actions:**
    - "Windows" / "Close windows": Amber if open while parked; disabled while driving.
    - "Find" (horn).
    - Status: "All good" / the single alert's word / "N to check".
  - **Check-soon list:** Amber at 8 %, one row per item. A tyre row opens TyreSheet.
  - **Footnotes:**
    - *"Lock and windows are off while the car is on."*
    - *"These ask for your MG control PIN the first time."*
  - **Status details** (expandable):
    - Compact top-down car (112×150).
    - Rows: Doors, Windows, Lights, Tyres "29–33 psi", 12 V "12.4 V", Handbrake, "Car codes" (unknown codes, parked
      only).

**Alert tiers** (`carAlerts`)

| Tier | Colour | Items |
|---|---|---|
| Act | Red, banner | Unlocked for X (fix: Lock); door / boot / bonnet open; front window(s) open (fix: Close windows); "Battery N %, not plugged in" below 15 %. Parked-state items wait for the Settings delay (10/15/30 min, default 15) |
| Check | Amber | Tyres ("Rear-left 31 psi · others 32–33 · top up 2 psi"); "12 V battery weak (11.6 V) · a drive usually tops it up" (< 11.8 V); headlights on while parked; car code 4 |
| Tip | Champagne | tip line |

**Command flow**
1. Driving guard: lock, unlock and windows are blocked while driving.
2. No PIN → `ControlPinSheet` ("Add your control PIN to lock" / "Save and lock").
3. Face ID.
4. Send, with a spinner on the control.
5. Done clears immediately; Failed shows Amber for 5 s.
- Indeterminate → the "sent but didn't confirm" copy ([02 §2.9](02-ismart-protocol.md#command-ux-states)).

**Tyre sheet**
- Title "Tyres", then a status line:
  - "Rear-left is 2 psi under"
  - "N tyres under: …"
  - "The car flags …"
  - "All four within 2 psi of target" (Green)
- *"Read at 7:10 am, cold · target 33 psi from the door placard"*.
- Top-down car (300 pt) with four 92 pt chips, each "psi · front-left · −2". Low chips are Amber.
- **Trend card:** an 88×30 sparkline, plus one of:
  - "Front-left down 3 psi since Monday"
  - "Fast for a week. Worth checking for a puncture."
  - "Slow loss, not a puncture. Top up and watch it."
  - "Normal drift with the weather."
  - "No week of readings yet"
- Buttons: "Checked it" (acknowledges the current pressures) and "Set target" (24–45, default 33).
- Footnote: *"Checked it keeps this quiet until the pressure changes"*.
- A wheel is flagged when it is ≥ 2 psi under the target and not acknowledged.

**Skeleton:** shimmer `#1F2227 → #30343B → #1F2227`, 1500 ms linear. Static under reduced motion.

### 6.2.4 Plan

**No key**
- "Where to?" (34 pt bold), then "Add a Google key to plan trips".
- *"Google supplies the routes, chargers and places. You use your own key, and it stays encrypted on this phone. The
  rest of Volta works without one."*
- **Add your key** → MapsKey (settings mode).

**Form**
- Title "Where to?", plus "Show plan" when a plan exists.
- **Ticket card** (radius 18):
  - From: ring icon, placeholder "Your location", trailing "Use GPS" when a custom origin is set.
  - To: Gold pin, placeholder "Search a place", submit = Go, trailing round Gold → button.
  - 17 pt text, Gold cursor (`.tint`).
- **Autocomplete:** `SurfaceHigh`, at most 5 rows. Pin, title with the matched part bold, subtitle, distance
  ("850 m" / "12 km"). Debounce 300 ms, at least 3 characters.
- **Ticket chips** (radius 16), each opening the trip-settings sheet:

| Chip | Value | Sub |
|---|---|---|
| Leave | "Now" / "7:00 am" | "today" / "tomorrow" |
| Battery | "62 %" | "from car" / "set by you" |
| Buffers | "10 · 15 %" | "charge · arrive" |

- Place chips (40 pt pills): Home and saved places, "· 4 km".
- "RECENT" list: clock icon, destination, "312 km · yesterday".
- Footnote: *"Routes come from Google Maps. The battery estimate includes hills, speed and your buffers."*
- Picking a destination plans immediately.
- Location permission is requested when there is no origin. If denied, focus goes to From.

**Trip-settings sheet**
- **Leave:** picks "Now" and the next 5/6/7 am|pm, plus "Pick a time…". Note: *"Meal stops and night-safe chargers
  follow from this."*
- **Battery:** "Battery at the start", a big Champagne %, slider 1–100. Picks "Car 62 %", "80 %", "Full".
- **Buffers:**
  - *"Stop to charge before the battery drops below"*: 5/10/15/20/25 %.
  - *"Arrive at the destination with at least"*: 10/15/20/25/30 %.
- Every change re-plans locally, with no API calls ([03 §3.7](03-domain-and-planner.md#37-re-planning-live-thresholds-and-advisories)).

**Working**
- Eyebrow "PLAN", destination, "from X · leave now · 62 %".
- **PlanningLoader**, a 140 pt `Canvas` + `TimelineView` scene on a 596×300 grid:
  - Palette: night `#0F141B`, hills `#161D26`, road `#3A4655`, posts `#1D2430`, car `#D9C08F`, glass `#1D252D`,
    beam `#2EFFECBE`.
  - Locating: a gold ping.
  - Route: the road draws and the world scrolls at 120 u/s.
  - Terrain: hills, with charger posts every 230 u.
  - Planning: the car docks over 2.6 s, then a green fill and pulse rings.
- **Checklist:**
  1. "Locating you" · "Using your phone's GPS"
  2. "Finding the route" · "Google Maps, live road data"
  3. "Reading hills and chargers" · "Elevation every 200 m · DC CCS2 chargers along the way"
  4. "Planning charging stops" · "Fastest, fewer stops and preferred networks"

**Route picker**
- "from X · 3 routes · tap one to plan it".
- Cards (radius 20). The suggested route has a 1.5 pt Gold border and a "Suggested" badge; otherwise the fastest is
  labelled "Fastest".
- Card contents:
  - "via NH 44"
  - "5 h 20 min · +12", "412 km"
  - "↗ 1,230 m" (Green on the flattest, else AmberText)
  - Chips: "N chargers" (Amber below 3), "gap 48 km" (Amber at ≥ 50), "tolls" / "no tolls"
  - Traffic: "Jam 3 km near X"
- Footnote: *"the hill route costs about N % more battery"*.

**Plan result**
- **Map header** (300 pt, Google map — [04 §4.7](04-google-maps-platform.md#47-map-rendering)):
  - Gold route; car and flag markers; stop markers; other chargers as blue dots.
  - Fades into `Bg`.
  - Overlay: eyebrow, destination, summary with chevron (tap → form).
  - "Map view" pill → JourneyPreview.
- **Hero card:**
  - Ok: "Arrive 9:40 am" (32 pt semibold) + "31 %" Champagne.
  - Unreachable: "Short of range" in Amber.
  - "6 h 10 min · 2 stops · 55 min charging · via NH 66".
  - Option tabs (Fastest / Fewer stops / Preferred, "· +12 min").
- Unreachable problem: *"Battery reaches 10 % around 210 km. <reason>. Try leaving with more charge or lowering
  "Charge before"."*
- The first RouteAdvisor tip.
- **Timeline** (2 pt rail):
  - Start: "6:30 am · Office", "Leave with 62 %".
  - Legs: "103 km · 2 h 31 min · −47 % · climb 1,200 m".
  - Stops: numbered badge (AmberText if unsure), "8:58 am OnePlug · Panagudi",
    "18 → 80 % · 35 min · Reliable · Breakfast at X", plus an amber line for unsure stops (plugs free, backup).
    Tap → StopSheet.
  - Destination: "Arrive with 31 %".
- **"Battery over the route"** card:
  - "Hills +4 %" / "Downhill −2 %".
  - Elevation chart (96 pt, draws in over 1100 ms): terrain band, Champagne SoC line, dashed Amber buffer line
    labelled "buffer 10 %", stop dots.
  - Axis: "0 km · peak 1,240 m · 412 km".
- *"N DC chargers found along the route. Drive times include today's traffic."*
- **Pinned bottom actions:** Gold **Start trip** + a 54 pt Maps button. Start trip:
  1. Requests notification and location permissions.
  2. Starts the live trip ([07 §7.4](07-platform-integrations.md#74-live-trip)).
  3. Opens Google Maps with waypoints.
  4. Switches to the Trip tab.

**Stop sheet**
- Badge + name (`headlineSmall`), "NH 85, Adimali · 103 km from the start".
- Tiles:

| Tile | Value | Sub |
|---|---|---|
| Reach | 8:58 am | "with 18 %" (Amber below 15) |
| Charge to | 80 % | "35 min · 60 kW" |
| Leave | 9:33 am | "220 km to go" |

- Confidence: 5 dots + label; facts, e.g. "3 of 4 plugs free right now · open 24 h · CCS2". Backup line, plus a Gold
  **Use backup** when unsure.
- Meal row: "Breakfast · Saravana Bhavan 4.3★", "120 m from the charger · charge while you eat", **Change**.
- **Meal chooser:** nearby restaurants, other stops, "Skip lunch".
- Otherwise "Nearby · A · B".
- Full-width **Navigate**.

**JourneyPreview** (full screen)
- Map:
  - Full route `#4A5666` 5 pt over a 12 pt black-50 % casing; the selected leg Gold 6 pt.
  - Leg pills "102 km · 2 h 28 min".
  - Labelled pins.
  - Backups as hollow amber dots, with a dashed amber line to the selected stop's backup.
- No rotate or tilt.
- Camera: fit the whole route, wait 900 ms, then animate (700 ms) to each card's leg.
- Top overlay: "Office → Munnar", "412 km · 2 stops · arrive 9:40 am with 31 %", and a "Back to list" pill.
- **Horizontal pager** of cards (radius 22, Surface at 97 %): START, "STOP 1 OF 2", DESTINATION.
  - Stop cards have a 104 pt place photo with a Ken Burns zoom (1.08 → 1 over 4 s), steps, and a food row.
- Page dots (active: an 18 pt gold capsule).
- Hint: *"Swipe the cards or tap a stop on the map"*.

### 6.2.5 Trip
The clock ticks every 1 s.

**Idle**
- "Trips", then "December · 412 km in 9 drives".
- **Range hero** (radius 22):
  - "Your real range on a full charge", "312 km" (44 pt semibold), "6.1 km/kWh".
  - A range bar with a Dim tick at the car's claim; the scale runs to 1.2 × max.
  - "9 drives · 412 km · 67.5 kWh", "car's own claim 331 km".
  - Period segments: 30 days / 2 months (default) / 3 months / Dates….
  - Empty states:
    - *"No drives with battery readings in these dates."*
    - *"Not enough driving yet in these dates (12 km) to work it out."*
- **History:** "logged from the car", grouped by day ("TODAY · FRI 5 DEC").
  - **Drive row:**
    - "7:45 am", destination or "Drive", a "planned" badge, "34 km · 52 min".
    - Right side: full-charge range; AmberText when below 70 % of usual.
    - Expands to: Time, Efficiency, Battery 80 % → 62 %, Energy, Odometer, Logged.
    - A stale planned trip reads *"Left open · tap to close"*.
  - Hops under 3 km fold into "+ 3 short hops · 5 km".
  - Empty: *"Drives appear here automatically as the car reports them (checked whenever iOS lets Volta refresh, and
    whenever you open the app)."* **[iOS wording]**

**Live trip**
- "Driving to" + destination.
- Status pill (tap = check now): "● Live · 4:32" (next-poll countdown), "● Checking…", "● Offline".
- Reconnect card: *"Live re-planning is paused. Battery is estimated from distance until you reconnect."*
- **Hero:**
  - "58 %"; deviation chip "+3 % vs plan" (Green ≥ 0, TextSoft above −5, else Amber); "estimated" tag.
  - "120 of 412 km · arrive 2:40 pm with ~24 %".
  - **Route ribbon:** 4 pt bar, gold progress, stop rings, gold end square, a 24 pt car puck that moves (700 ms).
- **Next-stop card:** "Next: X", "in 42 km · arrive ~18 % · charge to 80 % · 35 min", and a **Go** pill.
- Collapsible "Timeline" log.
- Tiles: **Open Maps** (Gold) and **End trip** (Amber).

### 6.2.6 Energy
- "Energy" + a calendar button (Gold when a custom range is active).
- Segments: This bill cycle (default) / <Month> / <Year>. Range in Dim: "1 Nov – 5 Dec".

**Hero card**
- "Charging cost · 1 Nov – 5 Dec", "₹1,234" (44 pt semibold), "210 kWh".
- "₹0.92 per km · 1,340 km", "₹5.9 per kWh", "78 % charged at home" (Green).
- Split bar + legend when more than one category is used:
  - Home: Green, pin
  - Public AC: BlueSoft, plug
  - DC fast: Gold, bolt

**Bill card**
- "Electricity bill · 2-month cycle", plus "rates 12 Nov" (Dim) or "sample rates" (Amber).
- "₹3,450" (30 pt) + "the car adds ₹820".
- **Slab gauge:** solid fill for units used, hatched to the projection, gold tick at the limit; scale to 1.25 × the
  limit.
- "310 used · 480 projected", "500 before the slab jumps".
- An explanatory sentence (crosses the limit / room for ≈ N km more).

**Other sections**
- No home set → card *"Set your home location"* → Settings.
- **By month:** up to 6 months; bar height 84 pt × cost/max; current month Green.
- **Charging sessions** (hold → change type; at most 40):
  - Row: dot, "Home · 3 Dec · charging now", "40 → 90 % · 8 h 13 min overnight · inferred", "₹123" / "18.5 kWh".
  - Two or more sessions under 0.5 kWh on the same day fold into "3 tiny top-ups".
- Footnote: *"Sessions are recorded whenever the car reports it is plugged in."*

### 6.2.7 Settings
A `NavigationStack` with grouped cards (Surface, radius 18, 1 pt Border). Rows: NavRow (32 pt tinted icon square),
StepperRow, SwitchRow (Champagne tint). **Every change saves immediately.**

**Main**
- Account card: "Windsor · 37.1 kWh", "● Connected · +91 98765 •••21 · PIN saved".
- **DRIVING**
  - Google Maps key
  - Trip planning
  - Chargers
  - Efficiency
- **SMART** (BlueSoft icons)
  - Smart pre-cool
  - Places
  - Alerts
- **ENERGY** (Champagne icons)
  - Home electricity
  - Public charging prices
- **PRIVACY** **[iOS]**
  - Erase all data ([05 §5.5](05-persistence.md#55-data-lifecycle))
- **APP**
  - About Volta
  - Acknowledgements (licences)

**Car & account**
- "Signed in as +91 …". Reconnect when needed.
- Control PIN: "PIN saved" + **Change**, or the inline form.
- **Sign out**.
- **CAR:** usable battery is read-only once measured, otherwise a ±1 kWh stepper. Note: *"Measured from your car on
  …"*.

**Trip planning**
- BATTERY: Charge before ±5 %; Charge up to ±5 %; Arrive with at least ±5 %.
- ROUTE: Max detour ±1 km.
- LIVE TRIP: Check the car every N min; Re-plan when behind by N %.
- MEALS & NIGHT:
  - Breakfast, Lunch, Dinner windows (time chips; at least 30 min).
  - Meal stop length 15–75 min, step 5.
  - Night mode from 7:00–11:30 pm, step 30 min.

**Chargers**
- "Connector: DC fast · CCS2".
- HOME CHARGER (Exicom Spin) — [07 §7.5](07-platform-integrations.md#75-exicom-spin-home-charger-ble).
- NETWORKS: Any / Prefer / Only, plus network chips.
- AVOID: chips (Orange when on). Note: *"Chargers from these networks are never planned as stops."*

**Efficiency**
- Learned card: "Learned 6.1 km/kWh · From 12 logged trips", **Use for planning**.
- City and Highway steppers (±0.1).
- "Advanced (hills model)": mass ±10 kg, drivetrain ±0.01, regen ±0.01, "Reset to defaults".

**Smart pre-cool** — [07 §7.3](07-platform-integrations.md#73-smart-pre-cool)
- Switch "Suggest AC when I head to the car".
- "Above N°" slider, 25–35.
- Permission rows: Location *Always*, Motion & Fitness.
- MUTED places.
- YOUR ROUTINE.
- ON-DEVICE AI (Apple Intelligence status; hidden when unavailable).

**Places**
- List: name, "HOME" badge, "Set as home", "Remove".
- "Add this place" uses the current location.
- **[iOS]** No Wi-Fi SSID field by default ([07 §7.3](07-platform-integrations.md#73-smart-pre-cool)).
- Switch *"Home parking is covered"*.

**Alerts**
- WAIT BEFORE PARKED ALERTS: 10 / 15 / 30 min.
- 16 switches ([07 §7.2](07-platform-integrations.md#72-alerts)).
- **[iOS]** A "How often Volta can check" explainer replaces Android's battery-optimisation nudge.

**Home electricity**
- Home location status.
- Billed every: Month / 2 months.
- Household units ±10.
- Cycle start day 1–28; cycle start month.
- Tariff slabs + **Edit slabs** (Form sheet).
- Duty ±0.5 %.
- "Rates checked <date>" / "Sample rates", plus **Mark checked today**.

**Public charging prices**
- AC and DC ₹/kWh, ±0.5.

**About**
- Version.
- Privacy statement: *"Volta reads your car from MG i-SMART with your own login, and plans trips with your own Google
  Maps key. There is no Volta server: everything is stored on this phone and deleted when you uninstall."*
- Credits: John Lazarus, SAIC-iSmart-API, Lucide.

### 6.2.8 Connection lost (full-screen gate)
- An 84 pt `GoldInk` circle with an Amber warning icon (a clock when rate-limited).
- Title: "Car connection lost" / "Signed in too often this hour".
- Body: *"The MG i-SMART app signed in, or the session expired. Your login is saved, so one tap brings live data
  back."*
- Info card: "Last reading 1 h 5 min ago", "62 % · parked · locked". Rate-limited: "Next attempt at 3:40 pm",
  "3 sign-ins in the last hour · the limit is 3".
- Buttons:
  - "Reconnect" / "Reconnecting…" / "Reconnect at 3:40 pm" (disabled until then)
  - "Keep showing saved readings"
  - "Sign in with a different account"

---

## 6.3 Design system (`VoltaDesign` package target)

**Dark only.** Apply `.preferredColorScheme(.dark)` at the root and `UIUserInterfaceStyle = Dark` in Info.plist.

### Colour tokens

| Token | Hex | Use |
|---|---|---|
| `bg` | #0B0D10 | page |
| `surface` | #12161B | cards, sheets |
| `surfaceHigh` | #1A1F26 | raised chips, tiles |
| `panel` | #15181C | dashboard panel |
| `panelTrack` | #1F2227 | tracks in the panel |
| `border` | #1F2937 | |
| `borderStrong` | #334155 | |
| `text` | #F1F5F9 | |
| `textSoft` | #CBD5E1 | |
| `muted` | #94A3B8 | |
| `dim` | #64748B | |
| `gold` (= champagne) | #D6B98A | primary accent |
| `goldInk` | #1A1206 | text on gold |
| `green` | #22C55E | good, live, charging, home |
| `amber` | #F59E0B | check soon, caution, errors |
| `amberText` | #FCD9A0 | |
| `amberTint` | #F59E0B @ 0x24 | |
| `red` | #F87171 | **act-now only** |
| `redInk` | #1A0B0B | |
| `blue` | #3B82F6 | |
| `blueSoft` | #60A5FA | AC, plugged in, public AC |
| `purple` / `purpleSoft` | #A855F7 / #C084FC | |
| `orange` | #F97316 | avoided networks |
| `charcoal` | #292B30 | splash, launch, app icon |

- Helper `Color.tint(alpha = 0.16)`; common alphas are 0.08, 0.10, 0.12, 0.14, 0.18, 0.35, 0.45, 0.5.
- Ship tokens as an asset catalog (`Colors.xcassets`) plus a `VoltaColor` enum.
- **Semantics are part of the voice:**
  - Red = act now
  - Amber = check or caution
  - Champagne = brand, tips
  - Green = good, live
  - BlueSoft = AC, plugged in

### Typography
DM Sans, bundled as a variable TTF (from `core/designsystem/src/main/res/font/dm_sans.ttf`, OFL). Listed under
`UIAppFonts`.

| Style | Size / line | Weight | Tracking | Dynamic Type `relativeTo` |
|---|---|---|---|---|
| displayLarge | 64 / 64 | Bold | −0.04 em, tnum | `.largeTitle` |
| headlineLarge | 26 / 32 | Bold | −0.02 em | `.title` |
| headlineSmall | 22 / 28 | Bold | −0.01 em | `.title2` |
| titleLarge | 18 / 24 | Bold | | `.title3` |
| titleMedium | 15 / 20 | Bold | | `.headline` |
| titleSmall | 13 / 18 | SemiBold | | `.subheadline` |
| bodyLarge | 16 / 24 | Regular | | `.body` |
| bodyMedium | 14 / 20 | Regular | | `.callout` |
| bodySmall | 12 / 16 | Regular | | `.footnote` |
| labelLarge | 15 / 20 | Bold | | `.headline` |
| labelMedium | 12 / 16 | SemiBold | | `.caption` |
| labelSmall | 11 / 14 | SemiBold | | `.caption2` |

- Screen overrides:
  - Plan title 34/40.
  - Dashboard numbers 46/48, regular, −1.5.
  - Energy, Trip heroes 44 semibold.
  - Plan arrival 32 semibold.
  - Eyebrows 13 pt, +0.02 em.
- Live numbers use `.monospacedDigit()`.
- **[iOS] Dynamic Type is supported** via `Font.custom(_, size:, relativeTo:)`. Android uses fixed sizes. Hero
  numbers cap at `.accessibility1`.
- The "VOLTA" wordmark uses DM Sans 28 Bold with +10 pt tracking. Android falls back to the system font by mistake.

### Spacing, radii, sizes
- **Spacing:**
  - Page horizontal padding 16 (dashboard header 20, panel column 12).
  - Section gaps 10–14; card padding 14–18.
- **Radii:**

| Radius | Used for |
|---|---|
| 28 | panel |
| 22 | hero / journey cards, attention banner |
| 20 | VoltaCard, route cards |
| 18 | groups, ticket, lists |
| 16 | buttons, tiles, chips |
| 14 | notes, tips |
| 12 | PIN boxes, small controls |
| 8–11 | chips |
| capsule | pills |

  Use `RoundedRectangle(cornerRadius:, style: .continuous)`.
- **Buttons:** min height 54. Primary = Gold fill, GoldInk text. Secondary = 1 pt BorderStrong outline. 18 pt icon,
  8 pt gap.
- Touch targets ≥ 44 pt. Borders 1 pt.

### Motion

| Token | Value |
|---|---|
| `easeOut` | `timingCurve(0.23, 1, 0.32, 1)` |
| `easeInOut` | `timingCurve(0.77, 0, 0.175, 1)` |
| `drawer` | `timingCurve(0.32, 0.72, 0, 1)` |
| `settle` | `.spring(response: 0.31, dampingFraction: 1)` (stiffness ≈ 400) |
| `bouncy` | `.spring(response: 0.44, dampingFraction: 0.62)` (stiffness ≈ 200) |
| press | scale 0.97, 140 ms easeOut, no highlight (`ButtonStyle`) |
| `appear(index)` | fade 420 ms + rise 12 pt 560 ms easeOut; stagger index × 60 ms (after splash: 80 + index × 90 ms) |
| tab / screen fade | 260 in / 180 out |
| colour change | 200–260 ms |
| hero crossfade | 380 ms |
| bars | SoC 1200, elevation 1100, energy 900, range bar and ribbon 700 ms |
| pulses | charging dot 900 ms; tyre dot 1200 ms (α 0.14–0.30); open part 1100 ms (α 0.06–0.26) |

**Reduced motion:** `@Environment(\.accessibilityReduceMotion)`. Every animation snaps or becomes static.

### Haptics

| Moment | iOS haptic |
|---|---|
| Splash land | `.success` |
| Charge knob arm, slide-to-lock arm **[iOS]** | `.selection` |
| Quick-action slide-to-send | `.impact(.medium)` |

Use the SwiftUI `.sensoryFeedback`.

### Components (`VoltaDesign`)

| Group | Components |
|---|---|
| Basics | `VoltaButton` (primary, secondary, busy), `VoltaTextButton`, `VoltaNote` (caution, error, success), `VoltaPinField` (4 boxes 52×60, r12; next box Gold outline; Red on error; hidden `.numberPad` field, `.oneTimeCode` off) |
| Cards and chips | `VoltaCard`, `VoltaChip`, `StatusChip`, `Segment` |
| Rows | `NavRow`, `StepperRow`, `SwitchRow`, `InfoRow` |
| Trip planning | `TicketRow`, `TicketChip`, `QuickPick` |
| Charts | `Sparkline`, `ElevationChart`, `SlabGauge`, `SplitBar`, `MonthChart`, `RouteRibbon` (hand-drawn with `Canvas` or `Path`; no Swift Charts needed) |
| Car | `CarHero`, `Car360Viewer`, `TopDownCar`, `VoltaCarArt` |
| Effects | `DuskBackdrop`, `Skeleton`, `PlanningLoader` |
| Dashboard controls | `SlideToggle`, `ChargeBar`, `AcButton`, `PanelAction`, `AttentionBanner`, `TipLine`, `LocationLine` |

**Icons**
- About 50 Lucide icons (ISC licence), as template PDF/SVG assets (`Icons.xcassets`, "Preserve Vector Data").
- 24 viewBox, 2 px round strokes.
- Do not substitute SF Symbols, so the look stays consistent. SF Symbols are used only in system surfaces (widgets,
  notifications, Shortcuts) where Lucide is not available.

---

## 6.4 Car art

### Assets
Copy from `app/src/main/res/drawable-nodpi` and `core/designsystem/src/main/res/drawable-nodpi` into
`Resources/CarArt.xcassets`. They are WebP; convert to HEIC or PNG at build time, or keep WebP (iOS 14+ decodes it).

| Set | Files | Size |
|---|---|---|
| Windsor single photos | `car_{locked,unlocked,charging,lights}` | — |
| Windsor 360° | `car360_{state}_{0..7}` (32) | 1500×804 |
| Other models | `model_{comet,cyberster,m9,tomahawk,zs}_{state}` (20) | — |
| Top-down layers | `cartop_{base,bonnet,boot,door_fl,door_fr,door_rl,door_rr,lights}` | 896×1200 |
| Splash / art layers | `splash_{lines,car_off,lights,bolt}` / `volta_art_*` | 990×750 |

### Shot selection
In priority order:
1. charging
2. lightsOn
3. locked (nil counts as locked)
4. unlocked

### Hero rendering (250 pt; image inset 10/40/10/4)
- **Windsor** with all 8 frames of the state → `Car360Viewer`; otherwise the single photo (380 ms crossfade).
- **Other modelled cars** → `model_*` photo, no 360°.
- **Unknown** → Windsor images.
- **"Champagne light grade":** a gradient `#E2C79C → #F0E2CC → white` (top-right → bottom-left), multiply-blended and
  masked to the image.

### Car360Viewer
- 8 frames. 0 = front, then clockwise in 45° steps; it opens on frame 1.
- Drag: 2.2 pt per degree.
- Fling: exponential decay (friction 1.4), snap to the nearest frame, spring (damping 0.85).
- Frames crossfade over 110 ms. A missing state frame falls back to the locked set.
- Angle dots (active 7 pt Gold) fade 1.2 s after turning.
- **Tyre focus:** with low wheels, auto-rotate to the best frame (FL 7, FR 1, RL 5, RR 3). Pulsing amber dots sit on
  per-frame wheel anchors (port the `WHEEL_ANCHORS` table verbatim). Tapping a dot opens TyreSheet.

### TopDownCar
- Shown automatically when any door, boot or bonnet is open, or any tyre is below 28 psi.
- Layers: base, lights, each open part (fade 260/200 ms), and each open part again tinted Amber, breathing 0.06–0.26.
- Tyre psi beside each wheel; wheel fractions x 0.21 / 0.79, y 0.22 / 0.78.
- **Driver door = front-right.**
- Accessibility label: the alert list, or *"All doors closed, tyres normal"*.
- **[iOS]** Add a manual "diagram / photo" toggle on the hero. Android has the code but never wires it.

---

## 6.5 Copy and voice

- Plain, calm, second person, **British/Indian English**: tyre, bonnet, boot, colour.
- Numbers carry the message; facts are joined with " · ".
- A space before "%" ("62 %"). Lowercase am/pm ("7:45 am"). Durations "2 h 31 min".
- Sentence case. Uppercase only for eyebrows and section labels.
- Short status word + fuller line. Reassuring, explains why, honest about estimates ("~", "estimated", "inferred",
  "sample rates").
- Verbs on buttons. Confirmations read "Confirm: lock car".
- `…` for in-progress states; the em dash is used sparingly.
- **Localisation:** English (India) only in v1. All strings live in a String Catalog (`Localizable.xcstrings`) from day
  one. Number formatting uses the `en_IN` locale (lakh grouping, ₹).

---

## 6.6 Accessibility (iOS requirement, beyond Android parity)

- Every custom control (slide toggle, charge knob, 360° viewer, PIN field) gets an accessibility representation:
  - The slide toggle becomes a **button** with an `accessibilityAction`, still followed by Face ID.
  - The 360° viewer is an adjustable element (`accessibilityAdjustableAction`) for angle.
- Charts expose `accessibilityChartDescriptor` or a summary label.
- Contrast: Muted on Bg passes AA for body text. **Dim (#64748B) on Bg fails AA**, so use it only for non-essential
  text at ≥ 14 pt or for decoration.
- Respect Reduce Motion, Dynamic Type and Bold Text.
