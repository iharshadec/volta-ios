# 03 — Domain model, energy model and trip planner

> Source of truth: `core/model/`, `core/planner/` and the pure-logic parts of `app/.../data/maps`, `data/energy`,
> `data/trip`, `ui/plan` in volta-android.

All of this is **pure logic**. It lives in the `VoltaDomain` and `VoltaPlanner` package targets, with no UIKit,
CoreLocation or network code, and its Kotlin unit tests are ported as exact numeric oracles
([§3.9](#39-tests-to-port)).

Conventions:
- Distances in metres (`Double`) unless named `…Km`.
- SoC in percent (`Double`, 0…100; it may go negative in simulations).
- Energy in kWh. Time as `Date` or epoch ms.
- Currency ₹.

---

## 3.1 VehicleProfile

Defaults are for the MG Windsor 38.

| Field | Default | Valid |
|---|---|---|
| `usableCapacityKwh` | 37.1 | 10…120 |
| `cityKmPerKwh` | 7.0 | 2…15 |
| `highwayKmPerKwh` | 6.0 | 2…15 |
| `massKg` | 1600 | 800…3500 |
| `driveEfficiency` | 0.88 | 0.5…1.0 |
| `regenEfficiency` | 0.60 | 0…0.9 |
| `dcCurve` | `[(0,40),(10,45),(50,45),(65,35),(80,25),(90,12),(100,5)]` (SoC %, kW) | ≥ 2 points, SoC strictly increasing |

**Functions**
- `energyAt(soc) = cap × clamp(soc, 0, 100) / 100`.
- `rangeKm(soc, kmPerKwh, reserve = 0) = max(0, energyAt(soc) − energyAt(reserve)) × kmPerKwh`.
- `validate() -> [String]` returns the error strings.

**Per model.** Only the capacity varies by model (see [02 §2.8](02-ismart-protocol.md#car-identity-carmodel)):
- Comet 17.3, ZS EV 50.3, M9 90, Cyberster 77 kWh.
- Windsor is learned from the car.
- Tomahawk is set by the user.
- Efficiency, mass and DC curve are always the Windsor defaults; the user can edit the efficiencies.

### CapacityLearning (Windsor only, `reportsPackEnergy`)

| Constant | Value |
|---|---|
| MIN_SOC | 20 |
| MIN_SAMPLES | 3 |
| MAX_SAMPLES | 8 |
| CHANGE_KWH | 0.5 |

- `sample(soc, kWh)`:
  - Returns nil if kWh is nil or < 1, or if SoC is outside 20…100.
  - Otherwise `kWh / (soc/100)`, but only if that is within 10…120.
- `append(samples, s)` keeps the newest 8.
- `learned(samples)`: nil if fewer than 3. Otherwise the median (mean of the two middle values when even), rounded to
  0.1.
- `shouldReplace(current, learned) = |learned − current| ≥ 0.5 − 1e-9`.
- Runs on each read, using SoC and pack energy from the **same** charge frame. It overwrites the capacity only when
  `shouldReplace` is true and the profile still validates.

---

## 3.2 VehicleStatus and SocReading

- `VehicleStatus`: every field is an optional `Timed<T>(value, at)`. It is the mapped output of
  [02 §2.8](02-ismart-protocol.md#28-mapping-to-the-domain-vehiclestatus). The fields cover:
  - battery and charging: soc, pluggedIn, charging, chargePowerKw, chargeMinutesRemaining, energy and distance since
    the last charge, chargingType, chargeStartedAt
  - journey: journeyId, journeyDistanceRaw, kmToday, kwhToday
  - body: locked, doors and bonnet/boot, windows, lights, handbrakeOn, lockChangedAt
  - power and climate: ignitionOn, climateRunning, auxBatteryVolts, ignitionChangedAt
  - driving: speedKmh, tyrePsi, gps
  - temperatures: interior and exterior
  - warningCodes
- `TyrePressures.lowPsi = 28`.
- `SocReading(socPercent 0…100, source: .manual | .ismart, measuredAt, batteryEnergyKwh?, carRangeKm?, odometerKm?)`.
- `SocRepository.add` skips the insert when the timestamp, SoC and odometer all equal the latest reading.

---

## 3.3 Energy model

**Input.** `ProfilePoint(distanceM, elevationM, speedKmh)`, sampled every **200 m**.

**Speed-dependent efficiency, `kmPerKwh(v)`.**
- v ≤ 40 km/h → city efficiency.
- v ≥ 80 km/h → highway efficiency.
- In between, linear interpolation. With the defaults, 60 km/h gives 6.5.

**Per segment a → b.**
- `flatKwh = (b.d − a.d) / 1000 / kmPerKwh((a.v + b.v) / 2)`.
- Terrain, with hysteresis:
  1. `pendingDh += Δh`.
  2. When `|pendingDh| ≥ 2 m`:
     - climb: `+ m·g·dh / 3.6e6 / driveEfficiency`
     - descent: `− m·g·|dh| / 3.6e6 × regenEfficiency`
  3. Reset `pendingDh` to 0.
  - g = 9.81.
- `breakdown() → EnergyBreakdown(flatKwh, climbKwh, regenKwh)`, where `total = flat + climb − regen` and
  `terrain = climb − regen`.

**`simulate(points, startSoc, capSoc = 100) → [SocPoint(distanceM, soc, elevationM)]`.**
- Each step: `soc = min(capSoc, soc − kWh / (cap/100))`.
- SoC **may go negative**, so callers can see how far short a plan falls.

**`Terrain.ascentM(elevations, threshold = 20 m)`.** A hysteresis ascent counter for display only (route and leg
climb).

**`Geo`**
- Haversine distance, R = 6 371 008.8 m.
- Google polyline encode and decode (precision 1e5).
- `resample(path, stepM)` always includes the start, and the end when it is more than 1 m past the last mark.

**Not modelled** (same as Android): temperature, weather, AC load, payload, wind. Adding any of these is a v2
enhancement and must be flagged as a behaviour change.

---

## 3.4 Trip planner

### Types

```swift
struct Charger { id, name, position, maxKw, alongRouteM, detourM /*round trip*/, connectorCount?, availableCount?,
                 network?, address?, open24h: Bool? }
struct Stop { charger, arriveSoc, departSoc, chargeMinutes, meal: Meal?, mealPlace: MealSpot? }
enum Meal { case breakfast, lunch, dinner }
enum PlanOutcome { case ok(stops: [Stop], arrivalSoc: Double)
                   case unreachable(stops: [Stop], strandedAtM: Double, reason: String) }
struct TripPlan { outcome, socTrace /*with jumps at stops*/, distanceM, driveMinutes /*incl. detours*/,
                  energy: EnergyBreakdown, usableCapacityKwh
                  var chargeMinutes; var terrainPercent /* terrainKwh / cap × 100 */ }
```

### `TripSettings`

| Field | Default | Valid |
|---|---|---|
| `minArrivalAtChargerPercent` | 10 | 0…50 |
| `minArrivalAtDestinationPercent` | 15 | 0…80 |
| `maxChargeTargetPercent` | 80 | 50…100, and > the charger buffer |
| `maxDetourKm` | 5 | 0…50 |
| `tripPollIntervalMinutes` | 5 | ≥ 5 |
| `replanDeviationPercent` | 5 | 1…30 |

### `ChargerPreferences`
- `networkPreference`: `.off`, `.prefer` (default) or `.only`.
- `preferredNetworks` = ∅; `avoidedNetworks` = {"KSEB"}; DC CCS2 only.
- **Known networks:** Tata Power, Statiq, ChargeZone, Jio-bp, MG eHub, Zeon, Relux, GLIDA, GOEC, chargeMOD, Iongrid,
  KSEB, EESL, ANERT.
- `networkOf(name)`: remove spaces from the name, then return the first known network it contains (case-insensitive).

### Charge time — `ChargeTime.minutes(vehicle, from, to, chargerKw)`
- Step through SoC in 0.5 % increments.
- Each step's kW = `max(1, min(curveKw(soc + 0.25), chargerKw))`.
- `hours += (cap × 0.005) / kW`.
- `curveKw` interpolates linearly and clamps at both ends.

### Entry point — `TripPlanner.options(points, startSoc, chargers, driveMinutes) → [TripPlan]` (≤ 3)
1. Requires at least 2 points.
2. Drop chargers in `avoidedNetworks`.
3. Run `OptimalPlanner.options`.
4. If that is empty → a single `fastest` option from `greedy()`, which explains where the car would be stranded.

### OptimalPlanner (Dijkstra over `(chargerIndex, departSoc)` states)

**Constants**

| Name | Value | Meaning |
|---|---|---|
| STOP_OVERHEAD_MIN | 10 | minutes added per stop |
| MIN_GAIN | 10 % | a stop must add at least this much |
| MAX_ARRIVE_SOC | 50 | never stop while above half charge |
| DETOUR_KMH | 35 | speed used for detour time |
| PREFERRED_BONUS_MIN | 4 | cost bonus for a preferred network |
| FINISH_MARGIN | 3 % | extra margin on the "enough" level |

**Candidates**
- `alongRouteM` in `[1, total)`.
- `detourM ≤ maxDetourKm × 2000`.
- Sorted by distance along the route.

**Cost terms**
- Cumulative kWh comes from simulating with start 1000 and cap 10 000, so the curve is never clipped.
- `drop(a, b)` = % used between point indices a and b.
- `halfDetour(c)` = `detourM / 2` at city efficiency, in %.
- `detourMin = detourM / 1000 / 35 × 60`.

**Direct drive.** If `start − drop(0, end) ≥ minDest`, return a plan with no stops.

**Departure levels at a charger**
- Multiples of 5 from `ceil((arrive + 10) / 5) × 5` up to `maxTarget`.
- Plus the exact "enough" level, `ceil(toEnd + minDest + halfDetour + 3)`, when it lies within
  `[arrive + 10, maxTarget]`.

**Relax step**
- **To the destination:** `depart − fromHalfDetour − drop(from, end) ≥ minDest` → candidate best end.
- **To each later charger k:** `arrive = depart − fromHalfDetour − drop − halfDetour(k)`.
  - Skip k if `arrive < minCharger`. Break out entirely when `drop > 100`.
  - Skip k if `arrive > 50`.
- **Cost** = `fromCost + stopWeight + 10 + detourMin + chargeMinutes − preferredBonus`.
- Prune queue entries whose cost is ≥ the best end cost.
- Reconstruct the chain via `prev`.

**Goals**

| Goal | Rule |
|---|---|
| `fastest` | `stopWeight = 0` |
| `fewerStops` | `stopWeight = 1000` |
| `preferred` | searches only preferred-network chargers; only when mode is `.prefer` and the set is not empty |

- `.only` mode prefilters every search to the preferred networks.
- De-duplicate options by `[(chargerId, Int(departSoc))]`.
- `build()` re-simulates each leg for the SoC trace. `driveMinutes` = Google duration + detour minutes.

### Greedy fallback
1. Simulate from the start.
2. If arrival ≥ `minDest` → `.ok`.
3. `limitM` = the first point below `minCharger`.
4. Reachable chargers lie after the current point and up to `limitM`, with arrival (minus the half-detour) ≥
   `minCharger`.
5. Pick the best preference score, then the furthest. If the furthest is more than 30 km beyond that pick, take the
   furthest instead.
6. `depart = min(maxTarget, max(arrive + 5, roundUp5(dropToEnd + minDest + 3)))`.
7. Reasons:
   - *"No reachable DC charger before the battery reaches X %"*
   - *"Charge target X % is too low to continue"*
8. More than 20 stops → error.

> Swift: use swift-collections `Heap` for the priority queue. The state key is a `Hashable` struct. Kotlin
> `toInt()` truncates; use `Int(x)` the same way.

---

## 3.5 Charger confidence and backup

`ChargerFeedback` is persisted per charger id as `[{verdict: worked|waited|broken, at}]`, keeping the last 10
(see [05 §5.3](05-persistence.md)).
- `recentlyBroken`: the last verdict is broken and less than 14 days old. These chargers are removed before planning.

**`Confidence.of(charger, all, history)`.** Start at 3, then adjust:

| Condition | Δ | Reason text |
|---|---|---|
| `availableCount == 0` | −1 | |
| `availableCount > 0` (known) | +0.5 | |
| `open24h == true` | +0.5 | "24 h" |
| Worked verdicts | +min(1, 0.5 × n) | "worked for you N times" |
| Waited in the last 60 days | −0.5 | "you waited here …" |
| Last verdict broken, less than 30 days old | −2 | "marked broken …" |

- `dots = clamp(Int(score), 1, 5)`.
- Label: ≥ 4 "Reliable"; 3 "Good"; else "Unsure".
- **Backup:** the nearest other charger with `|ΔalongRouteM| < 15 km`, before or after. `backupKm` is signed.

---

## 3.6 Meal planner

### `MealRules` (minutes after midnight)

| Rule | Default | Persisted |
|---|---|---|
| Breakfast | 07:00–10:00 (420–600) | ✓ |
| Lunch | 12:30–14:30 (750–870) | ✓ |
| Dinner | 19:30–21:30 (1170–1290) | ✓ |
| Night | from 21:00 (1260) | ✓ |
| Night until | 05:00 | — |
| `mealMinutes` | 35 | ✓ |
| `nightMaxDetourM` | 600 | — |
| `foodSlackMinutes` | 45 | — |
| `foodMoveM` | 40 km | — |
| `foodSocGrace` | 5 % (never below 5 % absolute) | — |

**Clock**
- Drive minutes come from the profile speeds, scaled so their total equals Google's duration.
- Each earlier stop adds `max(chargeMinutes, mealMinutes if meal)`.
- The clock can pass 1440.

**Which meal windows count.** Consider today and tomorrow (offsets 0 and 1440). A window counts only if:
- departure is before the window opens, and
- `max(windowStart, depart + 30) ≤ windowEnd`, and
- that time is ≤ arrival − 20.

**Night rule.** A night stop needs `detourM ≤ 600` and `open24h != false`. If removing off-road chargers still gives
an `.ok` plan, use it. Otherwise add a note and keep the original pool.

### `plan()`
Up to 3 iterations, one per remaining window:
0. **The user chose a charger** (`MealChoices`) → `forceStop` there.
1. **An existing stop falls in the window:**
   - If it has food, it becomes the meal stop.
   - If not, look for a food charger within 40 km, reached in the window widened by ±45 min, with arrival ≥
     `max(5, minCharger − 5)`. Move the stop there with `withoutStop` + `forceStop`, and keep it if the result is
     `.ok`.
2. **No stop in the window:** add an in-window charger with SoC ≥ `minCharger` that is not within 5 km of an existing
   stop. Prefer one with food, then the smallest detour. Otherwise use a food charger in the widened window with the
   SoC grace. Otherwise add the note *"No DC charger around … time"*.

### `forceStop`
- Keep the earlier stops.
- Charge while eating: raise `depart` by 1 % while `chargeTime ≤ mealMinutes` and `depart < target`. Keep a higher
  existing depart.
- Re-plan the rest from re-based points and the chargers more than 1 km ahead, with drive minutes scaled by the
  remaining fraction.

### `mealCandidates`
- Chargers in the widened window, in-window first, then by detour; at most 12.
- The app queries restaurants near them ([04 §4.3](04-google-maps-platform.md)).
- The food map is `[(chargerId, Meal): String?]`.

---

## 3.7 Re-planning, live thresholds and advisories

### Replanner
- `locate(profile, path, pos) → (alongM, offRouteM)`: the nearest resampled point, by brute force.
- `expectedSoc(plan, along)`: the last trace point at or before `along`.
- `replanFrom`:
  - Re-base from the last point at or before `along`.
  - Keep chargers more than 200 m ahead.
  - Run `options`, then shift back to whole-route distances, restoring the original chargers.

### Live trip constants

| Constant | Value |
|---|---|
| STALE | 15 min |
| ARRIVED / AT_STOP | 400 m |
| LEFT_STOP | 1000 m |
| CHARGING_POLL | 3 min |
| PROJECTED_POLL (in-car; unused in v1 because there is no CarPlay) | 2 min |
| NUDGE_MIN | 50 m |
| OCCUPANCY_LEAD | 35 min |
| GUARD_STEP | 3 % |
| EASE_KMH | 80 |

### Re-plan and warning rules
- **Re-plan** when `soc − expected < −replanDeviationPercent`, or when the simulated arrival at the next stop is below
  `minArrivalAtChargerPercent`.
- **Early warning:** fires each time the shortfall crosses another 3 % band (`band = floor(−dev / 3)`), while still
  inside the re-plan threshold.
  - Simulate with every speed capped at 80 km/h.
  - Suggest easing off if that gains at least 1 %.
- **User-adjustable buffers on the Plan screen** (both persisted):
  - `arriveWith`: 0…50.
  - `rechargeAt`: 5…min(40, target − 10).

### Route suggestion — `RouteSuggestion.pick`
- `score = durationMin + climbM / 100 × 3 + (longestGapKm ≥ 70 ? 20 : 0)`.
- Among routes within 5 points of the best: prefer no tolls, then shorter distance.
- Each route gets a facts string, plus a template reason sentence. iOS may use Apple Foundation Models to phrase it,
  with the template as the fallback (see [07](07-platform-integrations.md)).

### `RouteAdvisor`
Kinds in priority order: battery, gap, night, climb, break, dark, meal. At most 4 trip-wide advisories and 2 per stop.

| Trigger | Condition |
|---|---|
| Low arrival | arrival < 20 % |
| Low start | start < 30 % with stops |
| Charger gap | ≥ 70 km with no charger |
| Night stop | a stop at night not listed as 24 h |
| Climb | a leg rises ≥ 300 m; `% = m·g·rise / 3.6e6 / ηdrive / cap` |
| Break | a leg of ≥ 150 min |
| Dark | arrival after 18:45 or before 06:00 when the route peak is above 600 m and departure was 06:00–17:00 |
| Notes | planner notes |

### Timeline — `schedule()`
- Leg minutes come from the profile speeds.
- A stop lasts `max(chargeMinutes, mealMinutes if meal)`.
- **iOS uses the persisted `mealMinutes`, not a hard-coded 35** (Android quirk Q3; fixed here).

### `Journey`
- De-duplicate path points less than 0.5 m apart.
- Scale the cumulative distance to Google's `distanceM`.
- Binary-search `indexAt` and `positionAt`; `pathBetween` gives the points for drawing legs.

---

## 3.8 Energy accounting

### Tariff
The Kerala KSEB LT-1A slab tariff is the default; it is user-editable.

| Field | Default |
|---|---|
| `telescopic` (units, ₹) | (50, 3.35), (50, 4.25), (50, 5.35), (50, 7.20), (50, 8.50) |
| `nonTelescopic` (up to units/month, ₹) | (300, 6.75), (350, 7.60), (400, 7.95), (500, 8.25), (∞, 9.20) |
| `telescopicLimit` | 250 |
| `dutyPercent` | 10 |
| `fuelSurchargePerUnit` | 0 |
| `billingMonths` | 2 |
| `verifiedOn` | — |

**`billForCycle(units)`**
1. `perMonth = units / billingMonths`.
2. If `perMonth ≤ 250`, fill the telescopic slabs cumulatively.
3. Otherwise charge **every** unit at the first non-telescopic band with `perMonth ≤ upTo`.
4. `energy = monthly × billingMonths + units × fuelSurcharge`.
5. Result = `energy × (1 + duty/100)`. The fixed charge is excluded.

**Other functions**
- `evCost(household, ev) = max(0, bill(h + ev) − bill(h))`.
- `headroomPerMonth(total) = 250 − total / billingMonths`.

### EnergySettings

| Field | Default | Persisted |
|---|---|---|
| `homeLat` / `homeLng` | — | ✓ |
| `homeRadiusM` | 150 | ✓ |
| `homeEfficiency` | 0.88 | ✓ |
| `publicAcEfficiency` | 0.88 | — |
| `dcEfficiency` | 0.93 | — |
| `publicAcRatePerKwh` | ₹14 | ✓ |
| `dcRatePerKwh` | ₹22 | ✓ |
| `householdUnitsPerCycle` | 260 | ✓ |
| `billCycleStartDay` | 20 | ✓ |
| `billCycleStartMonth` | 10 | ✓ |
| `dcThresholdKw` | 15 | — |
| `homeCovered` | true | ✓ |

**`cycleStart(today, billingMonths)`**
1. Start from the 1st of today's month.
2. If today < `min(startDay, monthLength)`, step back one month.
3. Keep stepping back until `(month − startMonth) mod billingMonths == 0`.
4. Return day `min(startDay, monthLength)` of that month.

Use `Calendar` in the device time zone.

### EnergyReport
`compute(sessions, settings, tariff, periodMonths, km)`:

| Step | Formula |
|---|---|
| Per category | kWh total and session count |
| `homeUnits` | `Σ home (gridUnits ?: kWh / homeEff)` |
| `publicCost` | AC: `Σ (costRs ?: kWh / acEff × acRate)`; DC: `Σ (costRs ?: kWh / dcEff × dcRate)` |
| `months` | `max(periodMonths, 0.1)` |
| `evUnitsPerCycle` | `homeUnits / months × billingMonths` |
| `cycleCost` | `max(0, bill(household + ev) − bill(household))` |
| `homeCost` | `cycleCost × months / billingMonths` |
| `crossesLimit` | `headroom(total) < 0 && headroom(household) ≥ 0` |
| `costPerHomeUnit` | `cycleCost / evUnitsPerCycle` |
| `costPerKm` | only when km > 1 |

### ChargeTracker
Runs under a lock on every car read.

**Per-reading values**
- `kwh = batteryEnergyKwh ?? soc% × cap`.
- `plugged = (ignitionOn && !charging) ? false : pluggedIn`.
- `carStart = chargeStartedAt`.

**Cases**
1. **Stale open session.** Plugged, a session open, and either SoC < `open.endSoc − 1.5` or
   `carStart > open.startedAt + 10 min`:
   - Close the old session at `highestBetween(open.start, begins)`.
   - Open a new one at `carStart ?? now`.
   - Its start SoC is the last reading before the start, unless that is above the current SoC, in which case use the
     current SoC.
2. **Plugged, no session open.** Open a session at `min(carStart, now)`.
3. **Plugged, session open.** Update the end SoC, end kWh and `peakKw = max`. Re-classify unless `userEdited`.
4. **Unplugged, session open.** Close it now.
5. **No session and SoC rose ≥ 3 %** since the previous reading. Insert an **inferred** closed session, with
   `peakKw` = the average kW.

**Classification**
- Within `homeRadiusM` of home → `.home`.
- Else `peakKw ≥ 15` → `.publicDC`.
- Else → `.publicAC`.

**Session kWh** = `endKwh − startKwh` if positive, else `(endSoc − startSoc) / 100 × cap`, floored at 0.

**Periods**

| Period | Range |
|---|---|
| Cycle | `cycleStart` … now |
| Month | the 1st … now |
| Year | Jan 1 … now |
| Custom | chosen dates, end at 23:59:59.999 |

- `periodMonths = days / 30.44`, minimum 0.1.
- km comes from the odometer span.
- **Month bars:** the last 6 months, each with `periodMonths = 1`, leading empty months trimmed.

### DriveLogger
Builds automatic "CAR" trips from consecutive readings.
- Requires both readings to have an odometer value, with a move of ≥ 0.5 km.
- Skipped while an APP trip less than 1 day old is open.
- **Extend or new:** extend the CAR trip with the same `journeyId` (or the last one) if its end odometer is within
  0.2 km of the previous odometer and the gap is ≤ 20 min. Otherwise insert a new trip.
- **`startOf`:**
  - The previous reading's time if the gap is ≤ 20 min.
  - Else the ignition-change time if it falls in between.
  - Else work back from the distance at 25 km/h.
- `usedKwh = (startSoc − endSoc) × cap / 100`, or nil if negative.
- **Names:** a saved place, else "Home", else `CLGeocoder` `subLocality ?? locality`. Joined as "A → B".
- The Android one-off migrations (backfill, resplit) are **not ported**.

### CabinModel (used by smart pre-cool)
- While the car is on, use the car's sensors.
- Otherwise `target = air + 10 °C × clamp(sun / 900, 0, 1.1)`. Sun = 0 when sheltered: inside the home radius with
  `homeCovered`.
- `cabin = target + (lastCarCabin − target) × exp(−parkedMin / 60)`.

---

## 3.9 Tests to port

| Kotlin | Swift Testing suite |
|---|---|
| `core/model/.../BillCycleTest`, `CapacityLearningTest`, `EnergyReportTest`, `TariffTest`, `VehicleProfileTest` | `VoltaDomainTests` |
| `core/planner/.../PlannerTest`, `MealPlannerTest`, `ReplannerTest`, `TerrainTest` | `VoltaPlannerTests` |
| `app/.../ChargeTrackerTest`, `JourneyTest`, `PlanUiStateTest`, `CarModelsTest` | `VoltaDomainTests` / feature tests |

Two exact oracles:
- Polyline `"_p~iF~ps|U_ulLnnqC_mqNvxq`@"` round-trips.
- A 1000 m climb costs ≈ 4.95 kWh.

**Swift numeric gotchas**
- Kotlin `Math.round` is half-up; Swift `.rounded()` is half away from zero. They match for positive values.
- Kotlin `..` is inclusive and `..<` is half-open; mirror the ranges exactly.
- Tariff "∞" is `Int.max`. Encode it as `2147483647` if the value is ever serialised for parity.
