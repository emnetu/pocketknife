# AI and privacy

Nothing leaves your Mac unless you use a feature that says it does. There's no account and no analytics.

## AI on your Mac

On macOS 26 or later with Apple Intelligence, Ask, Summarize, Ask a Document and names from what's in a file use Apple's model on your Mac. Nothing is sent, and there's nothing to sign in to. Transcribe also stays on your Mac.

## Claude, ChatGPT and GitHub Copilot

For harder requests you can connect one of these, in Settings or right where you need it. Its logo then shows wherever something is sent to it.

<img src="pictures/ai.png" width="420" alt="The AI page in Settings, with Claude connected and a row that opens to show what gets sent">

Pocketknife uses the provider's own command-line tool, which you install and sign in to yourself. It never sees your password or token.

By default a provider gets your words and details such as file names, sizes and dates, not what's inside your files. Three features work differently:

- **Summarize** and **Ask a Document** send the document's text, only if you pick a provider for that document.
- **What's Slowing My Mac** sends the names and commands of programs you aren't using, with passwords and keys taken out, only when you press its AI button.
- **Rules** that sort files with AI send the names and details of new files by themselves as they arrive, until you pause the rule.

AI never deletes, moves or renames anything itself. It proposes, and the app acts only after you say yes. A yes to a rule stands until you pause it.

[Exactly what each feature sends, and how each sign-in works](providers.md)

## Using Pocketknife from an AI app

In Settings, AI, Connect to AI apps, you can let Claude, Claude Code, Codex or Cursor use some of the tools. This is off until you press Connect.

- **Your files are worked on here.** The AI app starts a small program inside Pocketknife on your Mac. It opens no network port, and originals are never changed.
- **Results go to the AI app.** That includes text from a document, words from a recording, and names and places of files. The app may send them to its provider.
- **Cleanups wait for you.** An AI app can only suggest files for the Trash. Nothing moves until you press the button in Pocketknife, and it can't press it through these tools. An AI app that you let control your screen or delete files by itself can do that with or without Pocketknife.

## Tools that use the internet

- **Web Page to PDF** opens the page you give it.
- **Network Speed Test** measures your connection with Apple's test.
- **Download Video** uses [yt-dlp](https://github.com/yt-dlp/yt-dlp) for videos on web pages. It isn't part of the app. If you press the button for it, the app fetches yt-dlp and [Deno](https://deno.com), which it needs, from their official GitHub pages. When you paste a link to a page, it asks that site which sizes the video comes in. Nothing is downloaded until you press Download.
- **Upscale Image** comes with one model. It fetches others from Hugging Face only if you press Download or add one from a link. Your pictures are never sent anywhere.
- **Translate** may ask macOS to download a language once.
