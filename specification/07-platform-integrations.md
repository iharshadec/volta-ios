# 07 — Background work, alerts and platform integrations

> Source of truth: `app/.../service/**`, `data/charger/SpinCharger.kt`, `widget/VoltaWidget.kt`,
> `QuickActionActivity.kt`, `car/**`, `VoltaApp.kt` in volta-android.

This is where iOS differs most from Android. Android relies on WorkManager, a foreground service, implicit Bluetooth
broadcasts and Android Auto. iOS has none of these in the same form.

The guiding rule:

> **Port every piece of decision logic 1:1, and re-engineer only the triggers.** Where iOS cannot guarantee a trigger,
> say so in the UI. Never promise a cadence iOS will not deliver.

Feasibility key: **D** direct · **P** partial/workaround · **N** not possible.

---

## 7.0 Facts that do not change

- **No push from the car.** i-SMART can only be polled, so every alert is "poll, then compare".
- **Every successful car read**, foreground or background, runs in order: `ChargeTracker` → `SocRepository.add` →
  capacity learning / `usePackOf` → `DriveLogger` → `SmartPrecool.onCarReading` → `CarAlerts.evaluate` →
  `WidgetCenter.reloadAllTimelines()` + Live Activity update.
- **Background refresh only** also runs `SmartAlerts.evaluate`, `RangeWatch.evaluate`, `BatteryCare.record/tip`.
- **No command is ever sent without an on-screen confirmation plus `LAContext` authentication.** This applies to
  notifications, widgets, Siri, Shortcuts and Live Activities.

These are implemented in `VoltaServices` (a Swift package target). Pure decision functions sit there and are unit
tested. Trigger glue lives in the app target.

---

## 7.1 Background refresh

| Android | iOS | Rating |
|---|---|---|
| Periodic `CarCheckWorker`: 15 min (anti-theft on) or 30 min, network required | `BGAppRefreshTask` id `org.volta.refresh`, `earliestBeginDate` +15 / +30 min, re-submitted at the end of every run and at every launch | **P** |
| One-shot check-ins: `left-car-soon` +2 min, `left-car-later` +delay+1, `charge-done` +remaining+2, `driving` +10, `pre-trip` T−45 | see below | **P** |
| Boot receiver | not needed: regions persist; BG tasks are re-submitted at launch | — |

**Reality.** iOS decides when a `BGAppRefreshTask` runs. That is often hours apart, it depends on usage, and it never
happens after a force-quit. **Volta iOS must not promise a 15/30-minute cadence.**

**Background refresh handler** (≤ 25 s budget; set `expirationHandler`):
1. Skip if a live trip is active.
2. Skip if the link is not connected.
3. `read(includeCharge: true)` → the reading pipeline (§7.0).
4. `SmartAlerts`, `RangeWatch`, `BatteryCare`.
5. Re-submit.

**One-shot check-ins on iOS** (combine the strategies; whichever fires first wins, deduplicated by name and time):

| Check-in | Primary trigger | Fallback |
|---|---|---|
| left-car-soon (+2 min) | A wake event (parked-car region exit, CoreMotion automotive → walking) runs the check **immediately**, inside `beginBackgroundTask`, waiting ≤ 25 s for the car to report | BG refresh |
| left-car-later (+delay+1) | `BGAppRefreshTask` with `earliestBeginDate` | — |
| charge-done | `BGAppRefreshTask` at the ETA + 2 min | a **local notification** at the ETA: *"Charging should be done — tap to check"* |
| pre-trip (T−45) | **local notification** `UNCalendarNotificationTrigger` (reliable) plus BG refresh at T−50 | — |
| driving (+10) | only while a background location session (live trip) is alive | — |

**Settings → Alerts (iOS copy):** *"iPhone decides how often Volta can check your car in the background — usually a
few times an hour while you use your phone, less at night. Alerts are fastest while a trip is running or the app is
open."*

---

## 7.2 Alerts

### Registry
16 toggles, all on by default; stored as the "off" set in `alerts.off`. Parked delay `alerts.parked_delay` (10/15/30,
default 15). Fired flags and `since_*` timers use UserDefaults (App Group).

### Per-reading alerts (`CarAlerts.evaluate`)
Each fires once and re-arms when its condition clears.

