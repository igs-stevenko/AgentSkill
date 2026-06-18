# Misc Partition Marker Solution

## 問題背景

在實作 bootloader 和 Android 之間的狀態通訊時（例如：GPIO 觸發 userdata wipe 後，U-Boot 需要 halt 系統），需要一個持久化標記（marker）來滿足以下矛盾的需求：

1. **刷機時會被清除** → 刷機後第一次開機不應該 halt（沒有觸發過 GPIO）
2. **GPIO 觸發後會保留** → 重開機時 U-Boot 能讀到標記並 halt

### 失敗的方案

#### 方案 1：vendor_storage
```c
// Android 端寫入
vendor_storage_write(ID, &notice, sizeof(notice));

// U-Boot 端讀取
vendor_storage_read(ID, &notice, sizeof(notice));
```

**失敗原因：**
- RK3576 的 vendor_storage 實作不可靠
- 寫入成功但讀取全零（可能是多個備份副本的 round-robin 機制問題）
- Resize 操作會觸發但不保證持久化
- 詳見 `references/vendor-storage-persistence.md`

#### 方案 2：userdata 分區末端 (1GB - 4KB)
```c
#define IGS_WIPE_MARKER_OFFSET  (1024ULL * 1024ULL * 1024ULL - 4096ULL)
```

**失敗原因：**
- 刷機工具通常不會清除 userdata 分區的 1GB 以後區域
- 重刷系統後，舊的 marker 還在 → U-Boot 誤判為 wipe 觸發 → 錯誤 halt

#### 方案 3：userdata 分區開頭 (offset 0)
```c
#define IGS_WIPE_MARKER_OFFSET  0ULL
// Wipe 從 4KB 開始，保留前 4KB 給 marker
```

**失敗原因：**
- 寫入 marker 後沒有立即 fsync，後續大量清零操作把 buffer cache 中的 marker 沖掉
- 即使加上 fsync，marker 在 offset 0，而 wipe 操作也會從 offset 0 開始清除 → marker 被覆蓋

---

## ✅ 成功方案：misc 分區

### 架構

**Marker 位置：** `/dev/block/by-name/misc` offset 4096 bytes (4KB)

**為什麼選擇 4KB offset？**
- misc 分區前面通常有 `bootloader_message` 結構（約 2KB）
- Offset 4KB 可以避開原有結構，不影響 bootloader 的現有功能

### 為什麼 misc 分區可行？

| 需求 | misc 分區行為 | 結果 |
|------|---------------|------|
| 刷機時清除 marker | 刷機工具會燒錄 misc.img → 覆蓋整個 misc 分區 | ✅ marker 消失 → 正常開機 |
| GPIO 觸發後保留 marker | Android 清除 userdata，不會動到 misc 分區 | ✅ marker 保留 → U-Boot halt |
| 多次重開機保持 halt | U-Boot halt 時不清除 marker | ✅ 每次開機都 halt |
| Android 恢復後清除 marker | U-Boot 偵測到檔案系統 → 清除 misc marker | ✅ 恢復正常開機 |

---

## 實作細節

### Android 端 (frameworks/native/services/igs/open-detect/)

#### 1. 定義 marker 位置 (igs_wipe_notice.h)
```c
#define IGS_WIPE_MARKER_OFFSET     4096ULL  // misc partition offset
```

#### 2. 寫入 marker 到 misc (open_detect.c)
```c
static int write_wipe_marker_to_misc(void)
{
    int fd;
    struct igs_wipe_marker marker;
    off_t marker_pos = (off_t)IGS_WIPE_MARKER_OFFSET;
    ssize_t written;
    char misc_dev[256];

    // 解析 misc 分區路徑
    if (!resolve_block_dev("misc", misc_dev, sizeof(misc_dev))) {
        ALOGE("No block node for partition 'misc'");
        return -1;
    }

    ALOGI("Writing wipe marker to %s at offset %lld", misc_dev, (long long)marker_pos);

    fd = open(misc_dev, O_WRONLY);
    if (fd < 0) {
        ALOGE("open %s failed: %s", misc_dev, strerror(errno));
        return -1;
    }

    // 準備 marker（magic + version + signature + CRC）
    igs_wipe_marker_prepare(&marker);

    // Seek 到 offset 4096
    if (lseek(fd, marker_pos, SEEK_SET) != marker_pos) {
        ALOGE("lseek to offset %lld failed: %s", (long long)marker_pos, strerror(errno));
        close(fd);
        return -1;
    }

    // 寫入 marker
    written = write(fd, &marker, sizeof(marker));
    if (written != sizeof(marker)) {
        ALOGE("write marker failed: %s", strerror(errno));
        close(fd);
        return -1;
    }

    // 立即 fsync 確保寫入磁碟
    if (fsync(fd) < 0) {
        ALOGE("fsync marker failed: %s", strerror(errno));
        close(fd);
        return -1;
    }

    close(fd);
    ALOGI("Wipe marker written to misc partition");
    return 0;
}
```

