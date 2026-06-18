# Marker-Only Persistent Halt Pattern

**Problem Context**: RK3576 vendor_storage 持久化機制完全不可靠，即使避免了 resize 陷阱（使用正確的 ID、正確的大小），資料仍然讀取全零。

**Discovery**: 2025-06-12 session - 即使切換到全新的 vendor_storage ID 30（避免 resize），Android 寫入成功、U-Boot 讀取成功（ret=288），但所有欄位都是 0x00000000。10 秒的寫入延遲表示仍觸發了某種內部操作，但資料沒有正確持久化。

## 解決方案：完全放棄 vendor_storage

### 核心設計

**只使用 userdata marker + 檔案系統偵測**，完全避開 vendor_storage。

### Android 端流程

```c
// GPIO 觸發時：
1. 開啟 userdata device
2. 寫入 marker 到 offset 0 (48 bytes)
3. Seek 到 offset 4096
4. 清除從 4KB 到 1GB (marker 在清除範圍外，不會被刪除)
5. sync()
6. reboot
```

**關鍵點**：
- Marker 寫在 **offset 0**，燒錄工具會清除它（解決重新燒錄問題）
- Wipe 從 **offset 4096** 開始，保留前 4KB 給 marker
- **完全不使用 vendor_storage**，沒有任何 vendor_storage_write 呼叫
- Marker 結構：48 bytes (magic + version + signature + crc32)

### U-Boot 端邏輯

```c
int igs_wipe_notice_should_halt(struct igs_wipe_notice *notice)
{
    if (userdata_partition_has_filesystem()) {
        printf("IGS: userdata has filesystem, clearing marker and booting normally\n");
        igs_wipe_notice_clear_marker();
        return 0;  // 正常開機
    }

    if (userdata_partition_has_wipe_marker()) {
        printf("IGS: userdata wiped (marker present), halting\n");
        return 1;  // halt，但不清除 marker！
    }

    printf("IGS: no filesystem and no marker (fresh flash), booting normally\n");
    return 0;  // 剛燒錄，正常開機
}
```

**關鍵點**：
- **Halt 時不清除 marker** - 這是與之前 halt-and-cleanup pattern 的根本差異
- Marker 只在偵測到檔案系統時才清除
- 這樣可以滿足「觸發後每次開機都 halt，直到 Android 成功格式化 userdata」的需求

## 三種開機情境

### 情境 1：剛燒錄完整個系統
- Userdata：無檔案系統
- Marker：不存在
- **U-Boot 行為**：正常開機（第三個條件）
- **結果**：✅ 滿足「剛燒錄不會 halt」

### 情境 2：GPIO 觸發後第一次重開機
- Userdata：已清除 4KB~1GB，無檔案系統
- Marker：存在於 offset 0
- **U-Boot 行為**：halt（第二個條件，不清除 marker）
- **結果**：✅ 滿足「觸發後會 halt」

### 情境 3：Halt 後再次重開機（使用者手動重啟或按電源鍵）
- Userdata：仍然無檔案系統
- Marker：仍然存在於 offset 0（因為 halt 時沒清除）
- **U-Boot 行為**：再次 halt
- **結果**：✅ 滿足「觸發後的每次開機都要 halt」

### 情境 4：Android 成功啟動並格式化 userdata
- Userdata：已建立檔案系統（ext4/f2fs）
- Marker：存在於 offset 0（格式化只處理檔案系統區域，不會覆蓋最開頭的 marker）
- **U-Boot 行為**：偵測到檔案系統 → 清除 marker → 正常開機（第一個條件）
- **結果**：系統恢復正常運作，下次開機不會再 halt

## 為什麼這個設計有效

### 1. 避開 vendor_storage 的不可靠性
- Rockchip vendor_storage 在 RK3576 上有嚴重的持久化問題
- 即使避免 resize，資料仍可能全零
- 可能的根因：多個備份副本的同步問題、寫入快取未正確刷新、或韌體層的 bug

### 2. Marker 位置選擇（關鍵設計決策）

**問題發現（2025-06-12）：Marker 位置與重新燒錄的衝突**

初版設計將 marker 放在 `1GB + 4KB`，wipe 範圍是 `0 ~ 1GB`，理論上 marker 在清除範圍外不會被刪除。但這導致嚴重問題：

❌ **失敗的設計：Marker at 1GB + 4KB**
```
流程：
1. GPIO 觸發 → 寫入 marker 到 1GB+4KB → 清除 0~1GB → 重開機 → U-Boot halt ✓
2. 使用者重新燒錄整個系統（boot.img + system.img + vendor.img + u-boot）
3. 燒錄工具清除 userdata 的前幾 MB，但不會清除 1GB 以後的區域
4. 舊的 marker 還在 1GB+4KB → U-Boot 看到 marker → 誤判為真正的 wipe → halt ❌
```

**實際測試結果：**
```
IGS: userdata wipe marker valid (magic=0x49475357 ver=1)
IGS: userdata wiped (marker present), halting
```
剛燒錄完整個系統就 halt，無法正常開機。

✅ **正確的設計：Marker at Offset 0**

