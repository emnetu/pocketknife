# Pocketknife

86 everyday tools for your Mac, in one free app. Convert a video, merge PDFs, cut out a background or clear out old files, from the menu bar or a right-click in Finder. The tools work on your Mac, and your files stay there.

Native Swift, open source, no account, no analytics, no paid tier.

## What it does

- **Right-click in Finder.** Select files, pick a tool, and the result lands next to the original. Originals are never changed.
- **Menu bar.** Drop files, find any tool by name, or say what you want in plain words.
- **Screen recordings that look finished.** Smooth zooms on your clicks, a camera bubble and a clean background.
- **Free up space.** Say how much you need. Pocketknife proposes files, you review the list, and only what you confirm goes to the Trash.
- **AI that sets things up for you to approve.** It finds files, picks the right tool and proposes a cleanup. It never deletes, moves or renames anything itself.

## The tools

| | |
| --- | --- |
| Video | Burn In Subtitles, Change Speed, Compress Video, Convert Video, Download Video, Extract Frames, Media Info, Merge Videos, Mute Video, Record Screen, Replace Audio, Resize & Rotate Video, Trim Video, Video to GIF |
| Audio | Clean Up Audio, Convert Audio, Extract Audio, Record Audio, Trim Audio |
| Images | Beautify Screenshot, Blur Faces, Color Picker, Compress Images, Convert Images, Mark Up, Remove Background, Remove Metadata, Resize Images, Rotate Images, Screenshot, Watermark |
| Docs | Add Password, Compress PDF, Convert Documents, Crop PDF, Extract Text, Fill & Sign, Images to PDF, Make PDF Searchable, Merge PDFs, Organize PDF, PDF to Images, PDF to Word, PowerPoint & Excel to PDF, Redact, Remove Password, Scan Document, Split PDF, Web Page to PDF, Word to PDF |
| Text and speech | Ask a Document, Capture Text, Case Converter, Summarize, Text to Speech, Transcribe, Translate, Word Counter |
| Files | Ask, Batch Rename, Find Duplicates, Free Up Space, Organize Downloads, QR Code, Screenshot Sweep, Storage Explorer, Unzip, Zip |
| Mac | Battery Health, Clean Keyboard, Clipboard History, Dead Pixel Test, Disk Speed Test, Display Control, Eject All Disks, Fix “App Is Damaged”, Hidden Settings, Keep Awake, Login & Background Items, Mouse Fixes, Network Speed Test, Presentation Mode, Reset Permissions, Uninstall App, Wi-Fi Password & QR |
| Developer | One panel with 14 tabs: Base64, CSV and JSON, Clean Links, Coordinate Picker, Diff Checker, Hash Generator, JSON Formatter, JWT Decoder, Lorem Ipsum, Password Generator, Regex Tester, Timestamp Converter, UUID Generator, Unicode Inspector |

## AI and privacy

Nothing leaves your Mac unless you use a feature that says it does.

On macOS 26 or later with Apple Intelligence, Ask, Summarize, Ask a Document and name suggestions use Apple's model on your Mac. Nothing is sent, and there's nothing to sign in to. Transcribe also stays on your Mac.

For harder requests you can connect Claude, ChatGPT or GitHub Copilot. Pocketknife uses the provider's own command-line tool, which you install and sign in to yourself. It never sees your password or token. By default a provider gets your words and details such as file names, sizes and dates, not what's inside your files. Summarize and Ask a Document send the document's text only if you pick a provider for that document. [What each provider gets](docs/providers.md)

A few tools use the internet because that's their job: Web Page to PDF, Download Video and Network Speed Test. Translate may ask macOS to download a language once.

## Install

There's no download yet. Until there is, build it yourself. You need an Apple silicon Mac, macOS 15 or later, and Xcode 27 or later.

```bash
Scripts/build-ffmpeg.sh
```

```bash
Scripts/build-app.sh
```

The app lands in `build/`. The first script builds the video helper from official source and takes a few minutes. If you have [Blood](https://blood-lang.org), `Scripts/build-blood.sh` adds a faster disk scanner. Without it the app uses its own Swift one.

To get the right-click menu, open the app and follow the card that offers to turn on the Finder extension.

## Speed

On 12,006 files, the Blood scanner found duplicates in 0.445 seconds, against 1.400 for our Swift scanner and 2.221 for fdupes. For measuring folders it's about even with `du`. [How it was measured, and what it doesn't show](Benchmark/README.md)

## More

- [Contributing](CONTRIBUTING.md)
- [Why things are the way they are](DECISIONS.md)
- [Progress and known gaps](PROGRESS.md)

[MIT licensed](LICENSE). It includes [work by others](THIRD_PARTY.md), each under its own licence.