#### 3. GPIO 觸發流程 (run_userdata_wipe_sequence)
```c
static int run_userdata_wipe_sequence(void)
{
    char userdata_dev[256];

    ALOGI("Starting userdata wipe sequence");

    // 1. 先寫 marker 到 misc 分區
    if (write_wipe_marker_to_misc() != 0) {
        ALOGE("Failed to write wipe marker to misc partition");
        return -1;
    }

    // 2. 清除 userdata（從 offset 0 開始，完整 1GB）
    if (wipe_userdata_now(userdata_dev, sizeof(userdata_dev)) != 0) {
        ALOGE("userdata wipe failed");
        return -1;
    }

    sync();
    ALOGI("Userdata wipe sequence done");

    // 3. 重開機
    request_system_reboot();
    return 0;
}
```

**關鍵點：**
- ✅ marker 寫在 misc，userdata wipe 不會影響到它
- ✅ userdata 可以從 offset 0 開始清除完整 1GB（不需要跳過前 4KB）
- ✅ 不需要依賴 vendor_storage

---

### U-Boot 端 (u-boot/arch/arm/mach-rockchip/)

#### 1. 定義 marker 位置 (u-boot/include/igs_wipe_notice.h)
```c
#define IGS_WIPE_MARKER_OFFSET     4096ULL  // misc partition offset
```

#### 2. 讀取 misc 分區的 marker (igs_wipe_notice.c)
```c
static int misc_partition_has_wipe_marker(void)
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
    
    // 取得 misc 分區資訊
    if (part_get_info_by_name(dev_desc, PART_MISC, &part) < 0) {
        printf("IGS: misc partition not found for marker check\n");
        return 0;
    }
    
    // 計算 marker 所在的 block number 和 offset
    marker_block = IGS_WIPE_MARKER_OFFSET / dev_desc->blksz;
    marker_offset_in_block = IGS_WIPE_MARKER_OFFSET % dev_desc->blksz;
    
    buf = memalign(ARCH_DMA_MINALIGN, dev_desc->blksz);
    if (!buf)
        return 0;
    
    // 讀取包含 marker 的 block
    if (blk_dread(dev_desc, part.start + marker_block, 1, buf) != 1) {
        printf("IGS: failed to read misc marker block\n");
        free(buf);
        return 0;
    }
    
    marker = (struct igs_wipe_marker *)(buf + marker_offset_in_block);
    
    // 驗證 marker（magic + version + CRC）
    if (igs_wipe_marker_is_valid(marker)) {
        printf("IGS: misc wipe marker valid (magic=0x%08x ver=%u)\n",
               marker->magic, marker->version);
        ret = 1;
    } else {
        printf("IGS: misc wipe marker absent or invalid\n");
        ret = 0;
    }
    
    free(buf);
    return ret;
}
```

