---
name: rk3576-android14-development
description: RK3576 Android 14 BSP 開發專案 - 源碼結構、編譯流程、遠端開發環境
tags: [rk3576, rockchip, android14, bsp, embedded, kernel]
version: 1.0.0
---

## 觸發條件

自動載入當符合以下任一條件：
- 使用者提到 RK3576、Rockchip、bestlab_project_igs_m01p
- 詢問 Android BSP、kernel 驅動、設備樹 (device tree)
- 需要在遠端開發機上工作
- 討論 Android 14 編譯、刷機、除錯

## 遠端開發環境

### SSH 連線資訊
- **主機：** 10.2.96.103
- **使用者：** igsrd
- **金鑰：** ~/.ssh/id_rsa_sdm845
- **專案路徑：** ~/M01P/bestlab_project_igs_m01p

### 連線命令模板
```bash
# 基本連線
ssh -i ~/.ssh/id_rsa_sdm845 igsrd@10.2.96.103

# 執行單一命令
ssh -i ~/.ssh/id_rsa_sdm845 igsrd@10.2.96.103 "cd ~/bestlab_project_igs_m01p && <command>"

# 讀取遠端檔案
ssh -i ~/.ssh/id_rsa_sdm845 igsrd@10.2.96.103 "cat ~/bestlab_project_igs_m01p/<path>"

# 寫入遠端檔案（小型修改）
ssh -i ~/.ssh/id_rsa_sdm845 igsrd@10.2.96.103 "cat > ~/bestlab_project_igs_m01p/<path>" < local_file
```

## 專案目錄結構

```
bestlab_project_igs_m01p/
├── kernel/              # Linux kernel 主源碼
├── kernel-6.1/          # Linux 6.1 kernel 源碼
├── u-boot/              # Bootloader
├── device/              # 設備配置 (device tree, board config)
├── frameworks/          # Android Framework
├── system/              # Android System
├── packages/            # Android Packages
├── hardware/            # HAL 層
├── vendor/              # Vendor 專屬程式碼
├── rkbin/               # Rockchip 二進位檔案 (loader, trust)
├── RKTools/             # Rockchip 開發工具
├── RKDocs/              # Rockchip 文件
├── rkst/                # Rockchip 安全相關
├── rockdev/             # 輸出的韌體映像檔
├── out/                 # 編譯輸出目錄
├── output/              # 最終輸出
├── prebuilts/           # 預編譯工具鏈
├── toolchain/           # 交叉編譯工具鏈
├── build.sh             # 主要編譯腳本
├── IGSbuild.sh          # IGS 客製化編譯腳本
├── mkimage.sh           # 建立映像檔腳本
└── mkimage_ab.sh        # A/B partition 映像檔腳本
```

## 編譯流程

### 1. 完整編譯
```bash
cd ~/bestlab_project_igs_m01p
source build/envsetup.sh
lunch <product_name>
./IGSbuild.sh          # 或 ./build.sh
```

### 2. 單獨編譯 Kernel
```bash
cd ~/bestlab_project_igs_m01p
./build.sh kernel
# 或
cd kernel-6.1
make ARCH=arm64 rockchip_defconfig
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc)
```

### 3. 單獨編譯 U-Boot
```bash
cd ~/bestlab_project_igs_m01p
./build.sh uboot
```

### 4. 打包映像檔
```bash
./mkimage.sh           # 標準映像
./mkimage_ab.sh        # A/B partition 映像
```

### 5. 部分模組編譯
```bash
# 編譯特定 Android 模組
mmm <module_path>
# 或
cd <module_path> && mm
```

## 常見開發任務

### Property 閘控機制（Release vs Dev Build）

使用 `ro.env.version` 或其他 property 來控制功能是否啟用，常用於區分 release 和開發版本。

**實作模式：**
```c
// 在 main() 開頭檢查 property
char env_version[PROP_VALUE_MAX];
int prop_len = __system_property_get("ro.env.version", env_version);

if (prop_len == 0 || strcmp(env_version, "rel") != 0) {
    ALOGI("Feature disabled in non-release build (current: %s)", 
          prop_len > 0 ? env_version : "<empty>");
    return EXIT_SUCCESS;
}

ALOGI("ro.env.version=%s, feature enabled", env_version);
// 繼續執行 release 限定功能
```

