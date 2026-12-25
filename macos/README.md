# NotchKit

A native macOS app that lives in the MacBook notch. Move up to the notch (or press ⌃⌥N) and it opens on Home: the song that is playing, and up to four things you can do right there. What changed in each version is in the [patch notes](../CHANGELOG.md).

## Home, tools and notices

**Home** shows Now playing with previous, play-pause and next, beside up to four actions you choose in Settings → **In your notch**. They act on the spot when they can: Keep Awake switches on, Limits shows its bars. The grid at the top right is **All tools**, the gear is **Settings**, and the arrow at the top left goes back. The notch remembers the page you were on for 30 seconds, then opens on Home again.

**Notices**: the closed notch says in one line when a song starts, an event is ten minutes away, a conversion or download finishes, the charger is plugged in, the battery reaches 20% and 10%, or headphones connect. It stays quiet over fullscreen apps, and Settings → **Notices** switches it off.

**School mode** (the cap at the top right, or the menu bar icon) leaves only what is for studying: Study, Dictation, Ask and the Converter on Home, plus Calendar, Keep Awake and Monitor in All tools. The song goes from Home and copied links stop asking for attention. What was already running keeps running.

The glass behind every page takes its colors from the song's cover (Settings → **Glow**).

## Tools

- **Music** — controls Spotify or Apple Music: artwork, title, previous / play-pause / next, and the player's volume. Lyrics follow the song when [LRCLIB](https://lrclib.net) has them: while the page is open, the title and artist are sent there. Settings → **Lyrics** switches them off.
- **Converter** — drag files to the notch and drop them on a format to convert them right away, or anywhere else on it to set the options first.
  - Images: PNG, JPG, HEIC, WebP, TIFF, GIF, BMP, with a quality slider and an optional maximum size.
  - PDF: PDF → one PNG/JPG per page at a chosen DPI; images → one PDF; merge PDFs.
  - Video: MP4, MOV, MKV, WebM, GIF, and video → audio.
  - Audio: MP3, M4A, WAV, FLAC, OGG.
  - Output goes next to the original (or a folder you choose) and never replaces an existing file.
