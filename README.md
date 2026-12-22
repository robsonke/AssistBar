<p align="center">
  <img src="docs/icon.png" width="120" alt="AssistBar icon">
</p>

<h1 align="center">AssistBar</h1>

<p align="center">
  Talk to your smart home from the Mac menu bar.<br>
  A tiny, native voice satellite for <a href="https://www.home-assistant.io/voice_control/">Home Assistant's Assist</a>.
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-lightgrey">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI-orange">
  <img alt="No Xcode needed" src="https://img.shields.io/badge/build-Command%20Line%20Tools%20only-teal">
</p>

<p align="center">
  <img src="docs/screenshot.png" width="360" alt="AssistBar panel in the macOS menu bar">
</p>

Press a hotkey anywhere, say "turn off the living room lights", and Home Assistant does it. No browser tab, no app switching.

## Features

- **Global hotkey**: record any combo you like, default ⌥ Space. Press once, speak, it stops when you stop talking.
- **Live feedback**: a small "Listening" pill with a level meter, and a menu bar icon that shows idle, listening, thinking and error states.
- **Esc to cancel**: started by accident? Esc drops the request before Home Assistant ever sees it.
- **Follow-up questions**: "Turn on the kitchen light", then "and in the bedroom?" (conversation is kept for 5 minutes).
- **Quiet while you talk**: lowers your Mac volume, and optionally a room speaker (any Home Assistant media player, such as Music Assistant), while listening and restores it afterwards.
- **Type instead**: a text field in the panel for silent commands.
- **Your choices**: pick the Assist pipeline and the microphone, optional start/stop sounds, optional notifications, launch at login.
- **Secure sign-in**: the normal Home Assistant login page. No long-lived token to create or paste; a refresh token lives in your keychain.
- **Finds your server**: Bonjour discovery, or type the URL (also works with Nabu Casa / https).

## Download

**Homebrew** (recommended):

```bash
brew install --cask robsonke/tap/assistbar
```

**Or** grab `AssistBar-<version>.zip` from the [Releases](https://github.com/robsonke/AssistBar/releases) page, unzip it and move `AssistBar.app` to `/Applications`.

The app is not notarized (that needs a paid Apple Developer account), so macOS blocks the first launch of the zip download. Either right-click the app → **Open** (on macOS 15: System Settings → Privacy & Security → **Open Anyway**), or run:

```bash
xattr -dr com.apple.quarantine /Applications/AssistBar.app
```

The Homebrew install does this for you.

## Build from source

You only need the Command Line Tools (`xcode-select --install`), not Xcode.

```bash
git clone https://github.com/robsonke/AssistBar.git
cd AssistBar
./Tools/make-signing-cert.sh   # optional, one time: keeps macOS permissions across rebuilds
./build.sh
open AssistBar.app
```

Drag `AssistBar.app` to `/Applications` if you want launch at login to work reliably.

## First run

1. Click the house icon in the menu bar. Type your Home Assistant URL (for example `homeassistant.local:8123`) or press **Discover**.
2. Press **Sign in** and log in on the Home Assistant page that opens.
3. Press the hotkey (⌥ Space), speak, and read or hear the reply.

Replies show in the panel and, unless you turn it off, as a notification. Right-click the menu bar icon for a quick menu.

## Permissions

| Permission | When it is asked | Fix later in |
|---|---|---|
| Microphone | first hotkey press | System Settings → Privacy & Security → Microphone |
| Local Network | first discover or connect | System Settings → Privacy & Security → Local Network |
| Notifications | at launch | System Settings → Notifications |

Plain `http://` and `ws://` work for local addresses only. Use https for anything else.

## How it works

AssistBar talks to Home Assistant over its WebSocket API (`assist_pipeline/run`). Your voice is captured with `AVAudioEngine`, converted to 16 kHz mono PCM and streamed to the pipeline you picked (speech-to-text, intent, text-to-speech). Sign-in uses Home Assistant's IndieAuth flow with a loopback redirect, so there is no client secret and no token to copy.

```
Sources/HACore       protocol, events, auth tokens, WebSocket client (unit tested)
Sources/AssistBar    SwiftUI app: menu bar, hotkeys, mic, volume ducking, sign-in
Tests/HACoreTests    unit tests plus a mock Home Assistant WebSocket server
```

```bash
swift test    # 13 tests, no Home Assistant needed
```

## Notes

- Signing: an ad-hoc signature changes on every build, and macOS then forgets the microphone and notification permissions. `Tools/make-signing-cert.sh` creates a stable local signing certificate, and `build.sh` uses it automatically.
- Keychain: the refresh token is stored in your login keychain through Apple's `security` tool, so rebuilding never triggers a Keychain prompt.
- The output volume is restored even if the app crashes while it is lowered.

## Releasing

Pushing a tag builds and publishes a release automatically (`.github/workflows/release.yml`).

1. Bump `CFBundleShortVersionString` (and `CFBundleVersion`) in `Resources/Info.plist`, then commit and push.
2. Tag it: `git tag -a v1.2`, write the release notes in the editor that opens (Markdown bullets), then `git push origin v1.2`. The tag must match the version from step 1 and have a message, or the workflow stops.
3. The workflow runs the tests, builds an ad-hoc signed zip, creates the GitHub release with the zip and the Homebrew cask attached, and updates [robsonke/homebrew-tap](https://github.com/robsonke/homebrew-tap).

One-time setup: the tap update needs a `TAP_TOKEN` repository secret (a fine-grained token with Contents: write on the tap repo). Without it the release still works; copy `assistbar.rb` from the release into the tap's `Casks/` folder yourself.

`Tools/release.sh` runs the same build locally and writes `dist/`.

## License

[MIT](LICENSE).

## Disclaimer

Unofficial community project. Not affiliated with, endorsed by or sponsored by Home Assistant or the Open Home Foundation. "Home Assistant" is a trademark of its owner. The app icon is an original drawing.