**設定 property：**
```makefile
# device/<vendor>/<product>/device.mk 或 BoardConfig.mk
PRODUCT_PROPERTY_OVERRIDES += \
    ro.env.version=rel

# 或在 system.prop 中
ro.env.version=rel
```

**使用時機：**
- 安全敏感功能（如硬體觸發的資料清除）只在 release build 啟用
- 開發階段的除錯功能只在 eng/userdebug build 啟用
- 需要客戶確認的實驗性功能閘控

**優點：**
- 不需重新編譯，改 property 即可切換
- 測試時可快速驗證「功能關閉」情境
- 防止開發板誤觸發生產環境限定功能

### Kernel 驅動開發
1. 找到驅動位置：`kernel-6.1/drivers/` 或 `kernel/drivers/`
2. 修改驅動程式碼
3. 更新 Kconfig 和 Makefile（如果是新驅動）
4. 重新編譯：`./build.sh kernel`
5. 替換 boot.img 到設備測試

### Device Tree 修改
1. 位置：`kernel-6.1/arch/arm64/boot/dts/rockchip/`
2. 找到對應的 `.dts` 或 `.dtsi` 檔案
3. 修改硬體配置（GPIO、I2C、SPI、UART 等）
4. 重新編譯 kernel（會自動編譯 dtb）
5. 確認 `rockdev/` 下的 dtb 檔案已更新

### HAL 層開發
1. 位置：`hardware/rockchip/` 或 `vendor/rockchip/hardware/`
2. 修改對應的 HAL 實作
3. 使用 `mmm` 或 `mm` 編譯
4. 推送 `.so` 到設備：`adb push <lib> /vendor/lib64/hw/`
5. 重啟服務或重開機測試

## 重要檔案位置

### 配置檔案
- **Product 配置：** `device/rockchip/<product_name>/`
- **Kernel config：** `kernel-6.1/arch/arm64/configs/rockchip_defconfig`
- **Build 變數：** `build/envsetup.sh`, `buildspec.mk`

### 工具與腳本
- **燒錄工具：** `RKTools/` 內的 Windows/Linux 工具
- **分析工具：** `rkst/` 內的安全與效能工具
- **版本資訊：** `git_ver`, `git_ver.h`

### 輸出產物
- **System image：** `out/target/product/<product>/system.img`
- **Boot image：** `out/target/product/<product>/boot.img`
- **打包韌體：** `rockdev/` 內的 `update.img` 或分區映像

## 常見問題與解決方案

### 編譯錯誤

**問題：** U-Boot 編譯時 stdint.h 型別衝突
```
error: conflicting types for 'int64_t'
error: conflicting types for 'uint64_t'
fatal error: string.h: No such file or directory
```
**原因：** U-Boot 是 bootloader 環境，不能使用標準 C library 的標頭檔。
**解決：** U-Boot 端的程式碼必須使用 Linux kernel 風格的標頭檔：
```c
// ❌ 錯誤 - 標準 C library（會與 U-Boot 型別衝突）
#include <stdint.h>
#include <stddef.h>
#include <string.h>

// ✅ 正確 - U-Boot/Linux kernel 標頭檔
#include <linux/types.h>    // uint32_t, uint64_t, u8, u32 等
#include <linux/stddef.h>   // size_t, offsetof 等
#include <linux/string.h>   // memset, memcpy, strcmp 等
```
這個約束只適用於 `u-boot/` 目錄下的程式碼。Android Framework 端 (`frameworks/`, `system/`) 可以正常使用標準 C library。

**問題：** 找不到交叉編譯工具鏈
```bash
# 解決：確認 prebuilts 完整
ls prebuilts/gcc/linux-x86/aarch64/
# 或手動指定
export CROSS_COMPILE=<path>/aarch64-linux-android-
```

**問題：** Out of memory 編譯失敗
```bash
# 解決：降低並行度
make -j4  # 取代 -j$(nproc)
```

