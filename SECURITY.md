# Security Policy

## Reporting vulnerabilities

Do not disclose exploitable vulnerabilities in public issues.

Use [GitHub Private Vulnerability Reporting](https://github.com/mlundev/coreguard/security/advisories/new) to report security vulnerabilities privately.

Never include authentication cookies, wallet credentials,
private keys, seed phrases or unnecessary personal data.

## Security principles

CoreGuard is designed for local, read-only monitoring.

Security-sensitive changes must preserve the application
sandbox, authentication boundaries and local network
communication model.

## Local trust boundary

Only point the RPC port at a trusted Bitcoin Core process. The RPC cookie authorizes requests and is sent using HTTP Basic authentication on loopback. A different process listening on that port could receive it. CoreGuard limits its own calls to five read-only methods. This does not limit the authority of the cookie itself.

Select real cookie files. CoreGuard checks the open file descriptor and rejects final symlinks. The Tor controller verifies the reported cookie path and SAFECOOKIE server proof before sending its own proof. Local history can include node warning text. Inspect any information you intend to share.

## Response

Security reports are handled on a voluntary,
best-effort basis.
