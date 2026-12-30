# AI providers

How each sign-in works, what the provider's own pages say about it, and what has been tested. Checked on 29 December 2026.

The rule for all three: the app starts the provider's own command-line tool, the person signs in on the provider's page, and the app never sees, copies or stores a password, key or token. Each request runs in a new empty folder with tools turned off. It gets a prompt and returns JSON, which is checked before anything is shown.

| | Claude | ChatGPT | GitHub Copilot |
| --- | --- | --- | --- |
| Tool | Claude Code (`claude`) | Codex CLI (`codex`) | Copilot CLI (`copilot`) |
| Sign in | `claude auth login` | `codex login` | `copilot login` |
| Tools off | `--tools ""`, no MCP, no settings, no saved session | Read-only sandbox, web search off, no user config, not saved | `--available-tools ""`, built-in servers off, own `COPILOT_HOME`; any request for a tool is refused |
| Real answers seen | Ask, Free Up Space and Organize My Mac | Not yet: usage limit until 4 January 2027 | Ask and Free Up Space |
| Sign-in button tested | Not yet, already signed in | Not yet, already signed in | Not yet, already signed in |

## Claude

[Legal and compliance](https://code.claude.com/docs/en/legal-and-compliance) says third-party developers may not offer Claude.ai login in their own apps or route requests through plan credentials for their users. It also describes products that run the unmodified Claude Code, where each person signs in to it themselves, as allowed under the Commercial Terms, as long as the binary isn't changed and its sign-in methods aren't restricted. It can be named in plain text, without logos.

So the app starts Claude Code exactly as installed and offers whatever sign-in it offers. **Before publishing, the publisher has to accept those Commercial Terms or ask Anthropic.** This is a reading of the page, not legal advice.

## ChatGPT

- [Codex app-server](https://developers.openai.com/codex/app-server.md): local and open-source apps already using its sign-in can carry on, and OpenAI recommends moving to Sign in with ChatGPT.
- [Sign in with ChatGPT for open-source apps](https://developers.openai.com/siwc/token-sharing-open-source): the app itself would receive and hold tokens, which breaks the rule above.

So the app uses the Codex CLI for now. If OpenAI retires that route, this card needs a new method.

## GitHub Copilot

[Authenticating the Copilot SDK](https://docs.github.com/en/copilot/how-tos/copilot-sdk/authenticate-copilot-sdk/authenticate-copilot-sdk) describes using the signed-in user in desktop apps. T3 Code does this in [64534](https://github.com/pingdotgg/t3code/pull/64534) and [65087](https://github.com/pingdotgg/t3code/pull/65087). The SDK has no Swift version, so the app talks to the same CLI over its Agent Client Protocol mode.

The CLI also accepts the GitHub CLI's sign-in (`gh`). Signing out would sign the person out in their terminal too, so the app only offers Disconnect, which stops this app from using it.

## What gets sent

- **Ask:** the words typed, plus the name, kind and size of attached files.
- **Free Up Space**, with AI on: name, folder, size and dates of up to 200 files.
- **What's Slowing My Mac**, with AI on: for up to 60 programs that aren't in use, the name, command line, project name, ports, and how long it has run and been idle. Passwords, keys, addresses and your user name are taken out first. Programs in use aren't sent.
- **Organize My Mac**, with AI on: name, folder, size, date and kind of up to 260 folders and files, and the notes typed about the plan. A question sends the same about one item and the names around it.
- **Rules**, with AI on: making a rule sends the sentence and the names of up to 200 folders. A rule that judges also sends the name, folder, size, date and kind of each new file by itself as it arrives, the names of up to 220 folders with the kinds of things in them and up to three file names from each, and your earlier answers for that rule. Its preview sends the same for up to 40 files already there. Rules that always do the same thing, such as a conversion, send nothing when they run. Naming files by what's in them reads them with Apple's model on your Mac and sends nothing. If a rule that judges watches the same folder, it gets the new name like any other.
- **Summarize** and **Ask a Document:** nothing, unless you pick a provider for that document. Then it gets the document's text, and the screen says so first.
- **Screenshot Sweep**, name suggestions and every other tool: nothing goes to a provider.

With no provider connected, Ask uses Apple's model on the Mac (macOS 26 or later), and nothing is sent.
