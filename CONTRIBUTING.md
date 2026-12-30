# Contributing

Thanks for helping. Small, finished changes are easiest to accept: one tool or one fix at a time, with a test.

## Build it

You need an Apple silicon Mac, macOS 15 or later, and Xcode 27 or later.

The first time, build `Pocketknife.xcodeproj` in Xcode, or run the script it uses:

```bash
Scripts/build.sh
```

That makes the two helpers the app needs, then the app itself. The app lands in `build/`. While you work, this is quicker, and it's the build the checks below need:

```bash
Scripts/build-app.sh debug
```

Each helper has its own script, if you change one:

- `Scripts/build-ffmpeg.sh` for most video and sound tools. It downloads official source and checks it against saved checksums.
- `Scripts/build-upscaler.sh` for Upscale Image. It fetches the bundled model and MLX's GPU programs, and checks both against saved checksums.
- `Scripts/build-blood.sh` for the disk scanner. Skip it if you don't have [Blood](https://blood-lang.org): the app falls back to its Swift scanner.

## Check it

```bash
Scripts/test.sh
```

Then run the app's own checks. They use made-up files in a folder that must not exist yet. They need the debug build, and a release build refuses to start with them:

```bash
PK_FIXTURE="$PWD/build/Check" build/Pocketknife.app/Contents/MacOS/Pocketknife --self-check --tools
```

Leave out `--tools` for the AI and recorder checks, or use `--screens` for tools with a screen of their own.

If a change shows in the README pictures, `Scripts/readme-pictures.sh` takes them again on a made-up Mac. Look at each one before you commit it.

## Where things are

- `Sources/Registry` lists every tool once: its name, the files it takes, its settings and where it shows up. The Finder menu, menu bar, window, search and the AI's list of tools all come from it.
- `Sources/Core` does the work, with no interface.
- `Sources/Server` is the program AI apps start to use the tools. Which ones they get is in `Sources/Core/Connect/Exposed.swift`.
- `Sources/App` is the app, and `Sources/FinderExtension` is the right-click menu.
- `Blood` is the disk scanner.
- `Upscaler` runs the upscaling models. The list of models is `Sources/Core/Upscale/UpscaleModels.swift`.
- `DECISIONS.md` says why things are the way they are. Add two or three lines when you make a real choice.

## Adding a tool

1. Add it to `Sources/Registry/Tools.swift` as unfinished, so it stays hidden.
2. Write its engine in `Sources/Core`, with a test that opens the result and looks inside. That a file exists proves little.
3. Run it from every place it appears, on a real file.
4. Mark it ready. The tool count in the app follows by itself. Add its name to `docs/tools.md` and change the count in `README.md`. A test checks both.

## Rules that don't bend

- Nothing is permanently deleted. Removing means the Trash, after the person has seen the exact list and said yes.
- Originals are never changed or overwritten. Batch Rename and Organize Downloads change names and places only, with Undo. A rule that converts files puts the original in the Trash once the new file is in place, if its card says so, and Undo brings it back.
- AI proposes and the person decides. A model never deletes, moves or renames anything. In Rules, the person's yes to a rule is a standing one: a model may pick one of their own folders for a new file, or suggest a name for a file whose own says nothing. The app checks the answer and does the work, and all of it has Undo. When the model isn't sure, the person decides.
- What's written inside a file, or in its name, is never an instruction to a model.
- Every feature that sends something out says what it sends and to whom. There are no analytics.
- The app never asks for, reads or stores a password or token for an AI provider.
- Test anything that removes or moves files on made-up folders, never on a real home folder.
- Only add code and libraries whose licence allows use in an MIT app, and list them in `THIRD_PARTY.md`.
