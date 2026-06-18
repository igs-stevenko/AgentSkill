# Vendor Storage Persistence Pattern

## 問題場景

**症狀：** 重刷系統後首次開機就卡在 U-Boot halt，但預期應該要正常開機

**根本原因：** vendor_storage 是獨立分區，重刷系統時不會被清除，導致舊的 flag 殘留，與全新的 userdata 分區狀態產生誤判

## 架構背景

### Vendor Storage 特性
- **獨立分區：** 不屬於 system、boot、userdata 任何一個標準分區
- **持久性：** 刷機工具通常不會清除這個分區（除非明確指定）
- **用途：** 存放設備專屬配置、校準資料、持久化 flag
- **存取方式：** 透過 Rockchip 專屬 API (vendor_storage_read/write)
- **ID 空間：** 使用數字 ID 標識不同的存儲項（本案例使用 ID 31）

### Open-Detect 系統架構

#### Android 端 (open_detect.c)
1. 監聽 GPIO 152
2. 檢測到 500ms 持續 HIGH 信號
3. 清除 userdata 分區前 1GB
4. **寫入 vendor_storage flag (ID 31)**
5. 寫入 userdata wipe marker (offset 1GB-4KB)
6. 重啟系統

#### U-Boot 端 (igs_wipe_notice.c)
1. 啟動時讀取 vendor_storage flag (ID 31)
2. 檢查 flag 的有效性 (magic, version, CRC32)
3. 檢查 userdata 分區是否有檔案系統
4. **新增：檢查 userdata 是否有 wipe marker**
5. 三者都符合才 halt → 確認是「真的被 wipe」而非「剛刷完機」

## 問題診斷流程

### 情境分析矩陣

| 情境 | Vendor Flag | Userdata 檔案系統 | Wipe Marker | 期望行為 | 舊版行為 (錯誤) |
|------|------------|-----------------|------------|---------|----------------|
| 剛刷完系統 | 有 (殘留) | 無 (未格式化) | 無 | 正常開機 | **誤判 halt** ❌ |
| 真的被 wipe | 有 (新寫入) | 無 (被清除) | 有 (新寫入) | Halt | Halt ✓ |
| 正常使用中 | 有 (殘留) | 有 | 無關 | 正常開機 | 正常開機 ✓ |
| 全新設備 | 無 | 無 | 無 | 正常開機 | 正常開機 ✓ |

### 根因定位關鍵點

**為什麼不能只靠檔案系統檢查？**
- 剛刷完的 userdata 也是未格式化狀態
- 無法區分「被清除」和「全新」

**為什麼不能只靠 vendor flag？**
- Vendor storage 不會被刷機清除
- 舊 flag 會殘留

**為什麼不能只靠時間戳？**
- RTC 可能未設定
- 系統時間可能錯誤
- 時間可以被竄改

**最終方案：物理標記 (Wipe Marker)**
- 由 Android 端在清除時主動寫入
- 固定位置 (1GB - 4KB)，避開檔案系統區域
- 包含 magic, version, signature, CRC32 驗證
- U-Boot 啟動時讀取並驗證
- 三重驗證：vendor flag 有效 + 無檔案系統 + 標記有效 = 確認 halt

## 實作細節

### Marker 結構定義 (igs_wipe_notice.h)

```c
#define IGS_WIPE_MARKER_MAGIC      0x49475357U  /* "IGSW" */
#define IGS_WIPE_MARKER_VERSION    1U
#define IGS_WIPE_MARKER_SIGNATURE  "IGS_WIPED_USERDATA"
#define IGS_WIPE_MARKER_OFFSET     (1024*1024*1024 - 4096)  /* 1GB - 4KB */

struct igs_wipe_marker {
    uint32_t magic;
    uint32_t version;
    char signature[32];
    uint32_t crc32;
} __attribute__((packed));
```

### Android 端寫入邏輯 (open_detect.c)

在 `clear_partition()` 函數的清除完成後：

```c
/* Write wipe marker to detect real wipe vs fresh flash */
struct igs_wipe_marker marker;
igs_wipe_marker_prepare(&marker);

if (lseek(fd, IGS_WIPE_MARKER_OFFSET, SEEK_SET) != IGS_WIPE_MARKER_OFFSET) {
    ALOGE("Failed to seek to marker offset");
} else {
    ssize_t written = write(fd, &marker, sizeof(marker));
    if (written != sizeof(marker)) {
        ALOGE("Failed to write wipe marker: %zd", written);
    } else {
        ALOGI("Wipe marker written successfully at offset %lld", 
              (long long)IGS_WIPE_MARKER_OFFSET);
    }
}
```

