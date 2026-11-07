# Connected editor and responsiveness implementation plan

> **For agentic workers:** Use test-first implementation with independent geometry, UI, and runtime tasks. The user approved connected neighbor resizing and asked for the build to proceed.

**Goal:** Build a responsive, dismissible Library with a saved, connected editor for up to six blocks.

**Architecture:** Retain the existing reducer/runtime and native AppKit UI. Introduce a pure connected split-layout draft; its stable block IDs own app assignments. Preview edits are local and Apply alone writes real windows. Preserve existing preset saves.

**Tech stack:** Swift, AppKit, Accessibility, Swift Package Manager; no new dependencies.

**Spec:** work/performance-editor-review-20261026.md plus the user's approved connected-neighbor behavior.

## Global constraints

- Preserve stable signed /Applications/ReLay.app identity and Accessibility grant.
- Never move real windows while editing the draft; respect app min/max sizes on Apply.
- Up to six blocks, connected neighbor resizing, reorder by drag, split/add/remove, save/reload.
- Quiet launch; explicit Dock/menu reopening remains available; closing requires no Apply.
- Preserve dirty work and legacy saved workspaces. No public release in this task.

## Review focus

- Impossible app sizes: retain draft and explain rejection without moving windows.
- Legacy or malformed saved geometry: do not crash or replace personal data.
- Search focused: Escape closes the Library without triggering Apply.
- Shared corners and six blocks: no overlapping or undersized frames.
- Interrupted animation: no stale follow-up writes.

### Task 1 — Pure connected geometry

- [ ] Add ConnectedLayout.swift: Codable split tree, stable Int block IDs, frames with min/max/gap validation, split, remove, swap, shared-edge resize.
- [ ] Write and observe failing ConnectedLayoutTests, then implement; test six-block cap, shared edges, cascading constraints, swap, collapse, serialization and invalid data.

### Task 2 — Native editor and persistence

- [ ] Add ConnectedLayoutEditorView.swift; AppKit preview-only drag/resize and Add/Remove controls.
- [ ] Add optional connectedLayout to SavedLayout; missing field preserves legacy decoding.
- [ ] Integrate Customize in Library, assignments and save/restore; snapshot constraints outside drag path; preserve unavailable workspaces with reason.
- [ ] Test serialized custom geometry and native controls; test no desktop writes before Apply.

### Task 3 — Dismissal and bounded performance fixes

- [ ] Test Escape while editing, then permit Escape/Command-W without Apply; remove unconditional Library startup.
- [ ] Share per-gesture usable screen geometry; avoid eager redundant frontmost reads.
- [ ] Share fresh frame with AX writer, preserving final verification and size/position/size compatibility.
- [ ] Coalesce Library strip/canvas refreshes and fix app-index refresh consistency.

### Task 4 — Verification

- [ ] Run full release suite and review changed code independently.
- [ ] Build and verify signing identity; install only a successful verified candidate.
- [ ] Inspect native UI, six-block preview behavior, save/reload, dismissal and actual fixture Apply where safe.
- [ ] Report evidence and remaining live limitations; do not claim measured speedups without timings.
