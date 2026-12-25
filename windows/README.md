# NotchKit for Windows

The Windows port of [NotchKit](../macos/README.md). Windows has no notch, so NotchKit draws one: a small black tab at the top centre of the main screen. Hover over it (or press Ctrl+Alt+N, or click the tray icon) and it opens into the panel.

It comes in two parts:

| | What | Runs as |
|---|---|---|
| `NotchKit.exe` | the notch, the widgets, Settings, the tray icon | you, at login |
| `NotchKitService.exe` | keeps the PC awake and changes the lid action | a Windows service (LocalSystem) |

A service runs in session 0, away from the desktop, so it can't draw anything, read the clipboard, take the shortcut or type keys; that all stays in the app. The app tells the service what it needs over a named pipe. When the app quits or crashes, the pipe closes and the service lets the PC sleep and puts the lid action back.

Without the service the app still keeps the PC awake by itself; only closed-lid mode and the clean-up after a crash need the service.

## Widgets

- **Music** — whatever Windows shows in its media flyout (Spotify, a browser tab, Media Player…): artwork, title, previous / play-pause / next. No volume slider. Lyrics follow the song when [LRCLIB](https://lrclib.net) has them: while the tab is open, the title and artist are sent there. The tab glows in the cover's colors. Settings → General → Music changes the glow (color, strength, movement) and the lyrics (size, blur), or switches either off.
- **Converter** — drop files on the notch and pick a format.
  - Images: PNG, JPG, WebP, TIFF, GIF, BMP, with a quality slider and an optional maximum size. Reads HEIC when the HEIF extension from the Microsoft Store is installed.
  - PDF → one PNG/JPG per page at a chosen DPI; images → one PDF. Merging PDFs is not supported on Windows.
  - Video and audio: same formats as on the Mac.
- **YouTube** — copy a YouTube link anywhere and the notch offers "Video" or "Audio".
- **Keep Awake** — until turned off, for a set time, or automatically: while chosen apps or processes run, while this app converts or downloads, on AC power, with a second display, or while Claude Code is working. Stops on low battery. Optional closed-lid mode (needs the service).
- **Ask** — one question to OpenAI, streamed answer. The key is kept in Windows Credential Manager.
- **Typer** — switch it on, copy text, click where it should go, and three seconds later it is typed there key by key. Esc stops it. It can't type into apps running as administrator.
- **Limits** — how much of your Claude and Codex limits is used and when each resets. It asks the `claude` and `codex` command-line tools, which have to be installed and signed in; NotchKit never reads their logins, and asking uses no tokens. Checked when you open the tab, then every minute while it stays open.
- **Study** — a focus timer, homework, notes and your classes.
  - Timer: 25/5, 50/10 or 15/3 minutes of focus and break, with a longer break after every fourth focus. Each phase waits for you to start it.
  - Homework: write the date at the end, in Spanish or English: `Ensayo para el lunes`, `Mate 15/01`, `Essay due tomorrow`. Numbers are day/month. The date it understood is shown as you add it; **No date**, or a click on the date in the list, brings back the text as you typed it. When a date could mean something else (`ejercicio 3/4`, `a week from monday`) it adds none. Once a day, at 18:00 unless you change it, the notch opens if something is overdue or due today or tomorrow.
  - Notes: one line at a time into a Markdown file per day, plus a button to snip the screen to the clipboard.
  - Classes: typed in Settings → Study, one per line, like `lun mié vie 7:00-8:30 Cálculo @ A-204`. The closed notch counts down the last ten minutes before a class, and opens five minutes before.
- **Dictation** — press Ctrl+Alt+D or the microphone, speak for up to five minutes, press again, and the text is copied. Word uses Ctrl+Alt+D for endnotes; NotchKit takes it while Dictation is on (Settings → Widgets switches it off). `ffmpeg` records and transcribes on this PC, with a speech model downloaded once from Hugging Face (148 or 488 MB); the audio is never sent anywhere and is deleted afterwards. The closed notch shows a red dot while the microphone is open, and the tab turns red. "Type it where the cursor is" (Settings → Dictation, off at first) pastes the text into the field you started from and puts back what you had copied. If the cursor has moved, it is a password field, or the app doesn't tell Windows which field is in use, the text is only copied; if what you had copied can't be put back, nothing is pasted and it is left alone. A password asked for inside a terminal can't be told from other text.
- **Monitor** — the state of a Vigía server, a self-hosted monitor: what is down and for how long, what couldn't be checked lately, and the rest. The tab appears once Vigía answers at `http://127.0.0.1:4880` or you set another address in Settings → Monitor. The notch opens when something goes down.

**School mode** (the cap at the top of the panel, or the tray menu) leaves only Study, Dictation, Ask, Converter, Keep Awake and Monitor. Copied YouTube links bring up nothing, Typer is switched off, and Monitor no longer opens the notch by itself. A download already under way keeps its tab until it ends.

The Wallpaper widget is macOS only (MacWall is a Mac app).

## Install

Most people should download [NotchKit-Installer.exe](https://github.com/Emidolo/NotchKit/releases/latest/download/NotchKit-Installer.exe) and open it. It's a few KB: it downloads the latest `NotchKit-setup.exe` from GitHub Releases and runs it silently, so the only question is Windows asking for permission. The downloader is in `Installer/` and targets .NET Framework 4.8, which every Windows 10 and 11 already has.

The full installer, `NotchKit-setup.exe`, can also be run directly (it's in the same release, for PCs without internet). It asks for administrator rights (to register the service), installs both exes in `C:\Program Files\NotchKit`, registers and starts `NotchKitService`, adds NotchKit to the Start menu and, if you leave the box ticked, starts it at sign-in. Uninstall it from Settings → Apps; that stops the service first, so sleep and the lid action go back to normal.

Needs Windows 10 2004 or later, x64. Each exe carries its own .NET runtime, so nothing else has to be installed.

### Building the installer

On Windows, with the [.NET 10 SDK](https://dotnet.microsoft.com/download) and Inno Setup 6 (`winget install JRSoftware.InnoSetup`):

```powershell
.\build-installer.ps1       # build\NotchKit-<version>-setup.exe
```

The version comes from `NotchKit/NotchKit.csproj`. The installer isn't code-signed, so SmartScreen warns about it on other PCs (**More info → Run anyway**); signing needs a code-signing certificate and `signtool`.

For development, without installing:

```powershell
dotnet run --project NotchKit                     # the app
dotnet run --project NotchKitService              # the service, as a console program (run elevated for the lid)
dotnet run --project Tests                        # the pure logic, on any OS
```

The app also compiles on macOS and Linux (`dotnet build NotchKit`), it just doesn't run there.

For checking layouts without a mouse: `NotchKit.exe --open [widget id]` starts expanded, `--settings [general|widgets|keepAwake|dictation|monitor|study]` opens Settings.

## Tools it uses

| Tool | Needed for | Installed with |
|---|---|---|
| `ffmpeg` | video and audio conversion, WebP output, merging YouTube downloads, dictation (version 8 or later, built with whisper) | `winget install Gyan.FFmpeg` |
| `yt-dlp` | YouTube downloads | `winget install yt-dlp.yt-dlp` |

When one is missing, the widget that needs it shows an **Install** button that runs that winget command. NotchKit looks on PATH and in winget's links folder.

## Claude Code

Settings → Keep Awake → **Install Hooks** adds hooks to `%USERPROFILE%\.claude\settings.json` that run `NotchKit.exe --claude <event>`. They reach NotchKit only when it is running; otherwise they do nothing.

## Where things are kept

- Settings: `%APPDATA%\NotchKit\settings.json`
- Homework and the focus timer: `%APPDATA%\NotchKit\study.json`; classes: `%APPDATA%\NotchKit\schedule.txt`, as you typed them
- Notes: `Documents\NotchKit Notes\<year-month-day>.md`. They are yours: NotchKit only adds lines to them
- Speech models: `%LOCALAPPDATA%\NotchKit\models`. Settings → Dictation deletes them. Recordings are in the temporary folder until they are transcribed
- OpenAI key: Credential Manager → Web Credentials → NotchKit
- The lid action saved by the service: `%ProgramData%\NotchKit\lid-saved.json` (only while closed-lid mode is in force)

## Not verified on Windows yet

The app has been run on Windows 11: the notch, every tab, Settings, focus in the Ask field, the media session, lyrics and limits. Still worth checking: conversions and downloads, the service's power requests (`powercfg /requests` should list "NotchKit Keep Awake"), and the lid action.

Study, Dictation, Monitor and School mode were checked on a real desktop, dictating recorded audio: typing into WPF and Windows Forms fields, Edge and Windows Terminal; password fields, another field or another window (only copied); text, an image and files put back on the clipboard; the notch opening for a finished focus, a class and something down on a stand-in Vigía; staying hidden over fullscreen Edge; and ten idle minutes. In the classic console the text is only copied, because a program there can take Ctrl+V as a key (this rule is newer than that check).

Still to be checked:

- Dictation from a real microphone, unplugging it halfway, and with Windows' microphone access turned off.
- "Type it where the cursor is" in Word and in browsers other than Edge.
- What is put back after a copy from Word, Excel or a password manager, and with clipboard history on.
- Pressing Ctrl+Alt+D to dictate (that Windows accepts it together with Ctrl+Alt+N was checked), and while recording a new shortcut in Settings.
- Hiding over a fullscreen app while a Windows dialog is on top: once, with one open, Windows didn't report the fullscreen window and the notch opened.
- A class or a homework reminder that falls due over a fullscreen app or while the PC sleeps.
