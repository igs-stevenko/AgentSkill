# Halt-and-Cleanup Pattern for Persistent Flag Systems

## Context

在實作 bootloader 層級的 halt 功能（如 open-detect wipe 後 U-Boot halt）時，如果依賴持久化的 flag 和標記（marker），必須在 halt 前清除它們，否則會導致重複 halt 或誤判。

## Problem Pattern

**錯誤實作：**
```c
// U-Boot igs_wipe_notice_should_halt()
if (vendor_flag_valid && no_filesystem && marker_valid) {
    printf("Userdata wiped, halting\n");
    return 1;  // ❌ 直接 halt，flag 和 marker 仍然存在
}
```

**症狀：**
1. GPIO 觸發 wipe → halt（正確）✓
2. 使用者重開機 → **再次 halt**（flag 和 marker 還在）✗
3. 重新燒錄系統 → **又 halt**（vendor_storage 和 userdata marker 跨刷機持久化）✗

## Root Cause

### Vendor Storage 持久化
- `vendor_storage` 是 Rockchip 獨立分區，**重刷系統不會清除**
- 舊的 vendor flag 會殘留

### Userdata Marker 持久化
- Wipe marker 寫在 userdata 分區的特定 offset（如 1GB - 4KB）
- 如果燒錄工具只覆蓋檔案系統區域，marker 可能存活
- 即使完整格式化，如果 U-Boot 在第一次開機就 halt，marker 永遠不會被清除

### 連鎖效應
1. 第一次 wipe 後 halt → flag + marker 都有效
2. 使用者重開機 → U-Boot 再次檢測到 flag + marker → 再次 halt
3. 無限循環，或需要手動清除 vendor_storage

## Solution: Halt-and-Cleanup Pattern

**正確實作：**
```c
// U-Boot igs_wipe_notice_should_halt()
if (vendor_flag_valid && no_filesystem && marker_valid) {
    printf("Userdata wiped (marker confirmed), clearing flags before halt\n");
    
    // ✅ 先清除，再 halt
    igs_wipe_notice_clear_vendor();   // 清除 vendor flag
    igs_wipe_notice_clear_marker();   // 清除 userdata marker
    
    return 1;  // 現在 halt 是安全的
}
```

**行為：**
1. GPIO 觸發 wipe → Android 寫入 marker + vendor flag → 重開機
2. U-Boot 檢測到 flag + marker → **顯示訊息**
3. **清除 flag 和 marker**
4. Halt
5. 使用者重開機 → flag 和 marker 已清除 → **正常開機** ✓
6. 重新燒錄系統 → vendor flag 已清除（上次 halt 時） → **正常開機** ✓

## Design Rationale

### Why Clear Before Halt?

**選項 A：Halt 後清除（錯誤）**
- Halt 後系統停止執行，無法清除
- 需要外部工具或手動介入

**選項 B：清除後 Halt（正確）**
- 顯示訊息給使用者看（達成 halt 的告知目的）
- 清除證據，避免下次誤判
- 下次開機自動恢復正常

### Why Not Clear on Next Boot?

如果設計成「下次開機時檢測到 flag，清除它然後繼續」：
- 無法區分「真實 wipe 的第二次開機」和「重新燒錄的第一次開機」
- Halt 訊息只會顯示一瞬間就消失（因為立即清除並繼續開機）
- 使用者可能看不到 wipe 通知

Halt-and-Cleanup 模式確保：
- ✅ 訊息持續顯示（系統停在 U-Boot，不會自動繼續）
- ✅ 使用者必須主動重開機（確認看到訊息）
- ✅ 重開機後自動恢復（flag 已清除）

## Implementation Checklist

實作此模式時，確保：

1. **清除函數的冪等性（Idempotent）**
   - 清除操作可以安全地重複執行
   - 即使 flag/marker 已不存在，清除操作不會出錯

2. **清除順序無關性**
   - 先清 vendor flag 或先清 marker 都可以
   - 任一清除失敗不會阻止另一個

3. **清除的完整性**
   - Vendor flag：寫入全 0 或無效值
   - Marker：覆寫整個 marker 結構（magic、version、signature、CRC 全部清零）

4. **記錄清除動作**
   - 清除成功後輸出 log：`printf("IGS: wipe marker cleared\n");`
   - 方便除錯和驗證

## Testing Scenarios

### 測試 1：正常 Wipe 流程
1. 觸發 GPIO → wipe userdata
2. 重開機 → **halt 並顯示訊息**（flag + marker 有效）
3. 再次重開機 → **正常進入系統**（flag + marker 已清除）

### 測試 2：重複燒錄
1. 觸發 GPIO → wipe → halt
2. 重開機 → 正常進入系統
3. **重新燒錄整個系統**
4. 開機 → **正常進入系統**（vendor flag 已在步驟 2 清除）

### 測試 3：斷電測試
1. 觸發 GPIO → wipe → halt
2. **顯示 halt 訊息時拔電源**
3. 重新上電開機 → ？

**預期行為：**
- 如果清除動作在 halt 前已完成 → 正常開機 ✓
- 如果清除動作用了非原子性寫入且被斷電中斷 → 可能需要額外的原子性保證（如 write barrier）

### 測試 4：刷機工具只覆蓋部分分區
1. 觸發 GPIO → wipe → halt → 重開機進入系統
2. 使用刷機工具**只燒錄 system.img**（不碰 userdata）
3. 開機 → **正常進入系統**（vendor flag 已清除）

## Pitfalls

### ❌ 陷阱：只清除 vendor flag，不清除 marker
- 如果 U-Boot 邏輯是「flag 有效時才檢查 marker」，單獨清 flag 似乎足夠
- **但是**：如果未來增加其他檢查路徑（如 Android 啟動時掃描 marker），殘留的 marker 會造成混淆
- **建議**：清除所有相關證據，保持狀態乾淨

### ❌ 陷阱：清除操作依賴動態記憶體分配
```c
// 危險：halt 前分配記憶體可能失敗
buf = memalign(ARCH_DMA_MINALIGN, dev_desc->blksz);
if (!buf)
    return;  // ❌ 清除失敗，直接返回
```
**改進**：使用棧上的緩衝區，或提前在初始化階段分配

### ❌ 陷阱：清除 marker 時用錯 offset
- Marker offset 必須與 Android 端寫入時的 offset **完全一致**
- 使用共享的宏定義：`#define IGS_WIPE_MARKER_OFFSET (1024ULL * 1024ULL * 1024ULL - 4096ULL)`

## Related Patterns

- **Write-Once Flag**: 寫入後無法修改，只能透過重刷或外部工具清除（更安全但不靈活）
- **Timeout-Based Auto-Clear**: Flag 包含時間戳，過期自動失效（需要 RTC 支持）
- **Multi-Stage Confirmation**: 需要多個條件同時滿足才 halt（降低誤判，但增加複雜度）

## Summary

**Halt-and-Cleanup Pattern 的核心原則：**

> 當系統因為持久化的 flag/marker 決定 halt 時，必須在 halt 前清除所有持久化證據，確保下次開機能自動恢復正常運作。

這個模式適用於所有需要「單次通知 + 自動恢復」的 bootloader 場景，不限於 RK3576 或 Android。
