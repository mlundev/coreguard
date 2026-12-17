# Tor setup for CoreGuard

CoreGuard reads Tor status through the local Tor ControlPort. It uses read-only
`GETINFO` commands and `SETEVENTS STREAM`; it does not change Tor's
configuration.

## Configure Tor

In the Tor configuration file (`torrc`), enable a loopback-only ControlPort and
SAFECOOKIE authentication:

```text
ControlPort 127.0.0.1:9051
CookieAuthentication 1
```

If Tor stores its cookie somewhere other than `~/.tor/control_auth_cookie`, add
or retain the appropriate `CookieAuthFile` setting and enter that same path in
CoreGuard's **Settings → Node → Tor integration**. Restart Tor after changing `torrc`.

## Grant persistent cookie access

In CoreGuard, select the cookie file or its containing folder. Folder access is recommended because Tor may replace its authentication cookie when restarting. CoreGuard stores a read-only security-scoped bookmark and resolves the cookie within the selected folder when needed. File-only access may need to be granted again after cookie replacement.

Choose the actual cookie file or its parent folder. A final symlink, a directory in place of the cookie, or a cookie other than 32 bytes fails validation. The SOCKS listener must use a numeric loopback address such as `127.0.0.1:9050` or `[::1]:9050`. User information, paths and query strings are rejected.

Keep the ControlPort bound to loopback. CoreGuard only connects to `127.0.0.1`.
The account running CoreGuard must be able to read the cookie file; avoid making
the cookie world-readable. If Tor runs as another service account, grant only
the minimum read access needed for that account arrangement.

## Read the dashboard status

- **ControlPort unavailable**: check that Tor is running, the configured port
  is correct, and the port listens on `127.0.0.1`.
- **Cookie authentication failed**: check the cookie path, SAFECOOKIE setting,
  file readability, and whether the ControlPort belongs to the expected Tor
  process.
- **SOCKS listener mismatch**: CoreGuard's Bitcoin Core Onion proxy does not
  match a SOCKS listener reported by this Tor instance.
- **Stream data unavailable**: authentication succeeded, but Tor did not return
  the requested listener or stream information.
- **Connected**: CoreGuard can read current stream status. Existing streams may
  still lack source addresses until they reconnect naturally.

## Bootstrap and circuit diagnostics

- **Tor bootstrap**: reports Tor bootstrap progress from 0 to 100 percent when available.
- **Tor circuit**: reports whether Tor has established a circuit.
- Unavailable values indicate that the corresponding diagnostic could not be verified.

These diagnostics use the local ControlPort. CoreGuard does not contact an external IP verification service. Circuit establishment does not guarantee that every Bitcoin peer uses Tor.

The cookie is used in memory to compute SAFECOOKIE authentication responses.
CoreGuard does not display, save, or transmit the cookie.
