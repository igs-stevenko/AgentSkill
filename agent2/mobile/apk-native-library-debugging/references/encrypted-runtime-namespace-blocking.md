# Encrypted Runtime Namespace Blocking Pattern

## Symptom

```
DllNotFoundException: Unable to load DLL 'wd2_client'. 
Tried the load the following dynamic libraries: 
Unable to load dynamic library 'wd2_client' because of 
'dlopen failed: library "wd2_client" not found'
```

但是:
- ✓ `libwd2_client.so` 存在於 `/data/app/.../lib/arm64/`
- ✓ 所有依賴函式庫都存在於 APK 中
- ✓ 完整的依賴樹檢查通過 (libutils.so, libbinder.so, libcutils.so, libbase.so 等)
- ✓ 所有 undefined 符號都能在依賴中找到
- ✗ `dlopen()` 仍然失敗

## Root Cause

加密/混淆的 IL2CPP 運行時 (`libil2cppEncrypted.so`) 在解密和初始化時建立了**受限的 Android linker namespace**,阻止應用載入打包的 Android 系統級函式庫。

### Technical Details

**檔案魔術字節檢查:**
```bash
# 標準 ELF (可以載入)
hexdump -C libil2cpp.so | head -1
00000000  7f 45 4c 46 02 01 01 00  ...  |.ELF............|

# 加密版本 (會建立受限 namespace)
hexdump -C libil2cppEncrypted.so | head -1
00000000  4b c2 8d 26 9d f8 45 73  ...  |K..&..EsMhR.....| 
```

**載入流程差異:**

✅ **正常版本:**
```
libmain.so → libil2cpp.so (標準 ELF)
  → IL2CPP 初始化
  → 正常的 linker namespace
  → dlopen("libwd2_client.so")
    → 可以載入 libbinder.so, libutils.so (打包在 APK 內)
```

❌ **加密版本:**
```
libmain.so → libil2cppEncrypted.so (加密)
  → 運行時解密
  → IL2CPP 初始化 + 建立受限 namespace (反盜版保護)
  → dlopen("libwd2_client.so")
    → Android linker 阻擋載入 "系統級" 的庫
    → 即使這些庫打包在 APK 內也無法載入
```

**為什麼 libbinder/libutils 被視為 "系統級":**
- 這些庫的 SONAME 和符號簽名與 AOSP 系統庫相同
- 編譯目標為 Android 29 (標記為 system libraries)
- 依賴關係包含 `liblog.so` (純系統庫)

## Diagnostic Workflow

### 1. 比較分析 (如果有工作版本)

```bash
# Step 1: 確認目標 library 本身相同
md5sum working.apk/lib/arm64-v8a/libtarget.so
md5sum failing.apk/lib/arm64-v8a/libtarget.so
# → 如果 MD5 相同,問題在載入環境,不是 library 本身

# Step 2: 檢查運行時差異
ls -la working.apk/lib/arm64-v8a/libil2cpp*.so
ls -la failing.apk/lib/arm64-v8a/libil2cpp*.so
# → 尋找 libil2cppEncrypted.so vs libil2cpp.so

# Step 3: 驗證加密
hexdump -C failing.apk/lib/arm64-v8a/libil2cppEncrypted.so | head -1
# → 非 7f 45 4c 46 開頭 = 加密

# Step 4: 檢查 libmain.so 是否匹配
strings failing.apk/lib/arm64-v8a/libmain.so | grep libil2cpp
# → 如果顯示 "libil2cpp.so" 但實際檔案是 libil2cppEncrypted.so
#    表示有解密 wrapper
```

### 2. 依賴分析陷阱

**不要在這個階段繼續檢查:**
```bash
# ✗ 已經確認過了,重複檢查浪費時間
readelf -d libtarget.so | grep NEEDED
readelf -W -s libtarget.so | grep UND
# 在這個情境下,問題不是 "缺少依賴"
```

**應該檢查:**
```bash
# ✓ 檢查是否有虛假依賴 (宣告但不使用)
readelf -d libtarget.so | grep "liblog.so"
readelf -W -s libtarget.so | grep "__android_log"
# 如果前者存在但後者沒有任何結果
# → liblog.so 是虛假依賴,可以移除

# ✓ 檢查依賴順序
# 某些順序可能繞過 namespace 限制
readelf -d failing_version.so | grep NEEDED
readelf -d working_version.so | grep NEEDED
```

## Solutions

### Solution 1: 使用修正版的 Native Plugin

如果已經有針對加密運行時環境編譯的版本:
```bash
# 比較依賴差異
readelf -d original/libwd2_client.so | grep NEEDED
# libutils.so → libbinder.so → liblog.so → libc++.so

readelf -d fixed/libwd2_client.so | grep NEEDED  
# libcutils.so → libutils.so → libbinder.so → libc++.so
# (移除了 liblog.so,調整了順序)
```

### Solution 2: 移除虛假依賴

```bash
# 檢查是否真的使用 liblog.so
readelf -W -s libwd2_client.so | grep UND | grep "__android_log"
# 如果沒有結果 → liblog.so 是編譯時殘留的多餘依賴

# 移除 (需要 patchelf 工具)
patchelf --remove-needed liblog.so libwd2_client.so
readelf -d libwd2_client.so | grep NEEDED  # 驗證
```

### Solution 3: 使用未加密運行時 (如果允許)

將 working APK 的 `libil2cpp.so` 和 `libmain.so` 替換到 failing APK。

**注意**: 這會破壞反盜版保護,可能違反授權協議。

## Key Lessons

1. **當用戶說「環境正確」時,立即停止質疑環境** - 轉向內部結構分析
2. **有工作版本時,優先比較法** - 不要深入符號/依賴分析
3. **所有依賴存在 + dlopen 失敗 = namespace/初始化問題** - 不是缺檔案
4. **檢查運行時是否為標準 ELF** - 非標準魔術字節是關鍵線索
5. **同一個 .so 檔案在不同 APK 中行為不同** - 問題在載入環境

## Related Patterns

- Unity IL2CPP 加密 (常見於商業遊戲)
- Unreal Engine 打包加密
- Android App Bundle 動態載入限制
- SELinux enforcing mode 對 system library 的限制
