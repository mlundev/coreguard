<p align="center"><img src="https://mlundev.github.io/coreguard-website/assets/images/coreguard-brand.png" width="96" alt="CoreGuard logo"></p>

# CoreGuard

**Your node. Your network. Your control.**

Native, free and open-source Bitcoin Core and Tor monitoring for macOS. Local, read-only monitoring without advertising, subscriptions or telemetry.

[![macOS checks](https://github.com/mlundev/coreguard/actions/workflows/macos.yml/badge.svg?branch=main)](https://github.com/mlundev/coreguard/actions/workflows/macos.yml) · [MIT License](LICENSE) · [v1.0.1](https://github.com/mlundev/coreguard/releases/tag/v1.0.1) · macOS 14+ · Apple Silicon

[Download](https://github.com/mlundev/coreguard/releases/tag/v1.0.1) · [Website](https://mlundev.github.io/coreguard-website/) · [Getting started](https://mlundev.github.io/coreguard-website/getting-started.html) · [Support](https://mlundev.github.io/coreguard-website/support.html)

<p align="center"><img src="https://mlundev.github.io/coreguard-website/assets/images/screenshots/01-dashboard.png" width="720" alt="CoreGuard dashboard showing Bitcoin Core node status"></p>

## Features

- Bitcoin Core synchronization, block height, peer counts and network traffic.
- Local SOCKS5 and Tor ControlPort diagnostics, with confirmed and pending Tor peers distinguished.
- Up to seven days of local monitoring history.
- Native macOS notifications and configurable menu bar status.
- Multiple local node profiles, monitored one at a time.
- Sandboxed, read-only monitoring with no external IP verification service.

## Requirements

Apple Silicon (arm64), macOS 14 or later, and a compatible local Bitcoin Core node. Tor is optional. Intel Macs are not supported.

## Download

[CoreGuard 1.0.1 (Build 17)](https://github.com/mlundev/coreguard/releases/tag/v1.0.1) is available free of charge under the MIT License.

Download the arm64 ZIP, verify its SHA-256 checksum against SHA256SUMS.txt, extract it and move CoreGuard.app to Applications. The current release is ad hoc signed, not Apple-notarized; Gatekeeper may prevent it from opening. Do not disable system-wide security protections. Building from source is also supported.

[Official website](https://mlundev.github.io/coreguard-website/) · [Community support](https://github.com/mlundev/coreguard/issues)

## Connect to a node

1. Start the Bitcoin Core node you want to monitor on this Mac. If you use Bitcoin Core's graphical app, enable RPC with `server=1` in `bitcoin.conf` and restart Bitcoin Core.
2. Open CoreGuard from the macOS menu bar and choose **Choose data folder…**. The usual data folder is `~/Library/Application Support/Bitcoin`.
3. CoreGuard checks the connection immediately. Use **Settings → Node → Advanced RPC settings** to choose a different network or a custom RPC port. Select the root data folder even for test networks.

CoreGuard requests read-only access to the selected folder and saves a security-scoped bookmark so it can reopen the folder after restart. It uses Bitcoin Core's standard RPC cookie and makes read-only JSON-RPC calls to the loopback interface. Configurations that replace cookie authentication or move the cookie out of its standard location require a compatible local Bitcoin Core configuration.

CoreGuard requires a valid block height, synchronization progress and matching network from Bitcoin Core before reporting the node as connected. **Test Tor setup** can still check the configured ControlPort when Bitcoin status is unavailable.

Use **Settings → Node → Tor integration** to select a ControlPort cookie file or its containing folder and test Tor. Selecting the containing folder is recommended because it preserves access when Tor replaces its cookie. The **General** and **Notifications** tabs contain menu bar, login, and notification preferences.

## Build and test

The [v1.0.2 development notes](docs/release-notes-v1.0.2.md) describe build 18. The reference toolchain is Xcode 27.3 with Apple Swift 6.4.4 and macOS SDK 27.3. The deployment target remains macOS 14.0 on Apple Silicon. Both build paths use Swift 6 language mode and complete concurrency checking.

The `main` branch contains ongoing development and may include improvements not yet available in the published release. Building from source does not install or replace the running app unless explicitly requested.

```sh
./scripts/build.sh
./Tests/run-bundle-tests.sh build/CoreGuard.app
./Tests/run-tests.sh
```

The shell build writes an ad-hoc-signed, sandboxed app with Hardened Runtime to `build/CoreGuard.app`. `--output` changes the destination and `--install` explicitly replaces the installed copy. The package contains the CoreGuard executable, icon, translations, and privacy manifest.

The full suite uses local mock SOCKS5 and Tor ControlPort listeners. In an environment that blocks listening sockets, run `./Tests/run-tests.sh --rpc-only`, `./Tests/run-settings-integration-tests.sh --without-listeners`, `./Tests/run-notification-tests.sh`, `./Tests/run-tor-correlation-tests.sh` and `./Tests/run-localization-tests.sh`. These checks omit TCP listener coverage. To opt into a live Tor protocol check, run `COREGUARD_RUN_LIVE_TOR=1 ./Tests/run-tor-live-integration-tests.sh`. The separate macOS notification check sends one test notification only when authorization is already enabled.

## Node health and history

When the locally known blockchain is synchronized but no peers are connected, the peer count is unavailable, or networking is disabled, CoreGuard marks synchronization as unverified. Local synchronization alone does not establish that the node is current with the Bitcoin network.

The blockchain panel shows the difference between the validated block height and the known header height, the latest block time, and a stalled-sync warning if block progress does not move for the configured period. Notification settings include connection loss, Core warnings, and stalled sync. Connection-loss banners are eligible after one minute of continuous observed downtime. Peer and Onion alerts are optional. Daily quiet hours silence banners, and the local alert history retains the latest 50 events per node profile, including inactive networking and low Tor peer share. Alerts saved before profile-specific history appear separately under Earlier alerts without a node profile.

CoreGuard samples peer counts, confirmed Tor peers, sync progress, and node traffic once per minute. The dashboard graphs the number of confirmed Tor peers even while other peers are awaiting verification. If live Tor data is unavailable, the sample has no confirmed peer count. Samples are stored in the local preferences database, separated by node profile, and retained for up to seven days. Users can clear the history from the dashboard. Expired samples are also removed from persistent storage on load, and deleting a node profile removes its measurement and alert history. The dashboard provides a copyable diagnostic summary that omits file paths, peer addresses, and Tor cookie contents.

Node profiles store separate Bitcoin data folders, network and RPC port settings, plus optional Tor settings. The menu bar can show the status icon alone or with block height, synchronization percentage, total peers, or confirmed Tor peers. Profiles are checked one at a time.

## Proxy status

The SOCKS status verifies that the configured loopback endpoint accepts a SOCKS5 greeting and offers no-authentication mode. CoreGuard uses local Bitcoin Core RPC, SOCKS5, and Tor ControlPort connections for node monitoring. **Test Tor setup** in Settings triggers a fresh local monitoring update. CoreGuard does not contact an external IP verification service or independently verify the public exit IP address.

The separate Core Onion status comes from Bitcoin Core's `getnetworkinfo` response. This status reflects Bitcoin Core's reported Onion network availability. It does not independently establish whether Tor has a working circuit or whether individual peers use Tor.

The dashboard shows inbound and outbound peer totals separately. The Tor proxy count compares outbound peers whose network uses the configured Tor proxy with all outbound peers. The confirmed count includes only peers whose Bitcoin Core source address and target match a successful live Tor stream with a nonzero circuit ID. Other peers associated with the configured proxy remain pending until CoreGuard can verify them. The count updates as peers reconnect naturally. Source endpoints and peer addresses are used only in memory and are not stored or displayed.

The dashboard and manual Tor diagnostics report bootstrap progress and circuit establishment when available. Missing diagnostic information is treated as unknown, not as confirmation of a working Tor connection. An established circuit does not independently verify every Bitcoin peer or the public exit IP address.

For live circuit status, CoreGuard connects only to the loopback Tor ControlPort at `127.0.0.1` (default port 9051), authenticates with Tor SAFECOOKIE, confirms that Tor's SOCKS listener matches Bitcoin Core's configured onion proxy, and issues read-only `GETINFO` requests plus a per-connection `SETEVENTS STREAM` subscription. The subscription reports source socket addresses for streams created while CoreGuard is listening; it does not change Tor's configuration. CoreGuard bounds tracked stream mappings to 4,096 and applies a five-second deadline to each control command. CoreGuard reads the configured Tor cookie to compute SAFECOOKIE responses; it does not retain the cookie or send configuration-changing control commands. Tor must expose a local ControlPort with SAFECOOKIE enabled and CoreGuard must be given read access to its cookie. Choose the cookie file or its containing folder and configure the port in **Settings → Node → Tor integration**.

When Bitcoin Core is unavailable, automatic RPC retries back off from 5 seconds up to 60 seconds. A manual Refresh bypasses the delay. The Tor Control row identifies common local ControlPort, authentication, and SOCKS-listener configuration problems separately.

For Tor ControlPort setup and troubleshooting, see [docs/tor-setup.md](docs/tor-setup.md).

The Actions workflow has an optional manual **Run the opt-in live Tor compatibility check** input. Enable it when dispatching the workflow to install Tor and run the live compatibility test; routine CI does not start Tor for this check.

Bitcoin Core warnings from `getblockchaininfo` and `getnetworkinfo` change the menu-bar status icon, appear in its tooltip, and trigger a local notification when a new warning arrives.

## Development and contribution

See the [contribution guide](CONTRIBUTING.md) for build and test instructions and the [security policy](SECURITY.md) for private vulnerability reporting. The [Mac App Store guide](docs/app-store.md) covers optional distribution.

## Open source

CoreGuard is free and open source.

Built for privacy, transparency and self-sovereignty,
in the spirit of Bitcoin.

Your node. Your network. Your control.

## License

MIT License. See [LICENSE](LICENSE).

Existing third-party rights and notices remain applicable.
