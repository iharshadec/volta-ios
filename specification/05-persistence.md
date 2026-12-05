# 05 — Persistence

> Source of truth: `app/.../data/SettingsRepository.kt`, `data/db/*`, `app/schemas/.../3.json`,
> `data/ismart/SecureStore.kt`, `core/data/` in volta-android.

| Android | iOS | Location |
|---|---|---|
| Keystore + SharedPreferences `secure` | **Keychain** | app's default access group (app process only) |
| DataStore `settings`, `setup` | **UserDefaults** (suite = App Group) | App Group |
| SharedPreferences `car`, `charger_feedback`, `drives` | UserDefaults (App Group) | App Group |
| Room `volta.db` (v3) | **GRDB** (SQLite) | App Group `Library/Application Support/volta.sqlite` |
| `filesDir/last_status.json` | JSON file | App Group container |
| `cacheDir` (elevation) | `Library/Caches` | main app only |

**Decision D4: GRDB over SwiftData.**
- The schema is relational and has hand-written queries (MAX−MIN odometer, ordered "highest between").
- GRDB keeps the SQL verbatim and offers `ValueObservation`, the equivalent of Room `Flow`.
- It works in the widget extension through the shared container.

**Backups.** Mark the App Group data directory `isExcludedFromBackup = true`. This matches Android's
`allowBackup=false`: nothing goes to iCloud.

---