| Key | Condition | Title / body | Level |
|---|---|---|---|
| charging | was charging, now not. Still plugged & SoC < 95 → *"Charging stopped"* / *"Stopped at X % while still plugged in."*; else *"Charging finished"* / *"Battery at X %."* | | normal |
| open | any door, boot or bonnet open | *"Something is open"* / *"Driver door, … open."* | urgent |
| unlocked | parked, unlocked, held ≥ delay | *"Car is unlocked"* / *"Parked and unlocked for N min. Lock it from the app."* | urgent |
| windows | parked, a window open, held ≥ delay | *"Window open"* / *"<names> open, parked for N min."* | urgent |
| lefton | ignition on, speed ≤ 2, held ≥ delay | *"Car left switched on"* | urgent |
| lights | parked, dipped beam on | *"Headlights left on"* | normal |
| tyre | min psi < 28 | *"Low tyre pressure"* / *"Lowest tyre X psi."* | normal |
| aux | 12 V < 11.8 | *"12 V battery is weak"* | normal |
| low | SoC < 15 % and not plugged | *"Battery low"* / *"X % while parked."* | urgent |

**`heldFor` timer**
- Starts at the car-reported time when known (`lockChangedAt` for unlocked), otherwise at the first reading that saw
  the condition.
- Resets if the car GPS moved more than 100 m between readings.

### Multi-reading alerts (`SmartAlerts`; background and foreground)

**Owner away**
- "Driving" = ignition on or speed > 5 km/h.
- While driving, get the phone location (8 s timeout, fix under 30 min old) with `CLLocationManager.requestLocation()`.
- `ownerAway` = car–phone distance > 1500 m. It is nil if either position is unknown, and then the anti-theft alerts
  stay quiet.

**Alerts**

| Key | Trigger | Title / body | Level |
|---|---|---|---|
| moved | driving && ownerAway, once | *"Your car is being driven"* / *"It's switched on and X km from where you parked, and your phone isn't near it…"* (distance only if ≥ 0.3 km) | urgent |
| speed | speed > 100 km/h && ownerAway, once per journeyId | *"Driving fast"* / *"Your car was doing N km/h at h:mm am."* | urgent |
| pretrip | armed by `planTrip(departAt, dest, needSoc)`; fires within 50 min of departure, once | *"Leaving for <dest> at h:mm"*. If `soc + 2 < need`: *"Battery X %, the plan assumes Y % — plug in now, or re-plan from X %."* Else *"Battery X % — you're set."* + a pre-cool hint if cabin ≥ 30 °C | normal |
| trend | see below | | quiet |
| bymorning | charging between 19:00 and 05:00, once per session; departure = earliest routine slot tomorrow between 05:00 and 12:00; fires if done-time > leave-time | *"Charge won't finish by h:mm"* / *"It needs until h:mm. By your usual h:mm departure it will be about X %."* | normal |

**trend**
- Log one parked reading per day (tyres per corner, 12 V), keeping 21 days. Needs at least 7 days.
- **Tyre:** one tyre dropped ≥ 3 psi versus 7 entries ago while the others dropped < 1.5 → *"<Corner> tyre slowly
  losing air"*. At most weekly per tyre.
- **12 V:** needs ≥ 10 samples. Average of the last 3 < 12.3 V, and (average of the previous 7 − recent) ≥ 0.2 V →
  *"12 V battery getting weaker"*. At most weekly.

> iOS note: **moved** and **speed** are only as timely as background refresh allows. The Alerts page marks them with
> *"Best effort on iPhone"*.

### RangeWatch (while ignition is on)
- **Usual efficiency:** km/kWh over 30 days of trips (≥ 30 km, ≥ 3 kWh); otherwise the profile average.
- **Drive efficiency:** from the last car trip (≥ 10 km, ≥ 1 kWh).
- `pace = min(usual, drive)`; `kmLeft = soc/100 × cap × pace`; distance home = straight line × 1.3.

| Alert | Condition | Title | Level |
|---|---|---|---|
| Efficiency | drive < 0.8 × usual | *"Using more than usual today"* | normal |
| Range | (home > 3 km && kmLeft < home + 15) or (no home && kmLeft < 30) | *"Charge before heading home"* / *"Range is getting low"* | urgent |

- The range alert names the nearest fast charger (Nearby Search) and has a **Navigate there** action.
- Each alert fires at most once per drive.

