# AGENTS.md — ReLay

## Scope & Stack
- Repository: `ReLay` (Mode: `base`).
- Inherits global environment, monochrome UI, and CLI-first rules from `~/.codex/AGENTS.md`.

## Hard Invariants
- Never commit secrets, `.env` files, or pass credentials via CLI flags.
- Run `just verify` after every code modification before finishing a turn.
