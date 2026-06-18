# Two-Range Partition Wipe Pattern

## 使用情境

需要清除 block device 的多個不連續範圍，中間跳過某些區域保留資料。

常見於：
- 清除檔案系統 metadata（開頭）和資料尾端，但保留中間的使用者資料
- 破壞特定的關鍵區域使分區無法掛載，但不完全清除（節省時間）
- 實作「部分清除」策略，平衡安全性與效能

## 實作模式

### 架構設計

```c
// 定義清除範圍
#define WIPE_CHUNK_SIZE (1024U * 1024U)              // 1MB per write
#define WIPE_FIRST_BYTES (1024ULL * 1024ULL * 1024ULL)   // 第一段：1GB
#define WIPE_SECOND_OFFSET (3ULL * 1024ULL * 1024ULL * 1024ULL)  // 第二段起點：3GB
#define WIPE_SECOND_BYTES (1ULL * 1024ULL * 1024ULL * 1024ULL)   // 第二段大小：1GB

// 通用的範圍清除函數
static int wipe_range(int fd, const char *dev_node, 
                      uint64_t offset, uint64_t size, 
                      const char *range_desc)
{
    char *buffer = calloc(1, WIPE_CHUNK_SIZE);
    uint64_t written_bytes = 0;
    
    // Seek to offset
    if (lseek64(fd, offset, SEEK_SET) < 0) {
        ALOGE("lseek64 to %llu failed: %s", offset, strerror(errno));
        return -1;
    }
    
    // Write zeros in chunks
    while (written_bytes < size) {
        size_t chunk = (size - written_bytes < WIPE_CHUNK_SIZE) ? 
                       (size - written_bytes) : WIPE_CHUNK_SIZE;
        
        ssize_t ret = write(fd, buffer, chunk);
        if (ret < 0) {
            if (errno == EINTR) continue;
            ALOGE("write failed at offset %llu: %s", 
                  offset + written_bytes, strerror(errno));
            free(buffer);
            return -1;
        }
        
        written_bytes += ret;
        
        // Progress logging every 100MB
        if (written_bytes % (100ULL * 1024ULL * 1024ULL) == 0) {
            ALOGI("Wiping %s: %llu / %llu MiB", range_desc,
                  written_bytes / (1024ULL * 1024ULL),
                  size / (1024ULL * 1024ULL));
        }
    }
    
    free(buffer);
    return 0;
}

// 兩段清除的主函數
static int clear_partition(const char *dev_node)
{
    int fd = open(dev_node, O_WRONLY);
    if (fd < 0) return -1;
    
    uint64_t part_size = 0;
    if (ioctl(fd, BLKGETSIZE64, &part_size) < 0) {
        close(fd);
        return -1;
    }
    
    ALOGI("Partition size: %.2f GiB", 
          (double)part_size / (1024.0 * 1024.0 * 1024.0));
    
    // 第一段：0~1GB
    uint64_t first_size = (part_size < WIPE_FIRST_BYTES) ? 
                          part_size : WIPE_FIRST_BYTES;
    if (wipe_range(fd, dev_node, 0, first_size, "first 1GB") != 0) {
        close(fd);
        return -1;
    }
    
    // 第二段：3GB~4GB（如果分區夠大）
    if (part_size > WIPE_SECOND_OFFSET) {
        uint64_t second_size = WIPE_SECOND_BYTES;
        
        // 檢查是否超出分區末端
        if ((WIPE_SECOND_OFFSET + second_size) > part_size) {
            second_size = part_size - WIPE_SECOND_OFFSET;
        }
        
        if (second_size > 0) {
            if (wipe_range(fd, dev_node, WIPE_SECOND_OFFSET, 
                          second_size, "3GB~4GB range") != 0) {
                close(fd);
                return -1;
            }
        }
    } else {
        ALOGI("Partition too small for second range, skipping");
    }
    
    fsync(fd);
    close(fd);
    
    ALOGI("All wipe ranges completed");
    return 0;
}
```

## 關鍵考量

### 1. lseek64 vs lseek
對於大於 2GB 的 offset，必須使用 `lseek64`，否則會 overflow。

```c
// ❌ 錯誤 - 32-bit offset，無法處理 >2GB
off_t offset = 3ULL * 1024 * 1024 * 1024;  // overflow!
lseek(fd, offset, SEEK_SET);

// ✅ 正確 - 64-bit offset
off64_t offset = 3ULL * 1024ULL * 1024ULL * 1024ULL;
lseek64(fd, offset, SEEK_SET);
```

### 2. 邊界檢查
第二段清除的起點和大小都需要檢查是否超出分區範圍。

```c
// 分區只有 2GB，第二段起點是 3GB → 跳過
if (part_size <= WIPE_SECOND_OFFSET) {
    // Skip second range
}

// 分區有 3.5GB，第二段應該只清 0.5GB
if ((WIPE_SECOND_OFFSET + WIPE_SECOND_BYTES) > part_size) {
    second_size = part_size - WIPE_SECOND_OFFSET;
}
```

### 3. 進度回報
長時間清除操作需要進度指示，避免使用者以為程式當機。

