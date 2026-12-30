# Progress

## Needs Thomas

Nothing here stops the build. Each item says what stays unproven until it's done.

- **Turn on the Finder extension.** The build is ready: open `build/Pocketknife.app` and follow the card at the top of the window. Until then the menu inside Finder is untested. macOS already lists the extension.
- **Make one real recording.** Open Record Screen, choose a window, click around for ten seconds, and stop from the menu bar. macOS asks for the camera and microphone only if you turn them on. Until then capture itself, and lining up clicks with the picture, are untested. Everything after capture is tested on a made-up recording.
- **Allow Full Disk Access** only when Free Up Space asks for it.
- **Claude in a published app.** Anthropic's docs allow a product to run the unmodified Claude Code under its Commercial Terms. Accept those terms, or ask Anthropic, before publishing with the Claude card on.
- **ChatGPT live test.** Works against recorded replies only. The Codex usage limit resets on 4 January 2027 at 3:23 PM. Sign-in is detected; no live reply has been seen.
- **Apple Developer account**, to sign and notarize a download other people can open.
- **Say when to push.** The GitHub repo is already public, with only the first commit. Everything since is local.

## Phase 2

Estimate at the start (29 December 2026, 6:20 PM): about three hours of working time for the engines, tool logic and tests. The new design is being made separately, and the README, screenshots and click-through wait for it.

| Step | State |
| --- | --- |
| Finder and file tools: video edits, subtitles, sound, images, PDFs, zip | 24 built |
| Text and developer tools | 16 built |
| Mac tools: battery, keep awake, speeds, eject, uninstall and others | Next |
| Window tools: trim, mark up, sign, redact, organize PDF, batch rename and others | To do |
| More AI features, and Apple Intelligence on the Mac itself | To do |
| New design joined up, each tool clicked through | Waits for the design |
| README, contributing guide, release build | Waits for the design |

What was checked for the 40 new tools:

- Every engine has tests that open the result and measure it. Text tools are compared with known answers.
- The 24 file tools were each run inside the app as a Finder request and from the window, and no original changed.
- The 16 text tools were each opened in a window, filled in and read back.
- Blur Faces was tested on drawn faces only, not on a photo of a person.

## Phase 1

Estimate at the start (29 December 2026): about two to three hours of working time. All eight steps are built. What's left needs a person at the Mac, and is listed above.

| Step | State |
| --- | --- |
| 1. Risky parts | Done, except the two that need permission (see below) |
| 2. Design direction | Done: the fitted tray. Tokens are in `Sources/App/Theme.swift` |
| 3. Foundation, Convert Images, Convert Video, Merge PDFs | Done |
| 4. Storage Explorer, Find Duplicates, Resolve | Done |
| 5. AI: sign-in, Ask, Free Up Space, Screenshot Sweep | Done with Claude and Copilot. ChatGPT waits for its usage limit |
| 6. Demo recorder | Built. Capture is untested until macOS allows it |
| 7. Remaining Phase 1 tools | Done |
| 8. Design pass and full run-through | Done in light and dark, by the checks below |

### Risky parts

| Part | Proven | Not proven |
| --- | --- | --- |
| Finder extension | Builds, signs, registers; the app receives paths and acts on them | The menu inside Finder, and a request sent by the extension itself |
| Blood helper | Called from the app; same answers as fdupes, du and Swift | |
| Claude | Live replies for Ask and Free Up Space | |
| Copilot | Live replies for both, without the user's own MCP servers, and its history is cleared after each call | |
| ChatGPT | Signed in; works on recorded replies | A live reply |
| Recording | Zoom, pointer, camera bubble, trim, MP4 and GIF from a made-up recording | Capturing a real screen, camera and sound |
| FFmpeg | LGPL build, used by every video and audio tool | |

## Tools from Phase 1: 20 of 20 built

"Finder request" means the app was given exactly what Finder's menu sends. The menu itself needs the extension turned on.

| Tool | Tests | Finder request | Window, by click | Result checked |
| --- | --- | --- | --- | --- |
| Compress Video, Convert Video, Video to GIF | Pass | Pass | Opens | Size, codec, length, frame count |
| Extract Audio, Convert Audio | Pass | Pass | Opens | Format, length, cover art, title |
| Convert Images | Pass | Pass | Converts, then Undo | Every format opens again |
| Compress Images | Pass | Pass | Opens | Smaller, same pixels, profile and resolution kept |
| Remove Background | Pass | Pass | Opens | Clear corner, solid subject (a drawn mug, not a real photo) |
| Merge PDFs, Images to PDF, PDF to Images | Pass | Pass | Opens | Page order, size and rotation |
| Convert Documents, Word to PDF | Pass | Pass | Opens | Headings, lists, tables, font and size, looked at by eye |
| Extract Text | Pass | Pass | Opens | Words read from a picture, a scan and a PDF |
| Storage Explorer | Pass | Not offered there | Opens | Totals match du |
| Find Duplicates | Pass | Pass | Trash, then Undo | Files back in place |
| Screenshot Sweep | Pass | Not offered there | Trash, then Undo | Files back in place |
| Free Up Space, Ask | Pass | Not offered there | Opens | Run start to finish by the self-check |
| Record Screen | Pass | Not offered there | Opens | Saved video measured. No real capture yet |

### How to run the checks

- `Scripts/test.sh`: 129 tests, side by side. Three are skipped unless asked for, because they use a real subscription, sign-in or Spotlight index. Each has been run and passed for Claude and Copilot.
- `PK_FIXTURE=$PWD/build/Check build/Pocketknife.app/Contents/MacOS/Pocketknife --self-check`: the AI tools and recorder, start to finish. Add `--tools` for every conversion, or `--screens` for the tools with a screen of their own.
- The same with `--click-through FOLDER`: the app clicks its own window and panel, and saves a picture of each step.

All of them work on files they make themselves, in a folder that must not exist yet.

## Known problems

- macOS 27 sometimes refuses to read text from a picture when several programs ask at once. The app tries again, up to four times.
- The first launch after each rebuild can take over 8 seconds while macOS checks the new binary. Later launches were ready in 0.6 to 1.4 seconds.
- macOS took 2.5 to 4.5 seconds to say whether the Finder extension is on. That check runs in the background.
- Word to PDF uses macOS's own reading of the file. Headers, footers and automatic page numbers don't come through, and table columns can be narrower than in Word.
- Compress Images can't reduce the colours of a PNG with soft transparent edges, so those shrink less.
- Not clicked by a test: the Services menu, the keyboard shortcut, drag and drop, and the sign-in buttons.
