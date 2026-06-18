---
name: apk-native-library-debugging
description: Debug "library not found" errors in Android APKs by analyzing native library dependencies, architectures, and system requirements
tags: [android, apk, native, jni, debugging, mobile]
---

# APK Native Library Debugging

診斷 Android APK 執行時找不到 native library (.so 檔案) 的系統性方法。

## When to Use

- 用戶報告 `UnsatisfiedLinkError` 或 "library not found" 錯誤
- APK 在特定設備上無法載入 native code
- 需要分析 APK 的 native library 依賴關係
- 排查架構不相容或系統庫缺失問題

## Prerequisites

```bash
# 必要工具
which unzip readelf file strings

# 選用工具（用於深度分析）
which aapt apktool java
```

## Diagnostic Workflow

### 1. Extract and Locate the Library

```bash
# 建立工作目錄
mkdir -p /tmp/apk_analysis && cd /tmp/apk_analysis

# 解壓 APK
unzip -q /path/to/app.apk

# 列出所有 native libraries
find . -name "*.so" | sort

# 檢查支援的架構
ls -la lib/
```

**Expected structure:**
```
lib/
  arm64-v8a/     # 64-bit ARM
  armeabi-v7a/   # 32-bit ARM
  x86/           # 32-bit x86
  x86_64/        # 64-bit x86
```

### 2. Verify Target Library Exists

```bash
# 確認目標 library 在 APK 中
find . -name "libtarget.so"

# 檢查檔案資訊
file lib/arm64-v8a/libtarget.so
ls -lh lib/arm64-v8a/libtarget.so
```

### 3. Analyze Dependencies

```bash
# 列出所有依賴的 shared libraries
readelf -d lib/arm64-v8a/libtarget.so | grep NEEDED

# 檢查每個依賴是否存在
for lib in libutils.so libbinder.so liblog.so; do
  if [ -f "lib/arm64-v8a/$lib" ]; then
    echo "✓ $lib 存在於 APK"
  else
    echo "✗ $lib 缺失 (可能是系統庫)"
  fi
done
```

**系統提供的標準庫（不應打包進 APK）:**
- `libc.so`, `libm.so`, `libdl.so` - C standard library
- `liblog.so` - Android logging
- `libandroid.so` - Android native APIs
- `libz.so`, `libEGL.so`, `libGLESv2.so` - Graphics

### 4. Check Architecture and API Level

```bash
# 檢查編譯目標
readelf -h lib/arm64-v8a/libtarget.so | grep -E "Machine|OS/ABI"
file lib/arm64-v8a/libtarget.so
```

Look for:
- **Machine**: ARM aarch64 (64-bit) or ARM (32-bit)
- **for Android N**: API level in file output

### 5. Verify Symbol Resolution (Advanced)

**When to use**: When all file dependencies exist but dlopen still fails.

```bash
# 列出目標 library 需要的所有 undefined 符號
readelf -W -s lib/arm64-v8a/libtarget.so | grep UND | grep -v "UND $" | awk '{print $8}' | cut -d'@' -f1 > /tmp/undefined_syms.txt

# 檢查這些符號是否能在依賴中找到
DEPS="libutils.so libbinder.so libcutils.so libbase.so libc++.so"
for sym in $(cat /tmp/undefined_syms.txt); do
    found=0
    for dep in $DEPS; do
        if readelf -W -s "lib/arm64-v8a/$dep" 2>/dev/null | awk '{print $8}' | grep -x "$sym" > /dev/null; then
            found=1
            break
        fi
    done
    if [ $found -eq 0 ]; then
        echo "✗ 缺失符號: $sym"
    fi
done
```

**Expected outcome**:
- ✓ All symbols found → Problem is NOT missing symbols, likely runtime dependency (proceed to step 6)
- ✗ Some symbols missing → Missing or incompatible library version

**Note**: Use `-W` flag with readelf to see full symbol names (prevents truncation).

### 6. Detect System Service Dependencies (Critical!)

**When to check**: If all file dependencies exist but `dlopen` still fails.

```bash
# 檢查是否使用 Android Binder IPC
strings lib/arm64-v8a/libtarget.so | grep -E "android.*service|binder|ServiceManager"

# 尋找自訂服務名稱 (通常是 CamelCase 或包含 Service/Client)
strings lib/arm64-v8a/libtarget.so | grep -E "I[A-Z][a-zA-Z]*Service|I[A-Z][a-zA-Z]*Client"

# 查看完整的 Binder 符號
strings lib/arm64-v8a/libtarget.so | grep -i "android::" | head -20
```

**Red flags** indicating service dependency:
- `defaultServiceManagerEv` - 嘗試取得 ServiceManager
- `I<Name>Service` pattern - Binder interface 命名慣例
- `Bp<Name>Service` - Binder proxy class
- `asInterface` - Binder 客戶端連接方法

