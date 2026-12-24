# Security policy

Only the latest release receives fixes.

Please report vulnerabilities privately through **Security > Report a vulnerability** in this
repository, not in a public issue. This is a spare-time project, so there is no guaranteed response time.

## What Deskvalet does with sensitive data

- SMB passwords are stored only in the macOS keychain. They are never logged.
- Deskvalet connects only to the servers you configure and, for the update check, to `api.github.com`. It has no telemetry.
- The update check runs once a day and can be turned off under **General**. It sends no identifier and no version number,
  but GitHub sees your IP address. Deskvalet reads only the version number from the answer, always opens the same
  built-in release page and never downloads or installs anything itself.
- The log at `~/Library/Logs/Deskvalet.log` contains share names, server addresses, workplace names and app names.
  Check it before you share it.

## Known limitations

- By default, Deskvalet tries to connect configured shares on every network. On an untrusted network, another
  device could have the same address as your server. Set **Connect** to "Only on home Wi-Fi" or "On home Wi-Fi or VPN"
  to prevent this.
- The home Wi-Fi is recognized by the router's address and hardware address. This prevents mix-ups, but it does not
  prove identity: a hardware address can be forged.

## Verifying a download

Releases are signed with a Developer ID and notarized by Apple:

```bash
spctl --assess --type execute --verbose=2 "/Applications/Deskvalet.app"
```

The result must be `accepted` with `source=Notarized Developer ID`.
