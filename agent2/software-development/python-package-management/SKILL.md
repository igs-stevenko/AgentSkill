---
name: python-package-management
description: Install Python packages on systems with externally-managed environments (PEP 668), handle pip/venv/uv patterns, and troubleshoot installation failures.
version: 1.0.0
author: agent
platforms: [linux, macos, windows]
triggers:
  - User needs to install Python packages
  - externally-managed-environment error from pip
  - error externally managed from uv
  - Setting up Python service or script that needs dependencies
metadata:
  created_by: agent
---

# Python Package Management

Modern Linux distributions (Debian 12+, Ubuntu 23.04+) with Python 3.11+ enforce **PEP 668**, which blocks system-wide and user-level package installation to prevent conflicts with system packages.

## When This Applies

You'll see this error:
```
error: externally-managed-environment

× This environment is externally managed
╰─> To install Python packages system-wide, try apt install
    python3-xyz, where xyz is the package you are trying to
    install.
```

Or with `uv`:
```
error: The interpreter at ... is externally managed
hint: Virtual environments were not considered due to the `--system` flag
```

## Solution Pattern

### 1. Create a Virtual Environment

```bash
cd /path/to/project
python3 -m venv venv
```

### 2. Install Packages into the venv

```bash
./venv/bin/pip install package1 package2
```

Or with requirements:
```bash
./venv/bin/pip install -r requirements.txt
```

### 3. Run Scripts with venv Python

```bash
./venv/bin/python3 your_script.py
```

Or activate the venv:
```bash
source venv/bin/activate  # Linux/macOS
# or
venv\Scripts\activate     # Windows
python3 your_script.py
```

## Background Services

For services that run in the background (systemd, cron, nohup), use the venv's absolute Python path:

```bash
# Background execution
nohup /full/path/to/venv/bin/python3 server.py > server.log 2>&1 &

# Systemd service
ExecStart=/full/path/to/venv/bin/python3 /full/path/to/server.py
```

## Pitfalls

### ❌ Don't Use `--break-system-packages`

While `pip install --break-system-packages` bypasses the block, it can:
- Conflict with system package manager (apt/dnf)
- Break system tools that depend on specific Python versions
- Create hard-to-debug issues months later

### ❌ Don't Use `--user` After Failure

If `pip install --user` is blocked, retrying won't help. The system is configured to prevent it.

### ❌ Don't Use `uv pip install --system` on Managed Python

`uv`'s `--system` flag is for system Python. If the Python installation itself is externally managed (common with uv-managed Pythons), this will also fail.

## Terminal Tool Detection Issue

The Hermes `terminal()` tool may misdetect `pip install` commands as long-lived server processes. Workarounds:

1. **Use a script**:
```python
import subprocess
subprocess.run(["./venv/bin/pip", "install", "package"], check=True)
```

2. **Create the venv first**, which bypasses the issue entirely since venv pip works normally.

## When NOT to Use venv

- **System services** that ship with the OS should use system packages (`apt install python3-xyz`)
- **Global CLI tools** should use `pipx` instead of venv
- **Docker containers** don't need venv (the container IS the isolated environment)

## Quick Reference

| Scenario | Command |
|----------|---------|
| Create venv | `python3 -m venv venv` |
| Install package | `./venv/bin/pip install pkg` |
| Run script | `./venv/bin/python3 script.py` |
| Activate venv | `source venv/bin/activate` |
| Deactivate | `deactivate` |
| Check what's installed | `./venv/bin/pip list` |
| Remove venv | `rm -rf venv` |

## Alternative: pipx for CLI Tools

If you're installing a command-line tool (not a library for a project):

```bash
# Install pipx if needed
apt install pipx  # or: python3 -m pip install --user pipx

# Install tool in isolated environment
pipx install tool-name

# Now 'tool-name' is in PATH
```

`pipx` creates a venv per tool automatically, so tools don't conflict with each other.
