# <img src="docs/brand/quarry-thinking.gif" width="46" height="46" alt="Quarry's animated thinking mark"> Quarry

**Your models. Your tools. One native AI workbench for macOS.**

Quarry brings cloud models, local models, agents, project tools and plugins into one calm Mac app. Ask a question, hand over a real task, or let a team of models work through it together.

![Quarry workspace with projects, conversations and a native chat composer](docs/screenshots/workspace.png)

## Built to do the work

| | |
| --- | --- |
| **A team, not just a chat**<br>Choose a lead model and let it delegate independent subtasks to other models in parallel. | **Understands the project**<br>Quarry can read, edit and run inside a project. Graphify maps the code once, so agents find relationships without rereading the repository. |
| **Tools that stay under control**<br>Use the terminal, file editing and MCP tools with read-only, ask-before-write or fully allowed permissions. | **Several chats, side by side**<br>Open local and OpenClaw conversations in split panes, move between projects and keep every thread close. |
| **More than text**<br>Drop in images, PDFs, code and text files. Dictate prompts, hear answers and watch context and token usage as work progresses. | **Native and local-first**<br>SwiftUI, Keychain-protected API keys, local conversation storage and a UI that feels at home on macOS. |

## Bring the models you actually want

Quarry speaks Anthropic and OpenAI-compatible APIs, so one workspace can cover the big labs, fast inference hosts and your own machines.

| Model makers | Routers and hosts | On your machines |
| --- | --- | --- |
| Anthropic · OpenAI · Google AI Studio · xAI · Mistral · DeepSeek · Z.AI · Moonshot | OpenRouter · Groq · Cerebras · Together AI · Fireworks · DeepInfra · NVIDIA NIM · Perplexity | Ollama · LM Studio · llama.cpp · vLLM · Quarry Outpost |

Custom Anthropic-compatible and OpenAI-compatible endpoints work too. Model catalogs can be fetched from the provider, while local Ollama models can be downloaded and managed directly in Quarry.

## Connect the rest of your stack

- **MCP servers** add their tools directly to Quarry's agent loop.
- **OpenClaw** brings gateway sessions, models and live tool activity into the same workspace.
- **ClawHub** skills can be discovered and installed without leaving the app.
- **Graphify** gives agents a compact, local map of a codebase and keeps long sessions lean.

## See the work, not just the answer

| Chat and file changes | OpenClaw integration |
| --- | --- |
| [![A completed Quarry task with tool activity and changed files](docs/screenshots/chat-and-changes.png)](docs/screenshots/chat-and-changes.png) | [![OpenClaw connected inside Quarry](docs/screenshots/openclaw.png)](docs/screenshots/openclaw.png) |

<img src="docs/brand/outpost-mark.svg" width="230" align="right" alt="Quarry Outpost radio beacon">

## Quarry Outpost

**Run the model where the power is. Use it where the work is.**

Outpost makes the Ollama on another Mac or Windows PC appear inside Quarry over your home network. Quarry discovers the machine automatically, pairs with a six-character code and shows its models beside the ones running locally—no IP address to remember and no need to expose Ollama itself.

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
