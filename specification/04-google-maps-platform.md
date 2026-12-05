# 04 — Google Maps Platform, weather and map rendering

> Source of truth: `core/maps/`, `app/.../data/maps/GoogleMapsClient.kt`, `PlanRepository.kt`, `Corridors.kt`,
> `data/weather/WeatherClient.kt` in volta-android.

Volta has **no key of its own**, for data or for the map (D12). The user brings one Google Maps Platform key, which is
checked and then stored in the Keychain (`google.maps_key`). The same key drives the data REST calls and the Maps SDK
map. Every call reads the key at call time, so a new key works
immediately. With no key → `MapsError.missingKey("No Google Maps key. Add one in Settings → Google Maps key.")`.

All calls are plain REST over `URLSession`, in the `VoltaMaps` package target. The Google Places or Routes iOS SDKs
are **not** used for data: REST keeps field masks, and therefore cost, identical to Android.

---

## 4.1 Key restriction on iOS (differs from Android)

| | Android | **iOS** |
|---|---|---|
| Restriction type in Cloud Console | Android apps (package + SHA-1) | **iOS apps (bundle ID)** |
| Request headers | `X-Android-Package`, `X-Android-Cert` | **`X-Ios-Bundle-Identifier: <Bundle.main.bundleIdentifier>`** |
| Blocked reason | `API_KEY_ANDROID_APP_BLOCKED` | **`API_KEY_IOS_APP_BLOCKED`** |
| Cert rotation retry on 403 | yes | **removed** |

- **Every** request also sends `X-Goog-Api-Key: <key>` and, where applicable, `X-Goog-FieldMask`.
- The legacy Elevation GET also passes `&key=`.
- The widget and intents extensions have different bundle IDs. **Only the main app calls Google**, so a key
  restricted to the main bundle ID is enough. The extensions never call Google.
- **The bundle ID differs per install.** AltStore and Sideloadly rewrite it with the signer's team ID (D11).
  - The key screen therefore shows the **actual** `Bundle.main.bundleIdentifier`, with a copy button.
  - The user enters that ID in Cloud Console.
  - If they later re-install with a different tool or Apple ID, the ID changes. The key check then reports
    `appNotAllowed` with the new ID to add.
- `docs/GOOGLE-API-KEY.md` must be rewritten for iOS:
  - Step 3 also enables **Maps SDK for iOS**, which has no usage charge.
  - Step 5 becomes *Application restrictions → iOS apps → add the bundle ID shown on Volta's key screen*.

---

## 4.2 Key check (onboarding and Settings)

1. **Shape check, no request:** `^AIza[0-9A-Za-z_-]{35}$` on the trimmed key. On failure: *"Google keys start with
   AIza and are 39 characters long."*
2. Probe each API in order. **All** must pass before the key is saved; a failing key is never stored.

| # | API | Request | Mask |
|---|---|---|---|
| 1 | Places (New) | `POST https://places.googleapis.com/v1/places:searchText` `{"textQuery":"EV charging station","pageSize":1}` | `places.id` |
| 2 | Routes | `POST https://routes.googleapis.com/directions/v2:computeRoutes` from 12.9716,77.5946 to 12.9750,77.5990, `DRIVE` | `routes.distanceMeters` |
| 3 | Elevation (legacy) | `GET https://maps.googleapis.com/maps/api/elevation/json?locations=12.9716,77.5946&key=KEY`. OK only if HTTP 2xx **and** `status` is `OK` or `ZERO_RESULTS` | — |

### Error parsing
- New APIs return `{"error":{code,message,status,details:[{reason}]}}`.
- Legacy APIs return `{status, error_message}`.

| `KeyProblem` | Reasons | Message fallback | Short label |
|---|---|---|---|
| invalidKey | `API_KEY_INVALID` | "api key not valid", "invalid api key", "provided api key is invalid" | Key not valid |
| apiNotEnabled | `SERVICE_DISABLED`, `ACCESS_NOT_CONFIGURED` | "has not been used in project", "is disabled", "not activated" | Not enabled |
| apiNotAllowedForKey | `API_KEY_SERVICE_BLOCKED` | "not authorized to use this service", "are blocked" | Blocked by key |
| appNotAllowed | `API_KEY_IOS_APP_BLOCKED` (also accept the Android reason) | "ios client application", "android client application" | App not allowed |
| billingDisabled | `BILLING_DISABLED` | "billing" | No billing |
| quotaExceeded | `RATE_LIMIT_EXCEEDED`, `RESOURCE_EXHAUSTED`, HTTP 429 | "quota" | Quota used up |
| network | transport error | — | No connection |
| other | — | — | Failed |