解決方案：將 marker 移到 userdata 最開頭（offset 0），調整 wipe 範圍為 `4KB ~ 1GB`。

```
Android 端流程：
1. Open userdata device
2. Write marker at offset 0 (48 bytes)
3. Seek to offset 4096
4. Wipe from 4KB to 1GB (不會覆蓋 marker)
5. Sync and reboot

U-Boot 端流程：
1. Read marker at offset 0
2. If has filesystem → clear marker → boot
3. If has marker → halt (keep marker)
4. If neither → boot (fresh flash)
```

**為什麼這樣解決問題：**
- ✅ 燒錄工具會清除 userdata 的開頭區域（包括 offset 0）
- ✅ GPIO 觸發的 wipe 從 4KB 開始，不會覆蓋 offset 0 的 marker
- ✅ 重新燒錄後 marker 被清除 → U-Boot 正常開機
- ✅ GPIO 觸發後 marker 保留 → U-Boot 持續 halt 直到系統恢復

**設計考量：**
- Marker 在最開頭，燒錄工具一定會清除
- Wipe 保留前 4KB（足夠放 48 bytes marker + 對齊空間）
- Wipe 範圍 `(1GB - 4KB)` 仍然足夠清除所有關鍵資料

### 3. 檔案系統作為「系統已恢復」的信號
- 只有 Android 成功啟動並完成 userdata 格式化，檔案系統才會存在
- 檔案系統偵測是可靠的（U-Boot 使用標準的 filesystem probe）
- 這是比 vendor_storage 更可靠的狀態指標

### 4. Persistent Halt 直到恢復
- 傳統的 halt-and-cleanup pattern 在 halt 前清除 flag，下次就不會 halt
- 這個設計刻意保留 marker，直到確認系統恢復
- 避免「halt 一次後就不管了」的風險

## 實作要點

### Android 端程式碼修改

**檔案：** `frameworks/native/services/igs/open-detect/igs_wipe_notice.h`
```c
// Marker 位置：offset 0（userdata 最開頭）
#define IGS_WIPE_MARKER_OFFSET 0ULL
```

**檔案：** `frameworks/native/services/igs/open-detect/open_detect.c`

關鍵修改：
1. 移除所有 `write_wipe_notice_flag()` 呼叫（vendor_storage 操作）
2. Marker 寫入移到清除迴圈**之前**（在 `clear_partition()` 函數內）
3. **調整 wipe 範圍**：從 `0 ~ 1GB` 改為 `4KB ~ 1GB`
4. **調整 wipe 大小計算**：從 `WIPE_MAX_BYTES` 改為 `WIPE_MAX_BYTES - 4096ULL`

```c
// 在 clear_partition() 函數中：

// 1. 開啟 userdata device
fd = open(dev_node, O_WRONLY);

// 2. 先寫入 marker 到 offset 0
struct igs_wipe_marker marker;
off_t marker_pos = (off_t)IGS_WIPE_MARKER_OFFSET;  // 0
igs_wipe_marker_prepare(&marker);
lseek(fd, marker_pos, SEEK_SET);
write(fd, &marker, sizeof(marker));

// 3. Seek 到 offset 4096，開始清除
lseek(fd, 4096, SEEK_SET);

// 4. 調整 wipe 大小為 1GB - 4KB
wipe_size = part_size < (WIPE_MAX_BYTES - 4096ULL) ? part_size : (WIPE_MAX_BYTES - 4096ULL);

// 5. 執行清除（從 4KB 開始寫入零）
while (written_bytes < wipe_size) {
    // ... 清除迴圈
}
```

**為什麼先寫 marker？**
- 如果清除過程中斷（當機、斷電），marker 已經存在，下次開機會 halt（安全）
- 如果先清除再寫 marker，中斷時 marker 不存在，下次開機不會 halt（危險）
- 故意選擇「寧可誤 halt 也不要漏掉」的策略

### U-Boot 端程式碼修改

**檔案：** `u-boot/include/igs_wipe_notice.h`
```c
// Marker 位置必須與 Android 端一致
#define IGS_WIPE_MARKER_OFFSET 0ULL
```

**檔案：** `u-boot/arch/arm/mach-rockchip/igs_wipe_notice.c`

關鍵修改：
1. 完全重寫 `igs_wipe_notice_should_halt()` 函數
2. 移除所有 vendor_storage_read 操作
3. 邏輯簡化為：filesystem check → marker check → default (fresh flash)
4. **Halt 分支不呼叫 `igs_wipe_notice_clear_marker()`**

**函數簽名保持不變**：
- 雖然不再使用 vendor_storage，但 `struct igs_wipe_notice *notice` 參數保留
- 為了保持 API 相容性，不影響其他呼叫者

## 除錯驗證

### Android 端 log（GPIO 觸發時）
```
OPEN_DETECT: Starting userdata wipe sequence
Wipe marker written at offset 0    ← offset 0（userdata 最開頭）
Wiping /dev/block/by-name/userdata: 100 MiB / 1024 MiB
...
Wiping /dev/block/by-name/userdata: 1000 MiB / 1024 MiB
Wipe complete: /dev/block/by-name/userdata (1073737728 bytes)    ← 1GB - 4KB
Userdata wipe sequence done
OPEN_DETECT: requesting system reboot
```

