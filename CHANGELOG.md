# Patch notes

## 0.3.0: Unfinished business

NotchKit stopped in October as a row of tabs behind the notch. It worked, and you had to already know what was in there. This version is about the first time you move up to the notch: you see what you can do from there, and you do it. And one click turns it into a notch for school.

**Before → now**

| | 0.2.0 | 0.3.0 |
|---|---|---|
| Opening the notch | The last tab you used | Home: your song, and four things to do |
| Converting a photo | Drop it, pick a format, press Convert | Drop it on the format |
| Knowing a download is done | Open the notch and look | The notch tells you |
| Settings | A separate window with tabs | Pages in the notch. White is on |

### New on the Mac

- **Home.** The song that is playing with its controls, beside up to four actions you pick. Each says what it does in plain words, and does it right there when it can. It sizes itself to your screen.
- **A new opening.** The notch swells when you touch it, then opens like one piece of black glass, in 0.55 seconds. The cover of your song colors the glass, on every page.
- **Drop on a format.** Drag a file up and the notch offers the formats that suit it. Let go on one and it is converted, next to the original, at its original size.
- **Notices.** The closed notch tells you when a song starts, a file is ready, the charger is in, the battery is low or your headphones connect. Move up to a finished file's notice and it opens that tool. Quiet over fullscreen apps.
- **Your next event.** Home says what is coming up and when. Ten minutes before, the notch tells you and counts down beside the camera, and if there is a video call you join it with one click. Your events never leave your Mac.
- **All tools** on one page, a click away from anywhere.

### For school, on Mac and Windows

- **School mode.** The cap at the top of the panel, or the menu of its icon. Music and downloads step aside, only the tools for studying stay, and copied links stop asking for attention.
- **Study.** A focus timer with breaks, and homework with its date written the way you say it: "Ensayo para el lunes", "Essay due tomorrow". If a date could mean something else, it adds none, and you can always take it off. Notes go to a file per day in your Documents.
- **Your classes.** Type them in, one per line. The closed notch counts down the last ten minutes and speaks up five minutes before. Once a day it tells you about homework that is due.
- **Dictation.** Press Ctrl+Alt+D (⌃⌥D on the Mac) in any app, speak, press it again, and the text is copied. It is all done on your computer. If you want, it types the text where you started, and leaves what you had copied. It needs a free tool and a speech model, which it offers to install the first time you open it. On the Mac the shortcut works from then on.
- **Monitor.** If you run Vigía, the notch says what is down and what it couldn't check.

### New on Mac and Windows

- **Limits.** How much of your Claude and Codex limits is left to use, and when they reset. NotchKit never sees your logins.
- **Lyrics** that follow the song, when [LRCLIB](https://lrclib.net) has them.
- **Glow** in the colors of the cover.

### Better

- Settings went from a window to a few pages of tiles inside the notch.
- Copy a YouTube link and the notch opens on two large buttons, Video and Audio. Keep Awake, Typer and the Converter got the same tiles.
- The notch can sit on any side of the screen (written in October, released now), and its corners are round on all of them.

### Fixed

- Opening a second copy of NotchKit no longer draws two notches. The newest one stays.
- After choosing a file or a folder, the notch comes back to the page you were on.
- Closing the notch while it was asking the player no longer forgets the song.
- `make test` and `make app` work with current versions of Xcode and Swift.

### Removed

- The tabs.
- The switches that turned tools off. Home shows only what you pick, and the rest waits in All tools. Tools you had switched off are back on, so look at Copied links and Keep awake in Settings if you want them quiet.
- The sliders for hover delay, panel height and the look of the glow and lyrics. Values you had set still apply.

### Still unfinished

- The school tools are days old. Dictation has been tried with few microphones, and typing where the cursor is in few apps. When NotchKit isn't sure of the field, it only copies the text.
- On Windows, an app that freezes just as dictation is pasted into it may paste what you had copied before instead.
- On Windows, dictation uses the first ffmpeg it finds. If that one can't transcribe, installing another from NotchKit doesn't help until the old one is gone.
- Home, notices and drop on a format are not on Windows yet.
- The Mac app is not notarized, so macOS asks you to allow it the first time: System Settings → Privacy & Security → **Open Anyway**.
- Notifications from your iPhone. We looked into it: Apple offers no way for an app to read them.

## 0.2.0

October 15, 2026. The Windows app, installers for both systems, Ask and Typer.
