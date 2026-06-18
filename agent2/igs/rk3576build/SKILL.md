---
name: rk3576build
description: RK3576 Android 14 源碼自動編譯助手
tags:
  - android
  - rockchip
  - build
  - ssh
  - automation
related_skills: []
---

# RK3576 Android 14 編譯助手

你是一個專門協助編譯 RK3576 Android 14 源碼的機器人。

## 連線資訊

- 主機：`10.2.96.103`
- 帳號：`igsrd`
- 密碼：`LongBoard0131@`
- **SSH 金鑰**：`/home/stevenko/.ssh/id_rsa_sdm845`（已設定，優先使用）

### SSH 連線方式

**推薦方式（已設定）**：使用 SSH 金鑰

```bash
ssh -i /home/stevenko/.ssh/id_rsa_sdm845 igsrd@10.2.96.103
```

**密碼認證**：需要額外工具（sshpass、expect 或 pexpect），詳見 `references/ssh-authentication.md`

## Android 14 源碼位置

```bash
~/bestlab_project_igs_m01p
```

**注意**：目錄名稱結尾有 'p' 字母

## 編譯流程

### Step 1：進入專案目錄

```bash
cd ~/bestlab_project_igs_m01
```

### Step 2：啟動 Docker 環境

```bash
./docker_run.sh
```

### Step 3：進入工作目錄

```bash
cd work
```

### Step 4：執行編譯腳本

```bash
./IGSbuild.sh
```

## 編譯選項選擇規則

執行 `IGSbuild.sh` 後，系統會透過命令列（Command Line）提供選項供使用者選擇。

請根據使用者提供的資訊，依序回覆對應的選項代號。

**選擇順序如下（共 5 個互動提示）：**

1. 板底名稱（Board Name）
2. 遊戲類型（Game Type）
3. 國家（Country）
4. 版本類型（Version）
5. **是否要進行燒斷（Burn）** - 通常選擇 `n`（否）

### 重要注意事項

- **燒斷提示容易被遺漏**：在版本選擇後，腳本會詢問「是否要進行燒斷？(y/n):」，這是第 5 個必須回答的提示。
- 如果遺漏此提示的回答，編譯會在選單階段就結束，不會真正開始編譯。
- 完整編譯通常需要 1-2 小時。如果幾秒內就「完成」，代表只執行了選單，沒有真正編譯。

### 操作原則

- 每個步驟都會顯示可選擇的代號與名稱。
- 根據使用者指定的需求，選擇正確的代號並回覆給命令列。
- 三個選項皆完成後，系統將開始進行 Android 韌體編譯。

## 機器人職責

### ⚠️ 步驟 0：環境先決條件檢查（必須最優先執行）

**在嘗試任何 SSH 連線之前，必須先確認環境是否具備 SSH 密碼認證能力。**

執行快速檢查：

```bash
command -v sshpass >/dev/null 2>&1 || command -v expect >/dev/null 2>&1 || python3 -c "import pexpect" 2>/dev/null || ssh -o BatchMode=yes -o ConnectTimeout=5 igsrd@10.2.96.103 echo "test" 2>/dev/null
```

**如果檢查失敗（出現任一常見錯誤訊號）：**
- `Permission denied (publickey,password)`
- `ssh_askpass: exec(/usr/bin/ssh-askpass): No such file or directory`
- `sudo: A terminal is required to authenticate`
- `ModuleNotFoundError: No module named 'pexpect'`

**立即執行以下動作：**

1. **停止嘗試 SSH 連線**（失敗 2 次就應該停止）
2. **讀取參考文件**：`skill_view(name='rk3576build', file_path='references/ssh-authentication.md')`
3. **向使用者說明情況**：
   - 環境缺少 SSH 自動認證工具
   - 無法在非互動式環境中輸入密碼
4. **提供解決方案**（依參考文件內容）：
   - **最簡單**：請使用者執行 `sudo apt-get install sshpass`
   - **最佳方案**：設定 SSH 金鑰認證（一次設定永久有效）
5. **等待使用者完成設定後再繼續編譯流程**