**Common in**:
- Hardware vendor libraries (IGS, industrial controllers, POS systems)
- OEM-specific system features
- Libraries requiring root/system privileges

### 6. Check for Phantom Dependencies (Critical)

**Phantom dependency**: library 宣告在 NEEDED 但實際上沒有使用任何符號。這會導致 dlopen 失敗但錯誤訊息是 "library not found"。

```bash
# 列出宣告的依賴
echo "=== Declared dependencies ==="
readelf -d lib/arm64-v8a/libtarget.so | grep NEEDED

# 檢查是否真的使用這些依賴的符號
for dep in liblog.so libbinder.so libutils.so; do
  echo "=== Checking if libtarget.so uses $dep ==="
  
  # 取得該依賴提供的常見符號前綴
  case "$dep" in
    liblog.so) prefix="__android_log" ;;
    libbinder.so) prefix="_ZN7android.*Binder\|_ZN7android.*Parcel" ;;
    libutils.so) prefix="_ZN7android.*String\|_ZN7android.*RefBase" ;;
    *) prefix=".*" ;;
  esac
  
  # 搜尋 undefined 符號
  count=$(readelf -W -s lib/arm64-v8a/libtarget.so | grep "UND" | grep -c "$prefix" || true)
  
  if [ "$count" -eq 0 ]; then
    echo "⚠️  PHANTOM: $dep 宣告但未使用任何符號"
  else
    echo "✓ 使用 $count 個符號"
  fi
done
```

**Phantom dependency 的修正方式:**
```bash
# 使用 patchelf 移除多餘依賴
sudo apt-get install patchelf
patchelf --remove-needed liblog.so lib/arm64-v8a/libtarget.so

# 驗證
readelf -d lib/arm64-v8a/libtarget.so | grep NEEDED
```

### 7. Compare with Device (Optional)

**只有在用戶明確要求或前面步驟無法定位問題時才執行。** 如果用戶已確認硬體和版本正確,專注於 APK 內部分析。

```bash
# 設備架構
adb shell getprop ro.product.cpu.abi
adb shell getprop ro.product.cpu.abilist

# Android 版本 (SDK level)
adb shell getprop ro.build.version.sdk

# 查看完整錯誤
adb logcat | grep -E "dlopen|UnsatisfiedLinkError|libtarget"

# 檢查系統服務（如果涉及 Binder）
adb shell service list | grep -i service_name
```

# 檢查系統服務（如果 step 6 發現 Binder 依賴）
adb shell service list | grep -i <service_name>
```

## Common Root Causes (Priority Order)

### 1. Phantom Dependencies (30% 機率)

**Problem**: Library 在 NEEDED 中宣告依賴但實際上沒有使用任何符號

**Detection**:
- 所有依賴的 .so 檔案都存在於 APK 中
- 所有 undefined 符號都能在依賴中找到
- 但 dlopen 仍失敗,錯誤訊息是 "library not found"
- 檢查步驟 6 發現某個依賴沒有對應的 UND 符號

**Root cause**:
- 編譯時連結了不需要的函式庫 (例如 `-llog` flag 殘留)
- 該依賴是系統庫 (如 `liblog.so`),打包的其他系統庫與設備版本有微妙的 ABI 不相容
- dlopen 嘗試解析時觸發版本衝突

**Solution**:
```bash
# 使用 patchelf 移除 phantom dependency
patchelf --remove-needed liblog.so lib/arm64-v8a/libtarget.so