- The long explanations give Cloud Console steps. `appNotAllowed` shows the exact bundle ID that was sent, with a
  copy button.
- **Masking** for display: the first 7 characters + 11 "•" + the last 4. Keys of 11 characters or fewer are fully
  masked.

---

## 4.3 Data endpoints

### Errors and retry
- A 429 whose body contains "per day" → the daily-limit message (it resets at 1:30 pm IST, or the user raises the
  quota).
- Other 429s and 5xx → **3 attempts with 800 ms × attempt backoff**.
- Other non-2xx → `MapsError.api("HTTP <code>: <message>")`.

### 1. Places Autocomplete (New)
- `POST https://places.googleapis.com/v1/places:autocomplete` (no mask).
- Body: `{input, sessionToken, includedRegionCodes:["in"], locationBias.circle{center, radius:50000}, origin}`. The
  bias and origin are sent only when the phone's position is known.
- Parse `suggestions[].placePrediction{placeId, text.text, structuredFormat.mainText/secondaryText, distanceMeters}`
  and sort by distance.
- UI: debounce 300 ms; at least 3 characters.

### 2. Place Details
- `GET https://places.googleapis.com/v1/places/{id}?sessionToken=…`, mask `id,displayName,location`.
- This ends the autocomplete session. Create a new UUID token per selection.

### 3. Live charger availability
- `GET /v1/places/{id}`, mask `id,evChargeOptions`.
- Sum `availableCount` and `count` over `connectorAggregation` entries of type `EV_CONNECTOR_TYPE_CCS_COMBO_2`.
- Nil if there is no `availableCount`.

### 4. Place photo
1. `GET /v1/places/{id}`, mask `photos`; take `photos[0].name`.
2. `GET /v1/{name}/media?maxWidthPx=900&skipHttpRedirect=true` → `photoUri`.
3. Download the image.

### 5. Routes — `POST https://routes.googleapis.com/directions/v2:computeRoutes`

**Request body**

```json
{ "origin": {"location": {"latLng": {...}}}, "destination": {...},
  "travelMode": "DRIVE", "routingPreference": "TRAFFIC_AWARE",
  "computeAlternativeRoutes": true,               // false when an intermediate is given
  "intermediates": [{"via": true, "location": {"latLng": {...}}}],   // optional
  "extraComputations": ["TOLLS", "TRAFFIC_ON_POLYLINE"],
  "polylineQuality": "HIGH_QUALITY", "regionCode": "IN", "languageCode": "en-IN",
  "routeModifiers": {"avoidTolls": true} }        // optional
```

**Field mask:**
`routes.description,routes.distanceMeters,routes.duration,routes.staticDuration,routes.polyline.encodedPolyline,routes.legs.steps.distanceMeters,routes.legs.steps.staticDuration,routes.travelAdvisory.tollInfo,routes.travelAdvisory.speedReadingIntervals,routes.warnings`.
Durations arrive as strings like `"123s"`.

**Orchestration (`routeChoices`)**
1. Run the normal and the avoid-tolls calls **in parallel**. Failures of the toll-free call are ignored.
2. Make up to 2 extra calls via `Corridors.missingHubs` (§4.5).
3. Annotate each route with `towns` (`Corridors.via`) and slow stretches.
4. Drop a route as a **detour** if its distance > 1.3 × the shortest **and** its duration > the best + 3600 s.
5. Drop a route as a **duplicate** if it has the same towns (or the same description when neither has towns) and
   its distance is within 3 %.
6. Keep at most 4 routes. None → *"No drivable route found"*.

**Slow stretches**
- Take `speedReadingIntervals` marked SLOW or TRAFFIC_JAM.
- Merge intervals whose gap is ≤ 3 polyline indices.
- Keep a stretch if it is ≥ 1 km, or ≥ 500 m for a jam.
- Sort longest first and name each by the nearest town.

### 6. Elevation (legacy)
- `GET https://maps.googleapis.com/maps/api/elevation/json?locations=enc:<polyline>&key=<key>`, batches of
  **256** points.
- Requires `status == "OK"` and as many results as points sent.
- Fetch elevations for all routes in parallel.