### BatteryCare (LFP advice; never sets a limit)
- **Tracks:** `last_full` (SoC ≥ 99), `low_since` (< 20 and unplugged), `full_since` (≥ 98 and not charging).
- **At most one tip**, in priority order:

| # | Tip | Condition |
|---|---|---|
| 1 | "Charge soon" | low for more than a day |
| 2 | "Plug in tonight?" | unplugged, 19:00–23:59, SoC < 35; mentions tomorrow's usual km if `soc − need < 20` |
| 3 | "Sitting full in the heat…" | full more than 36 h and outside ≥ 32 °C |
| 4 | "Time for a full charge" | more than 7 days since the last full, not charging |

- The tip shows under the charge bar on the dashboard. Notifications are quiet, at most once per kind per day.
- `usualDailyKm` = odometer km over 14 days ÷ days. Nil with less than 7 days of history.

### Notifications (iOS mapping of Android channels)

| Android channel | iOS | Sound | `threadIdentifier` |
|---|---|---|---|
| `act_v2` Act now (HIGH) | `interruptionLevel = .active`. `.timeSensitive` needs a paid account (D12), so Act-now alerts do **not** break through Focus. Settings → Alerts explains how to allow Volta in a Focus | `alert_act.wav` | `act` |
| `alerts_v2` Car & trip | `.active` | `alert_check.wav` | `alerts` |
| `precool` | `.active` | `alert_check.wav` | `precool` |
| `health` Tips and trends | `.passive`, no sound | — | `health` |
| `trip` Live trip (ongoing) | **Live Activity** (§7.4), not a notification | — | — |

- Both WAVs (PCM 16-bit, 44.1 kHz, under 1 s) are copied as-is into the bundle.
- Body text is unchanged from Android.

**Categories and actions**

| Category | Actions | Opens app? |
|---|---|---|
| `NAVIGATE` | Navigate (Google Maps / Apple Maps URL) | yes (`.foreground`) |
| `TRIP_OCCUPIED` | Navigate to backup · Show plan | yes |
| `CHARGER_FEEDBACK` | Worked · Had to wait · Broken | **no**: handled in the background delegate, writes `ChargerFeedback` |
| `PRECOOL` | Start AC · N min (`.foreground`, `.authenticationRequired` → opens the confirm sheet) · Not today here (background → `muteToday`) | first: yes |
| `COOLING` | Stop (opens the sheet) | yes |

**Trip-time alerts** (posted from the live-trip tick):
- *"Arrived at X"*
- *"All plugs taken at X"* (offers the backup)
- *"Charge to X %"*
- *"You can unplug"*
- *"Running N % below plan"*
- *"Re-planned"* / *"<charger> is now out of reach"*
- *"Car connection lost"*
- *"<charger> marked broken"*
- *"How was <charger>?"*, when more than 1 km past a visited stop

---

## 7.3 Smart pre-cool

### Departure signals

| Android | iOS | Rating |
|---|---|---|
| Wi-Fi drop (process alive) | Not available in the background. **Dropped as a trigger.** Region exit replaces it | **N → replaced** |
| Geofence EXIT 150 m around each saved place | `CLMonitor` (iOS 17) `CircularGeographicCondition` per saved place, radius 150 m, exit event → `departing(.left, place)`. Relaunches a terminated app. Needs **Always** location | **D** |
| Geofence ENTER 400 m around the parked car | `CLMonitor` condition `car`, radius 400 m, entry event → `departing(.approach)`. Re-armed when the parked spot changes (~100 m buckets) | **D** |
| Routine prefetch at T−10 | `BGAppRefreshTask` with `earliestBeginDate` (best effort) | **P** |
| Activity recognition (walking) | `CMMotionActivityManager.queryActivityStarting(from: now−20 min, to: now)` inside the wake handler: walking, automotive, cycling, stationary | **D** (better) |

- **Region budget:** iOS allows 20 monitored regions per app. Use 1 (car) + up to 15 places + 1 (parked-car exit,
  §7.7) + reserve.
- In v1, a place's "home" is chosen manually. The SSID is **not** collected (no Access WiFi Information entitlement).

