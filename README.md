# Pocketknife

92 everyday tools for your Mac, in one free app. Convert a video, merge PDFs, cut out a background or clear out old files, from the menu bar or a right-click in Finder. The tools work on your Mac, and your files stay there.

Built with Swift and Blood. Open source, no account, no analytics, no paid tier.

![The Pocketknife window, with your latest files and what you can do with each one](docs/pictures/home.png)

## What it does

- **Right-click in Finder.** Select files, pick a tool, and the result lands next to the original. Originals are never changed.
- **Menu bar.** Drop files, find any tool by name, or say what you want in plain words.
- **The next step, ready.** A scan arrives and one tap makes it searchable. iPhone photos become JPEGs, and a huge screen recording shrinks to a size you can send. Worked out on your Mac, without AI.
- **Screen recordings that look finished.** Smooth zooms on your clicks, a camera bubble and a clean background.
- **Free up space.** Say how much you need. Pocketknife proposes files, you review the list, and only what you confirm goes to the Trash.
- **Find out what's slowing your Mac.** It says whether memory, the processor or the graphics is the problem, what each program is, and what's left over from work you've closed. What you're using is never offered.
- **Organize your whole Mac.** See a plan for tidier folders before anything moves, change it, then carry it out. Undo puts everything back. Projects move whole, and system and app folders are left alone.
- **Put old projects away.** Archive Old Projects packs a project you've stopped using, checks the copy, and leaves a small file in its place. Open that file to get the project back.
- **AI that sets things up for you to approve.** It finds files, picks the right tool and proposes a cleanup. It never deletes, moves or renames anything itself.
- **Rules that keep going.** Type "keep my Downloads tidy" or "convert any HEIC I download to JPG". You see what the rule would do before you turn it on. A rule can move, convert or name new files, and each step has Undo. Where AI sorts, it only picks among your folders and the app does the moving. If it isn't sure, it asks.
- **Downloads with real names.** Turn on one switch and `IMG_2041.jpg` or `document(3).pdf` gets a name from what's in it. Apple's model reads it on your Mac, and names that already say something stay. Needs Apple Intelligence.

| | |
| --- | --- |
| ![Convert Images, with the size of each format before you save](docs/pictures/convert.png) | ![Clean Up, with the files picked for the Trash and why](docs/pictures/clean-up.png) |
| ![Rules, with a question about one file, the switch that names downloads, two rules and what they did](docs/pictures/rules.png) | ![Organize My Mac, with the folders as they are and as they would be](docs/pictures/organize.png) |
| ![The recording editor, with a zoom on a click and a camera bubble](docs/pictures/recorder.png) | ![Redact, with emails and phone numbers covered in a PDF](docs/pictures/redact.png) |

The files in these pictures are made up.

## The tools

![The Images section, with a picture for each tool](docs/pictures/images.png)

| | |
| --- | --- |
| Video | Burn In Subtitles, Change Speed, Compress Video, Convert Video, Download Video, Extract Frames, Media Info, Merge Videos, Mute Video, Record Screen, Replace Audio, Resize & Rotate Video, Trim Video, Video to GIF |
| Audio | Clean Up Audio, Compress Audio, Convert Audio, Extract Audio, Record Audio, Trim Audio |
| Images | Beautify Screenshot, Blur Faces, Color Picker, Compress Images, Convert Images, Mark Up, Remove Background, Remove Metadata, Resize Images, Rotate Images, Screenshot, Upscale Image, Watermark |
| Docs | Add Password, Compress PDF, Convert Documents, Crop PDF, Extract Text, Fill & Sign, Images to PDF, Make PDF Searchable, Merge PDFs, Organize PDF, PDF to Images, PDF to Word, PowerPoint & Excel to PDF, Redact, Remove Password, Scan Document, Split PDF, Web Page to PDF, Word to PDF |
| Text and speech | Ask a Document, Capture Text, Case Converter, Summarize, Text to Speech, Transcribe, Translate, Word Counter |
| Files | Archive Old Projects, Ask, Batch Rename, Find Duplicates, Free Up Space, Organize Downloads, Organize My Mac, QR Code, Rules, Screenshot Sweep, Storage Explorer, Unzip, Zip |
| Mac | Battery Health, Clean Keyboard, Clipboard History, Dead Pixel Test, Disk Speed Test, Display Control, Eject All Disks, Fix “App Is Damaged”, Hidden Settings, Keep Awake, Login Items, Mouse Fixes, Network Speed Test, Presentation Mode, Reset Permissions, Uninstall App, What’s Slowing My Mac, Wi-Fi Password & QR |
| Developer | One panel with 14 tabs: Base64, CSV and JSON, Clean Links, Coordinate Picker, Diff Checker, Hash Generator, JSON Formatter, JWT Decoder, Lorem Ipsum, Password Generator, Regex Tester, Timestamp Converter, UUID Generator, Unicode Inspector |