### 7. Places Nearby Search (New) — `POST /v1/places:searchNearby`

| Use | Types | Count / rank / radius | Mask |
|---|---|---|---|
| Amenities at a stop | restaurant, cafe, bakery, shopping_mall, gas_station | 6 / DISTANCE / 400 m | `places.displayName,places.primaryTypeDisplayName` → "Name · Type" |
| Meal places | restaurant; exclude primary cafe, coffee_shop, tea_house, bakery, snack_bar, juice_shop, dessert_shop, ice_cream_shop, fast_food_restaurant, bar | strict: 12 / POPULARITY / 500 m; relaxed: 20 / 1500 m | `places.displayName,places.primaryType,places.primaryTypeDisplayName,places.location,places.servesBreakfast,places.servesLunch,places.servesDinner,places.rating,places.userRatingCount,places.regularOpeningHours.periods,places.photos` |
| Nearest place name | — | 1 / DISTANCE / 250 m | `places.displayName` |
| Nearby fast chargers | electric_vehicle_charging_station | 20 / DISTANCE / 15 km | `places.id,places.displayName,places.location,places.formattedAddress,places.evChargeOptions` → keep CCS2 ≥ 25 kW, max 6 |

**Meal place filters and ranking**
- **Serves the meal:** breakfast in the strict pass needs `servesBreakfast == true`; other meals only exclude
  `servesX == false`.
- **Open:** for 30 min from arrival, checked on week-minutes with Sunday = 0. Unknown hours pass; a period with no
  close means open 24 h.
- **Rating:** ≥ 3.8, with ≥ 50 reviews (strict) or ≥ 30 (relaxed).
- **Breakfast exclusions:** burger, pizza, Chinese, steak, BBQ, sushi, bar-and-grill, chicken and sandwich types.
- **Sort:** `serves == true` first, then `−rating × ln(reviews)`.
- Return the top 3 as `MealSpot(name, rating, distanceM, reviews, kind, photo)`.
- The relaxed pass runs only if the strict pass finds nothing.

### 8. Places Text Search along the route — `POST /v1/places:searchText`

```json
{ "textQuery": "EV charging station", "pageSize": 20,
  "searchAlongRouteParameters": {"polyline": {"encodedPolyline": "…"}},
  "routingParameters": {"origin": {...}},
  "evOptions": {"minimumChargingRateKw": 15, "connectorTypes": ["EV_CONNECTOR_TYPE_CCS_COMBO_2"]} }
```

- **Mask:** `places.id,places.displayName,places.location,places.formattedAddress,places.evChargeOptions,places.regularOpeningHours,routingSummaries,nextPageToken`.
- **Parsing:**
  - `maxKw` = the maximum CCS2 `maxChargeRateKw`.
  - Connector and available counts are summed over CCS2 entries.
  - `open24h` = exactly 1 period with no close.
- **Segmenting:** resample the path every 500 m and split it into 240-point (~120 km) segments, one page per segment.
  De-duplicate by id.
- **Detour.** Android throws away `routingSummaries` and uses `detourM = 2 × perpendicular distance` to the nearest
  200 m sample (quirk Q1).
  - **iOS v1 keeps the Android behaviour** for parity, behind a single function `detourMeters(for:)`.
  - Using the routing-summary distance is tracked as open question OQ5.
- Chargers with `detourM` > 10 km are dropped.

### Route → energy profile (`buildProfile`)
- Each 200 m sample takes the speed of the Google step containing it: `step.distance / step.staticDuration × 3.6`,
  clamped to 5…130 km/h.
- With no usable step: `route.distance / duration × 3.6`, or 50.
- Total `driveMinutes` = the traffic-aware `duration / 60`.

**`RouteChoice` derived values**

| Value | Definition |
|---|---|
| `climbM` | `Terrain.ascentM` |
| `peakM` | highest elevation |
| `longestGapKm` | longest stretch without a charger, start and end included |
| `trafficDelayMin` | `(duration − staticDuration) / 60` |

---

## 4.4 Caching and cost control

| Cache | Storage | Key / TTL | Rule |
|---|---|---|---|
| Charger search | in-memory actor | 6 h | A segment is covered if every 4th probe point (and the last) is within 2.5 km of an already-searched path. Routes are processed **sequentially**, so later alternatives reuse results |
| Elevation | `Caches/elev-<first 32 hex of SHA256(polyline)>.txt` | until purged | one value per line; used only if the count matches |
| Restaurants | in-memory | `chargerId\|meal\|weekday` | — |
| Amenities | in-memory | per charger | loaded only for stops of 15 min or more |
| Photos | `NSCache` | per place | — |

