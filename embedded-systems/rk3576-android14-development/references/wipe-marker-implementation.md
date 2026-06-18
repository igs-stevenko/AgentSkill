# Wipe Marker Implementation - Open-Detect 雙重驗證除錯記錄

## 問題背景

RK3576 open-detect 系統使用 vendor_storage + U-Boot halt 機制在 GPIO 觸發 wipe 後顯示警告訊息。但是 vendor_storage 分區在重刷系統後會持久保存，導致新燒錄的系統誤判為「真實 wipe」並錯誤 halt。

## 核心問題

**Vendor_storage 持久化：**
- vendor_storage 是獨立分區，重刷系統不會清除
- 舊的 wipe flag 殘留 + 新系統 userdata 無檔案系統 → U-Boot 誤判 → halt

**初始方案的缺陷（只檢查檔案系統）：**
- 剛燒錄完：無檔案系統 → 誤判為 wipe
- Android 首次開機格式化後：有檔案系統 → 正確跳過
- 但無法區分「真實 wipe」和「剛燒錄」

## 解決方案：Persistent Flag + Physical Evidence

實作雙重驗證機制：
1. **Persistent Flag** - vendor_storage (trigger intent)
2. **Physical Evidence** - userdata 分區上的 wipe marker (proof of actual wipe)

### 1. 標記結構定義

**標記位置：** userdata 分區的 1GB - 4KB 偏移處
- Open-detect 清除 userdata 前 1GB，標記寫在清除區域的尾端
- 不會干擾檔案系統結構（檔案系統通常從分區開頭或特定偏移開始）

**標記結構：**
```c
#define IGS_WIPE_MARKER_MAGIC      0x49475357U  /* "IGSW" */
#define IGS_WIPE_MARKER_VERSION    1U
#define IGS_WIPE_MARKER_SIGNATURE  "IGS_WIPED_USERDATA"
#define IGS_WIPE_MARKER_OFFSET     (1024*1024*1024 - 4096)  /* 1GB - 4KB */

struct igs_wipe_marker {
    uint32_t magic;              /* 0x49475357 */
    uint32_t version;            /* 1 */
    char signature[32];          /* "IGS_WIPED_USERDATA" */
    uint32_t crc32;             /* CRC32 校驗和 */
};
```

### 2. Android 端實作 (open_detect.c)

**寫入標記：**
```c
/* In clear_partition() after wipe completes */
if (written_bytes == wipe_size && 
    wipe_size >= IGS_WIPE_MARKER_OFFSET + sizeof(struct igs_wipe_marker)) {
    
    struct igs_wipe_marker marker;
    igs_wipe_marker_prepare(&marker);
    
    if (lseek(fd, IGS_WIPE_MARKER_OFFSET, SEEK_SET) != -1) {
        if (write(fd, &marker, sizeof(marker)) == sizeof(marker)) {
            ALOGI("IGS wipe marker written at offset %lld", 
                  (long long)IGS_WIPE_MARKER_OFFSET);
        }
    }
}
```

### 3. U-Boot 端實作 (igs_wipe_notice.c)

**重要：U-Boot 標頭檔約束**
```c
// ❌ 錯誤 - 會導致型別衝突
#include <stdint.h>
#include <string.h>

// ✅ 正確 - U-Boot 必須使用 Linux kernel 風格標頭檔
#include <linux/types.h>
#include <linux/string.h>
```

**讀取與驗證標記：**
```c
static int userdata_partition_has_wipe_marker(void)
{
    struct blk_desc *dev_desc;
    disk_partition_t part;
    struct igs_wipe_marker *marker;
    lbaint_t marker_block;
    lbaint_t marker_offset_in_block;
    u8 *buf;
    int ret = 0;
    
    dev_desc = rockchip_get_bootdev();
    if (!dev_desc)
        return 0;
    
    if (part_get_info_by_name(dev_desc, PART_USERDATA, &part) < 0)
        return 0;
    
    /* Calculate block number for marker position */
    marker_block = IGS_WIPE_MARKER_OFFSET / dev_desc->blksz;
    marker_offset_in_block = IGS_WIPE_MARKER_OFFSET % dev_desc->blksz;
    
    buf = memalign(ARCH_DMA_MINALIGN, dev_desc->blksz);
    if (!buf)
        return 0;
    
    if (blk_dread(dev_desc, part.start + marker_block, 1, buf) != 1) {
        free(buf);
        return 0;
    }
    
    marker = (struct igs_wipe_marker *)(buf + marker_offset_in_block);
    
    if (igs_wipe_marker_is_valid(marker)) {
        ret = 1;
    }
    
    free(buf);
    return ret;
}
```

