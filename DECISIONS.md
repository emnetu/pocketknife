# Decisions

Newest first. Each entry: what was chosen, what was rejected, and why.

## Releases aren't notarized
Notarizing needs a paid Apple Developer membership, and this is a free open-source project. So a downloaded copy gets a warning from macOS the first time. The README says why, gives both ways past it for this one app, and links to the source. It never suggests turning Gatekeeper off, which would drop the check for every other app too. The cost: a new version has a new signature, so macOS can ask for permissions again after an update.

## An Xcode project with nothing in it but the build script
People expect to open a project and press Build. `Pocketknife.xcodeproj` has one target, which runs `Scripts/build.sh`, so there's still one way to build and no list of files to keep in step. An app built on the same Mac opens without a warning. Building the video helper no longer needs Homebrew: FFmpeg only wanted `pkg-config` to find four libraries the script had just built, so the script answers for it.

## Other AI apps can use the tools, through a small program of its own
Thomas wanted "blur the faces in this photo" to work from Claude, Codex or Cursor. The AI app starts `pocketknife-mcp`, which sits inside the app, and talks to it over a pipe. There's no port, no account and nothing running in the background. Rejected a switch on the main app, because one mistake there would open a second copy with someone's real rules. It understands both the current form of the protocol and the older one with a handshake, since apps use both.

## Nineteen tools for AI apps, not all of them
An AI can already change case or read JSON, and every tool in the list costs it attention. So only work on pictures, video, sound and PDFs is there, with duplicates and storage. Names and settings come from the registry. Converting is one tool for every kind of file. Clipboard History, passwords, permissions, and anything that quits, renames or changes a setting are left out altogether. Text comes back to the AI app, or goes into a file and stays out of the answer.

## An AI app can only suggest a cleanup
A suggestion is a list in a folder. Nothing on disk means "approved": the yes is a press on the button under the list, and it lives in the open app only. It covers the files that list showed, which the app looked up itself. An AI app's claim that a file is a copy counts once the app has compared both, byte for byte. Without a proven copy a file starts unticked. Return doesn't press the button. This holds against anything sent through the server. It can't hold back an AI that has its own access to the disk or the mouse, because that one doesn't need Pocketknife to delete a file.

## Connecting changes one entry in the other app's settings
Claude Code and Codex have a command for this, so that's used. For Claude Desktop and Cursor the entry is put into the text of the settings file, and every other byte stays. Rejected reading and rewriting the file, which would shuffle someone's own layout. The old file is copied first. If the file can't be read, or something else has our name, nothing is changed and the page says why.

## Naming files by what's in them happens on this Mac, whoever is connected
Thomas wanted downloads to be called what they are. Names from Apple's own model were good enough on made-up papers and stock photos, so what's in a file is never sent, and there's no setting to send it. The new name is a name like any other, so a rule that judges may send it later. It needs macOS 26 with Apple Intelligence, and macOS 27 for photos without words. Without those the switch is off and says why.

## Only names that say nothing are changed
`IMG_2041`, `document(3)` and `invoice (4)` say nothing about which one it is. `lease 2026` does, so it stays, even if it's wrong. Deciding that a name someone chose is wrong needs more certainty than a small model has. If what's in the file isn't clear, the old name stays too: a name that sounds right and isn't is worse than `IMG_2041`. So every name needs a word from the document or a plain thing in the picture, and a number has to be in the document. A photo gets the day it was taken from its own details.

## Naming goes before every other rule
So a rule that sorts by name sees the real one. It never runs in a project, where other files count on names. Downloads itself isn't a project, even with a loose `package.json` in it.

## A yes to a rule is a standing yes, for that rule only
Everywhere else someone confirms each list. A rule would be pointless if it asked every time, so the card stands in for that: which folders, what sets it off, what it does, and what it would do to what's there now. In return every action is shown, can be undone, and is written down before it happens. A rule can move, convert and make copies. It can't delete, and there's no way to ask for it.

## The app watches folders itself and compares lists
macOS's file events only say "look again". What's new is found by comparing the folder with the last look, by file number and not by name, so nothing is missed when the app was closed or events were joined together. Rejected acting on the events themselves, which can arrive late, twice or not at all. Rejected Shortcuts, Folder Actions and scripts, because Thomas wanted everything inside the app.

## Only the copy that holds the lock touches anything
With two copies of Pocketknife open, the second one waits. It shows the rules and the list, but Undo, answers, Pause and Delete say why they don't work there, because the first copy wouldn't know. A copy that's stopping keeps the lock until the file it's on is done. If someone deletes the lock file, the copy that lost it stands down before its next action. And a move macOS refused is struck from the log, so taking steps back never reverses something another program did.

## A file is touched only once it's whole
It has to stay the same for 3 seconds, or 8 for a folder, with no half-downloaded twin beside it, no Git lock in it and no program using it. A finished-looking file next to a stale download from days ago isn't held up.

