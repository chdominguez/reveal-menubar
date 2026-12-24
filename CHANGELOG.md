# Changelog

## 1.1.0 (2026-12-24)

- The **Look in** dropdown is now a split button. Return or **Reveal** finds the path automatically, and the
  arrow offers **Reveal on** to force a specific mounted system.
- A frozen network share no longer leaves a lookup hanging. After 8 seconds Reveal says which system is not
  responding, and the others keep working.

## 1.0.0 (2026-12-24)

First public release.

- Reveal a path from the clipboard with a global hotkey (⌃⌥⌘F by default).
- Type a path and choose which mounted system to look in: this Mac, an external volume or a server.
  A chosen system is searched strictly, so identical paths on different machines never get mixed up.
- Automatic mode with path mappings, on-demand SMB mounting and closest-folder fallback.
- Recent paths remember the system they were found on.
- Universal app for Apple silicon and Intel, macOS 15 or later.
