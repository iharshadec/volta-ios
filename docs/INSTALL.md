# Installing Volta on your iPhone

Volta is not on the App Store. You install it yourself with a free Apple ID. It costs nothing, and you don't need a
Mac.

## What you need

- An iPhone on **iOS 17 or later**
- A **Windows PC** (or a Mac) on the same Wi-Fi as the phone
- A free **Apple ID**
- Your MG i-SMART **owner** login, with multi-factor login turned off in the MG app

## 1. Get the app file

Download `Volta.ipa` from the latest release:
https://github.com/iharshadec/volta-ios/releases

Optional: check it against `Volta.ipa.sha256` from the same page. In PowerShell, `Get-FileHash Volta.ipa` must
print the same hash.

## 2. Install it with AltStore (recommended)

AltStore re-signs Volta in the background, so it keeps working past the 7-day limit of a free Apple ID.

1. On the PC, install **iTunes** and **iCloud** from Apple's website, not the Microsoft Store versions.
2. Install **AltServer** from https://altstore.io and start it. It sits in the system tray.
3. Connect the iPhone by USB and tap **Trust** on the phone.
4. AltServer tray icon → **Install AltStore** → your iPhone. Sign in with your Apple ID.
5. On the iPhone, go to **Settings → General → VPN & Device Management**, tap your Apple ID and choose **Trust**.
6. Turn on **Developer Mode**: **Settings → Privacy & Security → Developer Mode**. The phone restarts.
7. Open **AltStore** on the iPhone → **My Apps** → **+** → pick `Volta.ipa`.

**Keeping it working:** leave AltServer running on the PC. With the phone on the same Wi-Fi, AltStore refreshes Volta
every few days. If Volta ever stops opening, open AltStore and tap **Refresh All**.

## Or: install it with Sideloadly

1. Install iTunes and iCloud from Apple's website, then **Sideloadly** from https://sideloadly.io.
2. Connect the iPhone by USB, drag `Volta.ipa` into Sideloadly, enter your Apple ID and press **Start**.
3. Trust your Apple ID and turn on Developer Mode, as in steps 5 and 6 above.

Sideloadly doesn't refresh on its own: install the app again at least every 7 days. Your data is kept.

## Updating

Install the newer `Volta.ipa` over the old one, **with the same tool and the same Apple ID**. Your login and readings
are kept. Using a different Apple ID or tool installs a second, empty copy.

## First run

Sign in with your i-SMART mobile number and password. Signing in here signs the official MG app out, because MG allows
one session. Wrong passwords count against MG's daily limit, so Volta never retries a rejected password.