## Rules that always do the same thing never ask an AI
A conversion or a fixed folder is plain app logic. Only a rule that has to judge sends anything, and only it and the sentence box carry the provider's logo.

## A rule that judges picks among folders that exist
It gets the same structure as Organize My Mac and answers with a folder's number. A folder it wasn't sent, or no answer, counts as not sure. Not sure means the file stays and the person is asked once. The answer is remembered for that rule. Rejected letting it make folders by itself, which turns a messy Downloads into a messy everything.

## With nothing connected, only the plain cases move
Sentences are read by simple patterns, and a rule that judges follows names and kinds and asks about the rest. Rejected Apple's model on the Mac for this, because a wrong move made while nobody is looking costs more than a question.

## What someone puts back stays back
After Undo no rule touches that file again. Undoing a conversion also takes back what another rule did with the result, so the original is really back as it was.

## A rule that fails three times in a row pauses itself
It says why, in the list and the panel. Turned on again, it tries those files once more and catches up. A rule someone paused by hand leaves what came in meanwhile alone. When a provider doesn't answer, it tries five times over about two hours before it pauses. With no internet it just waits.

## Notices are the app's own
A small panel under the menu bar icon that never takes the keyboard. Rejected system notifications: they need permission, go quiet in Focus, and can be missed for hours. Several actions at once share one notice.

## Only what nobody needs is ticked in What's Slowing My Mac
Leftovers are ticked: dev servers of closed projects, finished agent runs, and helpers of apps that quit. Idle apps are listed and never ticked. Anything that waits, syncs, serves or is scheduled is asked about by itself, and what's in use has no button at all. When it can't tell, a program counts as running on purpose. A dev server on a port still counts as left over when its project is closed, because every dev server listens. Any other listener doesn't.

## Quitting checks everything again first
Between the list and the press, a program can end and its number can go to another one. So each is matched on its number and its start time, and sorted afresh right before it's asked to quit. Something that came into use stays. Apps with windows are asked the way the Dock asks and never forced, because one that stays may be asking about unsaved work. macOS programs and other people's are only ever explained.

## A load counts once it lasts
A minute and a half, not a moment, so opening an app doesn't raise a warning. Memory goes by macOS's own pressure level, not by how full it is, since a healthy Mac fills its memory. The app says how much the leftovers use and never how much comes back. Graphics numbers are marked as estimates.

## A program that gets no turns isn't idle
On an overloaded Mac a hard-working program can go for seconds without the processor, so the time it used looks the same as sleep. What counts is whether it wants a turn, which macOS says at any moment. Being held up by the disk or by memory coming back counts as work too. So does having worked within the last hour, and so does macOS not answering in time. Before a quit is forced, only the time a program could have used counts, and one that never got its chance is left alone and said so. The price is that a true leftover is sometimes listed as running on purpose.

## AI can only make the list more careful
It explains when someone presses the button, never by itself. It gets programs by number, with passwords, keys, addresses and the user name taken out, and nothing that's in use. It can call something left over only where this Mac's own rules found nothing against it, and "not sure" or no answer means on purpose.

## An archived project is one packed file and a small one that opens it
The whole folder goes into one `.aar`, Apple's own archive format, which keeps dates, permissions, links, locks and tags, and which Finder can open without this app. In the folder's place stays `Name.archived`, plain text saying what it was, where it is and how to get it back. Opening it offers to restore and never does so by itself. Rejected moving the loose folder to a drive or iCloud: iCloud chokes on tens of thousands of small files, and most drives come in a format that drops links and permissions. Rejected zip, which loses some of those too.

## The original goes to the Trash only after the copy is read back
The archive is unpacked in memory and compared with the original, byte for byte and tag for tag. If anything in the project changed meanwhile, it stays. Room comes back only when the original leaves the Trash, and deleting it from there is a separate question that reads the archive through once more first. Packages and build files are archived too, because a project that can't be built again without them isn't restored.

## "Untouched" means nobody's own work changed
Dates of packages, build files and background Git fetches don't count, and neither does "last opened", which macOS doesn't keep reliably. A project someone copied here in the last 30 days, or that something on this Mac starts from, is shown and not ticked. One that shares its Git history with another folder, holds a photo library or is in use can't be ticked. No AI chooses, so there is no sparkle.

## Compress tools aim at a size, not a quality
You type or pick a size and each file lands just under it. A megabyte is 1,000,000 bytes, as in Finder, which also keeps the result under any limit that counts in larger ones. Quality gives way first, then pixels, and the tool says so when pixels go. A PNG stays a PNG and an MP3 stays an MP3.

