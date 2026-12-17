# Optional Mac App Store distribution

1. Open `CoreGuard.xcodeproj` in Xcode. Under **Signing & Capabilities**, select the Apple Developer team that will publish CoreGuard and verify that it can register or use `dk.coreguard.app`. The project selects the Utilities category and enables App Sandbox.
2. Set `NSHumanReadableCopyright` in `Info.plist` using the verified publisher name. Build and run the shared **CoreGuard** scheme on a Mac with an existing node.
3. From a fresh profile, select the data folder, restart CoreGuard to verify that folder access persists, and check recovery after a connection loss. Use **Settings → Notifications → Send test notification** to verify system banner delivery.
4. In Xcode, select **Product → Archive**, then **Distribute App → TestFlight & App Store** in Organizer. In App Store Connect, prepare the public privacy policy URL, screenshots, and review notes. The in-app privacy summary is under **Settings → General → Privacy**.

### Local review setup

CoreGuard monitors Bitcoin Core through loopback RPC. App Review can exercise the connection on a local regtest node with its own empty data directory. With a verified `bitcoind` on the shell's PATH, start the isolated node as follows:

```sh
review_data="$(mktemp -d "${TMPDIR:-/tmp}/coreguard-regtest.XXXXXX")"
bitcoind -regtest -datadir="$review_data" -listen=0 -connect=0 -daemon
printf '%s\n' "$review_data"
```

1. Open CoreGuard from the menu bar. Under **Settings → Node → Advanced RPC settings**, choose **Regtest** and apply the change. Leave the custom RPC port blank to use 18443.
2. Choose the printed data directory in CoreGuard. To enter it in the folder picker, press **Shift–Command–G**. CoreGuard reads the local cookie in the `regtest` subdirectory after the node starts.
3. Open the menu bar panel to verify the dashboard. The node starts with no peers, which can be expected in this isolated setup.
4. To finish, stop the isolated node with `bitcoin-cli -regtest -datadir="$review_data" stop` in the same shell.

For direct distribution, sign the build with an Apple Developer ID Application
certificate and configure a `notarytool` Keychain profile. Run
`./scripts/release.sh PATH_TO_APP KEYCHAIN_PROFILE` to notarize and staple the
bundle. Use an unused ZIP destination. The release script checks the signature, architecture, minimum system, Hardened Runtime and signed sandbox entitlements before submission. The script reopens its output ZIP and verifies the signature, stapled
ticket and Gatekeeper assessment before writing the final archive.

Before publishing a direct-download release, extract the final ZIP in a clean location on a separate Mac, verify the
signature and Gatekeeper assessment, and launch the app on the oldest supported
macOS version. Upload the ZIP and its checksum to a GitHub release draft before
publishing, because immutable releases lock their assets and tag on publication.
