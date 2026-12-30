# Decisions

Newest first. Each entry: what was chosen, what was rejected, and why.

## Colour belongs to the tools, buttons stay neutral
The main button is ink on foam in both themes. The mockup's amber button in dark mode was dropped: amber already means Docs.

## Two items in Finder's menu, not seven
"Convert to" and "Pocketknife" each open a submenu. Rejected listing every action at the top level, which would crowd out what else is in that menu.

## The drop zone saves next to the original
Files dropped on the menu bar panel come from somewhere, so results land beside them, like Finder. A clipboard picture has no folder, so it goes to the dated one in Downloads.

## Design direction: the fitted tray
Every tool is a shape cut out of a foam tray, with its category's colour showing underneath. An empty cut-out is also the drop zone, so the look explains itself. Rejected "Handle" (steel tools on coloured knife handles: the tools go grey and hide behind the handle at menu size) and "Manual" (line drawings, serif headings, one red: elegant, but nothing separates video from PDFs once there are 102 tools). Five category colours carry the sorting; everything else stays neutral.
Fixes to make while building it, seen in the mockups: cards must share one height, descriptions mustn't be cut off, and amber and orange need dark text on them. Boards are in `docs/design`.

## Blood helper walks one folder level at a time
Each level is read in parallel and merged in order. Rejected Blood's own work-stealing `walk` package: it doesn't return access times or iCloud flags, and a level-by-level walk gives the same output every run, which makes it testable.

## Scans leave no trace
The helper turns off access-time updates and iCloud downloads for its own process. Without this, looking for duplicates reset the "last opened" date of every file it hashed, and Free Up Space depends on that date.

## FFmpeg is our own LGPL build
FFmpeg 9.0.3 with LAME, libwebp, Opus and libvpx, no GPL parts and no networking. Rejected Homebrew's build (GPL, and people would need Homebrew) and prebuilt downloads (mostly GPL). H.264 and HEVC come from Apple's encoders instead of x264 and x265.

## Swift package and a build script, no Xcode project
`swift build` compiles everything and `Scripts/build-app.sh` assembles the bundle. Rejected a checked-in Xcode project (noisy to review) and XcodeGen (one more thing to install). `Package.swift` still opens in Xcode.

## Local builds use a plain ad-hoc signature
macOS ties permissions to the signature, so it may ask again after a rebuild. A looser signature that would keep them was rejected because it would also let any app with the same identifier inherit them.

## The Finder extension hands over with a private URL, and the app checks who sent it
The extension is sandboxed, so it sends only paths and an action. Any app or web page can open a URL, so the app acts only on ones sent by its own extension. Rejected an app group (needs a developer team) and distributed notifications (sandboxed senders can't attach data).

## Claude runs through the unmodified Claude Code, with a condition
Anthropic's docs rule out offering Claude.ai login in third-party apps, but describe products that run the unmodified Claude Code with each person's own sign-in, under the Commercial Terms. The app only starts Claude Code's own commands, never restricts its sign-in methods, and never sees a token. Publishing with it on needs Thomas to accept those terms, so it sits behind one switch. See `docs/providers.md`.

## ChatGPT runs through the Codex CLI
Rejected Sign in with ChatGPT for open-source apps for now: it hands the app an access token to store, and this app never holds one. OpenAI recommends moving to it eventually, so this is worth revisiting.

## Copilot runs through the Copilot CLI in the app's own folder
`copilot -p` with JSON output. Rejected the SDK helper: it would add a Node, Go or .NET runtime for one prompt and one reply. The app gives the CLI its own `COPILOT_HOME`, because with the default one it loads every MCP server the user has set up.