## AI and privacy

Nothing leaves your Mac unless you use a feature that says it does.

On macOS 26 or later with Apple Intelligence, Ask, Summarize, Ask a Document and names from what's in a file use Apple's model on your Mac. Nothing is sent, and there's nothing to sign in to. Transcribe also stays on your Mac.

For harder requests you can connect Claude, ChatGPT or GitHub Copilot, in Settings or right where you need one. Its logo then shows wherever something is sent to it. Pocketknife uses the provider's own command-line tool, which you install and sign in to yourself. It never sees your password or token. By default a provider gets your words and details such as file names, sizes and dates, not what's inside your files. Summarize and Ask a Document send the document's text only if you pick a provider for that document. What's Slowing My Mac sends the names and commands of programs you aren't using, with passwords and keys taken out, only when you press its AI button. A rule that sorts files with AI sends the names and details of new files by itself as they arrive, until you pause it. [What each provider gets](docs/providers.md)

<img src="docs/pictures/ai.png" width="420" alt="The AI page in Settings, with Claude connected and a row that opens to show what gets sent">

A few tools use the internet because that's their job: Web Page to PDF, Download Video and Network Speed Test. Download Video uses [yt-dlp](https://github.com/yt-dlp/yt-dlp) for videos on web pages. It isn't part of the app, and is fetched from its official page only if you press the button for it. Translate may ask macOS to download a language once. Upscale Image comes with one model, and fetches a larger one from Hugging Face only if you press Download. Your pictures are never sent anywhere.

## Install

There's no download yet. Until there is, build it yourself. You need an Apple silicon Mac, macOS 15 or later, and Xcode 27 or later.

```bash
Scripts/build-ffmpeg.sh
```

```bash
Scripts/build-upscaler.sh
```

```bash
Scripts/build-app.sh
```

The app lands in `build/`. The first script builds the video helper from official source and takes a few minutes. The second builds the upscaler and fetches its bundled model. If you have [Blood](https://blood-lang.org), `Scripts/build-blood.sh` adds a faster disk scanner. Without it the app uses its own Swift one.

To get the right-click menu, open the app and follow the card that offers to turn on the Finder extension.

## Speed

The disk scanner behind Find Duplicates and Storage Explorer is written in [Blood](https://blood-lang.org). We also wrote one in Swift and timed both before choosing. Median of 7 runs on the same 12,006 files (577 MB) on an M3 Pro:

| Job | Our Blood scanner | Our Swift scanner | Other tool |
| --- | --- | --- | --- |
| Find duplicates | 0.445 s | 1.400 s | fdupes: 2.221 s |
| Measure folders | 0.038 s | 0.147 s | `du`: 0.049 s |

All of them gave the same answers. For duplicates, the Blood scanner was about 3 times as fast as ours in Swift. For measuring folders it's about even with `du`.

This compares our two scanners, not the two languages. The Blood one reads files in parallel and uses a faster hash, and the Swift one does neither. The files were already in memory, so a first scan will be slower.

Run it yourself:

```bash
Scripts/build-blood.sh
```

```bash
swift build -c release --product ScanBench
```

```bash
Benchmark/run.py
```

Add `--fdupes PATH` to include fdupes. [Every timing and how it was measured](Benchmark/README.md)

## More

- [Contributing](CONTRIBUTING.md)
- [Why things are the way they are](DECISIONS.md)
- [Progress and known gaps](PROGRESS.md)

[MIT licensed](LICENSE). It includes [work by others](THIRD_PARTY.md), each under its own licence.
