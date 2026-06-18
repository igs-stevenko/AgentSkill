---
name: autonomous-coding-agents
description: "Delegate coding tasks to external autonomous agent CLIs: Codex, Claude Code, OpenCode."
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [coding-agents, codex, claude-code, opencode, delegation, automation]
    related_skills: [hermes-agent, kanban-codex-lane]
---

# Autonomous Coding Agents

Delegate coding tasks to external autonomous coding agent CLIs. All three tools share the same orchestration pattern: Hermes spawns them via terminal, monitors progress, handles PTY/tmux when needed, and extracts results.

## Available Agents

| Agent | Best For | Auth | Install |
|-------|----------|------|---------|
| **Claude Code** | Multi-turn iterative work, deep context | Anthropic API key or OAuth | `npm i -g @anthropic-ai/claude-code` |
| **Codex** | Fast one-shots, PR reviews | OpenAI API key | `npm i -g @openai/codex` |
| **OpenCode** | Provider-agnostic, TUI | OpenRouter/multi-provider | `npm i -g opencode-ai` |

## When to Use Each

### Claude Code
- **Multi-turn sessions** with `/goal` tracking
- Complex refactors requiring iteration
- Print mode (`-p`) for single tasks with JSON output
- Best integration: hooks, MCP, CLAUDE.md memory

### Codex
- **One-shot exec** mode for fast bounded tasks
- Parallel worktree-based issue fixing
- Batch PR reviews
- Simplest setup (no config files)

### OpenCode
- **Provider flexibility** (any OpenRouter model)
- User wants a specific non-Anthropic model
- TUI-based interactive sessions
- JSON streaming output

## Common Patterns

### One-Shot Task

**Claude Code (recommended):**
```bash
claude -p 'Add error handling to all API calls' --allowedTools 'Read,Edit' --max-turns 10
```

**Codex:**
```bash
codex exec 'Add error handling to all API calls'
```

**OpenCode:**
```bash
opencode run 'Add error handling to all API calls'
```

### Interactive Session

**Claude Code:**
```bash
# Print mode for automation
claude -p 'task' --output-format json

# Interactive TUI via tmux
tmux new -d -s cc && tmux send-keys -t cc 'claude' Enter
sleep 5 && tmux send-keys -t cc 'Refactor auth module' Enter
```

**Codex:**
```bash
codex exec --full-auto 'Refactor auth module'
```

**OpenCode:**
```bash
opencode  # TUI session
# or background with pty
terminal(command="opencode", background=true, pty=true)
```

### PR Review

**Claude Code:**
```bash
claude -p 'Review this PR' --from-pr 42 --max-turns 10
```

**Codex:**
```bash
cd $(mktemp -d) && git clone <repo> . && gh pr checkout 42 && codex review --base origin/main
```

**OpenCode:**
```bash
opencode pr 42
```

## Selection Decision Tree

```
Need multi-turn iteration? → Claude Code interactive
Need one-shot automation? → Claude Code print mode (-p)
Need specific non-Anthropic model? → OpenCode
Need parallel worktrees? → Codex exec
Need fastest setup? → Codex
Need MCP/hooks integration? → Claude Code
```

## Orchestration: Hermes Integration Rules

1. **PTY requirement:**
   - Claude Code interactive: **yes** (TUI)
   - Claude Code print mode: **no**
   - Codex: **yes** (always)
   - OpenCode interactive: **yes**
   - OpenCode run: **no**

2. **Background + notify_on_complete:**
   - Use for tasks > 2 minutes
   - Always pair background=true with notify_on_complete=true (unless it's a never-ending server)

3. **Monitoring:**
   - `process(action="poll")` for progress checks
   - `process(action="log")` for output review
   - `tmux capture-pane` for TUI agents

4. **Cleanup:**
   - Kill processes: `process(action="kill")`
   - Remove worktrees: `git worktree remove`
   - Kill tmux: `tmux kill-session -t <name>`

## Safety & Permissions

All three agents support permission controls:

| Agent | Flag |
|-------|------|
| Claude Code | `--allowedTools`, `--dangerously-skip-permissions` |
| Codex | `--full-auto`, `--yolo` |
| OpenCode | (controlled via settings.json) |

**Recommendation:** Start with restricted tools (`Read,Edit` only), expand as needed.

## Detailed Documentation

For agent-specific details, commands, flags, and pitfalls, see:
- `references/claude-code.md` - Full Claude Code guide
- `references/codex.md` - Full Codex guide  
- `references/opencode.md` - Full OpenCode guide
