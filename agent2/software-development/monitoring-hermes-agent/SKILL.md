---
name: monitoring-hermes-agent
description: Real-time monitoring and observation of running Hermes agent instances
tags: [hermes, monitoring, debugging, observability, logs]
related_skills: [hermes-agent, systematic-debugging]
---

# Real-time Hermes Agent Monitoring

Watch what your Hermes agent is doing in real-time — see tool executions, API calls, user messages, and errors as they happen.

## When to Use

- **"What is my agent doing right now?"** — Watch live activity
- **"Why is this taking so long?"** — See which tools are running
- **"Did my message get through?"** — Confirm message receipt and processing
- **Debugging slow responses** — Identify bottlenecks
- **Learning agent behavior** — Understand the agent's workflow

## Quick Start

**First time setup:** Copy the monitoring scripts from this skill's templates:

```bash
# Copy both scripts to your home directory
cp ~/.hermes/profiles/agent2/skills/software-development/monitoring-hermes-agent/templates/hermes-monitor-simple.sh ~/
cp ~/.hermes/profiles/agent2/skills/software-development/monitoring-hermes-agent/templates/hermes-monitor.sh ~/

# Make them executable
chmod +x ~/hermes-monitor-simple.sh ~/hermes-monitor.sh
```

**Then use:**

```bash
# Monitor agent2 profile (simplified view - recommended)
~/hermes-monitor-simple.sh

# Monitor default profile
~/hermes-monitor-simple.sh default

# Full detailed view with all log lines
~/hermes-monitor.sh
```

This skill includes two ready-to-use monitoring scripts in `templates/`:
- `hermes-monitor-simple.sh` — Filtered view (only important actions)
- `hermes-monitor.sh` — Full view with color-coded output

## Understanding Hermes Logs

### Three Key Log Files

Each profile maintains three logs:

| Log File | What It Shows | When to Use |
|----------|---------------|-------------|
| **agent.log** | Tool executions, API calls, conversation flow | Watch what the agent is doing |
| **gateway.log** | Message routing, Telegram/platform interactions | Debug message delivery |
| **errors.log** | Exceptions and failures | Troubleshooting |

### Log Locations

**Default profile:**
```
~/.hermes/logs/agent.log
~/.hermes/logs/gateway.log
~/.hermes/logs/errors.log
```

**Named profile (e.g., agent2):**
```
~/.hermes/profiles/agent2/logs/agent.log
~/.hermes/profiles/agent2/logs/gateway.log
~/.hermes/profiles/agent2/logs/errors.log
```

## Monitoring Methods

### Method 1: Ready-made Scripts (Recommended)

Use the monitoring scripts for formatted, color-coded output:

**Simplified view (only important actions):**
```bash
~/hermes-monitor-simple.sh
```

Shows:
- 💬 User messages
- 📡 API calls
- 🔧 Tool executions with duration
- ✅ Turn completion
- ❌ Errors

**Full view (all details):**
```bash
~/hermes-monitor.sh
```

Color-coded:
- Green: User messages
- Yellow: API calls
- Cyan: Tool executions
- Red: Errors
- Blue: Turn completion

### Method 2: Direct tail (No scripts needed)

```bash
# Monitor agent actions
tail -f ~/.hermes/profiles/agent2/logs/agent.log

# Monitor only specific events
tail -f ~/.hermes/profiles/agent2/logs/agent.log | grep --line-buffered -E "msg=|API call|tool.*completed"
```

### Method 3: Filtered Views

**Only user messages:**
```bash
tail -f ~/.hermes/profiles/agent2/logs/agent.log | grep "msg="
```

**Only tool executions:**
```bash
tail -f ~/.hermes/profiles/agent2/logs/agent.log | grep "tool.*completed"
```

**Only errors:**
```bash
tail -f ~/.hermes/profiles/agent2/logs/errors.log
```

**Only API performance:**
```bash
tail -f ~/.hermes/profiles/agent2/logs/agent.log | grep "API call"
```

## What You'll See in agent.log

### 1. Incoming Messages
```
msg='如果我要查看某個agent即時的動作，例如他做了什麼，要用哪一個指令?'
```
The user's question or command.

### 2. API Calls
```
API call #3: model=claude-sonnet-4.5 in=86603 out=374 total=86977 latency=11.8s
```
- `in`: Input tokens (context)
- `out`: Output tokens (response)
- `latency`: How long the API call took

### 3. Tool Executions
```
tool terminal completed (0.46s, 767 chars)
```
Which tool ran, duration, and output size.

### 4. Turn Completion
```
Turn ended: api_calls=2/90 tool_turns=67 response_len=3213
```
Summary of the conversation turn.

### 5. Errors and Warnings
```
WARNING [session_id] agent.tool_executor: Tool terminal returned error (0.18s): ...
```

## Common Monitoring Scenarios

### Scenario 1: Agent is slow to respond
**Monitor to see:**
```bash
~/hermes-monitor-simple.sh
```

Look for:
- High API latency (> 30s suggests rate limiting or slow model)
- Tool executions taking a long time
- Multiple retry attempts

### Scenario 2: Tool not working
**Monitor tool execution:**
```bash
tail -f ~/.hermes/profiles/agent2/logs/agent.log | grep "tool_executor"
```

Look for:
- `WARNING` or `ERROR` lines
- Tool completion times (instant completion may indicate failure)
- Error messages in output

### Scenario 3: Message not reaching agent
**Monitor gateway:**
```bash
tail -f ~/.hermes/profiles/agent2/logs/gateway.log
```

Look for:
- `inbound message:` — confirms receipt
- `response ready:` — confirms reply sent

### Scenario 4: Multiple profiles running
**Monitor both simultaneously:**

Terminal window 1:
```bash
~/hermes-monitor-simple.sh agent2
```

Terminal window 2:
```bash
~/hermes-monitor-simple.sh default
```

## Keyboard Controls

| Key | Action |
|-----|--------|
| `Ctrl+C` | Stop monitoring |
| `Ctrl+S` | Pause scroll (freeze display) |
| `Ctrl+Q` | Resume scroll |
| `Shift+PgUp` | Scroll back through history |
| `Shift+PgDn` | Scroll forward |

## Advanced: Save Monitoring Session

Capture monitoring output to file:
```bash
~/hermes-monitor-simple.sh | tee ~/monitor-$(date +%Y%m%d-%H%M%S).log
```

## Pitfalls

**❌ Monitoring script not found**
- Scripts are in your home directory: `~/hermes-monitor.sh`
- If missing, check working directory with `pwd` and use absolute path

**❌ "Permission denied" when running script**
- Make executable: `chmod +x ~/hermes-monitor.sh`

**❌ Wrong profile monitored**
- Double-check profile name: `hermes profile list`
- Verify log file exists: `ls -l ~/.hermes/profiles/<name>/logs/`

**❌ No output appearing**
- Agent might be idle — send a message to trigger activity
- Check if log file exists and is being written to
- Try direct tail: `tail -f <log_path>` to verify file is active

**❌ Too much output (can't keep up)**
- Use simplified script: `~/hermes-monitor-simple.sh`
- Or filter further: `~/hermes-monitor-simple.sh | grep -E "msg=|tool"`

**❌ Path issues in WSL**
- Tilde `~` must expand correctly
- Use absolute path if needed: `/home/<username>/hermes-monitor.sh`

## See Also

- `hermes-agent` skill — Setup, configuration, and general Hermes usage
- `systematic-debugging` skill — Debugging methodology when things go wrong
- `hermes doctor` — Health check command for Hermes setup issues