```c
uint64_t next_log_bytes = 100ULL * 1024 * 1024;  // 每 100MB 報告一次

while (written_bytes >= next_log_bytes && next_log_bytes <= size) {
    printf("Wiped %llu / %llu MiB\n",
           next_log_bytes / (1024 * 1024),
           size / (1024 * 1024));
    next_log_bytes += 100ULL * 1024 * 1024;
}
```

### 4. 錯誤處理
EINTR 需要重試，其他錯誤應該釋放資源後返回。

```c
ssize_t ret = write(fd, buffer, chunk);
if (ret < 0) {
    if (errno == EINTR) continue;  // 系統中斷，重試
    // 其他錯誤，清理後返回
    free(buffer);
    return -1;
}
```

## 變體與擴展

### 多段清除
需要清除三個以上範圍時，可以用陣列定義清除表：

```c
struct wipe_range {
    uint64_t offset;
    uint64_t size;
    const char *desc;
};

static const struct wipe_range wipe_table[] = {
    { 0,                  1ULL << 30, "first 1GB" },
    { 3ULL << 30,         1ULL << 30, "3GB~4GB" },
    { 10ULL << 30,        1ULL << 30, "10GB~11GB" },
};

for (int i = 0; i < ARRAY_SIZE(wipe_table); i++) {
    if (wipe_range(fd, dev_node, 
                   wipe_table[i].offset,
                   wipe_table[i].size,
                   wipe_table[i].desc) != 0) {
        return -1;
    }
}
```

### 預先刪除檔案
在 block-level 清除前，先用檔案系統操作刪除特定目錄：

```c
static int delete_directory_contents(const char *path)
{
    char cmd[256];
    snprintf(cmd, sizeof(cmd), "rm -rf %s/*", path);
    
    int ret = system(cmd);
    if (ret != 0) {
        ALOGE("Failed to delete %s/*, return code: %d", path, ret);
        return -1;
    }
    
    sync();  // 確保刪除操作寫入磁碟
    return 0;
}

// 在清除前調用
delete_directory_contents("/data/Media");
clear_partition("/dev/block/by-name/userdata");
```

**為什麼要先刪檔案再清 partition？**
- 檔案系統刪除速度快（只更新 metadata）
- 可以針對性刪除敏感資料
- Block-level 清除確保 metadata 也被破壞

## 效能考量

**清除 2GB 資料的時間估算：**
- eMMC (50 MB/s write): ~40 秒
- UFS 2.1 (200 MB/s): ~10 秒
- SSD (500 MB/s): ~4 秒

**最佳化技巧：**
- 使用較大的 chunk size (1MB~4MB) 減少 syscall 次數
- 使用 `O_DIRECT` 繞過 page cache（避免記憶體壓力）
- 清除前先 `sync()` 確保 pending writes 完成

## 測試驗證

### 驗證清除範圍
```bash
# 清除前：在目標 offset 寫入已知資料
dd if=/dev/urandom of=/dev/block/by-name/userdata bs=1M count=1 seek=0
dd if=/dev/urandom of=/dev/block/by-name/userdata bs=1M count=1 seek=1024  # 1GB
dd if=/dev/urandom of=/dev/block/by-name/userdata bs=1M count=1 seek=3072  # 3GB

# 執行清除

# 清除後：檢查
dd if=/dev/block/by-name/userdata bs=1M count=1 skip=0 | hexdump -C     # 應該全是 00
dd if=/dev/block/by-name/userdata bs=1M count=1 skip=1024 | hexdump -C  # 應該保留（非 00）
dd if=/dev/block/by-name/userdata bs=1M count=1 skip=3072 | hexdump -C  # 應該全是 00
```

### 效能測試
```bash
# 測量清除時間
time clear_partition /dev/block/by-name/userdata

# 監控 I/O
iostat -x 1
```

## 實際案例：RK3576 Open-Detect Wipe

**需求：** GPIO 觸發後清除 userdata 的前 1GB（檔案系統 metadata）和 3GB~4GB（資料區末端），保留 1GB~3GB（可能包含重要日誌或恢復資訊）。

**實作：**
1. 先刪除 `/data/Media/*`（使用者媒體檔案）
2. 寫入 misc partition marker（通知 U-Boot 進入恢復模式）
3. 清除 userdata 0~1GB（破壞 ext4 superblock）
4. 跳過 1GB~3GB
5. 清除 userdata 3GB~4GB（清除資料尾端）
6. 重啟進入 U-Boot halt
7. 使用者確認後進入 Android，格式化 userdata
8. U-Boot 偵測到檔案系統存在，清除 marker，正常啟動

**效果：**
- 檔案系統無法掛載（superblock 被破壞）
- 多數使用者資料被清除或破壞
- 保留的中間區域可用於除錯或資料恢復
- 總清除時間縮短（2GB vs 完整分區）

## 相關模式

- **Single-Pass Wipe**: 從頭到尾完整清除
- **Secure Wipe**: 多次覆寫（DoD 5220.22-M 標準）
- **Quick Format**: 只清除檔案系統 metadata
- **TRIM/DISCARD**: SSD 特有的快速清除（需硬體支援）
