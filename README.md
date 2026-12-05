# Volta for iOS

An iPhone app for MG electric cars in India: your car's battery, range, charging, locks, doors, windows and tyres
on your phone. It is a Swift port of [volta-android](https://github.com/irshadm/volta-android).

Volta talks to MG's i-SMART service with your own owner account. There is no Volta server and no analytics: your
login stays on your phone.

> Volta is an independent project. It is not made by, endorsed by or affiliated with MG Motor India or SAIC.
> "MG" and "i-SMART" are their trademarks, used here only to say what the app works with.

## Status: 0.1.0, first version

- Sign in to MG i-SMART: session reuse, reconnect, the 3-logins-per-hour guard, no retry of rejected passwords
- Dashboard: battery, range, charging, locks, doors, windows, lights, tyres, 12 V battery, cabin and outside
  temperature, plus alerts for things that need a look
- Read-only: lock, unlock and AC come in the next version

The full plan is in [specification/](specification/README.md).

## Install

Volta isn't on the App Store. Download `Volta.ipa` from
[Releases](https://github.com/iharshadec/volta-ios/releases) and install it with AltStore or Sideloadly and a free
Apple ID. See [docs/INSTALL.md](docs/INSTALL.md).

## Build

GitHub Actions builds everything: every push runs the protocol tests and produces an unsigned `Volta.ipa`, and a
`v*` tag publishes a release. No Mac, no secrets and no paid Apple account are needed.

To build locally on a Mac: `brew install xcodegen && xcodegen generate && open Volta.xcodeproj`.

## Thanks

The connection to the car is a Swift port of volta-android's Kotlin client, itself a port of
[mg-ismart-india-client](https://github.com/john-lazarus/mg-ismart-india-client) by **John Lazarus**. See
[NOTICE.md](NOTICE.md).

## Licence

[Apache License 2.0](LICENSE), the same as volta-android.
