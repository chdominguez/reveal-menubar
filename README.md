<div align="center">
  <img src="docs/icon.png" width="160" alt="Reveal icon">
  <h1>Reveal</h1>
  <p>Paste a path from any machine and see the file in Finder.</p>
  <p>
    <a href="https://github.com/chdominguez/reveal-menubar/releases/latest"><img src="https://img.shields.io/github/v/release/chdominguez/reveal-menubar" alt="Latest release"></a>
    <a href="https://github.com/chdominguez/reveal-menubar/actions/workflows/ci.yml"><img src="https://github.com/chdominguez/reveal-menubar/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
  </p>
  <img src="docs/menu.png" width="400" alt="The Reveal menu with a path and a chosen system">
</div>

Your server prints `/home/ana/reports/q4.pdf`. On your Mac that file lives at `/Volumes/home/reports/q4.pdf`.
Reveal is a small menu bar app that translates one into the other and selects the file in Finder.

## Install

1. Download the DMG from the [latest release](https://github.com/chdominguez/reveal-menubar/releases/latest).
2. Drag **Reveal** to **Applications** and open it.
3. The app is not notarized by Apple, so macOS blocks the first launch. Go to
   **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

Requires macOS 15 or later, on Apple silicon or Intel.

## Use

- **From the clipboard:** copy a path anywhere and press <kbd>⌃⌥⌘F</kbd>. You can change the hotkey in Settings.
- **By hand:** click the menu bar icon, type a path and press Return.

Quotes, `file://` URLs, `~` and line numbers such as `main.swift:42` are all understood.

### Choose where to look

Two servers can easily have the same path. The **Look in** menu lists what is mounted right now: this Mac,
external volumes, and each server with all its shares.

| Look in | What happens |
| --- | --- |
| **Automatic** | Tries this Mac, then your mappings. Mounts a missing SMB share, and opens the closest existing folder if the file is gone. |
| **A specific system** | Looks only there. If the file isn't there, Reveal tells you and opens nothing. |

The choice applies to typed paths. The clipboard hotkey always uses Automatic. Recent items remember
the system they were found on.

### Mappings

A mapping says where a remote folder appears on your Mac. Add them in **Settings**:

| Remote | Local | Share |
| --- | --- | --- |
| `/home/ana` | `/Volumes/home` | `home` |
| `/srv/media` | `/Volumes/media` | `media` |

**Server** (for example `ana@nas.local`) is where Automatic mounts missing shares from.

On a chosen system, the longest matching mapping wins. NFS and SSHFS mounts report their remote path, so they
need no mapping. Without one, the path is read from the root of each share, and Reveal asks for a mapping if
more than one file matches.

### Command line

```sh
alias reveal=/Applications/Reveal.app/Contents/MacOS/Reveal
reveal --systems                                   # list mounted systems
reveal --resolve /home/ana/notes.md --on nas       # print the local path
reveal --reveal /home/ana/notes.md --on nas        # show it in Finder
```

## Privacy

Reveal has no analytics and no accounts. The only connections it starts are to the SMB servers you configure.
Recent paths are stored in the app's local preferences.

## Build from source

Needs Xcode 16 or later.

```sh
swift test
./build.sh            # build/Reveal.app
./build.sh install    # install to /Applications and relaunch
./build.sh dmg        # build/Reveal-<version>.dmg
```

The icon is drawn in code by [`scripts/make-icon.swift`](scripts/make-icon.swift).

## Contributing

Issues and pull requests are welcome. Please run `swift test` first, and add a test when you change how paths resolve.

## License

[MIT](LICENSE)