#### 3. 清除 misc 分區的 marker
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

    if (part_get_info_by_name(dev_desc, PART_MISC, &part) < 0) {
        printf("IGS: misc partition not found, cannot clear marker\n");
        return;
    }

    marker_block = IGS_WIPE_MARKER_OFFSET / dev_desc->blksz;
    marker_offset_in_block = IGS_WIPE_MARKER_OFFSET % dev_desc->blksz;

    buf = memalign(ARCH_DMA_MINALIGN, dev_desc->blksz);
    if (!buf)
        return;

    // Read-modify-write: 只清除 marker 結構，不影響 block 內其他資料
    if (blk_dread(dev_desc, part.start + marker_block, 1, buf) == 1) {
        memset(buf + marker_offset_in_block, 0, sizeof(struct igs_wipe_marker));
        blk_dwrite(dev_desc, part.start + marker_block, 1, buf);
        printf("IGS: misc wipe marker cleared\n");
    }

    free(buf);
}
```

#### 4. U-Boot 開機邏輯 (igs_wipe_notice_should_halt)
```c
static int igs_wipe_notice_should_halt(struct igs_wipe_notice *notice)
{
    // 檢查 userdata 是否有檔案系統
    if (userdata_partition_has_filesystem()) {
        printf("IGS: userdata has filesystem, clearing marker and booting normally\n");
        igs_wipe_notice_clear_marker();  // 清除 misc marker
        return 0;  // 正常開機
    }

    // 檢查 misc 分區是否有 wipe marker
    if (misc_partition_has_wipe_marker()) {
        printf("IGS: userdata wiped (marker present), halting\n");
        return 1;  // Halt（不清除 marker，下次還會 halt）
    }

    // 沒有檔案系統也沒有 marker → 剛刷機
    printf("IGS: no filesystem and no marker (fresh flash), booting normally\n");
    return 0;
}
```

---

## 完整流程

### 情境 1：刷機後第一次開機
```
1. 刷機工具燒錄 misc.img → misc 分區被覆蓋 → marker 消失
2. U-Boot 開機
3. misc_partition_has_wipe_marker() → FALSE（沒有 marker）
4. userdata_partition_has_filesystem() → FALSE（全新 userdata）
5. U-Boot: "no filesystem and no marker (fresh flash), booting normally"
6. ✅ 正常開機
7. Android 首次啟動，格式化 userdata 並建立檔案系統
```

### 情境 2：GPIO 觸發後重開機
```
1. GPIO 152 偵測到上升邊緣
2. Android: write_wipe_marker_to_misc() → 寫入 marker 到 misc offset 4096
3. Android: wipe_userdata_now() → 清除 userdata 前 1GB（marker 在 misc，不受影響）
4. Android: 重開機
5. U-Boot 開機
6. userdata_partition_has_filesystem() → FALSE（剛被清除）
7. misc_partition_has_wipe_marker() → TRUE（marker 還在）
8. U-Boot: "userdata wiped (marker present), halting"
9. ✅ 系統 halt，螢幕顯示訊息
```

### 情境 3：halt 後再次重開機
```
1. 使用者重開機（或斷電再上電）
2. U-Boot 開機
3. userdata_partition_has_filesystem() → FALSE（還沒格式化）
4. misc_partition_has_wipe_marker() → TRUE（marker 沒被清除）
5. U-Boot: "userdata wiped (marker present), halting"
6. ✅ 再次 halt（重複直到 Android 成功啟動）
```

### 情境 4：Android 成功啟動並格式化 userdata
```
1. （外部干預：使用 fastboot 或強制進入 recovery 模式格式化 userdata）
2. Android 啟動，偵測到 userdata 需要格式化
3. 建立檔案系統（ext4 或 f2fs）
4. 使用者重開機
5. U-Boot 開機
6. userdata_partition_has_filesystem() → TRUE（檔案系統已建立）
7. U-Boot: "userdata has filesystem, clearing marker and booting normally"
8. igs_wipe_notice_clear_marker() → 清除 misc 分區的 marker
9. ✅ 恢復正常開機，之後每次開機都正常
```

### 情境 5：重刷整個系統
```
1. 使用 RKDevTool 全燒錄模式，燒錄所有分區
2. misc.img 被燒錄 → misc 分區覆蓋 → marker 消失
3. userdata.img 被燒錄（或空白） → 沒有檔案系統
4. U-Boot 開機
5. userdata_partition_has_filesystem() → FALSE
6. misc_partition_has_wipe_marker() → FALSE（marker 已被刷機清除）
7. U-Boot: "no filesystem and no marker (fresh flash), booting normally"
8. ✅ 正常開機（回到情境 1）
```

---

## 優勢總結

### ✅ 解決的問題
1. **刷機時自動清除 marker** - misc.img 被燒錄，不需手動清除
2. **GPIO 觸發後 marker 保留** - misc 和 userdata 是獨立分區
3. **持久化 halt** - U-Boot 不清除 marker，每次開機都檢查
4. **自動恢復** - Android 格式化 userdata 後，U-Boot 自動清除 marker
5. **避開 vendor_storage 的不可靠性** - 完全不依賴 vendor_storage

### ✅ 相比其他方案的優勢
- **vs vendor_storage**: 不受 RK3576 vendor_storage bug 影響
- **vs userdata marker**: 刷機時會被清除（misc.img 覆蓋），不會誤判
- **vs 多層檢查**: 邏輯簡單，只需檢查 misc marker + userdata 檔案系統

---

## 注意事項

### ⚠️ Offset 選擇
- **不要使用 offset 0** - 可能與 bootloader_message 衝突
- **建議 offset 4096 (4KB)** - 避開前面的保留區域
- 如果專案有自訂的 misc 分區結構，需要查閱文件確認安全的 offset

### ⚠️ Marker 結構體定義必須一致
Android 和 U-Boot 端使用的 `struct igs_wipe_marker` 必須完全相同：
```c
struct igs_wipe_marker {
    uint32_t magic;          // 例如 0x49475357 ("IGSW")
    uint32_t version;        // 例如 1
    char signature[32];      // 例如 "IGS-WIPE-MARKER"
    uint32_t crc32;          // CRC32 checksum
};
```

### ⚠️ Read-Modify-Write 模式
U-Boot 清除 marker 時使用 read-modify-write，避免破壞同一個 block 內的其他資料：
```c
// ✅ 正確：只清除 marker 結構
blk_dread(dev_desc, block, 1, buf);
memset(buf + offset, 0, sizeof(struct igs_wipe_marker));
blk_dwrite(dev_desc, block, 1, buf);

// ❌ 錯誤：覆蓋整個 block
memset(buf, 0, dev_desc->blksz);
blk_dwrite(dev_desc, block, 1, buf);
```

### ⚠️ 同時編譯和燒錄兩端
修改 misc marker 機制時，Android 和 U-Boot 必須同時重新編譯並燒錄：
- Android: `frameworks/native/services/igs/open-detect/` → system.img
- U-Boot: `u-boot/arch/arm/mach-rockchip/` → u-boot.img

只燒錄其中一個會導致版本不匹配（例如 Android 寫入 marker，但 U-Boot 還在讀 userdata）。

---

## 相關參考
- `references/vendor-storage-persistence.md` - vendor_storage 為何不可靠
- `references/halt-and-cleanup-pattern.md` - Halt-and-Cleanup 設計模式
- Android Bootloader Message: https://source.android.com/docs/core/architecture/bootloader