### `departing()` decision chain
Port 1:1. Each step must pass, in order:
1. Pre-cool enabled.
2. Resolve the place.
3. For `approach`: abort if motion is automotive or cycling.
4. Local time is between 07:00 and 19:00.
5. 2 h cooldown since the last suggestion.
6. The place is not muted.
7. No cooling session already running.
8. The link is connected. Refresh if the SoC reading is older than 10 min.
9. The car is not on and the AC is not running.
10. Temperatures from `CabinModel` + weather.
11. When leaving a place, the car is within 1500 m of it.
12. **Threshold** = `aboveC` (default 29) + learned offset + 3 if not a routine slot and not `approach`. Both inside and
    outside must exceed it.
13. Post the suggestion.

### Suggestion notification ("always asks first")
- Category `PRECOOL`, 15 min expiry (removed by the app after 15 min).
- Title: *"Cool to 24° before you get in"*. Body: *"34° → 24° · about N min · outside 30°"* + the reason + *"Uses ~X %
  of the battery"*.
- Attachment: the car image on a tinted square (hot `#5A2E14`, cool `#1F4A58`, done `#163A2A`).
- **Start AC** opens `volta://action/precool?place=…&reason=…&usual=h:mm`: confirm sheet → Face ID → `climateOn`.

### Cooling model
- Target 24 °C; "comfortable" means below 29 °C.
- `minutes = clamp(round((cabin − 24) × 0.6 + 3), 3, 15)`.
- AC draw 2 kW → `% = 2 × min/60 / cap × 100`. Shown as "under 1 %" or "about N %".

### Cooling session
Android uses a 60 s worker notification. iOS uses a **Live Activity** (`CoolingActivity`):
- Dynamic Island compact view: "31° → 24°". Expanded and Lock Screen: a `ProgressView(timerInterval:)` countdown, so
  no updates are needed, plus "ready about h:mm".
- **Stop** = `Button(intent: OpenStopSheetIntent)`, which opens the app sheet. **Not a direct send.**
- Ends at the planned time, or when a refresh sees the AC off, or after 20 min. Final state: *"Cabin 24° · ready"* /
  *"N min of AC · X % of the battery"*, dismissed 60 s later.

### Learner
**Per-place feedback** (key `place:<lowercased>`; `elsewhere` for car-approach suggestions):

| Event | Effect |
|---|---|
| accepted | offset −1 (min −2); resets the dismissal streak |
| dismissed | offset +1 (max +4); **two in a row mute the place** until un-muted in Settings |
| muteToday | offset +1; quiet until 04:00 tomorrow |

**Routine**
- Trips from the last 28 days with a destination of the form "A → B"; the start place is A.
- Group by (place, weekend flag) and cluster departure times within 40 min. A cluster needs ≥ 2 trips; the slot is the
  median.
- `usual()`: same day type, within ±40 min. `nextToday()`: the next slot more than 5 min ahead.

### Narrator (on-device text)
- Android uses Gemini Nano via ML Kit. iOS uses **Apple Foundation Models** (`SystemLanguageModel.default`; iOS 26+,
  Apple Intelligence devices).
- Uses:
  - `weeklyNote`: 2–3 sentences on what pre-cool learned. 10 s timeout.
  - Optionally `routeReason`: one sentence, ≤ 25 words.
- Always a template fallback. The model only rewords facts the app has already decided. Foreground only.
- The Settings status row is hidden when `availability != .available`.

---

## 7.4 Live trip

| Android | iOS | Rating |
|---|---|---|
| Foreground service, `foregroundServiceType=location`, tick loop | **Background location session**: `CLBackgroundActivitySession` + `CLLocationUpdate.liveUpdates(.automotiveNavigation)` (iOS 17), `UIBackgroundModes: location`, blue indicator shown | **D** |
| Ongoing notification with SoC progress | **Live Activity** `TripActivity` (Lock Screen + Dynamic Island) | **D** (better) |

### Tick loop
Driven by location updates, throttled to the tick interval:

| Condition | Interval |
|---|---|
| default | `tripPollIntervalMinutes` (5, min 5) |
| charging at a stop | 3 min |

**Between ticks:** a "nudge" (advance the position and the SoC estimate) whenever the phone moves more than 50 m, at
most every 45 s.