### U-Boot 端驗證邏輯 (igs_wipe_notice.c)

在 `igs_wipe_notice_should_halt()` 函數中：

```c
/* Check filesystem first */
if (userdata_partition_has_filesystem()) {
    printf("IGS: stale wipe flag (userdata intact), ignoring\n");
    igs_wipe_notice_clear_vendor();
    return 0;
}

/* Check for wipe marker to distinguish real wipe from fresh flash */
if (!userdata_partition_has_wipe_marker()) {
    printf("IGS: wipe flag present but no userdata marker (fresh flash?), ignoring\n");
    igs_wipe_notice_clear_vendor();
    return 0;
}

printf("IGS: userdata wiped (marker confirmed), halt confirmed\n");
return 1;
```

## 通用模式提取

### Pattern: Persistent Flag + Physical Evidence

**何時適用：**
- 需要在重啟/重刷後保留某個狀態標記
- 但又需要區分「真實事件」和「環境重置」

**實作步驟：**
1. **Persistent Flag** - 存在不會被清除的儲存區（如 vendor_storage、NVRAM）
2. **Physical Evidence** - 在實際發生事件的目標區域寫入可驗證的標記
3. **Dual Verification** - 同時檢查 flag 和 evidence，兩者都有效才觸發行為
4. **Clear on Mismatch** - 若 flag 有效但 evidence 無效，清除 flag 避免誤判

**相似場景：**
- 防盜保護：設備被 wipe 後標記「被盜」狀態
- 安全啟動：檢測 bootloader 是否被篡改
- 回復模式：區分「主動進入 recovery」vs「啟動失敗進入 recovery」

## 除錯技巧

### 驗證 Vendor Storage 內容

```bash
# 在 Android shell 中
adb shell
cat /proc/vendor_storage  # 如果有暴露

# 或使用專屬工具
vendor_storage dump 31
```

### 驗證 Wipe Marker

```bash
# 在 U-Boot console
mmc dev 0
mmc read ${loadaddr} <block_num> 1
md.b ${loadaddr} 0x100

# 在 Android/Linux
dd if=/dev/block/by-name/userdata bs=1 skip=1073737728 count=48 | xxd
```

### Log 追蹤點

**Android 端：**
- `ALOGI("Wipe marker written successfully")` - 確認寫入成功
- `ALOGE("Failed to write wipe marker")` - 寫入失敗

**U-Boot 端：**
- `IGS: wipe flag present but no userdata marker (fresh flash?)` - 偵測到剛刷機情境
- `IGS: userdata wiped (marker confirmed), halt confirmed` - 確認真的被 wipe

## 相關檔案位置

```
frameworks/native/services/igs/open-detect/
├── igs_wipe_notice.h      # 共用定義（Android & U-Boot）
├── open_detect.c          # Android GPIO 監聽與清除邏輯
└── Android.bp

u-boot/
├── include/igs_wipe_notice.h           # 從 Android 端同步
└── arch/arm/mach-rockchip/
    └── igs_wipe_notice.c               # U-Boot 檢查邏輯
```

## Pitfalls

### ⚠️ 不要假設分區會被清空
- 刷機工具通常只更新指定的分區
- vendor_storage, persist, nvram 等分區通常保持不變
- 設計系統時要考慮「殘留資料」場景

### ⚠️ 不要只用單一驗證機制
- 單一 flag 容易殘留或被竄改
- 組合多個證據源（persistent flag + physical marker + state check）

### ⚠️ Marker 位置選擇要小心
- 避開檔案系統可能使用的區域
- 本案選擇 1GB - 4KB：遠超一般檔案系統 metadata 範圍
- 如果分區 < 1GB，需調整位置

### ⚠️ 同步標頭檔
- 修改 Android 端的 .h 檔後，記得複製到 U-Boot 端
- 路徑：`frameworks/.../igs_wipe_notice.h` → `u-boot/include/igs_wipe_notice.h`

### ⚠️ CRC32 計算要一致
- Android 和 U-Boot 都使用相同的 CRC32 演算法
- 本案複用既有的 `igs_wipe_notice_calc_crc32()` 函數