**驗證點**：
- ✅ Marker offset = 0
- ✅ Wipe size = 1073737728 (1GB - 4KB)
- ✅ 沒有任何 "vendor_storage" 訊息
- ✅ Marker 寫入在清除訊息之前

### U-Boot log（觸發後第一次開機）
```
IGS: checking wipe notice
IGS: userdata wiped (marker present), halting
[顯示 halt 訊息到螢幕]
```

**驗證點**：
- ✅ 沒有 vendor_storage_read 訊息
- ✅ 直接判斷 marker present → halt
- ✅ 沒有 "clearing marker" 訊息

### U-Boot log（Halt 後再次重開機）
```
IGS: checking wipe notice
IGS: userdata wiped (marker present), halting
[再次顯示 halt 訊息]
```

**驗證點**：
- ✅ Marker 仍然存在（沒有被清除）
- ✅ 再次 halt（persistent halt）

### U-Boot log（Android 格式化 userdata 後）
```
IGS: checking wipe notice
IGS: userdata has filesystem, clearing marker and booting normally
[正常開機流程]
```

**驗證點**：
- ✅ 偵測到檔案系統
- ✅ 清除 marker
- ✅ 正常開機

## 陷阱與注意事項

### ⚠️ Marker 位置必須一致
- Android 和 U-Boot 的 `IGS_WIPE_MARKER_OFFSET` 必須完全相同
- 建議使用共享的 header 檔案，或編譯後驗證兩邊的值

### ⚠️ 清除範圍與 marker 位置的關係
- Marker 必須在清除範圍**之外**
- 目前設計：marker at offset 0, wipe range 4KB ~ 1GB
- 如果改變清除起始位置或大小，必須確保 marker 不在清除範圍內
- 如果改變清除大小（目前是 1GB - 4KB），需評估是否影響 marker 安全性

### ⚠️ 重新燒錄時 marker 的行為
- **設計關鍵**：Marker 在 offset 0，燒錄工具會清除它
- 這是刻意的設計選擇，確保「剛燒錄不會 halt」的需求
- 如果 marker 放在分區尾部（如之前的 1GB+4KB），燒錄工具不會清除，會導致誤判

### ⚠️ 跨層修改必須一起燒錄
- Android (`frameworks/native`) 和 U-Boot 必須一起重新編譯和燒錄
- 只燒錄其中一個會導致邏輯不匹配（例如：Android 寫 marker，但 U-Boot 還在檢查 vendor_storage）

### ⚠️ 檔案系統偵測的可靠性
- U-Boot 的 filesystem probe 是可靠的，但只支援常見的檔案系統（ext4, f2fs）
- 如果 Android 改用不常見的檔案系統，需要確認 U-Boot 能正確偵測

### ⚠️ Marker 不會被檔案系統覆蓋
- ext4/f2fs 格式化不會清除整個分區，只處理檔案系統區域
- Marker 位於 offset 0（48 bytes），通常不在檔案系統的資料區
- 檔案系統會保留開頭的一些空間作為 superblock、metadata 等
- 但如果使用非標準的格式化參數，可能需要驗證 marker 是否被保留
- **實際測試驗證**：格式化後檢查 U-Boot 能否正確清除 marker（證明能讀取到）

## 與其他 Pattern 的比較

### vs. Halt-and-Cleanup Pattern (references/halt-and-cleanup-pattern.md)
- **舊模式**：Halt 前清除 flag 和 marker，下次開機正常
- **新模式**：Halt 時保留 marker，直到系統恢復才清除
- **適用情境差異**：
  - Halt-and-Cleanup：適合「通知使用者後就完成任務」的場景
  - Marker-Only Persistent：適合「必須確保系統完全恢復才能繼續」的場景

### vs. Persistent Flag + Physical Evidence (references/vendor-storage-persistence.md)
- **舊模式**：依賴 vendor_storage 作為 persistent flag
- **新模式**：完全放棄 vendor_storage，只用 userdata marker
- **可靠性**：Marker-Only 更可靠，因為避開了 vendor_storage 的 bug

## 何時使用這個 Pattern

✅ **適合使用**：
- Bootloader 需要持續 halt 直到系統完全恢復
- vendor_storage 不可靠或不可用
- 有明確的「系統已恢復」信號（如檔案系統）
- 清除操作有固定範圍（可以在範圍外放置 marker）

❌ **不適合使用**：
- 需要「通知一次後就放行」的場景（用 halt-and-cleanup）
- 無法保證 marker 位置不被覆蓋
- Bootloader 無法可靠地偵測「系統已恢復」狀態

## 相關參考

- `references/vendor-storage-persistence.md` - 原始問題：vendor_storage 跨刷機持久化
- `references/halt-and-cleanup-pattern.md` - 傳統的 halt 前清除 flag 模式
- `references/vendor-storage-resize-trap.md` - vendor_storage resize 陷阱（本方案完全避開）
