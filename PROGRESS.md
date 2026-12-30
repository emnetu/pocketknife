# Progress

## Needs Thomas

Nothing here stops the build. Each item says what stays unproven until it's done.

- **Turn on the Finder extension.** The build is ready: open `build/Pocketknife.app` and follow the card at the top of the window. Until then the menu inside Finder is untested. macOS already lists the extension.
- **Allow Screen Recording, Camera and Microphone** when the recorder asks. Until then no real recording has been made.
- **Allow Full Disk Access** only when Free Up Space asks for it.
- **Claude in a published app.** Anthropic's docs allow a product to run the unmodified Claude Code under its Commercial Terms. Accept those terms, or ask Anthropic, before publishing with the Claude card on.
- **ChatGPT live test.** The Codex usage limit resets on 4 January 2027 at 3:23 PM. Sign-in is detected; no live reply has been seen.
- **Xcode 26 or later**, for the macOS 26 SDK and Apple's on-device model.
- **Apple Developer account**, to sign and notarize a download other people can open.
- **Say when to push.** The GitHub repo is already public, with only the first commit. Everything since is local.

## Phase 1

Estimate at the start (29 December 2026): about two to three hours of working time, mostly builds and checks on real files.

| Step | State |
| --- | --- |
| 1. Risky parts | Partly done, see below |
| 2. Design direction | Done: the fitted tray. Tokens are in `Sources/App/Theme.swift` |
| 3. Foundation, Convert Images, Convert Video, Merge PDFs | Built. Clicking through the panel, window, Services menu and Finder menu by hand is still to do |
| 4. Storage Explorer, Find Duplicates, Resolve Duplicates | Blood engine works from the command line, no UI |
| 5. AI | Not started |
| 6. Demo recorder | Not started |
| 7. Remaining Phase 1 tools | Not started |
| 8. Design pass and full run-through | Not started |

### Risky parts

| Part | Proven | Not proven |
| --- | --- | --- |
| Finder extension | Builds, signs, registers; the app receives a path with a space through the URL | The menu in Finder, and a request sent by the extension itself |
| Blood helper | Scan, duplicates and hash work; 5 tests pass | Calling it from Swift |
| Claude | One live JSON reply | |
| Copilot | One live JSON reply | Keeping the user's own MCP servers out of the call. The first call loaded them, so this must be fixed before Copilot ships |
| ChatGPT | Signed in | A live reply (usage limit) |
| Recording | Nothing yet | Ten-second recording with a click log |
| FFmpeg | Builds as LGPL; converted a test clip to HEVC, VP9 and MP3 | |

## Tools finished

0 of 20 in Phase 1 fully signed off. Three are close:

| Tool | Engine tests | Finder-style request in the running app | Menu bar | Window | Finder itself |
| --- | --- | --- | --- | --- | --- |
| Convert Images | Pass | Pass (HEIC, JPEG, TIFF, WebP) | Not clicked yet | Not clicked yet | Needs the extension on |
| Convert Video | Pass | Pass (GIF) | Not clicked yet | Not clicked yet | Needs the extension on |
| Merge PDFs | Pass | Pass (two pictures) | Not clicked yet | Not clicked yet | Needs the extension on |

 A tool counts once it has been run from every place it appears on a real sample file and the result opened.

## Known problems

- The first launch after each rebuild can take over 8 seconds while macOS checks the new binary. Later launches were ready in 0.6 to 1.4 seconds.
- macOS took 2.5 to 4.5 seconds to say whether the Finder extension is on. That check now runs in the background.