## With several files, the size is for each one
The control says "Each file lands just under this." Files already under it are left out and stay as they are. Rejected one total for all of them, because most limits are for a single file. Ask is the exception: "small enough to email" shares one 14 MB email between the files, since mail grows an attachment by about a third and iCloud Mail stops at 20 MB.

## A size that would ruin the file is refused
The tool says how small the file can go, offers that size, and saves nothing. Rejected going a little over, which nobody would notice until an upload fails, and going under at any cost, which leaves a film nobody can watch.

## Compress in Finder needs no size
One click has no room for a question, so it aims for the first round size at or below two thirds of the file and never gives up pixels. If that would show, it stops earlier. Rejected a fixed 10 MB, which does nothing for most photos and too much to a long film.

## Compress Audio is a tool of its own
Thomas asked for a target size for audio, and no tool made sound smaller. MP3 stays MP3. WAV, FLAC and the rest become M4A, because they can't go small, and the tool says so.

## The look: a drawing and a colour for every tool
This replaces the fitted tray, which Thomas found ugly and hard to use. Each tool has one big object on a colour of its own, the same on its tile, its icon and its page, so it can be found without reading. Pictures are hardly ever shared: the pears are on Convert Images and nowhere else. The rest is ordinary macOS: sidebar, toolbar, system font and standard controls. Rejected one shared photo with small changes, because nine image tools looked the same at a glance.

## The sparkle only marks what an AI does
It's Apple's symbol in violet, never an emoji. The size on Home's card comes from file dates, so the number has no sparkle and the "Let Claude Choose" button does. Rejected putting it on the number, which would claim something that isn't true.

## Only what can be got back starts ticked
Clean Up ticks a zip when every file in it is beside it, byte for byte, and an installer or disk image when macOS noted the web address it came from. Being in Downloads proves nothing, since a backup can be saved or AirDropped there. Old downloads, videos and screenshots are listed and never ticked.

## Apple's model on this Mac doesn't choose files to remove
On a made-up list it ticked a wedding film or a family backup in 6 of 8 tries. So with no provider connected, "Let AI Choose…" opens the AI settings instead.

## Activity is remembered for 90 days, on this Mac only
It keeps file names, places and sizes, up to 1,000 of them, in the app's own folder. That makes the week's total and Undo work after a restart. Clear Activity forgets the list and leaves the files. Rejected keeping it only until the app quits, because people look for yesterday's file.

## Uninstall App matches identifiers, not names
Every app has an identifier such as `com.example.app`, and only folders named exactly that are ticked. A folder that shares just the app's name is listed but not ticked, because two apps can share a name. A longer identifier that belongs to another installed app is left out.

## "App Is Damaged" never lets a changed app through
The tool takes the download mark off one app, after a warning. If the files inside don't match the maker's seal, it says to download the app again and offers nothing else.

## Presentation Mode covers the desktop instead of changing it
A picture of the wallpaper goes over the icons. Rejected the usual hidden Finder setting, which needs Finder to restart and stays on if the app quits.

## Clipboard History is off at first and lives in memory
Nothing is written to disk, and anything a password manager marks as secret is skipped. The cost is that the list is empty after a restart.

## Network Speed Test uses the test built into macOS
It talks to Apple's servers and no one else, and the screen says so first. Rejected third-party speed test sites.

## JSON is read by our own code
macOS's reader loses the order of names and rounds long numbers. Ours keeps both, says which line a mistake is on, and stops at 100 levels deep.

## Finder's menu keeps five quick actions and a More item
With over 40 tools, a photo now fits more than a dozen of them. More opens the window with the files in hand, showing only tools that can use them. Rejected a longer menu.

## Hidden details are cut out of JPEG and PNG files, not re-saved
The file is copied piece by piece, keeping only the parts that draw the picture, so every pixel stays the same and anything unknown is left behind. That includes the second picture phones add after the first, which has its own location. Other formats are saved again from their pixels.

## Blurred faces are rebuilt from six blocks
A plain blur can be partly undone. Each face is reduced to about 6 by 7 averages and drawn from those, and the old thumbnail is dropped. Both of macOS's face detectors run, because a missed face is the costly mistake.

## Lighter PDFs use a Quartz filter
PDFKit's own "optimize images" option changed nothing in a test file, while a filter took it from 15 MB to 222 KB and kept its text and links. Rejected redrawing pages as pictures, which would lose both.

## Unzipped files keep macOS's download warning
macOS checks apps from a download before they first open, and `bsdtar` drops the mark that triggers it. The app copies the mark onto everything it unpacks, or unpacks nothing.

## The recorder keeps everything apart until you save
Screen, camera, microphone, Mac sound and pointer are separate files, and the edit is a small list beside them, so any zoom can change later. One drawing routine makes the preview, the saved video and the tests. Rejected burning zooms in while recording: it can't be undone and costs frames.

## macOS's own picker chooses what to record
The app only ever sees the screen or window you pick, and never needs a list of your open windows. Rejected a custom picker, which would look nicer but needs access to everything first.