**問題：** Kernel 版本不匹配
- 確認使用正確的 kernel 目錄（`kernel/` vs `kernel-6.1/`）
- 檢查 device makefile 中的 `PRODUCT_KERNEL_VERSION`

### 驅動除錯

**啟用 Kernel log：**
```bash
# 透過 adb
adb shell "echo 8 > /proc/sys/kernel/printk"
adb logcat -b kernel

# 或透過 serial console
dmesg | grep <driver_name>
```

**動態載入模組：**
```bash
adb push <module>.ko /data/local/tmp/
adb shell "insmod /data/local/tmp/<module>.ko"
adb shell "lsmod | grep <module>"
```

### 燒錄與部署

**快速測試單一映像：**
```bash
# 只更新 boot
adb reboot bootloader
fastboot flash boot boot.img
fastboot reboot

# 只更新 system
adb remount
adb sync system
adb reboot
```

**完整燒錄：**
- 使用 RKDevTool (Windows) 或 upgrade_tool (Linux)
- 載入 `rockdev/update.img` 或個別分區映像

## 最佳實踐

### 程式碼修改
1. **備份原始檔：** 修改前先複製一份 `.bak`
2. **使用 git：** 確認專案有 git 追蹤，方便回溯
3. **小步驟驗證：** 每次只改一個功能，立即測試
4. **保留 log：** 編譯和執行 log 存檔，方便除錯

### 遠端開發工作流程
1. **SSH 連線讀取檔案** → 了解程式碼結構
2. **本地編輯或遠端小修改** → 根據檔案大小選擇
3. **遠端編譯** → 在開發機上執行編譯
4. **取回映像檔或透過網路部署** → 測試結果

### 效能考量
- 完整編譯可能需要 1-3 小時（視 CPU 核心數）
- 單獨 kernel 編譯約 10-30 分鐘
- 單一模組編譯通常 < 5 分鐘
- 使用 `ccache` 可大幅縮短重複編譯時間

## 陷阱與注意事項

### ⚠️ 不要做的事
- **不要直接修改 `out/` 目錄：** 下次 clean build 會被覆蓋
- **不要混用不同的 lunch target：** 可能導致不一致的編譯產物
- **不要忘記 source envsetup.sh：** 否則編譯命令無法使用
- **不要在編譯中途 Ctrl+C：** 可能導致部分產物損壞，需要 clean
- **不要假設 vendor_storage 會被清除：** 重刷系統不會清除 vendor_storage 分區（獨立分區，持久保存配置和 flag）
- **不要用註解繞過問題：** 使用者偏好完整功能性解決方案，需提供程式碼層級的修正，不接受註解掉功能的做法

### ⚠️ 遠端修改程式碼的陷阱

**sed 插入 C 字串時的引號跳脫問題**

使用 SSH + sed 遠端插入包含 `fprintf`、`ALOGE`、`ALOGI` 等函數呼叫的程式碼時，字串中的引號必須正確跳脫，否則會導致編譯錯誤。

**錯誤範例（會導致編譯失敗）：**
```bash
# ❌ 錯誤 - 字串中的引號未正確跳脫
ssh user@host 'sed -i "500a\\
\tfprintf(stderr, \"value is not \"expected\" (current: \"%s\")\\n\", var);" file.c'

# 編譯錯誤：
# error: expected ')'
# error: use of undeclared identifier 's'
```

**原因分析：**
- Bash 會先解析外層的單引號/雙引號
- sed 會再解析一次引號
- C 編譯器最後解析字串字面值
- 每一層都需要正確的跳脫層級

**正確做法：**
```bash
# ✅ 方法 1：使用四個反斜線跳脫（sed 內的字串引號）
ssh user@host 'sed -i "500a\\
\tfprintf(stderr, \\
\t\t\"value is not \\\\\"expected\\\\\" (current: \\\\\"%s\\\\\")\\\\n\", \\
\t\tvar);" file.c'

# ✅ 方法 2：先寫到本地檔案，再整個替換插入（大段程式碼時更可靠）
cat > /tmp/snippet.c << 'EOF'
	fprintf(stderr,
		"value is not \"expected\" (current: \"%s\")\n",
		var);
EOF
ssh user@host 'cat > /tmp/snippet.c' < /tmp/snippet.c
ssh user@host 'sed -i "500r /tmp/snippet.c" file.c'

# ✅ 方法 3：使用 patch 工具（最安全，適合多行修改）
# 見主技能文件的 patch 工具使用說明
```

