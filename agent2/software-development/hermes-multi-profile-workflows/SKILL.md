---
name: hermes-multi-profile-workflows
description: Working across multiple Hermes profiles - session search, data access, and coordination patterns
version: 1.0.0
author: agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [hermes, profiles, sessions, multi-agent, coordination]
    related_skills: [hermes-agent]
---

# Hermes Multi-Profile Workflows

When users run multiple Hermes profiles simultaneously (common in team environments or when separating work contexts), you need to understand profile boundaries and how to access data across them.

## When This Applies

- User mentions work happening in "another agent" or "different profile"
- User asks you to summarize activity you can't see via session_search
- Multiple gateway processes running (check with `ps aux | grep hermes`)
- Requests to coordinate or aggregate information across profiles

## Key Constraint: session_search Is Profile-Scoped

**`session_search()` only queries the current profile's session database.** It has zero visibility into other profiles' sessions.

To verify which profile you're running under:
```bash
echo $HERMES_HOME
# /home/user/.hermes/profiles/agent2  ← you're in agent2
```

## Profile Database Locations

### Default Profile
```
~/.hermes/state.db              ← session database
~/.hermes/config.yaml
~/.hermes/skills/
```

### Named Profiles
```
~/.hermes/profiles/<name>/state.db
~/.hermes/profiles/<name>/config.yaml
~/.hermes/profiles/<name>/skills/
```

## Cross-Profile Session Access

When you need to read sessions from another profile, query its SQLite database directly.

### Important Schema Details

The session database schema uses these column names (not the intuitive ones):

**sessions table:**
- `id` (not `session_id`)
- `started_at` (Unix timestamp, not ISO string)
- `title`, `source`, `message_count`

**messages table:**
- `id` (auto-increment integer)
- `session_id` (foreign key to sessions.id)
- `timestamp` (Unix timestamp)
- `role`, `content`, `active`

### Example: Find Today's Sessions in Another Profile

```python
import sqlite3
from datetime import datetime

# Path to the OTHER profile's database
db_path = "/home/user/.hermes/state.db"  # default profile
# or: "/home/user/.hermes/profiles/other-name/state.db"

conn = sqlite3.connect(db_path)
cursor = conn.cursor()

# Today's timestamp threshold
today_start = datetime.now().replace(
    hour=0, minute=0, second=0, microsecond=0
).timestamp()

# Query sessions
cursor.execute("""
    SELECT id, title, started_at, source, message_count
    FROM sessions 
    WHERE started_at >= ?
    ORDER BY started_at DESC
""", (today_start,))

sessions = cursor.fetchall()

for sid, title, started, source, msg_count in sessions:
    started_dt = datetime.fromtimestamp(started).strftime('%Y-%m-%d %H:%M:%S')
    print(f"{title or '(untitled)'} [{started_dt}] - {msg_count} messages")
    
    # Get user messages from this session
    cursor.execute("""
        SELECT content, timestamp
        FROM messages
        WHERE session_id = ? AND role = 'user' AND active = 1
        ORDER BY id ASC
    """, (sid,))
    
    user_msgs = cursor.fetchall()
    for content, ts in user_msgs:
        print(f"  - {content[:100]}")

conn.close()
```

### Pitfall: Column Name Assumptions

❌ Don't assume `session_id` exists in the sessions table — it's called `id`  
❌ Don't assume `message_id` — the primary key is just `id`  
❌ Don't assume ISO timestamps — use Unix epoch floats

Always check schema first if uncertain:
```python
cursor.execute("PRAGMA table_info(sessions)")
columns = cursor.fetchall()
for col in columns:
    print(f"{col[1]} ({col[2]})")  # name, type
```

## Identifying Multiple Running Profiles

```bash
ps aux | grep -E "hermes.*gateway" | grep -v grep
```

Look for multiple processes with different `-p` or `--profile` flags.

Example output:
```
hermes -p default gateway run
hermes -p agent2 gateway run
```

## Common Multi-Profile Scenarios

### 1. Work Report Aggregation
User wants a daily summary across all their profiles. Query each profile's `state.db`, extract today's user messages, summarize by profile.

### 2. Profile-Specific Context
If user says "the other agent is working on X," ask which profile or check running processes to identify it, then query that profile's database.

### 3. Coordination Tasks
Some users run:
- `default` profile for personal work
- Named profiles for specific projects or teams

Always clarify which profile's context matters for the current task.

## References

- Hermes profile system: `hermes profile list`, `hermes profile show <name>`
- Session DB schema: See `hermes_state.py` in the Hermes codebase
- Profile configuration: Each profile has isolated `config.yaml`, `.env`, `skills/`, `sessions/`, and `state.db`

## Future Improvements

If cross-profile session search becomes a frequent need, consider proposing:
- A `session_search(profile="other-name")` parameter
- A `hermes sessions list --all-profiles` CLI command
- A dedicated cross-profile coordination tool