## Zooms grow around a fixed point
The first version panned the picture and clamped it at the edges, and a test caught it jerking as it left an edge. Growing around one point inside the picture can't jerk or show a gap.

## Word files go through Quick Look, then WebKit
Quick Look keeps pictures, sizes and margins that the `textutil` converter drops. WebKit lays the pages out with scripts off and all network access blocked. Rejected bundling LibreOffice (hundreds of megabytes). For Markdown and HTML the app reads the .docx itself, because `textutil` loses headings.

## A compressed file that isn't smaller is refused
If the result saves less than 3%, the tool says so and saves nothing. Rejected quietly keeping it: people would swap a good file for a worse one.

## Several PDF pages become one folder of pictures
Rejected loose files, which would flood the folder a PDF sits in. Undo refuses to trash that folder if someone has since put their own files in it.

## Being signed in to a provider isn't consent
If Claude Code, Codex or Copilot is already signed in on this Mac, its card says "Ready", and nothing is sent until someone presses "Use Claude". Rejected connecting by itself, which would send file names to a company nobody had picked inside this app.

## Copilot is driven over a private pipe, with its own home folder
`copilot --acp` with JSON lines in and out. It replaced `copilot -p`, which puts file names in the process list, where other programs can read them, and which looked for files instead of answering. With the app's own `COPILOT_HOME` it no longer loads the person's servers. Its session history is deleted after each answer.

## Ask describes, the app searches
The model never sees a list of what's on the disk. It turns a request into a search (words, kinds, place, dates, size), and Spotlight runs that here. Rejected sending an index of files with each question: slower, costlier, and it shares far more.

## Spotlight finds files for Ask, Free Up Space and Screenshot Sweep
It already knows when a file was last opened and which pictures are screenshots, and answers in about a second. The Blood scanner stays for Storage Explorer and duplicates, which need every file. If the AI fails or invents a file, rules on this Mac choose instead and the screen says so.

## Screenshots are sorted on this Mac
Apple's text recognition reads each one and a few word lists guess its purpose. Rejected sending pictures to a provider: screenshots hold too much that's private. Receipts, bookings and anything under six months start as kept.

## "Delete for good" only touches what was just moved
It deletes the files this cleanup put in the Trash, after its own confirmation. Rejected emptying the whole Trash, which could hold things someone still wants.

## Colour belongs to the tools, buttons stay neutral
*Replaced too: the main button now uses the Mac's own accent colour.*
The main button is ink on foam in both themes. The mockup's amber button in dark mode was dropped: amber already means Docs.

## Two items in Finder's menu, not seven
"Convert to" and "Pocketknife" each open a submenu. Rejected listing every action at the top level, which would crowd out what else is in that menu.

## The drop zone saves next to the original
Files dropped on the menu bar panel come from somewhere, so results land beside them, like Finder. A clipboard picture has no folder, so it goes to the dated one in Downloads.

## Design direction: the fitted tray
*Replaced by "The look: a drawing and a colour for every tool".*
Every tool is a shape cut out of a foam tray, with its category's colour showing underneath. An empty cut-out is also the drop zone, so the look explains itself. Rejected "Handle" (steel tools on coloured knife handles: the tools go grey and hide behind the handle at menu size) and "Manual" (line drawings, serif headings, one red: elegant, but nothing separates video from PDFs once there are 102 tools). Five category colours carry the sorting; everything else stays neutral.
Fixes to make while building it, seen in the mockups: cards must share one height, descriptions mustn't be cut off, and amber and orange need dark text on them. Boards are in `docs/design`.

## Blood helper walks one folder level at a time
Each level is read in parallel and merged in order. Rejected Blood's own work-stealing `walk` package: it doesn't return access times or iCloud flags, and a level-by-level walk gives the same output every run, which makes it testable.

## Scans leave no trace
The helper turns off access-time updates and iCloud downloads for its own process. Without this, looking for duplicates reset the "last opened" date of every file it hashed, and Free Up Space depends on that date.

## FFmpeg is our own LGPL build
FFmpeg 9.0.3 with LAME, libwebp, Opus and libvpx, no GPL parts and no networking. Rejected Homebrew's build (GPL, and people would need Homebrew) and prebuilt downloads (mostly GPL). H.264 and HEVC come from Apple's encoders instead of x264 and x265.

## Swift package and a build script
`swift build` compiles everything and `Scripts/build-app.sh` assembles the bundle. Rejected a full Xcode project that lists every file (noisy to review) and XcodeGen (one more thing to install). `Package.swift` still opens in Xcode.

## Local builds use a plain ad-hoc signature
macOS ties permissions to the signature, so it may ask again after a rebuild. A looser signature that would keep them was rejected because it would also let any app with the same identifier inherit them.