**快速檢查：**
- 插入程式碼後立即編譯驗證語法
- 如果看到 `error: expected ')'` 或 `use of undeclared identifier`，通常是引號跳脫問題
- 可以先 SSH 進去手動 `cat` 檢查實際寫入的內容

**最佳實踐：**
- 簡單的單行程式碼：用 sed，但要仔細處理跳脫
- 複雜的多行程式碼：用本地檔案 + scp 或 heredoc
- 多處修改或重構：使用 patch 工具（最可靠）

### ⚠️ 關鍵檢查點
- **編譯前：** 確認 git 狀態乾淨或已提交重要修改
- **修改 dtb 後：** 確認 kernel 有重新編譯（時間戳檢查）
- **更新 HAL 後：** 確認 SELinux policy 允許存取
- **打包映像前：** 確認所有模組都已編譯到最新版本
- **跨層修改（Android + U-Boot）：** 如果同時修改了 Android 端（如 frameworks/native）和 U-Boot 端的相互協作功能，**必須同時重新編譯並燒錄兩者**。只燒錄其中一個會導致版本不匹配，功能無法正常運作。例如：實作 wipe marker 機制時，Android 寫入標記、U-Boot 驗證標記，兩端缺一不可。
- **vendor_storage 大小一致性：** 跨 Android 和 U-Boot 使用同一個 vendor_storage ID 時，**寫入和清除都必須使用相同的結構體大小**。第一次寫入決定分配大小，之後寫入更大的資料會觸發 resize（可能失敗）。清除時寫入 `memset(&struct, 0, sizeof(struct))` 而非 `&clear_byte, 1`。

### ⚠️ 驗證編譯結果的除錯模式

**問題情境：** 修改了程式碼、重新編譯並燒錄，但系統行為仍像舊版本。

**根因：** 可能只重新編譯/燒錄了部分模組，或者編譯產物沒有正確更新到映像檔中。

**驗證步驟：**

1. **檢查 Android 端實際執行的程式碼版本**
   ```bash
   # 觸發功能後立即抓取 log
   adb logcat -d | grep -E "關鍵字|功能名稱"
   ```
   - 查找修改後新增的 log 訊息（如 "Writing wipe notice to vendor_storage"）
   - 如果看不到新訊息，只看到舊格式的 log，表示**舊版本還在執行**

2. **檢查 U-Boot 端實際執行的程式碼版本**
   - 透過串口（UART）或開機 log 查看 U-Boot console 輸出
   - 查找修改後新增的 printf 訊息
   - 檢查 magic number、version、flag 值是否符合新版本預期

3. **確認模組重新編譯**
   ```bash
   # 檢查編譯時間戳
   ls -l out/target/product/<product>/<modified_module>
   ls -l rockdev/<image_file>
   
   # 確認模組包含在映像中
   file out/target/product/<product>/system.img
   ```

4. **確認燒錄工具行為**
   - RK 燒錄工具「全燒錄」模式通常會燒錄所有分區
   - 但如果使用「部分更新」，需手動選擇要更新的分區
   - **驗證：** 燒錄完成後第一次開機，檢查 log 確認新版本生效

**實際案例：open_detect wipe marker 功能**

修改目標：在 Android 端的 `open_detect.c` 中新增 vendor_storage 和 wipe marker 寫入邏輯。

預期的新版本 log：
```
OPEN_DETECT: switch opened (edge, GPIO152 stable HIGH)
OPEN_DETECT: Starting userdata wipe sequence
OPEN_DETECT: Writing wipe notice to vendor_storage id 31 (size 288)
OPEN_DETECT: vendor_storage readback ok (len=288)
OPEN_DETECT: Wipe notice written to vendor_storage
...
OPEN_DETECT: Wipe marker written at offset 1073737728
OPEN_DETECT: Userdata wipe sequence done
```

