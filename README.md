# Quarry

Quarry is a native AI workspace for macOS. The app brings different model providers, local models, and MCP servers together in one interface and can run tools or delegate subtasks to other models in agent mode.

## Screenshots

Click an image to enlarge it.

| Workspace | Chat and file changes | OpenClaw integration |
| --- | --- | --- |
| [![Quarry workspace with projects and chat input](docs/screenshots/workspace.png)](docs/screenshots/workspace.png) | [![Completed task with a compact file overview](docs/screenshots/chat-and-changes.png)](docs/screenshots/chat-and-changes.png) | [![OpenClaw settings with a connected gateway](docs/screenshots/openclaw.png)](docs/screenshots/openclaw.png) |

## Features

- Anthropic- and OpenAI-compatible APIs, including local endpoints
- Fetch the model catalog directly from each provider
- Streaming chats with images, PDFs, text, and code files
- Agent loop with file, terminal, and web tools
- Permission levels: read-only, ask before changes, or allow
- Parallel delegation to other models
- Connect MCP servers and tools
- Integrate the OpenClaw gateway and ClawHub skills
- Dictation, speech output, context display, and local usage statistics
- Manage projects and conversations locally

## Technology

- Swift and SwiftUI for macOS
- URLSession and Server-Sent Events for model streaming
- macOS Keychain for API keys
- Custom tool and permission layer
- JSON-RPC for MCP and a WebSocket connection for OpenClaw

API keys are stored in the Mac's Keychain, not in project files.

## Build locally

Requirements: Xcode 26 and macOS 26.4 or later.

```bash
xcodebuild -project Quarry.xcodeproj -scheme Quarry -configuration Debug build
```

Alternatively, open `Quarry.xcodeproj` in Xcode and run the **Quarry** scheme. Then add a model provider or a local OpenAI-compatible endpoint in settings.

## Structure

```text
Quarry/
├── Agent/       Model clients, agent loop, tools, MCP, and subagents
├── Core/        Models, persistence, Keychain, providers, and usage
├── OpenClaw/    Gateway, sessions, and skill integration
└── Views/       Chat, sidebar, composer, settings, and approvals
```

## Security model

Read-only tool calls are separated from write and execution actions. Depending on the selected level, Quarry asks for explicit approval before making changes or running commands.