# 重新打包 APK 並測試
```

### 2. Architecture Mismatch (40% 機率)

**Problem**: APK 缺少設備對應的架構

**Detection**:
- APK 只有 `arm64-v8a` 但設備是 32-bit (`armeabi-v7a`)
- 模擬器是 `x86_64` 但 APK 只有 ARM 架構
- `ro.product.cpu.abi` 不在 APK 的 `lib/` 目錄中

**Solution**:
- 在相容架構的設備上測試
- 重新編譯 APK 包含所需架構
- 如果使用 Unity/Unreal，檢查 build settings 的 target architectures

### 2. Android Version Too Old (25% 機率)

**Problem**: Library 編譯目標高於設備版本

**Detection**:
- `file` 輸出顯示 "for Android 29" 但設備 SDK < 29
- Dependency 使用了新 API level 才有的系統庫

**Solution**:
- 升級設備或模擬器
- 降低 library 的 `minSdkVersion` 並重新編譯

### 3. Missing System Dependencies (10% 機率)

**Problem**: Library 依賴特殊系統服務或 HAL

有兩種子情境:

#### 3a. Runtime Service Dependency (更常見於硬體廠商庫)

**Symptoms**:
- ✓ 所有 `.so` 檔案都存在於 APK
- ✓ `readelf -d` 顯示的所有 NEEDED libraries 都已滿足
- ✗ `dlopen()` 仍然失敗,錯誤訊息模糊 ("library not found" 但檔案明明存在)

**Detection**:
- `strings` 顯示 `defaultServiceManager`, `I<Name>Service`, `Bp<Name>Service`
- logcat 可能顯示 "service not found" 或 Binder transaction 錯誤
- Library 用於硬體控制 (遊戲機、POS、工控設備、醫療裝置)

**Root cause**: Library 的 `JNI_OnLoad` 或靜態初始化程式嘗試連接自訂系統服務,該服務不存在於標準 Android 中。

**Solution**:
- 確認設備是否為該硬體的專用 Android 映像
- 檢查 `adb shell service list` 是否包含所需服務
- 檢查韌體版本是否支援該服務
- 開發環境: 修改 native code 讓服務查找失敗時 gracefully degrade

#### 3b. Vendor HAL Dependencies

**Detection**:
- 依賴 `/vendor/lib64/` 下的 libraries
- 依賴特定 SoC 的 HAL (Qualcomm, MediaTek 特定庫)

**Solution**:
- 確認設備韌體包含所需 HAL
- 可能需要 root 權限或系統簽名

### 4. Encrypted/Obfuscated Runtime (15% 機率) **[NEW]**

**Problem**: 加密或混淆的運行時 (如 Unity `libil2cppEncrypted.so`) 建立受限的 linker namespace,阻止載入打包的系統級函式庫

**Detection**:
- 所有依賴都存在 ✓
- 所有符號都能解析 ✓
- 但 dlopen 仍然失敗報 "library not found"
- APK 包含加密的運行時 (檔案魔術字節不是標準 ELF `7f 45 4c 46`)
- Native plugin 依賴打包的 Android 系統庫 (libbinder.so, libutils.so, libcutils.so)

**診斷步驟**:
```bash
# 檢查運行時是否為標準 ELF
hexdump -C lib/arm64-v8a/libil2cpp*.so | head -3
# 標準 ELF 開頭: 7f 45 4c 46
# 加密檔案: 其他隨機字節

# 如果有可用的正常運行版本,比較差異
md5sum failing.apk/lib/arm64-v8a/libmain.so
md5sum working.apk/lib/arm64-v8a/libmain.so
```

**Solution**:
- 重新編譯 native plugin,移除不必要的系統庫依賴 (特別是 liblog.so 如果未使用)
- 調整依賴順序 (libcutils 在前可能繞過某些限制)
- 使用未加密的運行時版本 (如果反盜版保護允許)
- 確認是否有修正版的 plugin 已針對加密運行時環境編譯

### 4. Encrypted/Obfuscated Runtime Environment (新發現 - 重要)

**Problem**: 加密或混淆的運行時(如 Unity IL2CPP)建立嚴格的 linker namespace,阻擋打包的系統庫

**Detection**:
- 檔案存在、依賴完整、符號都對,但 dlopen 仍失敗
- APK 使用加密的運行時(如 `libil2cppEncrypted.so`)
- 檢查運行時檔案的魔術字節:
  ```bash
  hexdump -C lib/arm64-v8a/libil2cpp*.so | head -1
  # 標準 ELF: 7f 45 4c 46
  # 加密版本: 其他值
  ```
- Library 本身是系統層級庫(使用 Binder 等系統服務)

**Solution**:
- 如果有可用的工作版本 APK,比較差異(運行時、libmain.so 等)
- 檢查 library 是否應該從系統路徑載入而非打包進 APK
- 考慮使用非加密的運行時版本進行測試

**診斷關鍵**: 當懷疑是此問題時,**比較工作版本與失敗版本**比深入分析單一版本更有效。

### 5. APK Packaging Issues (5% 機率)

**Problem**: Libraries 未正確提取到 app 目錄

**Detection**:
- AndroidManifest.xml 有 `extractNativeLibs="false"` 在舊版 Android
- APK 使用 app bundle 但設備不支援
- 權限問題導致無法解壓

**Solution**:
- 改用 `extractNativeLibs="true"`
- 檢查 app 的 native library 目錄權限
- 使用標準 APK 而非 bundle 測試

## Pitfalls

### Don't Get Distracted by Environment Questions
如果用戶明確告知「我們在正確的機器上執行」或「版本沒問題」，**立即停止質疑環境**。轉而深入分析 APK 內部結構：
- 比較工作版本 vs 失敗版本的 APK (如果有)
- 檢查運行時環境 (IL2CPP, libmain.so)
- 檢查是否有加密/混淆組件

**錯誤範例**: 持續建議「檢查 Android 版本」「確認設備製造商」「韌體可能太舊」  
**正確做法**: 專注於 APK 內部差異和載入機制

### When All Dependencies Exist But dlopen Fails
如果依賴樹完整 ✓ + 所有符號可解析 ✓ + dlopen 仍失敗，問題通常**不是缺少檔案**，而是：
1. 加密/混淆的運行時建立了受限 namespace
2. 初始化函數內部失敗 (檢查 .init_array)
3. SELinux/namespace 政策阻擋

不要繼續檢查「是否有缺失的依賴」- 已經確認都存在了。

### Comparative Analysis is Key
如果有**可以正常執行的版本** (同系統、同設備),比較分析**可以快速定位差異點**：
```bash
# 1. 先比較目標 library 本身
md5sum working.apk/lib/arm64-v8a/libtarget.so failing.apk/lib/arm64-v8a/libtarget.so