實際看到的舊版本 log（表示新程式碼未生效）：
```
OPEN_DETECT: switch opened (edge, GPIO152 stable HIGH)
OPEN_DETECT: wiped 100 MiB / 1024 MiB
OPEN_DETECT: wiped 200 MiB / 1024 MiB
...
OPEN_DETECT: wipe complete (1024 MiB)
OPEN_DETECT: requesting system reboot now
```

**判斷依據：**
- ❌ 看不到 "Writing wipe notice to vendor_storage" → 新程式碼未執行
- ❌ 只看到舊的進度格式 "wiped X MiB / Y MiB" → 舊版 binary 還在運作
- ❌ 看不到 "Wipe marker written" → marker 寫入邏輯不存在

**根因：** 雖然聲稱「全燒錄」，但實際上：
- 可能只重新編譯了 U-Boot
- 或編譯了 Android 但打包時未包含更新的模組
- 或燒錄工具實際上跳過了某些分區

**常見陷阱：**
- ✅ 修改 `frameworks/native/services/igs/open-detect/open_detect.c`
- ❌ 只重新編譯 U-Boot → Android 端還是舊版
- ❌ 編譯了 Android 但用舊的 system.img 燒錄
- ❌ 燒錄時未勾選 system 分區
- ❌ 信任「全燒錄」聲明而不驗證 log → 浪費多輪測試時間

**最佳實踐：**
- 修改程式碼時，在關鍵位置加入**獨特的 log 訊息**（包含版本號或時間戳）
- 燒錄後第一次測試時，**先檢查 log 確認版本正確**再進行功能測試
- 跨層修改時，建立清單確認每個層級都已重新編譯：`[ ] Android frameworks [ ] U-Boot [ ] Kernel`

## 進階主題

### Vendor Storage 持久化問題與解決方案
重刷系統不會清除 vendor_storage 分區,可能導致舊 flag 殘留並產生誤判。在 RK3576 上,vendor_storage 的持久化機制完全不可靠,即使避免 resize 陷阱,資料仍可能讀取全零。

**✅ 推薦方案：使用 misc 分區存放 bootloader-Android 通訊標記**
- **references/misc-partition-marker-solution.md** - 完整的 misc 分區 marker 實作指南：如何在 misc 分區 offset 4096 寫入持久化標記，實現「刷機時自動清除、GPIO 觸發後保留、持久化 halt 直到系統恢復」的完整流程。包含 Android 和 U-Boot 端完整程式碼範例、多種情境流程圖、以及與失敗方案（vendor_storage、userdata marker）的對比分析。

**其他參考文件（歷史方案與陷阱）：**
- **references/vendor-storage-persistence.md** - Persistent Flag + Physical Evidence 雙重驗證模式
- **references/halt-and-cleanup-pattern.md** - Halt-and-Cleanup 設計模式:如何在 bootloader halt 前清除持久化 flag 和 marker,避免重複 halt 或跨刷機誤判
- **references/vendor-storage-resize-trap.md** - Vendor Storage Resize 陷阱:第一次寫入決定分配大小,後續寫入更大資料會觸發昂貴且不可靠的 resize 操作。跨 Android/U-Boot 使用時必須保持結構體大小一致。
- **references/marker-only-persistent-halt.md** - Marker-Only Persistent Halt Pattern:完全放棄 vendor_storage,只使用 userdata marker + 檔案系統偵測實現「觸發後每次開機都 halt 直到系統恢復」。適用於 vendor_storage 不可靠的平台（但 userdata marker 在刷機時不會被清除，導致誤判，已被 misc 分區方案取代）。
- **references/two-range-partition-wipe.md** - Two-Range Partition Wipe Pattern:清除 block device 的多個不連續範圍（如 0~1GB + 3GB~4GB），中間保留資料。包含完整實作、lseek64 使用、邊界檢查、進度回報、預先刪除檔案等技巧。

## 相關技能

- `github-pr-workflow` - 若需要提交程式碼審查
- `systematic-debugging` - 遇到複雜 bug 時的除錯流程
- `terminal` - SSH 遠端操作的基礎

## 參考資源

- Rockchip 官方文件：`RKDocs/` 目錄
- Android 官方文件：https://source.android.com/
- Linux Kernel 文件：https://www.kernel.org/doc/
