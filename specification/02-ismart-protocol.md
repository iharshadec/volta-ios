# 02 — MG i-SMART integration

> Source of truth: `core/ismart/` and `app/.../data/ismart/` in volta-android. That code is itself a port of
> [mg-ismart-india-client](https://github.com/john-lazarus/mg-ismart-india-client) (MIT) by John Lazarus.
> **The iOS app must keep that credit and the MIT licence text in `NOTICE.md`.**

This chapter is normative: the Swift client must be **byte-for-byte compatible** with the Kotlin client. Every
request below is verified against golden vectors (see [§2.11](#211-golden-vectors-and-tests)).

The iOS implementation lives in the `VoltaISmart` package target (pure Swift, no UIKit, `Foundation` +
`CryptoKit` + `CommonCrypto`). See [01-architecture.md](01-architecture.md).

---

## 2.1 Hosts and transport

| Purpose | Method | URL |
|---|---|---|
| Login, PIN check (TAP v1.1) | `POST` | `https://iov-tap.mgindia.co.in/TAP.Web/ota.mp` |
| Status, charge, commands (TAP v2.1) | `POST` | `https://iov-tap.mgindia.co.in/TAP.Web/ota.mpv21` |
| REST gateway (vehicle list) | `GET` | `https://iov-gateway.mgindia.co.in/api.app/v1/vehicle/userVinList` |

- **Timeouts:** connect 15 s, request 40 s (`URLSessionConfiguration.timeoutIntervalForRequest = 40`).
- **User-Agent** (all requests): `CER_IKE_01/2.3.0 (iPad; iOS 26.3; Scale/2.00)`. This mimics MG's own iOS app;
  see risk R1 in [11-risks-and-open-questions.md](11-risks-and-open-questions.md).
- Use a dedicated `URLSession` (ephemeral config, no cookie storage, no URL cache).

### TAP POST
- Body: ASCII hex string, `Content-Type: text/plain`.
- Headers: `User-Agent`, `Accept: */*`, `Accept-Language: en-US;q=1`, `APP-SIGNATURE: <tapSignature(body)>`,
  `SIGNATURE: 1`.
- Non-2xx → `ISmartError.server("MG server error: HTTP <code>")`. Response body is a hex string.

### Gateway GET
Headers:

| Header | Value |
|---|---|
| `User-Agent` | as above |
| `Content-Type` | `application/json` |
| `APP-CONTENT-ENCRYPTED` | `1` |
| `APP-LANGUAGE-TYPE` | `en-us` |
| `APP-LOGIN-TOKEN` | session token |
| `APP-USER-ID` | session uid |
| `APP-SEND-DATE` | epoch **milliseconds**, decimal string |
| `APP-VERIFICATION-STRING` | `gatewaySignature(path, ts)` |
| `ORIGINAL-CONTENT-TYPE` | `application/json` |

The response body is encrypted hex; decrypt it with the response headers `APP-SEND-DATE` and `ORIGINAL-CONTENT-TYPE`
(default `application/json`). The decrypted JSON is `{code, message, data}`.

---

## 2.2 Crypto (`MgCrypto`)

All hex output is **lowercase** unless stated.

| Function | Definition |
|---|---|
| `md5Hex(s)` | MD5 of UTF-8 bytes → lowercase hex |
| `tapSignature(body)` | `key = md5Hex(body[1 ..< body.count/2])` (character indices; body is ASCII). Result = `HMAC-SHA256(key: UTF-8 bytes of the 32-char hex string, message: body)` → hex |
| `gatewaySignature(path, ts, ct = "application/json")` | `p1 = md5Hex(path)`; `p2 = md5Hex(p1 + ts + "1" + ct)`; `key = md5Hex(p2 + ts)`; result = `HMAC-SHA256(key ASCII, path + ts + "1" + ct)` → hex. `path` is the part after `/api.app/v1`, plus `?query` if any |
| `decryptGatewayBody(hex, ts, ct)` | AES-128-CBC, PKCS7. Key = raw 16 bytes of `MD5(ts + "1" + ct)`; IV = raw 16 bytes of `MD5(ts)`; ciphertext = trimmed hex body |
| `pinHash(pin)` | requires `^\d{4}$`; `md5Hex(pin + "00").uppercased()`. `"1234"` → `3FA6E1540A9E5B94313C5907267A7331` |
| `normalizePhone(s)` | keep digits, take last 10, require exactly 10, else error *"Use the 10 digit India mobile number"* |
| `deviceId(phone, prefix)` | `seed = sha256Hex("mg-ismart-india:" + normalizedPhone)`; result = `(prefix + seed + "0" × 120).prefix(103)` |

**Swift mapping**

- MD5 → `Insecure.MD5` (CryptoKit). SHA-256 → `SHA256`. HMAC → `HMAC<SHA256>` with
  `SymmetricKey(data: Data(hexKeyString.utf8))`. **The HMAC key is the ASCII hex string, not the decoded bytes.**
- AES-CBC is not in CryptoKit → `CCCrypt(kCCDecrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, …)`.
- **Device-id prefix on iOS:** `volta-ios-` (decision D3). Android uses `volta-android-`; the test vectors use
  `haos-mg-ismart-india-`. The prefix is a parameter so the vectors still apply.

---

## 2.3 PER bit codec (`BitWriter` / `BitReader` / `FixedBits`)

Unaligned PER, MSB-first, no extension markers. Hand-written (~150 lines); **do not** pull in an ASN.1 library.

| Type | Encoding |
|---|---|
| Constrained INTEGER(lb…ub) | `value − lb` in `bitsFor(ub − lb + 1)` bits, where `bitsFor(n) = 64 − (n − 1).leadingZeroBitCount`; a range of 1 → 0 bits |
| BOOLEAN | 1 bit |
| IA5String fixed(n) | 7 bits per char |
| IA5String ranged(lo…hi) | length as constrained int, then 7 bits per char |
| NumericString | 4 bits per char: space = 0, digit d = d + 1 |
| OCTET STRING fixed | 8 bits per byte |
| OCTET STRING ranged | constrained length, then bytes |
| Final byte | zero-padded |

`FixedBits` sets and reads raw bit fields at arbitrary offsets (used by the login template).

The widest field is 48 bits, so use `UInt64` throughout. Kotlin's `ushr` becomes the unsigned `>>` on `UInt64`. Hex
framing uses `%04X`, which is **uppercase**.

---

## 2.4 TAP v2.1 frame (status, charge, control)

**Request**

```
payload = [0x21, dLen = dispatcher.count + 3, 0x00] + [0x00 × 16] + dispatcher + app      // dLen ≤ 255
string  = "1" + String(format: "%04X", payload.count + 3) + HEX(payload)
```

**Response**
- `raw[0] == "1"`; `bytes = hex(raw[5...])`, at least 19 bytes.
- `data[0] == 33`.
- `dispatcher = data[19 ..< 16 + dLen]`. Encoding must be 0 and app protocol must be 513.
- If `result ∉ {0, 4, 6}` → no app payload. Otherwise the app payload is the next `appDataLength` bytes.

**Dispatcher v2.1.** A 14-bit presence bitmap (uid, token, vin, eventId, ulCtr, dlCtr, ackCtr, ackRequired,
appDataLength, appDataEncoding, appProtocolVersion, testFlag, result, errorMessage), then these fields in order:

| Field | Encoding |
|---|---|
| uid | IA5 fixed 50 |
| token | IA5 fixed 40 |
| applicationId | IA5 fixed 3 (mandatory) |
| vin | IA5 fixed 17 |
| messageId | int 0…255 (mandatory) |
| eventCreationTime | int 0…2³¹−1 (mandatory) |
| eventId | int 0…2³¹−1 |
| ulCtr, dlCtr, ackCtr | int 0…65535 each |
| ackRequired | bool |
| appDataLength | int 0…65535 |
| appDataEncoding | int 0…2 (0 = PER unaligned) |
| appProtocolVersion | int 0…65535 |
| testFlag | int 1…3 |
| result | int 0…65535 |
| errorMessage | octets 1…1024 |

**Request values:** eventId = cursor; counters 0; ackRequired false; appDataLength = app.count; encoding 0;
protocol **513**; testFlag **2**; result 0. `errorText()` decodes UTF-8, strips control characters, trims and caps at
200 characters.

| Message | applicationId | messageId | App payload |
|---|---|---|---|
| Status | `"511"` | 1 | `INTEGER(0..255) = 2` → one byte `0x02` |
| Charge | `"511"` | 8 | empty |
| Control | `"510"` | — | OTARVCReq (below) |
| PIN check | `"313"` | 1 | v1.1 frame (§2.5) |

**OTARVCReq:** `bit(params non-empty)` + 1 octet `type`. If there are params: count as int 1…10, then for each param
an id (int 0…65535) and its value (octets 1…255; always one byte here).

---

## 2.5 TAP v1.1 frame (login, PIN)

**Dispatcher v1.1.** A 16-bit bitmap (uid, token, vin, eventId, messageCounter, ackRequired, stateless, crqm,
basicPosition, networkInfo, simInfo, hmiLanguage, appDataEncoding, testFlag, result, errorMessage), then:
uid IA5(50), token IA5(40), appId IA5(3), vin IA5(17), eventCreationTime 0…2³²−1, eventId 0…2⁴⁸−1,
messageId 0…255, counter 2 × 0…255, ackRequired/stateless/crqm bools, basicPosition (lat ±90e6, lon ±180e6),
networkInfo (4 × numeric(3) + int 0…99), simInfo numeric(19), hmiLanguage 0…4, iccId numeric(20) (mandatory),
appDataLength 0…2³²−1, encoding 0…2, proto 0…65535, testFlag 1…3, result 0…65535, errorMessage octets 1…1024.

### PIN request
- App payload: `IA5Fixed(pinHash, 32)`.
- Dispatcher: uid, token, appId `"313"`, vin, eventCreationTime = now (s), messageId 1, counter (1, 0),
  simInfo `"1234567890987654321"`, iccId `"12345678901234567890"`, appDataLength, encoding 0, proto 513, testFlag 2.
- `payload = [0x11, 0x00, dLenLE16(body.count + 4)] + body + app`. The dispatcher length is little-endian in bytes 2…3.
- `string = String(format: "%04X", payload.count * 2 + 5) + "1" + HEX(payload)`. The prefix is the **total character
  length**, unlike v2.1.

### PIN response
- Strip the 5-character prefix when `raw[4] == "1"`.
- Byte 0 must be 17; `dLen` (LE16 in bytes 2…3) must be in 5…size; appId must be `"313"`.
- `result`: 0 = OK, 2 = session invalid, anything else = wrong PIN.

### Login frame
Template constant (86 bytes, copy verbatim):

```
11005600882c60c183060c183060c183060c183060c183060c183060c183060c183060c183
060c183060c183060c183060c1ab06200000000020200468acf134468acf1342468acf134
2468acf1342000000000100a0
```

**Build**
1. `dispatcher = template bytes`.
2. Write `normalizePhone(phone)` left-padded with `"0"` to 50 characters as **7-bit chars at bit offset 48**.
3. Write `nowSeconds` as 32 bits at **bit offset 419**.
4. `app = bit(1) + IA5Ranged(password.prefix(16), 6…30) + IA5Ranged(deviceId, 1…200)`. `PASSWORD_MAX_LEN = 16`,
   because MG truncates longer passwords.
5. Bytes `n−7 … n−4` = big-endian UInt32 of `app.count * 2`; the last three bytes = `01 00 A0`.
6. `raw = "1" + HEX(dispatcher + app)`; output = `String(format: "%04X", raw.count + 4) + raw`.

**Decode**
- `raw[4] == "1"`; `payload = hex(raw[5...])`; `dLen` = LE16 at bytes 2…3.
- Decode `dispatcherV11(payload[4 ..< dLen])`. A non-zero result → `.rejected(errorMessage ?? "result N")`.
- If the dispatcher is under 50 bytes or the app is under `6 + 40·7·2` bits →
  `.rejected("Login rejected (check phone/password, or the account may not be allowed to use this app)")`.
- `uid = read7bit(dispatcher, bitOffset: 300, count: 14)` left-padded with `"0"` to 50.
- App: skip 6 bits, then `token = IA5Fixed(40)` and `refresh = IA5Fixed(40)`. They must be equal, otherwise it is a
  format error.

**Passwords:** IA5 is 7-bit ASCII. The sign-in screen must reject non-ASCII passwords with a clear message rather
than sending a corrupted frame (Android silently truncates).

---

## 2.6 Client behaviour (`ISmartClient` actor)

### Serialisation
One client and one session. **All network operations are strictly serialised.** Swift actors are re-entrant
across `await`, so the actor must guard its operations with an async FIFO lock (e.g. an `AsyncSemaphore(1)`); actor
isolation alone is not enough.

### Session
- `Session(uid, token)` persists in the Keychain (§2.10).
- **Lazy login:** log in only when there is no session or the server reports it invalid. Never log in on a timer.
- `signIn()` is the explicit login (first sign-in, Reconnect) and clears the login-rate history.
- `signOut()` clears the session and VIN locally. **It makes no network call.**

### Login rate limit and retries
- **Max 3 logins per sliding hour.** Exceeding it → `.throttled(retryAt: oldest + 3600 s)`;
  `nextLoginAllowedAt()` exposes that time.
- **iOS addition:** the login-timestamp history is persisted in the shared App Group container, because the app,
  widget and intents run in **separate processes** and must share the limit (Android keeps it in memory).
- Up to **3 attempts, 1.5 s apart, only for transport or format errors.**
- A server rejection is thrown immediately and **never retried**, because each POST counts toward MG's daily limit.
  - A rejection matching `/multi[\s-]?factor|\bmfa\b/i` → `.mfaRequired`; otherwise `.loginRejected(message)`.

### Session invalid
- **Gateway:** `code == 7`, or a non-zero code whose message matches (case-insensitive) one of:
  - "login" and "invalid"
  - "login again"
  - "token" and ("invalid" or "expired")
- **TAP:** `result == 2`.
- Handling: clear the session, log in **once** and retry. A second failure → *"MG session stays invalid after login"*.

### Vehicle list
Lenient JSON parsing:
- The array may be top-level, under `list`, `vehicleList`, `vehicles`, `vinList` or `result`, or recursively under
  `data`.
- The VIN key may be `vin`, `VIN`, `vinNo` or `vehicleVin`.
- Other fields: `series`, `modelName`, `colorName`, `isSubaccount`.
- The active VIN is the first vehicle, unless the current one is still present.

### Status and charge read — `read(includeCharge:)`
1. Load vehicles if there is no VIN.
2. Poll the **status** frame. No app payload → *"The car did not answer (it may be in a weak signal area)"*.
3. Optionally poll the **charge** frame. Result 5, framing errors and server results all give `nil` charge data; the
   status alone is still returned.

**Poll loop:** up to 2 login rounds × **10 attempts, 1.5 s apart**.
- eventId starts at 0, then follows `dispatcher.eventId` (the async cursor).
- A VIN mismatch throws.

| Result | Handling |
|---|---|
| 2 | Session invalid: re-login and restart once |
| 0, 4, 6 | OK or pending (4 = pending, car waking) |
| "unavailable" set | Return `nil` |
| other | `.serverResult(label, result, text)` |

### Commands — `command(_:pinHash:)`
1. **verifyPin:** v1.1 PIN frame to `ota.mp`.
   - 0 → OK.
   - 2 → re-login, retry once.
   - Anything else → `.wrongPin`. **Never retried.**
2. **sendCommand:** control frame to `ota.mpv21`, up to **15 attempts, 2 s apart**.
   - A transport failure or unreadable response → `.commandIndeterminate`. **Commands are never replayed.**
   - A result outside {0, 4, 6} → indeterminate.
   - App payload: `reqType` must equal the command type; `reqStatus` 2 = done, 1 = in progress, other → error
     *"<label> failed (status S, reason F)"*.
   - A missing next eventId → indeterminate.
   - After 15 attempts → *"<label> did not complete"*.
3. **Fallback verification** after "did not complete", for Lock/Unlock (checks `locked`) and Windows open/close
   (checks both front windows; `nil` counts as a match):
   - Do a fresh `read(includeCharge: false)`.
   - If `statusTime > startedAt` and the state matches → success.

`checkPin(pinHash)` runs `verifyPin` only; nothing is sent to the car.

### Remote commands
Command type and params are `(id → byte)`.

| Command | Label | Type | Params |
|---|---|---|---|
| lock | Lock | 1 | — |
| unlock | Unlock | 2 | 4→0, 5→0, 6→0, 7→3, 255→0 |
| climateOn | AC on | 6 | 19→3, 20→3, 255→0 |
| climateOff | AC off | 6 | 19→0, 20→0, 255→0 |
| findMyCar | Find my car | 0 | 1→1, 2→1, 3→1, 255→0 |
| openBoot | Open boot | 2 | 4→0, 5→0, 6→0, 7→2, 255→0 *(defined; not exposed in the Android UI; v1 does not expose it)* |
| windowsOpen | Open windows | 3 | 8→0, 9→1, 10→1, 11→0, 12→0, 13→3 |
| windowsClose | Close windows | 3 | same, with 13→0 |

---

## 2.7 Status decoding

### Status app payload
`bit hasExt`, `statusTime` (0…2³¹−1, epoch s), `Position`, `BasicStatus`, then if `hasExt` the alerts: count
0…64, then (code 0…255, value 0…255) pairs.

**Position**

| Field | Range | Unit |
|---|---|---|
| lat | ±90 000 000 | µdeg |
| lon | ±180 000 000 | µdeg |
| altitude | −100…8900 | m |
| heading | 0…359 | deg |
| speed | −1000…4500 | 0.1 km/h |
| hdop | 0…1000 | |
| satellites | 0…16 | |
| time | 0…2³¹−1 | |
| gpsStatus | 0…3 | ≥ 2 = fix |

**BasicStatus (RvsBasicStatus513).** A 15-bit optional bitmap, then in order:
1. Doors: driver, passenger, rearLeft, rearRight; boot, bonnet, locked (bools).
2. Windows: driver, passenger, RL, RR, sunroof (optional bools, bitmap bits 0–4).
3. Tyres **FR, FL, RR, RL**, tyreMonitor (optional 0…255, bits 5–9). Note the FR-first order.
4. sideLights, dippedBeam, mainBeam (bools).
5. alarm (optional 0…255, bit 10).
6. engineStatus, powerMode (0…255).
7. lastKeySeen, journeyDistance (0…65535).
8. journeyId (0…2³¹−1).
9. interiorTemp, exteriorTemp (−128…127).
10. fuelLevelPrc (0…255).
11. fuelRange (0…65535).
12. remoteClimate (0…255).
13. seatHeat L/R (optional, bits 11–12).
14. canBusActive (bool).
15. lastCanActivity (31 bits).
16. clusterFuelSegment (0…255).
17. mileage (31 bits).
18. batteryVoltage (0…65535).
19. ext1, ext2 (optional 31 bits, bits 13–14).
20. handBrake (bool).

### Scaling to `VehicleSnapshot`
- `socPercent` = fuelLevelPrc if 0…100.
- `rangeKm` = fuelRange / 10; `odometerKm` = mileage / 10.
- Temperatures in °C, kept only within −60…90.
- `auxVolts` = batteryVoltage / 10 (the 12 V battery).
- `climateRunning` = remoteClimate ∈ 2…3; `lightsOn` = any light.
- Position fields only when `gpsStatus ≥ 2`; `speedKmh` = speed / 10 when ≥ 0.
- `activeAlerts` = codes with value ≠ 0.
- **Right-hand drive:** the protocol's "driver" door and window are **front-right**.
- **Stale driver-window quirk:** when the driver window is reported open, but the car is locked and every other door
  and window is closed, force it to closed.
- **Tyres:**
  - Raw values outside 1…255 → `nil`.
  - If every present value is ≤ 99 → bar scale `raw × 0.04 × 14.5038` psi (SAIC / ZS EV). Otherwise psi scale
    `raw × 0.2` (Windsor).
  - Round to 0.1. All four wheels must be present, or tyres are `nil`.
  - Examples: 169 → 33.8 psi; 70 → 40.6 psi.

### Charge app payload
Time, Position (discarded), a 22-bit bitmap, then: realtimePower(16), powerLevelPrc?(16), charging(bool),
gunConnected(bool), fuelRange(16), chargingType(8), timeLevelPrc?(16), start?(31), end?(31), current(16),
voltage(16), pileId?(IA5 0…64), pileSupplier?(IA5 0…64), workingCurrent?, workingVoltage?, mileageSinceCharge?,
powerUsageSinceCharge?, mileageOfDay?, powerUsageOfDay?, staticConsumption? (each 16), phase?(8), duration?(31),
lastChargeEndingPower?(16), totalCapacity?(16), fotaLowestVoltage?(8), mileage(31), extendedData1–4 (ignored).

**Validation:** any length is accepted (Windsor 63 bytes; others longer). Requires `statusTime ≥ 1 577 836 800`
(2020-01-01) and `powerLevel ≤ 1000`.

| Output | Formula |
|---|---|
| socPercent | powerLevel / 10 |
| rangeKm | fuelRange / 10 |
| batteryEnergyKwh | realtimePower / 10 |
| voltageV | voltage × 0.25 |
| currentA | `1000 − current × 0.05` (raw 20000 = 0 A) |
| minutesRemaining | timeLevelPrc; `0xFFFF` → nil |
| odometerKm | mileage / 10 |
| since-charge, today | km and kWh = value / 10 |
| powerKw | V × A / 1000 while charging, else 0 |

---

## 2.8 Mapping to the domain `VehicleStatus`

- **SoC:** the charge-frame SoC if present. Otherwise the status `fuelLevelPrc` **only if > 0**, because non-Windsor
  cars report 0, meaning "not reported".
- **Pack energy** is kept only when `model.reportsPackEnergy` (Windsor only).
- Every field is `Timed<T>(value, at)`.
- **Speed** is forced to 0 unless the car is on.
- **Windows** are `nil` if all are `nil`.
- `warningCodes` = active alerts; `lockChangedAt` updates when the lock state flips.
- **`ignitionChangedAt`:**
  - The time of the on/off flip.
  - If the car was parked in both reads but the odometer moved ≥ 0.1 km (an unseen drive), use the GPS fix time when
    it lies in `(prevAt, at]`, else `at`.
- **Merge with the previous reading:**
  - A read without a charge frame keeps the previous charge fields.
  - A missing SoC keeps the previous SoC.
- **Cache:** persist the last status as JSON in the App Group container (`last_status.json`), for instant cold start
  and for widgets.

### `isDriving`
```swift
if powerMode == 0 && engineStatus == 0 { return false }
let still = (speedKmh ?? 0) < 3
if still && climateRunning { return false }
if still && handBrakeOn == true { return false }
return true
```
The handbrake alone is not trusted: a Windsor reported the brake off while parked with the AC on.

### Warning codes
- Only code **4** (low tyre pressure) is known. Other codes are shown as "Car codes", only while parked.
- Dashboard alerts:
  - 12 V < 11.8 V → "Weak 12 V".
  - Headlights on while parked.
  - `TyrePressures.lowPsi = 28`.

### Car identity (`CarModel`)
Case-insensitive regexes, tried against `"<modelName> <series>"`:

| Model | Pattern | Pack kWh | Reports pack energy |
|---|---|---|---|
| Windsor | `windsor\|\bEQ100\b` | learned (default 37.1 usable) | **yes** |
| Comet EV | comet, EC32, E230, excite/exclusive FC, leading play/plush/pace | 17.3 | no |
| ZS EV | `^(?!.*astor).*(\bzs\b\|\bexcite\s*pro\b\|\bexclusive\s*(plus\|\+))` | 50.3 | no |
| M9 | `\bm9\b` | 90.0 | no |
| Cyberster | `cyberster` | 77.0 | no |
| Hector Tomahawk EV | `tomahawk` | user-set | no |
| Unknown | — | — | — |

- **Windsor trim fallback** (tried last): `^\s*((exclusive|essence)\s*pro|essence)\b`.
- **Display name:**
  - A Windsor whose text matches `\bpro\b` → "Windsor Pro".
  - Otherwise the model label, else MG's raw name minus any "MG " prefix.
  - Unknown → "Your MG".
- **`usePackOf(model)`** writes `packKwh` into the vehicle profile when the stored capacity is still the default, or
  is more than 1.1 × the pack size.
- If the saved model is Unknown, the next refresh re-queries the vehicle list once.
- Result **15016** ("Vehicle is not online") is surfaced as a server result with a friendly message.

---

## 2.9 Errors

### Client errors

```swift
enum ISmartError: Error {
    case loginRejected(String)
    case mfaRequired
    case signedOut                       // session lost / another app signed in
    case throttled(retryAt: Date)        // a kind of signedOut
    case commandIndeterminate(label: String)
    case wrongPin
    case serverResult(label: String, result: Int, message: String?)
    case notOwner                        // reserved; Android never throws it
    case transport(URLError)
    case format(String)
    case server(String)
}
```

`serverResult.userMessage`:
- With a server message: *"MG: <msg> (code N)"*.
- Without: *"MG's server couldn't get the car's <label> (code N). Try again in a minute."*

### `SignInError` (domain) and user copy

| Case | Title | Body |
|---|---|---|
| rejected(msg) | MG rejected the sign-in | MG's own text |
| throttled(at) | Too many sign-ins this hour | "To protect your account, Volta waits until <time> before trying again." |
| mfaRequired | Multi-factor login is on | "MG wants an SMS code for this account, and Volta can't receive it yet. In the MG app, turn off multi-factor login in the security settings, then sign in here again." |
| notOwner | This is a shared account | "Battery and charging data only reach the owner's account. Sign in with the number the car is registered to." |
| offline | Can't reach MG | "Check your connection and try again." |
| other(msg) | Sign-in didn't work | msg |

**Mapping order:**
1. mfa
2. rejected
3. throttled
4. notOwner
5. transport (also when wrapped) → offline
6. other ISmart errors → other
7. an invalid phone → other("Check the mobile number")

### Link state

`enum LinkState { case signedOut, connected(phone, refreshing, error?), needsReconnect(phone, error?) }`

- A lost session still counts as signed in; the UI shows a **Connection lost** screen with a one-tap **Reconnect**.
- **`reconnect()`:**
  - A rejection signs out but keeps cached readings; the sign-in screen pre-fills the rejection.
  - Other errors stay in `needsReconnect`.
- **Sign-in sequence:**
  1. Write the credentials.
  2. Log in. On failure, wipe the credentials and the session.
  3. Load the vehicle list and save the identity.
  4. Set `.connected(refreshing: true)`.
  5. `firstRead()`: up to 6 refreshes, 5 s apart, errors hidden until the last.

### Command UX states
`CommandState`: idle, running, done, failed(message, uncertain).
- Indeterminate → *"<label> was sent but the car didn't confirm. Check the status before trying again."*
  (`uncertain = true`). **Never auto-resend.**
- No PIN saved → present the control-PIN sheet, then continue with the command.
- After any command, refresh without the charge frame.
- **Only one command runs at a time.** Lock, Unlock and the window commands are disabled while the car is driving.

---

## 2.10 Credentials and storage

**Keychain**
- All items `kSecClassGenericPassword`, service `org.volta.secure`, accessible
  `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (not backed up, not migrated).
- The app's default access group only. The widget extension never reads the Keychain, and App Intents run in the
  app process, so no Keychain sharing entitlement is needed. That entitlement is not available with free signing
  anyway (D12).

| Account | Contents |
|---|---|
| `mg.phone` | normalized 10-digit phone |
| `mg.password` | password (needed for silent re-login) |
| `mg.uid`, `mg.token` | session |
| `mg.pin_hash` | control PIN hash (never the PIN) |
| `mg.pin_skipped` | `"1"` if the PIN step was skipped |
| `google.maps_key` | user's Google key |

- **Sign-out** deletes all `mg.*` items and **keeps** `google.maps_key`.
- **Keychain items survive app deletion on iOS.** On first launch after install (a missing `installMarker` in
  UserDefaults), wipe all Volta Keychain items. This preserves the Android promise that *"uninstalling deletes
  everything"*.

**Control PIN**
- Save: validate `^\d{4}$` → `client.checkPin(hash)` (a real MG verify, no car action) → store the hash.
- Errors:
  - wrongPin → `.wrong`
  - transport → `.offline`
  - signedOut → *"Volta is signed out of MG. Reconnect, then try again."*
  - else → `.other(msg)`

**Biometric gate** for every command:
- `LAContext.evaluatePolicy(.deviceOwnerAuthentication)` (biometrics with passcode fallback).
- Reason string: *"Confirm: <what>. Sends the command to your car."*
- Requires `NSFaceIDUsageDescription`.

---

## 2.11 Golden vectors and tests

Copy `core/ismart/src/test/resources/ismart_vectors.json` into `Packages/VoltaKit/Tests/VoltaISmartTests/Resources/`.
It is a flat JSON object:

| Group | Keys |
|---|---|
| Inputs | `time`, `uid`, `token`, `vin` |
| Expected requests (hex) | `statusRequest` (eventId 7), `chargeRequest`, `lockRequest`, `unlockRequest` (eventId 99), `climateOnRequest`, `pinRequest`, `loginBody` (phone 9876543210, password "secret-pass") |
| Derived values | `pinHash`, `deviceId` (prefix `haos-mg-ismart-india-`) |
| Signatures | `tapSignature`, `gatewaySignature` (path `/vehicle/userVinList`) |
| Gateway decryption | `gateway { timestamp, plain, cipher }` |
| Responses to decode | `statusResponse`, `statusResponseApp`, `pendingResponse` (result 4, eventId 777), `sessionInvalidResponse` (result 2), `chargeResponse`, `controlDoneResponse`, `pinOkResponse` |
| Expected decodes | `statusExpect` (soc 59, mileage 197638, locked, tyreFL 167, battery 125, journeyId 3174, 64 alerts), `chargeExpect`, `chargeAppLen` 63 |

Test suites to port (Swift Testing):

| Kotlin test | Swift suite | Covers |
|---|---|---|
| `GoldenVectorTest` | `GoldenVectorTests` | byte-exact frames, signatures, decrypt, decode |
| `ClientFlowTest` | `ClientFlowTests` | poll → status → charge; PIN → pending → done; 3 logins then throttled; no credentials. Uses a `URLProtocol` stub |
| `OtherModelsTest` | `OtherModelsTests` | longer charge frame, junk input, 15016 |
| `CarDifferencesTest` | `CarDifferencesTests` | tyre scales, MFA regex |
| `SessionInvalidTest` | `SessionInvalidTests` | gateway code 7 / message matching; TAP result 2 |
| `CarIdentityTest`, `IsDrivingTest`, `SignInErrorMappingTest` | same names | identity regexes, isDriving, error mapping |

**Acceptance:** all golden vectors pass before any UI work depends on the client (milestone M1 in
[10-roadmap.md](10-roadmap.md)).