Field masks are kept minimal, to stay in the cheapest SKUs. Text Search along the route is the costly call.

---

## 4.5 Corridors

- A hard-coded table of **~57 towns** in Kerala, Tamil Nadu and Karnataka (`app/.../data/maps/Corridors.kt`),
  ported verbatim into `VoltaMaps/Resources/corridors.json`.
- **Hubs:** Punalur, Alappuzha, Kottayam, Thodupuzha, Palakkad, Coimbatore.
- **Cities:** a separate set of 21 names.

| Function | Rule |
|---|---|
| `nearest(p)` | the closest town within 15 km |
| `via(path)` | Resample every 1 km. A town counts if it is within 6 km (city) or 3 km (town) of the path and more than 20 km from both ends. Up to 3 cities spread over the trip; towns fill in when fewer than 2 cities match. Route order |
| `missingHubs(o, d, found)` | Only when the straight-line distance is ≥ 60 km. Returns hubs where each end is more than 15 % of the length away, `a + b < 1.35 × len`, and the hub is not within 6 km of an already-found route. Sorted by `a + b` |

---

## 4.6 Weather (Open-Meteo, keyless)

- `GET https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=temperature_2m,shortwave_radiation,is_day`.
- In-memory cache: 15 min per `"%.2f,%.2f"` key (≈ 1 km).
- Used only by the cabin model and smart pre-cool, **not** by the energy model.
- **Privacy:** this is a third service that receives coarse location. Android's PRIVACY.md omits it; the iOS privacy
  doc **must list it**.

---

## 4.7 Map rendering

**Decision D2: render with the Google Maps SDK for iOS** (`GoogleMaps` via SPM), behind a `MapRenderer` protocol.

**Why**
- Google Maps Platform terms restrict showing Places and Routes content on a non-Google map.
- MapKit would put the app at risk of breaching them.
- It also matches Android, which uses Google Maps Compose.

**The SDK key: the user's own key** (differs from Android, which bundles a display key in the APK)
- At launch, and whenever the key changes, call `GMSServices.provideAPIKey(userKey)`.
  - The SDK accepts the key only once per process. A key change therefore takes effect on the next launch, and the
    key screen says *"The map uses the new key after you reopen Volta."*
- The key must have **Maps SDK for iOS** enabled.
  - The key check (§4.2) cannot probe the SDK over REST.
  - Instead, the first map load watches for a key failure (the SDK logs an authorization failure and shows a blank
    map).
  - On failure, it shows *"The map needs Maps SDK for iOS enabled on your key"* with a link to the key guide.
- With no key saved, the map area shows *"Add your Google key to see the map"*. Everything else still works.
- **Why not bundle a key:** a sideloaded app has a different bundle ID per user, so a bundle-restricted shared key
  cannot work. An unrestricted shared key in a public repo would be abused.

**Rendering**
- Style: `GMSMapStyle(jsonString:)` with Android's `map_dark.json`, copied verbatim into `Resources/map_dark.json`:
  - geometry `#12161b`; POI and transit hidden; labels `#94a3b8` with a `#0b0d10` stroke
  - roads `#1f2937`, highways `#334155`, road labels `#64748b`
  - water `#0b1520`, landscape `#141a14`
- Rotate, tilt and the compass are disabled.
- Markers are `GMSMarker`s with icons rendered from SwiftUI views via `ImageRenderer`: labelled pins, leg pills,
  rings, backup dots.
- Dashed lines use `GMSStrokeStyle` / `GMSStyleSpan`. Fitting uses `GMSCameraUpdate.fit(bounds, with:)`.
- Keep a `Bg` cover over the map until the first tiles render (350 ms fade), to hide the light flash.

**Navigation hand-off**
- Google Maps (`comgooglemaps://?daddr=lat,lng&directionsmode=driving`, with waypoints) if installed
  (`LSApplicationQueriesSchemes`).
- Otherwise the universal `https://www.google.com/maps/dir/?api=1&…` URL.
- Walking directions to the car use `directionsmode=walking`.
- Apple Maps is offered as a secondary choice in a confirmation dialog. It only receives a destination, never
  Google-derived content.