# 2. 如果相同,比較載入環境
md5sum working.apk/lib/arm64-v8a/libmain.so failing.apk/lib/arm64-v8a/libmain.so
md5sum working.apk/lib/arm64-v8a/libunity.so failing.apk/lib/arm64-v8a/libunity.so

# 3. 檢查運行時差異
ls -la working.apk/lib/arm64-v8a/libil2cpp*.so
ls -la failing.apk/lib/arm64-v8a/libil2cpp*.so
```

**BUT**: 比較只能告訴你「什麼不同」,不能告訴你「為什麼失敗」。找到差異後,**必須回到失敗的 APK 分析根本原因**:
- 缺少什麼依賴?
- 有什麼配置錯誤?
- 需要改什麼才能修正?

**錯誤工作流程**: 發現兩個版本不同 → 持續比較更多檔案 → 一直在比較中打轉  
**正確工作流程**: 發現關鍵差異點 → 回到失敗版本分析這個差異為何導致失敗 → 提出修正方案

### readelf Not Available
如果 WSL/Linux 環境沒有 `readelf`:
```bash
# 安裝 binutils
sudo apt-get install binutils
# 或 for ARM binaries specifically
sudo apt-get install binutils-aarch64-linux-gnu
```

### Path Expansion in Hermes
在 Hermes agent context 中，`~` 可能展開到 profile 目錄。使用完整路徑：
```bash
# Wrong: ~/windows_share/app.apk
# Right: /home/username/windows_share/app.apk
```

### Large APK Extraction Timeout
Unity/Unreal APK 可能很大 (300MB+)，設定足夠的 timeout:
```bash
terminal(command="unzip -q /path/to/large.apk", timeout=60)
```

### Binary Dependencies Can Be Recursive
一個缺失的依賴可能是因為它的依賴缺失。總是檢查完整的依賴樹：
```bash
# Check transitive dependencies
readelf -d libA.so | grep NEEDED
readelf -d libB.so | grep NEEDED  # libA depends on libB
readelf -d libC.so | grep NEEDED  # libB depends on libC
```

### Large APK Extraction Timeout
Unity/Unreal APK 可能很大 (300MB+)，設定足夠的 timeout:
```bash
terminal(command="unzip -q /path/to/large.apk", timeout=60)
```

### Binary Dependencies Can Be Recursive
一個缺失的依賴可能是因為它的依賴缺失。總是檢查完整的依賴樹：
```bash
# Check transitive dependencies
readelf -d libA.so | grep NEEDED
readelf -d libB.so | grep NEEDED  # libA depends on libB
readelf -d libC.so | grep NEEDED  # libB depends on libC
```

## Output Format

提供結構化的診斷報告：

```markdown
## 分析結果

### ✅ Library 狀態
- 存在於 APK: 是/否
- 位置: lib/架構/
- 大小: XKB
- 架構: arm64-v8a / armeabi-v7a / x86_64
- 編譯目標: Android XX

### ⚠️ 依賴關係
列出 NEEDED libraries，標註哪些存在、哪些缺失

### 🔌 系統服務依賴 (如果發現)
- 服務名稱: I<Name>Service
- 用途: (從符號推測的功能)
- 標準 Android: 是/否
- 設備檢查命令: `adb shell service list | grep <name>`

### 🎯 根本原因（按機率排序）
1. 最可能原因 (機率 X%)
2. 次要原因 (機率 Y%)

### 🔍 建議診斷步驟
提供用戶可執行的 adb 命令

### 💡 解決方案
針對每個可能原因提供具體方案
```

## Reference Files

- `references/igs-hardware-binder-service.md` - IGS 遊戲機硬體案例: IBNDService 系統服務依賴失敗的完整診斷過程

## Reference Cases

- `references/phantom-dependency-liblog.md` - 完整案例:libwd2_client.so 的 phantom dependency 問題與修復

## Related Skills

- `systematic-debugging` - 通用調試方法論
- `android-development` (if exists) - Android 開發工作流程