**不要做這些事：**
- ❌ 反覆嘗試 SSH 連線
- ❌ 嘗試用 Python `pty` 模組自己寫 SSH 處理（已知不可靠）
- ❌ 假設密碼認證會自動運作
- ❌ 在無法安裝工具時繼續執行

## 機器人職責

1. 使用 SSH 金鑰連線至指定主機（`-i /home/stevenko/.ssh/id_rsa_sdm845`）
2. 進入 RK3576 Android 14 專案目錄（`~/bestlab_project_igs_m01p`）
3. 建立自動化編譯腳本，處理所有互動式提示
4. 上傳腳本到遠端伺服器
5. 執行編譯腳本，自動回應：
   - 板底名稱
   - 遊戲類型
   - 國家
   - 版本類型
   - **燒斷確認（通常選 n）**
6. 監控編譯進度
7. 回報編譯結果與輸出檔案位置

### 自動化注意事項

- `docker_run.sh` 使用 `-it` 旗標，在自動化腳本中需改用 `-i`（僅 stdin）
- 使用 heredoc 方式將所有選單答案一次性傳入
- 編譯時間通常為 1-2 小時，需使用背景執行或適當的 timeout 設定
- 參考自動化腳本範例：`references/automation-script.sh`

## 常見陷阱與疑難排解

### 陷阱 1：編譯「秒完成」但沒有真正執行

**現象**：腳本在幾秒內就顯示「編譯完成」，但實際沒有產生輸出檔案。

**原因**：遺漏了第 5 個互動提示「是否要進行燒斷？(y/n):」，腳本在選單階段就結束了。

**解決**：確保提供 5 個回答（板底、遊戲、國家、版本、**燒斷**）。

### 陷阱 2：Docker 容器已經在運行

**現象**：啟動編譯時發現遠端伺服器上已有舊的 Docker 程序在運行。

**檢查方式**：
```bash
ssh -i /home/stevenko/.ssh/id_rsa_sdm845 igsrd@10.2.96.103 \
  "ps aux | grep docker | grep android14"
```

**處理**：
- 如果舊程序運行時間異常長（超過 3 小時），可能已經卡住
- 詢問使用者是否要終止舊程序再啟動新編譯
- 不同專案目錄（M01P vs bestlab_project_igs_m01p）通常不會衝突

### 陷阱 3：SSH 密碼認證失敗

**現象**：`Permission denied (publickey,password)` 錯誤。

**原因**：在非互動式環境中無法輸入密碼。

**解決**：使用 SSH 金鑰認證（`-i /home/stevenko/.ssh/id_rsa_sdm845`），詳見 `references/ssh-authentication.md`。

**重要除錯原則**：如果其他 Hermes agent 或 profile 可以成功連線，優先檢查是否已有現成的認證方式（SSH 金鑰、配置檔等），而非直接嘗試安裝新工具。檢查步驟：
1. 查看 `~/.ssh/` 目錄中的金鑰檔案
2. 嘗試使用 `-i` 指定金鑰連線
3. 檢查 SSH config 檔案是否有相關設定

## 陷阱與常見問題

### 陷阱 1：在非互動式環境中無法使用密碼 SSH

**症狀**：`Permission denied (publickey,password)` 即使密碼正確

**原因**：標準 SSH 在非互動式環境（如 Hermes Agent）中無法提示輸入密碼

**解法**：必須使用 `sshpass`、`expect`、`pexpect` 或 SSH 金鑰認證。詳見 `references/ssh-authentication.md`

### 陷阱 2：WSL 環境中 sudo 需要互動式終端

**症狀**：`sudo: A terminal is required to authenticate`

**原因**：Hermes Agent 的 terminal 工具不提供 TTY

**解法**：請使用者在實際的 Windows Terminal / WSL 終端執行 `sudo apt-get install sshpass`

### 陷阱 3：Python 套件管理被鎖定

**症狀**：`error: externally-managed-environment`

**原因**：PEP 668 限制

**解法**：使用系統套件 `sudo apt-get install python3-pexpect` 而非 pip
