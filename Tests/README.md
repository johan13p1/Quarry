# Regression tests

Run from the repository root with the Xcode command-line tools installed.

## Side-by-side chats

```sh
quarry_test_dir=$(mktemp -d /tmp/quarry-workspace-build.XXXXXX)
xcrun swiftc -j 4 -parse-as-library -swift-version 5 -default-isolation MainActor \
  $(rg --files Quarry -g '*.swift' -g '!QuarryApp.swift') \
  Tests/ChatWorkspaceTests.swift Tests/ChatDropIntegrationTests.swift Tests/ModelManagementTests.swift \
  Tests/TranscriptPresentationTests.swift \
  -o "$quarry_test_dir/workspace-tests"
"$quarry_test_dir/workspace-tests" --render "$quarry_test_dir/workspace.png"
```

Checks pane insertion/focus/closing, unlimited columns, resizing, separate local
drafts and run state, approval cancellation, OpenClaw session settings, and native
drag-payload serialization. Native destination tests deliver chat and file drops
to the installed SwiftUI/AppKit view, including an inactive pane and a running
composer. Rendered feedback is checked before and after repeated drops, including
late drag updates during pane insertion. They use private pasteboards, not the
user's clipboard or mouse.
Model tests cover persisted ordering, native menu drops, in-place editing,
retained chat/team/context references, endpoint validation, and failed key updates.
Local models cover joining the list with the window Ollama reports instead of the
family guess, keeping the assumption when nothing is reported, telling the same
model on two machines apart, rejected addresses, and reading the window out of
`/api/show` — a pinned `num_ctx` ahead of what the weights allow. The reported
values are fixtures; no Ollama is contacted.
Outpost tests cover the split between a keyless local Ollama and a keyed
outpost, remembering a paired machine across restarts, recognising one that
changed address by its id, letting go of one that is forgotten, and switching
endpoint, key and provider together. They use invented addresses and never
open a connection, announce a service, or write a key.
Key writes are injected fixtures; real credentials are never changed.
Transcript tests cover compact long-task layouts, per-file aggregation, failed
and unfinished edits, multi-file patches, retained details and stable turn IDs.
The optional `--render` writes native three-column and
narrow/overflow layout snapshots, plus the model picker, model/Ollama settings
and editor. The Ollama snapshot keeps discovery and network checks disabled.
They also render the compact activity card in wide/narrow panes and its review.
All persistence is redirected to a fresh
temporary directory before app state is created; tests never connect to gateways,
start plugins, invoke models, or modify real chats.

Manual interaction checks after building Quarry:

- Drag a local or OpenClaw chat from the sidebar onto another chat. Both remain
  open. Repeat with several chats and scroll horizontally.
- Drag a divider in either direction; double-click it to reset equal widths.
- Type different drafts in different panes, switch focus, then close/reopen a
  pane. Closing a pane must not delete its chat or cancel its running response.
- Drag sidebar chats between projects and drop files into composers as before.
- Open an older, tool-heavy chat: only three changed files and one activity
  header should show initially. Expand the remaining files, review a file, and
  expand/collapse the full activity log. Repeat in a narrow split pane.
- With a configured gateway, verify two streaming OpenClaw sessions and a
  reconnect while multiple sessions are visible.

## Dictation

```sh
quarry_test_dir=$(mktemp -d /tmp/quarry-dictation-build.XXXXXX)
xcrun swiftc -parse-as-library -swift-version 5 -default-isolation MainActor \
  Quarry/Agent/DictationTranscript.swift Tests/DictationTranscriptTests.swift \
  -o "$quarry_test_dir/dictation-tests"
"$quarry_test_dir/dictation-tests"
```

Checks cumulative dictation, pauses, recognition restarts and corrections without
requesting microphone or speech permissions.

## API key persistence

```sh
quarry_keychain_test_dir=$(mktemp -d /tmp/quarry-keychain-build.XXXXXX)
xcrun swiftc -parse-as-library -swift-version 5 -default-isolation MainActor \
  Quarry/Core/Keychain.swift Tests/KeychainTests.swift \
  -o "$quarry_keychain_test_dir/keychain-tests"
"$quarry_keychain_test_dir/keychain-tests" --native
```

Deterministic tests cover create/read/update/delete, failed writes,
duplicate-item races, scoped queries, blocked versus missing keys,
invalid data, and a running executable invalidated by a rebuild. A stale
executable must not attempt writes or report inaccessible keys as deleted.
`--native` also exercises the macOS Keychain, including reading from a second
process. It uses a unique `com.johan.Quarry.keychain-tests.<UUID>` service,
disposable fake values, no permission dialogs, and removes its own test items.
Omit `--native` to run only the in-memory tests. Real model keys are never changed.

Manual check: quit Quarry completely before running a newly built version. If
Xcode rebuilds the bundle while the old process is still running, model settings
and failed key operations should explain that a restart is required, not say
that saved keys have disappeared.
