# <img src="docs/brand/quarry-thinking.gif" width="46" height="46" alt="Quarry's animated thinking mark"> Quarry

**Your models. Your tools. One native AI workbench for macOS.**

Quarry puts cloud models, local models, agents and project tools in one calm Mac app. Ask a question, hand over a real task, or let a team of models work through it together.

![Quarry workspace with projects, conversations and a native chat composer](docs/screenshots/workspace.png)

## Built to do the work

| | |
| --- | --- |
| **A team, not just a chat**<br>Choose a lead model and let it delegate independent subtasks to other models in parallel. | **Understands the project**<br>Quarry can read, edit and run inside a project. Graphify maps the code once, so agents find relationships without rereading the repository. |
| **Tools that stay under control**<br>Use the terminal, file editing and MCP tools with read-only, ask-before-write or fully allowed permissions. | **Several chats, side by side**<br>Open local and OpenClaw conversations in split panes, move between projects and keep every thread close. |
| **More than text**<br>Drop in images, PDFs, code and text files. Dictate prompts, hear answers and watch context and token usage as work progresses. | **Native and local-first**<br>SwiftUI, Keychain-protected API keys, local conversation storage and a UI that feels at home on macOS. |

## Any model you can get a key for

Quarry speaks the two APIs the field settled on — Anthropic Messages and OpenAI Chat Completions. Nearly every provider speaks one of them, so nearly every model is one key away: the frontier labs, the fast inference hosts, the routers that carry hundreds of models on a single key, and whatever ships next month.

There is no built-in list to go stale. Paste a key and Quarry asks the provider which models it opens. Or point it at your own hardware instead — a local Ollama, LM Studio, llama.cpp or vLLM, or an Outpost on another machine in your network.

![Quarry's model list, with models from a local Ollama and from cloud providers side by side](docs/screenshots/models.png)

## Connect the rest of your stack

- **MCP servers** add their tools directly to Quarry's agent loop.
- **OpenClaw** brings gateway sessions, models and live tool activity into the same workspace.
- **ClawHub** skills can be discovered and installed without leaving the app.
- **Graphify** gives agents a compact, local map of a codebase and keeps long sessions lean.

## See the work, not just the answer

| Chat and file changes | OpenClaw integration |
| --- | --- |
| [![A completed Quarry task with tool activity and changed files](docs/screenshots/chat-and-changes.png)](docs/screenshots/chat-and-changes.png) | [![OpenClaw connected inside Quarry](docs/screenshots/openclaw.png)](docs/screenshots/openclaw.png) |

## Quarry Outpost

<img src="docs/brand/outpost-mark.svg" width="230" align="right" alt="Quarry Outpost radio beacon">

**Run the model where the power is. Use it where the work is.**

Outpost makes the Ollama on another Mac or Windows PC appear inside Quarry over your home network. Quarry discovers the machine automatically, pairs with a six-character code and shows its models beside the ones running locally — no IP address to remember and no need to expose Ollama itself.

`Quarry on Mac` ↔ `trusted home network` ↔ `Outpost + Ollama`

Native Outpost companions are available for macOS and Windows.

Outpost is designed for trusted local networks. Pairing controls who can use it; its traffic is not end-to-end encrypted.

<br clear="right">

## Build Quarry

Quarry requires macOS 26.4 or later and Xcode 26.

```bash
xcodebuild -project Quarry.xcodeproj -scheme Quarry -configuration Debug build
```

Or open `Quarry.xcodeproj` in Xcode and run the **Quarry** scheme. Add a provider, connect Ollama or pair an Outpost, then start a chat.
