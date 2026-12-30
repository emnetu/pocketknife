# Progress

## Needs Thomas

Nothing here stops the build. Each item says what stays unproven until it's done.

- **Turn on the Finder extension** (System Settings > General > Login Items & Extensions > Finder), once the first real build is ready. Until then the menu inside Finder is untested. macOS already lists the extension.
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
| 2. Design direction | Chosen: the fitted tray. Tokens next |
| 3. Foundation, Convert Images, Convert Video, Merge PDFs | Not started |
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

0 of 20 in Phase 1. A tool counts once it has been run from every place it appears on a real sample file and the result opened.
