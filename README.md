# Pocketknife

100+ everyday tools for your Mac, in one free app. Convert a video, merge PDFs, cut out a background or clear out old files, from the menu bar or a right-click in Finder. The tools work on your Mac, and your files stay there.

![The Pocketknife window, with your latest files and what you can do with each one](docs/pictures/home.png)

## Highlights

- **Right-click in Finder.** Pick a tool, and the result lands next to the original.
- **Free up space.** Review what could go. Only what you confirm moves to the Trash.
- **Record your screen.** Clicks get smooth zooms, on a clean background.
- **Tidy your folders.** See the plan before anything moves, and undo it if you don't like it.
- **Use it from Claude, Codex or Cursor.** Ask there to "blur the faces in this photo", and Pocketknife does it on your Mac.
- **Set a rule once.** Type "convert any HEIC I download to JPG" and it keeps going.

[See every tool](docs/tools.md)

| | |
| --- | --- |
| ![Clean Up, with the files picked for the Trash and why](docs/pictures/clean-up.png) | ![The recording editor, with a zoom on a click and a camera bubble](docs/pictures/recorder.png) |

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 15 or later. It doesn't run on Intel Macs. So far it has only been tried on macOS 27. There are two ways to get it.

### Build it from source

This needs Xcode 27 or later. An app you built yourself opens without a warning from macOS.

1. Get the code:

   ```bash
   git clone https://github.com/emnetu/pocketknife.git
   ```

2. Open `Pocketknife.xcodeproj` in Xcode and choose Product, then Build. The first build also makes the video and upscaling helpers, so it takes several minutes.
3. Open `Pocketknife.app` in the `build` folder. [More about building](CONTRIBUTING.md)

### Download it

1. Get the disk image from the [latest release](https://github.com/emnetu/pocketknife/releases/latest), open it, and drag Pocketknife to Applications.
2. Open Pocketknife. macOS warns that it can't check the app. Click Done, not Move to Trash.
3. Open System Settings, then Privacy & Security, and scroll down to Security. Click Open Anyway and confirm. The button is there for about an hour after you tried to open the app.

Or, instead of steps 2 and 3, run this in Terminal. It removes the "downloaded" mark from Pocketknife only, and then the app opens normally:

```bash
xattr -dr com.apple.quarantine /Applications/Pocketknife.app
```

**Why the warning?** macOS warns about any downloaded app that Apple hasn't checked, which Apple calls notarizing. That needs a paid Apple Developer membership. Pocketknife is a free open-source project, so it isn't notarized. The warning doesn't mean macOS found something wrong, but it does mean you're trusting us. You can [read the source](https://github.com/emnetu/pocketknife) or build it yourself instead.

Either way, follow the card in the app that turns on the Finder menu.

## AI and privacy

No account, no analytics, and AI is optional. If you connect Claude, ChatGPT or GitHub Copilot, it gets your words and details such as file names, sizes and dates. It gets a document's text only if you choose that for the document. A rule that sorts with AI sends details of new files as they arrive, until you pause it. If you use the tools from an AI app, results such as extracted text go to that app. AI proposes, and you decide.

[What leaves your Mac, and when](docs/privacy.md)

## Built with Blood

The app is Swift. The disk scanner behind Find Duplicates and Storage Explorer is written in [Blood](https://blood-lang.org). On an M3 Pro it found the duplicates among 12,006 files in 0.45 seconds. A simpler scanner we wrote in Swift took 1.40. [How we measured, and what it doesn't show](Benchmark/README.md)

## More

- [Contributing](CONTRIBUTING.md)
- [Why things are the way they are](DECISIONS.md)
- [Progress and known gaps](PROGRESS.md)

[MIT licensed](LICENSE). It includes [work by others](THIRD_PARTY.md), each under its own licence.