- **YouTube** — copy a YouTube link anywhere and the notch opens with "Video" and "Audio" (Settings → **Copied links** switches that off). Downloads queue up, show progress, and can be cancelled. Video is merged to MP4 at the quality you pick; audio is MP3 or M4A with thumbnail and metadata.
- **Wallpaper** — controls [MacWall](https://github.com/Emidolo/MacWall): current wallpaper, previous / next, pause, volume, and a strip of your library. MacWall stays a separate app.
- **Keep Awake** — keeps the Mac awake until turned off, for a set time, or automatically: while chosen apps or processes run, while this app is converting or downloading, on AC power, with an external display, or while Claude Code is working. Stops on low battery. Optional closed-lid mode.
- **Ask** — type a question, press Return, and the answer streams in. One question at a time, no chat history. Uses the OpenAI API with your own key (the key button beside the question), which is stored in the login keychain.
- **Typer** — switch it on, copy text, click where it should go, and three seconds later it is typed there key by key (for fields that refuse paste). Esc stops it. Three speeds.
- **Calendar** — your next event on Home, and today's and tomorrow's on its page, read from the Mac's own calendar (which can include Google and Outlook accounts). Ten minutes before an event starts the notch says so and counts down. Zoom, Meet, Teams, Webex, FaceTime and Whereby links in an event can be joined with one click. All-day and declined events are left out. Nothing is stored or sent.
- **Study** — for school, in three pages beside a focus timer.
  - Timer: 25/5, 50/10 or 15/3 minutes, with a longer break after every fourth focus. It keeps time while the Mac sleeps. The next phase waits for you to start it.
  - Homework: type it with its date in Spanish or English ("Ensayo para el lunes", "Essay due tomorrow", "Mate 15/01"; day first). If the date could mean something else, it adds none. **No date** or a click on the date takes it off. Done homework goes the day after. A notice tells you once a day (18:00 unless you change it) what is overdue or due today or tomorrow, and waits for a running focus to end.
  - Notes: each goes with its time to a Markdown file per day in `Documents/NotchKit Notes`.
  - Classes: one per line, like `lun mié vie 7:00-8:30 Cálculo @ A-204` or `monday to friday 13:00-14:00 History`. The closed notch counts down the last ten minutes, and a notice comes five minutes before.
- **Dictation** — ⌃⌥D in any app, or the button, starts and stops it, for up to five minutes. The shortcut is taken only once Dictation is set up, and the gear switches it off, for example if Rectangle uses those keys. [whisper.cpp](https://github.com/ggml-org/whisper.cpp) writes it down on this Mac, in Spanish, English or whatever it hears; the speech model (148 or 488 MB) is downloaded once and checked. While the microphone is open the closed notch shows a red dot, also over fullscreen apps (unless "Hide in fullscreen" is on), and the menu bar icon turns into a red microphone; the audio is deleted afterwards. The text is copied, and can be edited or saved as a note. It uses the microphone chosen in System Settings → Sound.
  - **Type it where the cursor is** (the gear, off at first) types it instead, only if the cursor is still in the text field where you started. Never into a password field. When it can't tell, it copies.
- **Monitor** — what a self-hosted Vigía server says is down, up, or couldn't be checked, asked every 30 seconds, with a notice when something goes down (not in school mode). It looks for one on this Mac; for one elsewhere, put its address under the gear. macOS allows `http://` only inside your own network, so use `https://` for the rest, such as a Tailscale address.
- **Limits** — how much of your Claude and Codex limits is used and when each resets. It asks the `claude` and `codex` command-line tools, which have to be installed and signed in; NotchKit never reads their logins, and asking uses no tokens. Checked when it comes on screen, on Home or on its own page, then every minute while it stays there.

While the notch is closed, small indicators beside it show conversion and download progress, the minutes until an event or a class, the focus timer, a red dot while the microphone is open, what Monitor finds down, a keep-awake countdown, Claude Code's status, and a pause mark when you paused the wallpaper.

## Build and run

Requires macOS 14+ and Swift 5.9+ — Xcode or just the Command Line Tools (`xcode-select --install`). Run the commands below from this `macos/` folder.

```bash
make run     # build build/NotchKit.app and open it
make app     # build only
make install # build, copy to /Applications and open that copy
make test    # unit tests
```

In Xcode: **File → Open…**, pick `Package.swift`, run the `NotchKit` scheme.

The bundle is ad-hoc signed, so nothing needs configuring. macOS may ask again for permissions after a rebuild, because the signature changed.

### Releasing

```bash
make dmg     # build/NotchKit-<version>.dmg: universal (arm64 + x86_64), with an Applications shortcut
```

Without a certificate the DMG is ad-hoc signed. It works, but Gatekeeper rejects it on other Macs: whoever downloads it has to allow it under System Settings → Privacy & Security → **Open Anyway**, or run `xattr -dr com.apple.quarantine /Applications/NotchKit.app`.

For a DMG that opens without warnings you need a Developer ID Application certificate (Apple Developer Program) in your keychain, and a notarization profile stored once with `xcrun notarytool store-credentials`:

```bash
make dmg SIGN="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=your-profile
```

That signs the app with the hardened runtime (`Resources/NotchKit.entitlements`), signs the DMG, submits it for notarization and staples the ticket.

Run `make install` before turning on **Open at login**: macOS registers the copy that is running, and it should be the one in `/Applications`.

`NOTCHKIT_NETWORK_TESTS=1 make test` also runs the tests that download a short clip from YouTube, and one that writes down the Mac's own voice (it needs `whisper-cpp`, and downloads and keeps the speech model).

On every pull request GitHub builds the DMG and takes pictures of the new pages (`Scripts/pictures.sh`); both are under the run's artifacts.

## Tools it uses

| Tool | Needed for | Install |
|---|---|---|
| `ffmpeg` | video and audio conversion; merging YouTube downloads | `brew install ffmpeg` |
| `cwebp` | WebP output | `brew install webp` |
| `yt-dlp` | YouTube downloads | `brew install yt-dlp` |
| `whisper-cli` | Dictation | `brew install whisper-cpp` |

NotchKit looks in `/opt/homebrew/bin` and `/usr/local/bin`. When a tool is missing, the widget that needs it shows an **Install** button that runs the `brew install` for you. yt-dlp breaks whenever YouTube changes something; **Update yt-dlp** is in the YouTube widget's "…" menu.

## Permissions

| Prompt | When | Why |
|---|---|---|
| "NotchKit wants to control Spotify / Music" | first time the Music widget talks to a player | playback control goes through AppleScript |
| Administrator password | only if you install the closed-lid helper | see below |
| Calendars | when you click "Show my calendar" | showing your events and telling you before they start |
| Microphone | first time you dictate | hearing you |
| Local network (macOS 15 and later) | only if you give Monitor an address on your network | asking your Vigía server |
| Documents folder | first time you open Notes in Study | today's notes |
| Accessibility | first time you switch on Typer, or typing in Dictation | typing into other apps means posting key events |

Nothing else: no Screen Recording, no Full Disk Access. An ad hoc signed build (plain `make app`) is a new app to macOS after every rebuild, so Accessibility, Calendars and the microphone have to be granted again.

## Closed-lid mode

macOS only stays awake with the lid closed when it is on power with an external display attached. To stay awake with the lid closed and nothing attached, NotchKit can run `pmset -a disablesleep 1`, which needs root.

**Settings → Keep awake → Advanced → Install Helper** asks for your password once and adds `/etc/sudoers.d/notchkit`, a single rule that lets your user run `pmset -a disablesleep 0` and `pmset -a disablesleep 1` without a password, and nothing else. **Remove Helper** deletes it.

A closed MacBook cannot cool itself well. Sleep is disabled only while closed-lid mode is on *and* something is keeping the Mac awake, and it is restored when keep-awake ends, on battery below the floor (never lower than 10%), when the Mac reports thermal pressure, when NotchKit quits, and at the next launch after a crash. Do not put it in a bag like this.

## Claude Code

NotchKit can show "Claude is working… / Claude finished / Claude needs input" beside the notch, play a sound, and keep the Mac awake until a few minutes after Claude finishes.

Switch on **Settings → Keep awake → Claude Code**, which asks before it adds the hooks, or do it by hand:

```bash
python3 Scripts/claude-hooks.py install   # adds hooks to ~/.claude/settings.json
python3 Scripts/claude-hooks.py remove
```

The script leaves your other hooks alone and keeps the previous file as `settings.json.notchkit-backup`. Each hook opens a `notchkit://claude?event=…` URL, and only when NotchKit is running. New Claude Code sessions pick the hooks up.

## MacWall

The Wallpaper widget needs MacWall with its `macwall://` URL scheme (in MacWall's `main` since commit `fd9dffd`). NotchKit reads MacWall's library and saved state from disk, sends commands through the URL scheme, and listens for MacWall's `dev.macwall.MacWall.stateChanged` notification, so wallpapers keep playing if NotchKit quits.

## Settings

The gear in the open notch, or menu bar icon → **Settings…**. Settings are pages of the notch, made of the same tiles as everything else: white is on.

- **In your notch** — Now playing, and which four actions Home offers, in the order you pick them.
- **Keep awake** — when the Mac stays awake by itself. **Advanced** has the apps, processes, Claude Code's sound, closed-lid mode and recent sessions.
- **Position** — the side of the screen the notch sits on.
- **Shortcut** — click it and press new keys. Delete for none.
- **Open at login**, **Lyrics**, **Glow**, **Copied links**, **Notices** — on or off.

Folders and formats are chosen in the tool that uses them.

On a Mac without a notch, the panel opens from the menu bar icon or the shortcut and drops down under the menu bar.

## How it is put together

```
Sources/NotchKit/
  App.swift            app delegate, menu bar icon
  Notch/               the notch: geometry, window, opening and closing, Home, tiles, file drops, notices
  Widgets/
    Widget.swift       the Widget type and WidgetStore.registry, the central list
    Music/ Converter/ YouTube/ Wallpaper/ KeepAwake/ Calendar/ Ask/ Typer/ Limits/
    Study/ Dictation/ Monitor/     one folder per widget: view + view model
  Shared/              running external tools, the global shortcut, the clipboard check
  Settings/            the Settings pages
Scripts/claude-hooks.py
Tests/NotchKitTests/
```

To add a widget: make a folder with its view and view model, declare `static let myWidget = Widget(id:title:icon:) { AnyView(MyView()) }` in an extension of `Widget`, and add it to `WidgetStore.registry`. Pass `indicator:` to show something beside the closed notch.

It is built to sit idle: everything is driven by notifications except a few timers: the clock of Study (once a minute), Monitor (every 30 seconds, or 5 minutes when no server was ever found), the song on screen (every 5 seconds), the limits on screen (every minute), the clipboard check (one integer compare a second, off when clipboard detection and Typer are both off) and the process list (every 10 seconds, only while a process rule is on).

## Known limits

- Animated GIFs convert as a still image. GIFs made from video are 12 fps and at most 480px wide.
- `.ogg` output contains Opus, because Homebrew's ffmpeg has no Vorbis encoder.
- YouTube video above 1080p is VP9 or AV1, which QuickTime may not play.
- One Claude status for all sessions: the latest event wins.
- Process rules match executable names, so a tool running inside another runtime shows up under the runtime's name.
- Missing tools are installed through Homebrew only. It has no ready-made whisper.cpp for Intel Macs and builds it there, which can take over an hour.
- Dictation can only type into apps that tell macOS which text field is in use. Some, like many built on Electron, don't, and there it copies.
- Study, Dictation, Monitor and School mode are new and have been used on one Mac so far. Typing at the cursor is only tested automatically with TextEdit.

## License

MIT. See [LICENSE](LICENSE).
