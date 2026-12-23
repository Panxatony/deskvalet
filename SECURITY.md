# Security policy

Only the latest release receives fixes.

Please report vulnerabilities privately through **Security > Report a vulnerability** in this
repository, not in a public issue. This is a spare-time project, so there is no guaranteed response time.

## What Deskvalet does with sensitive data

- SMB passwords are stored only in the macOS keychain. They are never logged.
- Deskvalet connects only to the servers you configure. It has no telemetry and no update check.
- The log at `~/Library/Logs/Deskvalet.log` contains share names, server addresses, workplace names and app names.
  Check it before you share it.

## Known limitation

Deskvalet tries to connect configured shares on every network. On an untrusted network, another device
could have the same address as your server.

## Verifying a download

Releases are signed with a Developer ID and notarized by Apple:

```bash
spctl --assess --type execute --verbose=2 "/Applications/Deskvalet.app"
```

The result must be `accepted` with `source=Notarized Developer ID`.
