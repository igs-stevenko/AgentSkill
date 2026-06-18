---
name: agend-context-recovery
description: Recover user context and conversation history from AgEnD multi-agent system logs
platforms: [linux, macos, windows]
---

# AgEnD Context Recovery

When working within an AgEnD multi-agent fleet and the user references past conversations, decisions, or data they've discussed "with the system" or "with another agent", those conversations may be stored in AgEnD instance logs rather than your current Hermes session history.

## When to Use This

- User asks about "their" data, portfolio, plans, or discussions that you don't see in current session
- User says "I discussed X before" or "check what I talked about with [agent name]"
- User references specialist agents by name or role (stock analyst, build debugger, etc.)
- You need to find user preferences, decisions, or state from a different agent's context

## AgEnD Structure

```
~/.agend/
├── instances/              # Running agent instances
│   └── <agent-id>/
│       ├── output.log      # Full conversation transcript
│       └── ...
├── workspaces/             # Agent working directories
│   └── <agent-id>/
│       └── .kiro/
└── fleet.yaml             # Fleet configuration
```

## Discovery Workflow

1. **Check fleet configuration** to see what agents exist:
   ```bash
   cat ~/.agend/fleet.yaml
   ```

2. **List instances** to find agent by name or purpose:
   ```bash
   ls -la ~/.agend/instances/
   ```

3. **Search agent output logs** for relevant content:
   ```bash
   grep -i "keyword" ~/.agend/instances/<agent-id>/output.log
   ```
   
4. **Use search_files for structured search**:
   ```
   search_files(
     path="/home/user/.agend/instances/<agent-id>",
     pattern="keyword",
     target="content"
   )
   ```

5. **Read the log directly** if you know the agent:
   ```
   read_file(path="/home/user/.agend/instances/<agent-id>/output.log", 
             offset=..., limit=...)
   ```

## Pitfalls

- **ANSI escape codes**: AgEnD logs contain terminal formatting codes (`\u001b[`, `\r`, etc.). Filter these mentally when reading or use `grep` without color.
- **Logs are append-only**: Most recent content is at the end. Use `tail` or high offset values.
- **Agent IDs are opaque**: Instance folder names like `stock-analyst-t1506999429935267900` include Twitter-style IDs. Use `fleet.yaml` or `ls` output to map human names to IDs.
- **Not all agents log conversations**: Only conversational agents produce readable `output.log` files. Worker agents may only have status logs.

## Example: Finding User's Stock Portfolio

User asked about their stock holdings discussed with a stock analyst agent:

```bash
# 1. Find the stock analyst instance
ls ~/.agend/instances/ | grep -i stock

# 2. Search for holding/portfolio keywords
search_files(
  path="/home/user/.agend/instances/stock-analyst-t1506999429935267900",
  pattern="持股|張數|portfolio",
  target="content"
)

# 3. Extract specific details by reading around matches
grep "張數" ~/.agend/instances/stock-analyst-t1506999429935267900/output.log
```

## Relationship to session_search

- `session_search`: Searches YOUR current Hermes session history (this conversation thread)
- AgEnD logs: Other agents' conversations the user had in parallel or before your session started

Use both when reconstructing full user context.