**清除標記（關鍵修正）：**
```c
static void igs_wipe_notice_clear_marker(void)
{
    struct blk_desc *dev_desc;
    disk_partition_t part;
    lbaint_t marker_block;
    lbaint_t marker_offset_in_block;
    u8 *buf;

    dev_desc = rockchip_get_bootdev();
    if (!dev_desc)
        return;

    if (part_get_info_by_name(dev_desc, PART_USERDATA, &part) < 0)
        return;

    marker_block = IGS_WIPE_MARKER_OFFSET / dev_desc->blksz;
    marker_offset_in_block = IGS_WIPE_MARKER_OFFSET % dev_desc->blksz;

    buf = memalign(ARCH_DMA_MINALIGN, dev_desc->blksz);
    if (!buf)
        return;

    /* Read-modify-write: clear only the marker structure */
    if (blk_dread(dev_desc, part.start + marker_block, 1, buf) == 1) {
        memset(buf + marker_offset_in_block, 0, sizeof(struct igs_wipe_marker));
        blk_dwrite(dev_desc, part.start + marker_block, 1, buf);
        printf("IGS: wipe marker cleared\n");
    }

    free(buf);
}
```

**修正後的 halt 判斷邏輯：**
```c
static int igs_wipe_notice_should_halt(void)
{
    /* ... vendor flag 檢查 ... */
    
    /* Check if userdata has filesystem (fast path) */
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
    
    /* CRITICAL: Clear both flag and marker BEFORE halting */
    printf("IGS: userdata wiped (marker confirmed), clearing flags before halt\n");
    igs_wipe_notice_clear_vendor();
    igs_wipe_notice_clear_marker();
    return 1;  /* Now halt */
}
```

## 關鍵除錯發現

### 問題 1：第二次燒錄仍然 halt

**現象：**
- 第一次燒錄 → 正常開機 ✓
- 觸發 GPIO wipe → halt ✓
- **第二次燒錄 → 又 halt ✗**

**根因：**
Halt 時只檢測標記，但**沒有清除** vendor flag 和標記。導致：
1. 標記殘留在 userdata 上（重刷不會清除）
2. Vendor flag 殘留（重刷不會清除 vendor_storage）
3. 第二次燒錄後：有 flag + 有標記 → 誤判為真實 wipe

**修正：**
在 `return 1` (halt) **之前**先清除兩者：
```c
igs_wipe_notice_clear_vendor();
igs_wipe_notice_clear_marker();
return 1;  /* Then halt */
```

**修正後行為：**
- GPIO wipe → halt 顯示訊息 → **清除 flag 和標記** → 使用者重開機 → 正常開機
- 重刷系統 → vendor flag 已清除 → 正常開機（即使標記殘留也無妨，因為 flag 已無效）

### 問題 2：U-Boot 編譯錯誤

**錯誤訊息：**
```
error: conflicting types for 'int64_t'
error: conflicting types for 'uint64_t'
fatal error: string.h: No such file or directory
```

**根因：**
從 Android framework 複製標頭檔到 U-Boot 時，使用了標準 C library 的 `<stdint.h>` 和 `<string.h>`，但 U-Boot 是 bootloader 環境，有自己的型別系統。

**修正：**
U-Boot 端必須使用 Linux kernel 風格的標頭檔：
- `<stdint.h>` → `<linux/types.h>`
- `<stddef.h>` → `<linux/stddef.h>`
- `<string.h>` → `<linux/string.h>`

## 驗證流程

### 測試情境 1：剛燒錄系統
1. 燒錄新系統
2. 開機
3. **預期：** vendor flag 無效或已清除 → 正常開機
4. **結果：** ✓ 正常進入系統

### 測試情境 2：GPIO 觸發 wipe
1. 使用中的系統
2. 觸發 GPIO 152 → open_detect 清除 userdata + 寫入標記 + 設定 vendor flag
3. 重開機
4. **預期：** U-Boot 檢測到 flag + 無檔案系統 + 有標記 → halt 顯示訊息 → 清除 flag 和標記
5. 使用者再次重開機
6. **預期：** flag 和標記已清除 → 正常開機
7. **結果：** ✓ 符合預期

### 測試情境 3：重複燒錄
1. 完成情境 2 後（已 halt 過一次）
2. 重新燒錄系統
3. 開機
4. **預期：** vendor flag 已在上次 halt 時清除 → 正常開機（即使標記殘留）
5. **結果：** ✓ 正常進入系統

## 修改的檔案清單

### Android Framework
- `frameworks/native/services/igs/open-detect/igs_wipe_notice.h` - 新增標記結構定義
- `frameworks/native/services/igs/open-detect/open_detect.c` - 新增標記寫入邏輯

### U-Boot
- `u-boot/include/igs_wipe_notice.h` - 從 Android 同步標記定義（修正標頭檔為 linux/*）
- `u-boot/arch/arm/mach-rockchip/igs_wipe_notice.c` - 新增標記讀取、驗證、清除函數；修正 halt 邏輯

## 最佳實踐總結

1. **跨 bootloader/kernel/userspace 的資料結構：** 使用可移植的定義，避免平台相依的標頭檔
2. **Persistent flag 需要 physical evidence：** 持久化 flag 容易殘留，需要可清除的實體證據配合驗證
3. **State cleanup before halt：** 任何 halt/reboot 前都應清除狀態，避免下次開機誤判
4. **U-Boot 程式碼約束：** 只能使用 `<linux/*>` 標頭檔，不能用標準 C library
5. **Read-modify-write for partial block：** 修改 block 裝置的部分內容時，必須讀取整個 block、修改、再寫回