## The Finder extension hands over with a private URL, and the app checks who sent it
The extension is sandboxed, so it sends only paths and an action. Any app or web page can open a URL, so the app acts only on ones sent by its own extension. Rejected an app group (needs a developer team) and distributed notifications (sandboxed senders can't attach data).

## Claude runs through the unmodified Claude Code, with a condition
Anthropic's docs rule out offering Claude.ai login in third-party apps, but describe products that run the unmodified Claude Code with each person's own sign-in, under the Commercial Terms. The app only starts Claude Code's own commands, never restricts its sign-in methods, and never sees a token. Publishing with it on needs Thomas to accept those terms, so it sits behind one switch. See `docs/providers.md`.

## ChatGPT runs through the Codex CLI
Rejected Sign in with ChatGPT for open-source apps for now: it hands the app an access token to store, and this app never holds one. OpenAI recommends moving to it eventually, so this is worth revisiting.

## Copilot runs through the Copilot CLI in the app's own folder
Rejected the SDK helper: it would add a Node, Go or .NET runtime for one prompt and one reply. The app gives the CLI its own `COPILOT_HOME`, because with the default one it loads every MCP server the user has set up.

## Editors send one hidden setting, and share one screen
Trim, Mark Up, Redact, Organize PDF and Fill & Sign put everything a person did into one setting that the engine reads. The AI never sees or fills it. This merges nine jobs into six tools with one frame around them. Rejected a separate engine path for each, which would have needed its own naming, Undo and safety checks.

## A redacted PDF is redrawn whole
A covered page becomes a picture with its remaining words read back in. Every other page is redrawn too, because links, notes, outlines and file details can hold the same words. The cost: links and form fields in the copy stop working. Rejected removing only the covered words, which leaves too many places to miss one.

## The model on this Mac fills in forms and never writes freely
Summarize and Ask a Document use Apple's model, so nothing leaves the Mac. With free writing, one sentence hidden in a file took over the whole reply. Filling in a fixed form stopped all three tricks tried, and an answer has to name a passage it was really given. A provider can be picked instead, each time, with a line saying what is sent.

## Transcribing never leaves the Mac either
It uses Apple's newer speech model from macOS 26 and the on-device recogniser before that. Rejected bundling Whisper: another large download for something macOS already has. If a language can't be done on the Mac, it says so and stops.

## Renaming and tidying share one careful mover
Files move in one step that refuses a taken name, swaps go through a spare name, and each file is checked to be the one that was shown. These two tools do change the names of originals, because that's the job. Contents never change, and Undo puts everything back.

## Download Video doesn't come with yt-dlp, but can fetch and update it
Direct links to a video file work by themselves. For pages, the app uses yt-dlp, with people's own settings for it switched off. It still isn't in the app: it needs updating every few weeks, far more often than the app. A copy that was 15 months old failed on YouTube, with a message nobody should have to read. So when a site won't hand over a video, one button gets the newest yt-dlp and tries again.

The button fetches the makers' official releases of yt-dlp and Deno from GitHub, checks each against the checksum published with it, and only then unpacks it into the app's own folder. The checksum catches a damaged file, not a break-in at the maker, which is the same trust yt-dlp's own updater has. Deno is there because yt-dlp now needs it for full YouTube support. Without it, "Only the sound" failed. From then on the app's copy is used first. A copy someone installed is never changed, because Homebrew or another tool looks after it. Rejected running `brew upgrade`: it can change other programs too, and many people don't have Homebrew.

Nothing is fetched until the button is pressed. Videos that are copy-protected, private or need a sign-in are still refused, and the screen still says to save only what you have permission to keep.

## The three extra AI features all run on the Mac
Ask with nothing connected, names suggested from what's inside a file, and quiet suggestions in the menu bar. All three save effort without sending anything or needing a sign-in. The first two need macOS 26 and Apple Intelligence, and say so. Suggestions use no AI at all. Rejected more features that need a provider, since those already have Ask and Free Up Space.

## Apple's model gets its own, shorter version of Ask
It's far smaller than the others, and given their full instructions and tool list it didn't finish. So it answers two short questions with only possible answers to pick from, and plain code catches what it tends to miss, such as "PDF" or a person's name. Its reply passes the same checks as any other. A connected provider is still used first.

## A suggested file name is put together from parts
Asked for a whole name, the model used the one that a sentence inside the file told it to. Now it gives the kind, the subject and the date, and the app joins them. A number that isn't in the file is refused, because a wrong date is worse than none.

## Suggestions start off, and stay quiet
The panel asks once. When on, it looks at Downloads and the Desktop at most every six hours, never in Low Power Mode, and shows two lines at most. Each can be hidden for a month. Notifications are a second switch, at most one a week and only for 1 GB or more.

## A new file gets a next step only when it's very likely the right one
Six rules, no AI and no provider: a scan becomes searchable, a recording of 250 MB or more shrinks, HEIC, WebP and AVIF become JPEG (PNG if see-through), films and sounds this Mac can't play become MP4 or MP3, and an archive nobody has opened is unzipped. macOS itself is asked what it can play, so the answer follows the version. Only a recording over 1 GB is said to be for Slack, because that's Slack's limit for a file on its help page (read 30 December 2026). Rejected, because they'd be wrong too often: Word to PDF, removing a PDF's password, transcribing sound, and shrinking films someone downloaded.
Files count for a week, one card of each kind, three on Home and two rows in the panel. A card whose title says exactly what comes out starts at once. Shrinking waits for Run, because it costs quality.
Waving a card away is remembered by the number macOS gives the file, so a rename doesn't bring it back and no name is stored. Files that are only in iCloud are never looked into. Cards use the folder access Home already asks for, and Settings can turn them off.

## The 14 developer tools are one panel with tabs
Thomas asked for this. The panel counts as one tool, so the app has 86. Search still finds a tab by its own name and opens the panel there. What's typed is kept while moving between tabs and forgotten when the panel closes, because it can be a password or a token.

## Upscale Image does its heavy work in a separate helper
`pkupscale` is a small Swift program built on Apple's MLX. If a model runs out of memory, it stops and the app doesn't. The helper only does the numbers. The app handles rotation, colour, transparency, metadata and saving, so every model gets those right in the same way. It lives in its own folder in Resources because MLX looks for its GPU programs beside itself.

## The upscaler's large parts are fetched by a script
The Fast model (30 MB) and MLX's compiled GPU programs aren't in git. `Scripts/build-upscaler.sh` fetches exact versions and checks their checksums. The GPU programs come as a 153 MB file for every use of MLX. Keeping only what the helper calls makes it 2 MB. Rejected compiling them here, because that needs a separate download from Apple.

## One list of models, and downloads only on request
`UpscaleModels.swift` holds everything about each model: address, exact version, checksums, memory, speed and licence. Changing a model means changing that file. A larger model is fetched only when someone presses Download. A finished one goes to the Trash when removed. Half a download is deleted, since it's the app's own and no use to anyone.

## 4K means the longest side is 3,840 pixels
Portrait pictures get the same treatment as landscape ones. A tiny picture grows eight times at most, because there's too little in it to fill a screen. 2x and Max stop at 7,680, and Max is four times. A picture that's already as large as the chosen size is left alone, with a line saying so.

## Times come from this Mac once it has run a model
Before that, they're worked out from runs on an M3 Pro and the graphics power Apple publishes for each chip. Previews and small pictures don't count, because most of their time is starting up. Only the M3 Pro was measured, so other Macs' first estimates are guesses.

## Added models have to match what the app already runs
"Add a model" reads the start of each file, which lists what's inside, and compares it with the kinds the helper knows. It doesn't trust the page's description. Only safetensors files are accepted, since those can't hold code, and the version is pinned the moment it's added. The same check runs again on what arrived. RealPLKSR models that end in DySample work too, because most of the ones people share do. SeedVR2 7B, and layouts other than mflux's, are refused with a reason.

## Pages that need close work get the full width
Redact, Fill & Sign and Mark Up open with the page as wide as the window allows, and zoom with the buttons, a pinch or the usual keys. The page is drawn again at each size, so small print stays sharp. All pages sit in one scroll, because Redact asks people to check every page. The app works out where each page goes from its size and draws only the ones near the view, so a 300-page file opens like a short one. Every page is as wide as the others, even one on its side. Redact's list is there from the start, because a list that appears later makes the page jump just as someone is drawing on it.

## A file that may be the only copy says so
Free Up Space and Ask mark every file this Mac knows no way to get back, and list those first in the confirmation. Fixed rules decide it, never the AI's opinion. Anything the rules don't recognise gets the warning, because one that wasn't needed costs a glance and a missing one can cost the file.

## One control for a target size
A field that takes "2.5 MB" as people write it, with quick choices under it. A megabyte is a million bytes, as in Finder. While the words can't be read as a size, the tool's button waits, so nothing runs on a guess.

## The click test moves the pointer first, and gets one try
Test clicks on "Keep One of Each" and Undo were sometimes lost. Pressed the instant the page appeared, with no pointer near, our button lost 7 of 12, and so did a bare SwiftUI button in a window with none of our code. After a fifth of a second it lost none of 12, and none of 12 when the pointer moved onto it first, as a hand does. The test now does that, and the second try is gone.
A few presses were still lost. In shuffled blocks in a bare window, the gap since the last press decided it: 7% lost with presses close together, 0.25% a second apart. Event numbers made no difference. So the test holds each press for 70 milliseconds and leaves 1.2 seconds between them. That makes a run a few minutes longer.

## Organize My Mac proposes with numbers, and the app decides what's allowed
The provider gets a numbered list of names, places, sizes, dates and kinds, 260 lines at most, and answers with numbers. Every change is then checked on its own: nothing it wasn't sent, nothing into or out of a project, no names like "Misc", nothing across iCloud or disks. What fails is left out and shown under "left out". One bad line doesn't spoil the plan.

## Some things are never in the plan at all
Library, Applications, photo and music libraries, sync folders such as Dropbox, folders other programs look for by name, hidden files and links aren't in the list, so no answer can name them. The Desktop, Documents and the like stay put, but things in them can move. Projects and files keep their names. A folder holding hidden files, links or apps can move whole but is never emptied into another.

## Every step is written down before it happens
The move log says what is about to move, then moves it, so Undo works even if the app stops halfway. Undo checks that each thing is still the same one, puts it back, and restores the folder dates. Folders left empty go to the Trash. The log and the code that recognises a project are shared with other tools, and neither knows about the Organize screen.

## Questions go to a provider only if one made the plan
Someone who chose the rules on this Mac gets answers from what the app knows: size, kinds, date and the reason. Without AI, a note can only name folders to leave alone, and the screen says so rather than ignoring the rest.

## Old paths are warned about, never rewritten
Shell files, scripts, login items, links, Git worktrees, Python environments and editors' lists of recent folders are searched on this Mac for the old places. The app lists what it finds before and after. Changing someone's scripts for them could break more than it fixes.

## A file that can't be opened gets one message and one button
The editors used to show their empty tools around the error, with Save a Copy still lit. Now the reason stands alone, with a button to choose another file.

## Films macOS can't show still get a picture
Formats such as MKV have no preview in macOS, which left Convert Video with an empty space. The app takes a frame from the film itself, a little way in because many start black. A file with no picture at all shows its icon.

## Settings is in the sidebar, and an AI is connected where it's wanted
Thomas looked for Settings in the window and there was no sign of it, only Command-comma and the gear in the menu bar panel. It now sits at the foot of the sidebar with its shortcut shown, where it stays put while the list scrolls. Buttons that offer an AI used to send people off to a page in Settings. They now open a sheet right there, which says what the AI would do on that page and what it would be sent, and closes by itself once one is connected. Nothing is sent by connecting: the page's own button still has to be pressed. The menu bar panel closes when anything else opens, so from there it still goes to Settings.

## A provider's logo means something leaves this Mac
Thomas wanted AI features to look like AI features, with the logo of the connected provider where that could be tasteful, and then narrowed it: only for a connected provider, because that's when data leaves the machine. So Claude's, ChatGPT's or GitHub's logo sits on each button that sends something, and on what came back ("Picked by Claude"). The sparkle only offers to connect one. Nothing else is marked: rules in the app and Apple's model run here, and saying so on every page was noise. What's Slowing My Mac shows no logo until its button has been pressed, since rules do the first pick.
A filled blue button has no symbol, because no logo may be recoloured and a sparkle there would stand for two things. Its words name the provider, and the logo stands in the line under it. Rules work with nobody pressing anything, so each one a provider decided carries its logo in the notice, the panel and the list. The name is saved when it decides, so it stays right if another provider is connected later. Copilot is shown by GitHub's own mark, since GitHub retired the separate Copilot logo in 2025.
The files are the owners' own, unaltered, in `Resources/Logos`, with their sources. Taking one out brings back the sparkle and the name. Read on 30 December 2026: GitHub lists showing an integration as a permitted use. OpenAI allows its logos where they directly relate to its services, less prominent than your own, under its terms. Anthropic's guidelines ask for approval beforehand, so that has to be settled before the app is public.

## What's Slowing My Mac leads with what to do
The readings look like Activity Monitor because they are the same readings, and the advice was one grey line under a button. The advice now has a card: what you can quit, what each one uses, and the button. "Processes" became "programs". Each leftover also says why it can go, from what the app knows. Once a provider has reviewed them, its finding stands there in one sentence, for as long as the same things are still ticked.

## Login Items suggests only what there's proof for
Something is suggested when its program is gone, when its app was last opened over 30 days ago, when macOS has no such date but nothing the app saves has changed for 90 days, or when an app that opens at every login wasn't in front on any of 14 days this app ran. macOS sets "last opened" at every login for apps that open by themselves, and loses all these dates when it builds its search index again, so a missing date is never a reason. For the last case the app remembers one day for each app that opens at login, on this Mac only.
Whatever works unseen is never suggested: sync, backup, security, passwords, VPN, drivers and updaters go by name, and anything that listens on a port, talks to another computer or keeps the Mac awake goes by what it does. Updaters mend security holes, so they are suggested only once their app is gone. The price is that some things nobody needs aren't suggested.

How far an app's own files can be trusted was measured on this Mac on 30 December 2026. For the 11 apps where macOS knew the last opening and the files could be read, the files were never more than 1.6 days behind it. So files that stayed still for months do mean an app wasn't opened. Files that changed prove nothing, since that also happens in the background, and they are never used that way.

## With nothing unused, Login Items asks instead
On a new Mac there's often no proof about anything, and an empty top looks broken. So the page then starts with up to three of the heaviest things that can go, as a question: "Do you need these at startup?" They pass the same safety rules as a suggestion. It never says they aren't used.

## Login Items shows what macOS really started
A file in the startup folders doesn't mean it runs: System Settings can hold it back, and the old page showed those as on. What wasn't loaded at this login is now listed apart. Apps under "Open at Login" are there too. macOS has no current way to read or change that list, so an old one is used that still works and asks for no permission. An app taken off it is written down first, so it can be put back. What an app registered itself, and what runs for the whole Mac, is switched in System Settings. Processor use is the average since each one started, because that's what an item costs over a day.

## Battery Health leads with the real figure
It was a drawing over four rows of text, and the drawing said 88% on every Mac. The figure is now the page, with macOS's own verdict beside it, then charge cycles against what the battery is made for, and the charge now. Temperature is gone, since there's nothing to do about it.

## Download Video asks which sizes there are, and stops at 4K
Until now it took the largest MP4 a site had, without a word. For one of Blender's films that was 8K. Now a pasted link is looked up first, which took about three seconds, and the page offers the sizes that video has. If that fails, it offers "up to" 4K, 1080p and 720p, and the size is read from the saved file either way, never assumed.
- Sizes go by the names people use. A wide film of 3840 by 1608 is 4K, and a phone video of 1080 by 1920 is 1080p.
- For each size it takes the version this Mac can play, then the smoothest, then the one that plays on the most other devices. Up to 1080p on YouTube that's H.264. Above that it's AV1 on Macs with a chip that plays it (this M3 Pro does), and VP9 on the others. QuickTime Player can't open VP9, so that one is converted to HEVC, and the page says so before the download starts.
- Whether a saved file opens is asked of macOS itself. If it doesn't and can't be converted, the page says that too.
- FFmpeg here reads AV1 only through the chip, so the other video tools failed on such files. They now try again that way. Rejected adding an AV1 library: building it needs tools that Xcode doesn't come with.
- A link to a playlist saves its first video. Before, it fetched all of them and kept the largest.

## Joined videos take the largest clip's size
Merge Videos used the first clip's size, so a 720p clip at the front shrank a 4K one without a word. The largest clip now sets the size, the shape and the frames a second, wherever it is in the list. If several are equally large, the first of them does. 4K, 1080p and 720p can be chosen instead, and nothing is enlarged past the largest clip. The page says what size comes out before and after. Convert Video offers the same GIF widths as Video to GIF, and only shows them once GIF is picked.

## Organize My Mac gives the room to the trees
A card said "click anything above" until something was picked. It now appears once something is, and until then changing the plan takes one line. A tree draws all its rows up to 400 of them. A lazy list guesses the height of rows it hasn't drawn, and jumping to a picked one left a gap.

## Home opens on this Mac, and connecting an AI changes something
Someone connected Claude, opened the app again and saw nothing new. It wasn't a bug: every open page notices at once, and a check now holds that. But the only thing on Home that said anything about the Mac was hidden until "Show My Latest Files" was pressed, and nothing said what connecting was for.
- "Your Mac" comes first on Home: space that could go, old projects, what's slowing it down and what starts at login. All of it is worked out on this Mac, so it carries no logo and needs no AI. It says when it last looked, when it's looking, and when there's nothing to do.
- What needs no permission shows at once. Files and projects wait for one yes, because macOS asks about each folder. Before that, Home claims nothing about files.
- One action for a connected AI: Look Over My Mac. What's sent is written beside the button: names, folders, sizes and dates, names of programs, and how full the disk is. Nothing goes before the press. The answer is a list of numbers from what was sent, so it can't name a file, a size or a tool of its own, and each suggestion only opens a page.
- Connecting ends on a page that says it worked and starts what the person came for. The window holds that sheet, because the button that opened it is gone once something is connected. Settings lists what the AI can do now, and each line goes there.
- The same code was run read-only on a real Mac, printing counts and sizes only (`PK_HOME=1 swift test --filter HomeLiveTests`), because made-up findings had hidden this. It said 22 old projects, and 17 of those were packages Go had downloaded. Folders where Go, Python and Conda keep downloads are no longer searched, on Home or in Archive Old Projects. Music and Pictures are left out too.
- Before macOS allows the folders, the index only holds a small part of what's there. "Nothing big to clear" would have been false, so Home says nothing about space until it may look.
- Projects are lilac and startup programs blue now. Next to each other on Home, three of the four tools were orange.
