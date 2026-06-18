# SSH 密碼認證前置需求

## 問題

編譯伺服器 `10.2.96.103` 使用密碼認證，但在自動化環境（如 Hermes Agent）中，標準 SSH 無法處理互動式密碼輸入。

## 解決方案

執行編譯前，必須先確認以下工具之一可用：

### 1. sshpass（推薦，最簡單）

```bash
# 安裝
sudo apt-get install sshpass

# 使用
sshpass -p 'LongBoard0131@' ssh igsrd@10.2.96.103 "command"
```

### 2. expect

```bash
# 安裝
sudo apt-get install expect

# 使用（需要撰寫 expect 腳本）
#!/usr/bin/expect -f
spawn ssh igsrd@10.2.96.103
expect "password:"
send "LongBoard0131@\r"
interact
```

### 3. Python pexpect

```bash
# 安裝
pip install pexpect

# 或在有 externally-managed-environment 限制的系統
sudo apt-get install python3-pexpect
```

### 4. SSH 金鑰認證（最佳方案）

一次設定，永久免密碼：

```bash
# 在本機生成金鑰（如果尚未存在）
ssh-keygen -t rsa -b 4096

# 複製公鑰到編譯伺服器
ssh-copy-id igsrd@10.2.96.103

# 測試
ssh igsrd@10.2.96.103 echo "Success"
```

## 環境檢查腳本

執行前先確認環境：

```bash
#!/bin/bash
echo "=== SSH 認證工具檢查 ==="

# 檢查 sshpass
if command -v sshpass &> /dev/null; then
    echo "✓ sshpass 可用"
    exit 0
fi

# 檢查 expect
if command -v expect &> /dev/null; then
    echo "✓ expect 可用"
    exit 0
fi

# 檢查 Python pexpect
if python3 -c "import pexpect" 2>/dev/null; then
    echo "✓ Python pexpect 可用"
    exit 0
fi

# 檢查 SSH 金鑰
if ssh -o BatchMode=yes -o ConnectTimeout=5 igsrd@10.2.96.103 echo "test" &>/dev/null; then
    echo "✓ SSH 金鑰認證已設定"
    exit 0
fi

echo "✗ 無可用的 SSH 認證工具"
echo "請安裝: sudo apt-get install sshpass"
echo "或設定 SSH 金鑰: ssh-copy-id igsrd@10.2.96.103"
exit 1
```

## WSL 環境注意事項

在 WSL 環境中：
- `sudo` 可能需要 Windows 終端機的互動式授權
- 建議請用戶手動執行 `sudo apt-get install sshpass` 一次
- 或請用戶設定 SSH 金鑰認證（推薦）

## 疑難排解

### 錯誤：Permission denied (publickey,password)

**原因**：無法在非互動式環境輸入密碼

**解法**：安裝上述任一工具

### 錯誤：externally-managed-environment

**原因**：Python 套件管理被 PEP 668 限制

**解法**：
```bash
# 使用系統套件
sudo apt-get install python3-pexpect

# 或使用 --break-system-packages（不推薦）
pip install --break-system-packages pexpect
```

### 錯誤：sudo: A terminal is required to authenticate

**原因**：在 Hermes Agent 的非互動式環境中無法執行 sudo

**解法**：請用戶在真實終端機執行安裝命令