**Each tick**
1. Snap the location to the route.
2. Read the car. If the reading is stale (> 15 min) or the link is down → estimate SoC by simulation.
3. Insert a `trip_samples` row.
4. Arrival check (400 m).
5. Stop feedback (1 km past a visited stop).
6. At-stop guidance.
7. Plug availability ~35 min before a stop.
8. Guard warnings every 3 %.
9. Re-plan per [03 §3.7](03-domain-and-planner.md#37-re-planning-live-thresholds-and-advisories).

### Live Activity content

| Slot | Content |
|---|---|
| Compact leading / trailing | SoC % / next stop km |
| Minimal | SoC ring |
| Expanded | "To <destination>"; "62 % (estimated) · plan 65 %"; "Next stop in 48 km · <charger>"; status "On track" / "N % behind plan" (amber from 2 % behind); arrival time |
| Lock Screen | the same plus a route ribbon |

- Updated locally on each tick or nudge. **No push server.**
- The activity lasts up to 8 h active (12 h on the Lock Screen). For longer trips the app restarts the activity on
  the next tick.
- The trip ends on arrival, on **End trip**, or when the Live Activity is dismissed and the user confirms in the app.

---

## 7.5 Exicom Spin home charger (BLE)

The protocol was reverse-engineered from the Spin app. Port it exactly; this is [risk R5](11-risks-and-open-questions.md).

### GATT

| Item | UUID |
|---|---|
| Service (Microchip "Transparent UART") | `49535343-FE7D-4AE5-8FA9-9FAFD205E455` |
| Characteristic (write + notify) | `49535343-1E4D-4BD9-BA61-23C647249616` |

### Discovery (one-time setup, foreground)
- `scanForPeripherals(withServices: nil)` for 10 s. The charger does not advertise its service UUID.
- List named devices. A device is "likely" if it advertises the service, its name matches `/spin|exicom/i`, or its
  name matches `^\d{10,14}_[0-9a-fA-F]{4}$` (the serial number).
- Sort likely-first, then by RSSI; show the top 12.
- **Save `peripheral.identifier` (UUID) and name.** iOS exposes no MAC address.

### Connect
1. `retrievePeripherals(withIdentifiers:)` → `connect`.
2. Discover the service and characteristic.
3. `setNotifyValue(true)`.
- Overall timeout 15 s.
- There is no MTU request on iOS; check `maximumWriteValueLength(for:) ≥ 16`.
- Write type `.withResponse` if `.write` is in `properties`, else `.withoutResponse`.

### Session password
1. Write `10AC520000000000` (board version; the reply is only logged).
2. Write `10AC320000000000`. The normalised reply must start with `10AC3200` and be more than 10 characters.
   **password = reply[10...]**.

### Commands
Hex string → bytes, two characters per byte.

| Command | Hex |
|---|---|
| State | `10AC670000000000` |
| Start | `10AC3C0101` + password (hex → bytes) |
| Stop | `10AC3C0110` + password |

### Reply handling
- **Decode each notification:** drop `0x00`, `0x0A`, `0x0D`. If all remaining bytes are ASCII hex characters, treat
  them as text; otherwise hex-encode them.
- **Normalise:** strip whitespace, uppercase, drop everything before the first `10AC`.
- **Read:** the first piece completes the wait (5 s timeout), then wait 400 ms more. Use the first piece if its length
  is ≥ 16, else the concatenation of all pieces.
- **State reply:** starts with `10AC67` and is ≥ 16 characters. **Characters 14–15** are the code:

| Code | State |
|---|---|
| 1 | Available |
| 2 | PlugConnected |
| 3 | Preparing |
| 4 | Charging |
| 5 | Fault |
| 6 | Unavailable |
| 7 | EvseSuspended ("Paused by the charger") |
| 8 | EvSuspended ("On · the car isn't taking power") |

### Start/stop semantics
- The charger sends no acknowledgement. A write counts as sent after one retry at most (1 s apart).
- After 4 s, read the state:
  - Start is OK if the state is Charging or Preparing.
  - Stop is OK if the state is not Charging.
  - No state reply also counts as OK.
- Failure messages, verbatim:
  - *"Charger is on · the car isn't taking power"*
  - *"The charger paused itself"*
  - *"Charger reports a fault"*
  - *"Charger didn't start · check the plug"*
  - *"Charger is still charging"*
  - *"Couldn't send to the charger · try again"*
- The dashboard then confirms from the car: refresh at 8, 15, 30 and 37 s.

### State machine
`off → connecting → ready ⇄ sending(start|stop) → ready | failed(msg)`; any disconnect → `off`.
- An actor serialises all operations; there is one connection at a time.

### Policy (same as Android)
- Connect **only while the dashboard is visible** and the car reports plugged in or charging.
- Every 20 s: reconnect if off, otherwise re-read the state.
- Disconnect when the car is unplugged or the view disappears.
- No `bluetooth-central` background mode in v1.
- Requires `NSBluetoothAlwaysUsageDescription`.

---

## 7.6 Quick actions, App Intents and Shortcuts

| Android | iOS | Rating |
|---|---|---|
| Static shortcuts precool / lock / find | `UIApplicationShortcutItems` (Info.plist): Pre-cool car, Lock car, Find car | **D** |
| Samsung Routines | **App Intents** + `AppShortcutsProvider`: `PrecoolCarIntent`, `LockCarIntent`, `UnlockCarIntent`, `FindCarIntent`, `CarStatusIntent` (read-only, returns SoC and range, may run without UI). Available in Siri, Spotlight, Shortcuts automations and the Action button | **D** |
| `volta://action/{precool,lock,unlock,find}` | the same URL scheme | **D** |

- **Every command intent sets `openAppWhenRun = true`** and presents the Quick action sheet; it never sends directly.
  `CarStatusIntent` is the only intent that completes without UI.

### Quick action sheet
Ported from `QuickActionActivity`; a `.sheet` over the current screen.
1. Refresh the car if the reading is older than 10 min.
2. Show the car state.
3. One confirm control:
   - Lock, Unlock, Find: a button.
   - Pre-cool: **slide to send** (past 80 %), with "Slide to stop" while the AC runs.
4. Face ID.
5. Send.

**Guards**
- Not connected → "Open Volta".
- No PIN → inline PIN form.
- Lock or unlock while the ignition is on → blocked.
- Already in the requested state → Close.

**Copy**
- *"Sending… the car can take 10–30 seconds"*, then *"Done ✓"*, auto-closing after 1.5 s.
- If the cabin is already comfortable: *"Fine, thanks"* + *"Slide to cool anyway"*.

**Learning:** dismiss → `dismissed`; send → `accepted`; "Not today here" → `muteToday`.

---

## 7.7 Left-car detection

**Android:** a Bluetooth ACL disconnect from a car head unit or hands-free device, the Android Auto projection ending,
and the car session ending. **None of the Bluetooth part is available on iOS (N).**

**iOS replacement:** combine the signals; deduplicate within 10 min.
1. **Parked-car exit region (primary).** When a reading shows the car parked with a GPS fix, monitor an **exit region
   of 120 m** around it (`CLMonitor` condition `parked-car-exit`). Walking away wakes the app.
2. **Audio route change** away from `.carAudio` / `.bluetoothHFP`. Only while the app is already running (live
   trip).
3. **CoreMotion automotive → walking** transition, read at any wake point via `queryActivityStarting`.

CarPlay disconnect is not available (no CarPlay in v1, §7.9).

**`leftCar()`**
- Runs the "soon" check immediately: doors, lights, already unlocked (waits up to 25 s for a reading).
- Schedules "later" (`BGAppRefreshTask` at +delay+1 min) for unlocked, windows and left-on.

---

## 7.8 Widgets (WidgetKit)

| Family | Content |
|---|---|
| `systemSmall` | State icon and line, by priority: act-now (red) / Charging (green) / Cooling or AC on (blue) / Plugged in / check-soon (orange) / Driving / Unlocked (orange) / Locked. Car image for the state and model. Hero range "157 km" (average of city and highway range). "65 % · read 3:12 pm". 4 pt bar: champagne; green while charging; orange below 20 %. No data → "Open Volta to connect" |
| `systemMedium` | Headline (act-now short text / Charging / Cooling / Plugged in / Driving / Parked). "157 km · 65 %". Detail line (e.g. "Full by ~h:mm · 7.2 kW", "~31° → 24° · ready ~h:mm", "Since h:mm"), always ending "read …". Large car image. Buttons: **AC pill** (cabin "~34°" / "30°" outside), **Lock / Unlock** (hidden while driving), **warning** |
| `accessoryCircular` **[iOS]** | SoC gauge |
| `accessoryRectangular` **[iOS]** | "157 km · 65 % · read 3:12 pm" |

- **Free signing:** widgets depend on an App Group shared with the extension. **The M0 spike must confirm that App
  Groups survive sideloading** with a free Apple ID (D11). If they don't, the widget extension is removed and v1 ships
  without widgets. Nothing else depends on it.
- **Data:** read `last_status.json` and settings from the App Group. **The widget never calls MG.**
- **Reload:** the app calls `WidgetCenter.shared.reloadAllTimelines()` after every reading. Timeline policy `.never`.
- **Buttons are `Link`s to `volta://action/...`.** They are **not** `Button(intent:)`, because interactive widget
  intents run without biometrics, which would break the confirmation rule.
- Colours use iOS system colours, as on Android: green `#30D158`, cyan `#64D2FF`, orange `#FF9F0A`, red `#FF453A`,
  grey `#8E8E93`.

---

## 7.9 CarPlay (Android Auto equivalent)

**Not in v1 (rating N under D12).**
- CarPlay apps need a CarPlay entitlement, which Apple grants only to paid developer accounts, on request.
- Free sideload signing cannot carry it.
- The design below is kept for reference, in case the project ever moves to a paid account. Nothing in v1 depends on
  it. In particular, left-car detection works without it (§7.7).

- **Entitlement (future):** request **EV Charging** (`com.apple.developer.carplay-charging`). The fallback is
  Driving Task.
- **Scope: read and guide only, no car commands** (same as Android).

| Android Auto screen | CarPlay template |
|---|---|
| RootScreen (Pane + battery ring) | `CPInformationTemplate` (label/detail items + up to 3 actions); ring dropped or rendered into a `CPListImageRowItem` |
| StopsScreen | `CPListTemplate` (badges as images; next = gold, done = grey, re-planned = amber, flag = destination) |
| StopDetailScreen | `CPInformationTemplate` (Navigate, Navigate to backup) |
| ChargerProblemScreen | `CPListTemplate` ("Had to wait", "Charger broken" → re-plan) |
| ChargersScreen (PlaceListMap) | `CPPointOfInterestTemplate`: DC chargers within 25 km, ≤ 12 POIs, "60 kW · 2 of 4 free", personal history |
| Navigation hand-off | `CPTemplateApplicationScene.open(URL)` with a Maps URL |
| `InCarRefresh` | while the CarPlay scene is connected: read every 2 min with ignition on (10 min parked), plus every 1 km of movement (`distanceFilter = 1000`) |

- Templates are rebuilt only when the mapped UI model changes. Port `CarModels` (pure, unit-tested).
- CarPlay disconnect → `leftCar()`.
- Notifications on CarPlay need `.allowInCarPlay` on the categories.

---

## 7.10 Permissions and capabilities

| Item | Why | When requested |
|---|---|---|
| Location When In Use | origin for planning, "near me" | first plan |
| Location **Always** | regions (pre-cool, left-car), live trip, owner-away | enabling smart pre-cool or starting a trip; explained first |
| Motion & Fitness | walking and automotive detection | enabling pre-cool (optional) |
| Notifications | alerts | after first sign-in, with an explainer |
| Bluetooth | Spin charger | "Find my home charger" |
| Face ID | command confirmation | first command |
| Background modes | `location`, `fetch`, `remote-notification` *(no)* | — |
| Entitlements | **App Groups only**, to be verified with free signing in M0. Time Sensitive, Keychain Sharing and CarPlay are deliberately not used (D12) | — |
| `BGTaskSchedulerPermittedIdentifiers` | `org.volta.refresh`, `org.volta.checkin` | — |
| `NSSupportsLiveActivities` | trip and cooling | — |
| `LSApplicationQueriesSchemes` | `comgooglemaps` | — |

Not needed on iOS: battery-optimisation exemption, boot receiver, foreground-service permissions, Wi-Fi state.

---

## 7.11 Optional companion server (explicitly out of scope)

Guaranteed 15-minute anti-theft polling and Live Activity push updates would need a server that holds the user's MG
session. **That contradicts the product's core promise ("no Volta server")**, so it is **not** part of this
specification. If it is ever reconsidered, it must be opt-in, self-hostable and specified separately.
