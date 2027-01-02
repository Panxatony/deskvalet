# Working on Deskvalet

A macOS menu bar app that mounts SMB shares after login, checks that they are writable, and opens
selected apps only when a known dock or display is connected. See [README.md](README.md) for the user's view.

## Commands

| Task | Command |
|---|---|
| Run all tests | `swift test` |
| Test against a real server (made-up user, expects a rejected login) | `DESKVALET_TEST_HOST=nas.local swift test` |
| Release build | `swift build -c release --arch arm64 --product Deskvalet` |
| Signed app and DMG in `dist/` | `./scripts/build.sh` |
| The same, notarized | `NOTARY_PROFILE=<profile> ./scripts/build.sh` |

`build.sh` stops if a volume named "Deskvalet" is mounted. Ask the user to eject it, do not eject it yourself.

## Layout

- `Sources/ButlerKit`: scheduling, retries, status, localization and the update check. Knows nothing about SMB or docks.
- `Sources/HomeNetwork`: home Wi-Fi and VPN detection, and the rule that decides whether a share may connect.
  `ConnectRule.access` and `AwayTracker` are pure and testable without a network.
- `Sources/SMBMount`: mounting, write probe, share listing, server discovery.
- `Sources/Workplace`: device detection and the logic for opening and quitting apps.
  `WorkplaceEngine` and `Countdown` are pure and take the time as a parameter, so they are testable without hardware.
- `Sources/Deskvalet`: the app itself (menu, settings, keychain, windows).
- `Tests/DeskvaletTests`: tests for the three libraries.

A new feature is a `ButlerModule`, registered in `Butler.init`. Recurring checks are `ButlerJob`s run by `JobRunner`.

## Rules

- **Never launch the app or control the user's Mac without asking.** Starting the binary without a known
  option opens a second menu bar icon. Safe options: `--check`, `--servers`, `--shares`, `--devices`, `--network`, `--update`.
  Only run them after a successful build: an older binary ignores unknown options and starts the app.
  `--check` really mounts the configured shares.
- Every user-visible text goes through `tr("Deutsch", "English")`. A test catches German text outside `tr`.
- Never log passwords or pass them as process arguments. `PasswordPrompt` types them into a pseudo-terminal.
- `JobOnHold` means a precondition is missing. It is not a fault: no red bell, no notification. The network rule is checked
  before the keychain and the server are touched.
- The update check only shows a notice. It uses nothing from the answer except the version number, stays silent on errors
  and never changes the bell.
- Never force-quit apps and never unmount shares by force.
- Never delete a user's file. The write probe removes only the file it created itself.
- Stored settings must stay readable: new fields in saved types need a default when decoding, plus a test.
  Load lists with `StoredList`, so one unreadable entry does not discard the others.
- The app was called "Mr Butler" up to 1.2.1. The bundle identifier `de.vonhof-hunold.MrButler` and the keychain service
  `Mr Butler SMB` keep the old name on purpose: changing them loses settings, passwords and macOS permissions.
- Bonjour types in `FoundServer.types` must match `NSBonjourServices` in `Resources/Info.plist`. A test checks this.
- No third-party dependencies. Apple Silicon only, macOS 15 or later, Swift 6 language mode.
- Code comments are in German, documentation for GitHub is in English.
- No personal data in the repository: no real server names, addresses, serial numbers or user names.

## Pitfalls

- `smbutil` must run under `/usr/bin/script`. Started directly with `posix_spawn` on a pseudo-terminal, it reports
  a failed login without ever asking for the password.
- `smbutil` does not ask for a password if the account already has a session with that server, so such a run does not test the login.
- `smbutil` logs in to a Mac with NTLM, which Macs reject unless Windows file sharing is on for the account. Finder and NetFS
  use Apple's local Kerberos instead. So listing shares can fail with the correct password while mounting still works.
- macOS hides the ARP table and the Wi-Fi name from apps. The `NetworkSignature` in the dynamic store is readable without permission.
- Ejecting an SMB share whose server is gone succeeds, but takes about a minute. Do not treat the wait as a failure.
- One VPN app can offer several tunnels with the same identifier. A `VPNChoice` matches by identifier and name.
- `NetFSMountURLCancel` reports success but macOS keeps connecting in the background. Let the attempt finish and clean up afterwards.
- macOS can list a VPN app's tunnel under a different service ID than the configured VPN. Read the tunnel address from
  `SCNetworkConnectionCopyExtendedStatus`, but only after `SCNetworkConnectionGetStatus`: in the other order the status stays
  "disconnected". The extended status can contain the VPN's private key, so never print or log it, and do not run `scutil --nc status`.
- Parallel VPN status queries sometimes report "disconnected". `NetworkScanner` runs them one at a time.
- Two simultaneous mounts from the same server can leave `NetAuthSysAgent` stuck, which then blocks every new SMB mount until it is
  restarted. `MountTurn` connects shares of one server one after the other.
- A VPN app can report "connected" before any data flows. Check that the server answers before using the password.
- Thunderbolt docks are identified by `UID`. Vendor and device IDs can be identical for different brands.
- USB `locationID` changes with the port and must not be part of a device's identity.
- Many USB serial numbers and display serial numbers are placeholders or zero.

## Releases

Built, signed and notarized locally. Signing keys never go to GitHub. Raise `CFBundleShortVersionString` and
`CFBundleVersion` in `Resources/Info.plist`, tag as `v<version>`, and attach the DMG to the GitHub release.
`verify-release.yml` then checks signature, notarization and version of the published file.
