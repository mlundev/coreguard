# CoreGuard v1.0.2 · Build 18

Published December 17, 2026. [Download CoreGuard v1.0.2 from GitHub](https://github.com/mlundev/coreguard/releases/tag/v1.0.2).

## Monitoring

- Dashboard and settings use Swift Observation. Polling stops when the monitor stops, and changing profiles invalidates outstanding refreshes.
- A manual Tor check queued during a refresh is retained. The app drops stale stream mappings on disconnect and retries subscriptions while monitoring is active.
- Peer attribution matches source and target pairs using counts. Duplicate or ambiguous matches stay unconfirmed.

## Privacy and reliability

- The RPC client disables response caching and validates reply identifiers, result types and error fields. Only a refused IPv4 connection triggers the IPv6 loopback fallback.
- SOCKS and Tor share bounded nonblocking loopback connections. Tor reads buffered replies and checks the advertised SAFECOOKIE method, server proof and response framing.
- Bitcoin and Tor cookies must be ordinary files. If a cookie path ends in a symbolic link, choose the actual file or configure the daemon to use a regular file. Existing bookmarks and profile history keep their storage keys.
- Local builds enable Hardened Runtime even under ad hoc signing. No new sandbox permissions or network services are required.

## Before distribution

Run the complete test suite on a Mac that allows loopback listeners, then run the opt-in isolated Tor test. Check profile switching, persistent folder access, menu bar updates and notification delivery on macOS 14 and the current macOS release. Verify the signed app before distributing it.
