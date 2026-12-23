# OditBridge

A macOS companion app for [odit.et](https://odit.et/) (the Ethiopian
bank-SMS finance tracker). Reads bank SMS from `~/Library/Messages/chat.db`
on Macs that have iPhone SMS forwarding enabled, uploads them to your odit
server, and shows the parsed transactions, daily charts, and an activity
heatmap.

It talks to the Odit server: the live one in a Release build, staging in a
Debug build, or the address saved in its settings.

## Requirements

- macOS 14+
- iPhone signed in to the same iCloud account, with **Text Message Forwarding** enabled
  (iPhone → Settings → Messages → Text Message Forwarding → toggle your Mac on).
  This is what populates `~/Library/Messages/chat.db` on your Mac.
- **SMS must be stored unencrypted in iCloud.** If you have iCloud's
  [Advanced Data Protection](https://support.apple.com/en-us/HT212520) enabled,
  Messages in iCloud is end-to-end encrypted in a way that can leave `chat.db`
  empty or with unreadable bodies on the Mac side. If OditBridge shows zero
  staged messages after Load even though your iPhone has plenty, either disable
  ADP for the account or accept that only newly-forwarded messages (post-setup)
  will land in `chat.db`.

## Build

You need Xcode 15+ and [xcodegen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`).

```
xcodegen generate
open OditBridge.xcodeproj
```

The engine (reading Messages, choosing texts, uploading, sign-in, totals) is
its own package without any views, `BridgeCore`, so its tests run on their own:

```
swift test --package-path BridgeCore --scratch-path build/core
```

To see the app without anyone's texts or a server, run it on invented ones.
The states it can start in are listed in `OditBridge/Demo.swift`:

```
tools/run-demo.sh new light
```

Press `⌘B` to build. By default the project signs **ad-hoc** (no developer
team needed) — that's enough for Xcode runs but the resulting `.app` will
trip Gatekeeper if you copy it elsewhere.

### Signing with your own developer cert

Create `Configs/Local.xcconfig` (gitignored) with your values:

```
CODE_SIGN_IDENTITY = Apple Development: Your Name (XXXXXXXXXX)
DEVELOPMENT_TEAM = XXXXXXXXXX
```

Re-run `xcodegen generate` and you'll get proper signing. The same cert
across rebuilds means Full Disk Access grants persist between builds.

### Install to `/Applications` for local testing

To iterate with Full Disk Access on `/Applications/OditBridge.app`:

```
tools/install-local.sh
```

Builds Debug, verifies the signature on the build output, then `ditto`s the
bundle to `/Applications/OditBridge.app` and re-verifies. Re-run after any
code change.

This used to live as a post-build script in `project.yml` but Xcode's late
build phases (specifically `RegisterWithLaunchServices`) intermittently
strip the embedded signature off the installed copy on macOS 14+, leaving
you with an unlaunchable bundle. Doing the install as a separate step
sidesteps the issue.

## Install (pre-built)

1. Drag `OditBridge.app` to `/Applications/` and open it.
2. System Settings → Privacy & Security → **Full Disk Access** → turn on
   OditBridge, then open the app again.
3. Sign in with the account you use on your phone. That links this Mac to it.
4. Look over the new texts, then Upload. Nothing uploads before that.

## Releasing

`tools/notarize.sh` builds the Release app, signs it with the **Developer ID
Application** certificate of Brica Studio LLC (NQMUAFCUN5), has Apple notarize
it, and leaves the finished app in
`dist/<version>/`. It publishes nothing. Apple gets it
through the account Xcode is signed in to, so there is no password to store.

`tools/release.sh` does that, then packs the app into a DMG, notarizes that too
and publishes it as a GitHub release. The version comes from
`MARKETING_VERSION` in `project.yml`. A DMG can't go through Xcode, so this one
needs a login saved once, and `gh auth login` with an account that can write
this repo:

```
xcrun notarytool store-credentials brica-notary --apple-id <email> --team-id NQMUAFCUN5
```

Versions up to 0.2.0 were signed by Novarch LLC. macOS ties Full Disk Access to
the signer, so everyone who updates from one of those has to turn it on again.

## Bundle ID

`com.robi.OditBridge`. Change in `project.yml` if you want a separate
identity; remember that Full Disk Access keys grants by bundle ID + code
signature, so changing the ID is the same as installing a fresh app from
TCC's perspective.

## License

MIT. See `LICENSE`.
