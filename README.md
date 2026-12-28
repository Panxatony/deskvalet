<p align="center"><img src="docs/images/icon.png" width="128" alt="Deskvalet app icon: a golden cloche with a bow tie"></p>

<h1 align="center">Deskvalet</h1>

<p align="center">A small macOS menu bar helper that connects your network drives after login, checks that they are
really writable, and opens your desk apps only when you are at your desk.</p>

> [!NOTE]
> **This app exists out of pure egoism.** It was built with [Claude](https://claude.com/claude-code) for exactly two
> people: a friend and me. It does what the two of us need. If it helps you too, great, but there is no roadmap,
> no support promise and no warranty.

![Deskvalet settings with two connected network drives](docs/images/network-drives.png)

## What it does

**Network drives**

- Mounts one or more SMB shares after login and reconnects them after sleep or a network change.
- Proves that each share is writable by writing, reading back and deleting a small hidden file.
- Connects a share only on your home Wi-Fi or through a chosen VPN, if you like. Elsewhere it waits and does not log in.
- Tells you with a notification when a share has a problem, or connects or disconnects after a network change.
- Finds servers on your network and lists their shares, so you do not have to type paths.

**Workplace apps**

- Opens selected apps only when a chosen Thunderbolt dock, USB dock or external display is connected.
- When you unplug, it asks whether to quit those apps, quits them after a countdown of 10 or 30 seconds, or leaves them alone. You choose.
- Apps are never force-quit, so they can still ask about unsaved changes.

![Workplace apps with an office dock](docs/images/workplace-apps.png)

Once a day Deskvalet checks GitHub for a new version and shows it in the menu. It never installs anything by itself, and
you can turn the check off under **General**.

The bell in the menu bar shows the state at a glance:

| Bell | Meaning |
|---|---|
| Green | Everything is fine |
| Yellow with `!` | Something needs a look, for example an app was not found |
| Red with `!` | A share is not connected or not writable |
| Black or white | Nothing set up yet, the first check is running, or shares are waiting for their network |

The app is available in English and German.

## Requirements

- A Mac with Apple silicon
- macOS 15 or later

## Install

1. Download `Deskvalet.dmg` from the [releases page](../../releases).
2. Drag Deskvalet to Applications and open it.
3. Add a share or a workplace in the settings, and turn on **Start at login** under **General**.

The disk image contains a quick guide in English and German.

For workplace apps, remove those apps from the macOS login items and turn off their own "open at login" option.
macOS does not let Deskvalet hold back login items of other apps.

**Server not listed?** Allow Deskvalet under System Settings > Privacy & Security > Local Network, or type the address,
for example `smb://nas.local/Data`.

## Privacy

Passwords are stored only in your keychain. Deskvalet talks only to the servers you configure and, for the daily
update check, to GitHub. It has no telemetry.
More in [SECURITY.md](SECURITY.md).

## Build it yourself

You need Xcode 26 or later. There are no third-party dependencies.

```bash
swift test
```

```bash
SIGN_IDENTITY="Developer ID Application" ./scripts/build.sh
```

The app and the disk image end up in `dist/`. [AGENTS.md](AGENTS.md) explains the architecture and the project rules.

## License

[MIT](LICENSE) © 2026 Lars Vonhof-Hunold
