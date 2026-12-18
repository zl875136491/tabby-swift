# TabbySwift

A 100% native **Swift 6 + AppKit + CoreText + SwiftUI** rewrite of [Tabby](https://github.com/Eugeny/tabby) engineered specifically for **macOS Apple Silicon (ARM64)**.

Zero Electron, zero Chromium, zero Node.js overhead — built directly on macOS native APIs for instant startup, low memory footprint, and 120Hz ProMotion smoothness.

## Architecture

- **`TabbyCore`**: Configuration persistence (`config.json` + Electron `config.yaml` importer), Profiles & Groups, OpenSSH `~/.ssh/config` auto-parser, 191 bundled Tabby community color schemes, AES-256-GCM encrypted Vault (`CryptoKit` + PBKDF2-HMAC-SHA256), Recursive Split Layout Engine, Hotkey Registry, and Linkifier.
- **`TabbyTerminal`**:
  - **VT100 / VT220 / xterm-256color / 24-bit TrueColor** streaming parser (`VTParser`) with full UTF-8 & East Asian Wide (CJK/Emoji) support, alternate screen (`?1049`), scroll regions, bracketed paste, SGR mouse reporting, OSC 0/2/7/8/52, and auto-sudo detection.
  - **120Hz Coalesced CoreText Renderer** (`NativeTerminalView`) with batched background/glyph runs, block/beam/underline blinking cursor, drag-and-drop shell-escaped file paths, Cmd+Click link opening, regex/case-sensitive scrollback search, and full CJK IME (`NSTextInputClient`) support.
  - **Native Sessions**: Local macOS PTY (`forkpty` + `DispatchSourceRead`), SSH (JumpHost, Local/Remote/Dynamic port forwarding, SSH Agent/X11, Vault askpass), SFTP file browser & uploader/downloader, pure Swift RFC 854 Telnet (`Network.framework`), and native macOS Serial (`/dev/cu.*` + `termios` + `IOSSIOSPEED`).
- **`TabbyApp`**: Native macOS windowing with integrated titlebar tab bar (top/bottom/left/right), macOS Vibrancy (`NSVisualEffectView`), Command Palette (`⌘⇧P`), Profiles & Quick Connect (`⌘E`), SFTP side drawer (`⌘⇧S`), and complete Settings UI (`⌘,`).

## Build, Test & Package

```bash
# Run unit tests
swift test

# Build & bundle macOS ARM64 .app
chmod +x scripts/build-app.sh
./scripts/build-app.sh

# Launch the native app
open dist/TabbySwift.app
```