## 5.1 Keychain
Specified in [02 §2.10](02-ismart-protocol.md#210-credentials-and-storage). Its items are `mg.phone`, `mg.password`,
`mg.uid`, `mg.token`, `mg.pin_hash`, `mg.pin_skipped` and `google.maps_key`.

---

## 5.2 UserDefaults keys
Same key names as Android, for traceability. Missing keys fall back to the model defaults. `save(VehicleProfile)` and
`save(TripSettings)` require `validate().isEmpty`.

### Setup

| Key | Type | Default | Note |
|---|---|---|---|
| `setup.maps_key_step_done` | Bool | false | not reset on sign-out |
| `setup.install_marker` | Bool | — | iOS only: its absence triggers the Keychain wipe |
| `car.name` | String | — | saved `CarModel` label / raw name |

### Vehicle

| Key | Type | Default |
|---|---|---|
| `vehicle.capacity_kwh` | Double | 37.1 |
| `vehicle.capacity_samples` | String (CSV) | — |
| `vehicle.capacity_learned_at` | Double (epoch ms) | — |
| `vehicle.city_km_per_kwh` | Double | 7.0 |
| `vehicle.highway_km_per_kwh` | Double | 6.0 |
| `vehicle.mass_kg` | Double | 1600 |
| `vehicle.drive_efficiency` | Double | 0.88 |
| `vehicle.regen_efficiency` | Double | 0.60 |

### Trip

| Key | Type | Default |
|---|---|---|
| `trip.min_arrival_charger_pct` | Int | 10 |
| `trip.min_arrival_destination_pct` | Int | 15 |
| `trip.max_charge_target_pct` | Int | 80 |
| `trip.max_detour_km` | Int | 5 |
| `trip.poll_interval_min` | Int | 5 |
| `trip.replan_deviation_pct` | Int | 5 |

### Chargers

| Key | Type | Default |
|---|---|---|
| `chargers.network_mode` | String (OFF / PREFER / ONLY) | PREFER |
| `chargers.networks` | [String] | [] |
| `chargers.avoid_networks` | [String] | ["KSEB"] |

### Energy

| Key | Type | Default |
|---|---|---|
| `energy.home_lat`, `energy.home_lng` | Double | — (removed when unset) |
| `energy.home_radius_m` | Double | 150 |
| `energy.home_efficiency` | Double | 0.88 |
| `energy.rate_ac` | Double | 14 |
| `energy.rate_dc` | Double | 22 |
| `energy.household_units` | Double | 260 |
| `energy.cycle_start_day` | Int | 20 |
| `energy.cycle_start_month` | Int | 10 |
| `energy.home_covered` | Bool | true |

### Tariff

| Key | Type | Default |
|---|---|---|
| `tariff.telescopic` | String `"50:3.35;50:4.25;…"` | model default |
| `tariff.flat` | String, same format, last band `2147483647` | model default |
| `tariff.duty` | Double | 10 |
| `tariff.months` | Int | 2 |
| `tariff.verified` | String | — |

### Places and pre-cool

| Key | Type | Default |
|---|---|---|
| `places.saved` | JSON `[SavedPlace{name, lat, lng, radiusM=150, ssid?}]` | [] |
| `precool.enabled` | Bool | false |
| `precool.above_c` | Int | 29 |

### Meals (minutes after midnight)

| Key | Default |
|---|---|
| `meals.night_from_min` | 1260 |
| `meals.meal_minutes` | 35 |
| `meals.breakfast_from` / `_to` | 420 / 600 |
| `meals.lunch_from` / `_to` | 750 / 870 |
| `meals.dinner_from` / `_to` | 1170 / 1290 |

### Feedback, alerts, learner

| Key | Type | Content |
|---|---|---|
| `charger_feedback` | JSON `[chargerId: [{v, at}]]` | last 10 per charger |
| `alerts.*`, `smart.*`, `battery_care.*` | various | see [07-platform-integrations.md](07-platform-integrations.md) |

**Write semantics**
- `saveTariff`: when `months` changes, convert `household_units` in the same write.
- `savePlace`: replaces an entry with the same name (case-insensitive) or one containing the location.
- `namePlace`: renames the place containing the location and keeps its SSID.

---

## 5.3 SQLite schema (GRDB, `DatabaseMigrator`)

Android's three migrations collapse into **one initial iOS migration `v1`**. The `demo` columns are dropped.

```sql
CREATE TABLE soc_readings (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  socPercent REAL NOT NULL,
  source TEXT NOT NULL,                -- MANUAL | ISMART
  measuredAtMillis INTEGER NOT NULL,
  batteryEnergyKwh REAL, carRangeKm REAL, odometerKm REAL);
CREATE INDEX idx_soc_measured ON soc_readings(measuredAtMillis);

CREATE TABLE trips (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  startedAt INTEGER NOT NULL, endedAt INTEGER,
  destination TEXT, plannedDistanceM REAL,
  startSoc REAL, endSoc REAL, startOdometerKm REAL, endOdometerKm REAL,
  plannedKwh REAL, usedKwh REAL, climbM REAL,
  source TEXT NOT NULL,                -- APP | CAR
  journeyId INTEGER);

CREATE TABLE trip_samples (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  tripId INTEGER NOT NULL REFERENCES trips(id) ON DELETE CASCADE,
  at INTEGER NOT NULL, lat REAL, lng REAL, altitudeM REAL, alongRouteM REAL,
  soc REAL, expectedSoc REAL, odometerKm REAL);
CREATE INDEX idx_samples_trip ON trip_samples(tripId);

CREATE TABLE charge_sessions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  startedAt INTEGER NOT NULL, endedAt INTEGER,   -- endedAt NULL = open
  lat REAL, lng REAL, startSoc REAL, endSoc REAL, startKwh REAL, endKwh REAL,
  peakKw REAL NOT NULL, category TEXT NOT NULL,  -- HOME | PUBLIC_AC | PUBLIC_DC
  placeName TEXT, gridUnits REAL, costRs REAL,
  inferred INTEGER NOT NULL, userEdited INTEGER NOT NULL);
CREATE INDEX idx_charge_started ON charge_sessions(startedAt);
```

> iOS adds a real foreign key with `ON DELETE CASCADE` on `trip_samples.tripId`. Android has none, so deleting a trip
> leaves its samples behind.

### Queries

| Store | Query |
|---|---|
| SocReadings | `observeLatest`, `observeRecent(limit)` |
| | `kmBetween(from, to) = MAX(odometerKm) − MIN(odometerKm)` |
| | `allWithOdometer`, `withOdometerBetween` |
| | `lastBefore(t)` |
| | `highestBetween(from, to)`, ordered by `socPercent DESC, measuredAtMillis DESC` |
| Trips | `recent` |
| | `finished` (ended, with `usedKwh` set) |
| | `samples(tripId)` |
| | `byJourney`, `lastCarTrip`, `carTrips` |
| | `delete` |
| | `openAppTrips(since)`, `openAppTripRows` |
| ChargeSessions | `open()`: the newest with `endedAt IS NULL` |
| | `between(from, to)`, `recent` |

### Concurrency
- One `DatabasePool` per process.
- The widget opens the database **read-only**. Writes happen in the main app and in background tasks.
- Background refresh runs in the main app process, so there is a single writer.

---

## 5.4 What is not persisted (parity with Android)

These have model defaults but no setting:
- `publicAcEfficiency`, `dcEfficiency`, `dcThresholdKw`
- `telescopicLimit`, `fuelSurcharge`
- `nightUntil`, `nightMaxDetourM`, `foodSlackMinutes`, `foodMoveM`, `foodSocGrace`
- the DC curve

They stay unsettable in v1 (see OQ6).

---

## 5.5 Data lifecycle

| Event | Effect |
|---|---|
| Sign out | Delete the `mg.*` Keychain items. Keep the Google key, settings and history. The PIN step resets; the maps-key step does not |
| First launch after install | Wipe all Volta Keychain items (they survive app deletion on iOS) |
| Delete app | iOS removes the container and UserDefaults. The Keychain is handled by the rule above |
| "Erase all data" (Settings → Privacy, **iOS addition**) | Sign out, delete the Google key, the database, defaults and caches, then return to SignIn |
