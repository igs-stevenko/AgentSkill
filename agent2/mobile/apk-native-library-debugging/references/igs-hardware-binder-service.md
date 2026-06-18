# IGS Gaming Hardware - IBNDService Case

## Context

IGS (International Games System) 遊戲機硬體專用 APK 執行時遇到 `dlopen failed: library "wd2_client" not found`，但檔案確實存在於 `/data/app/.../lib/arm64/libwd2_client.so`。

## Symptoms

```
Failed to load native plugin: Unable to load library '/data/app/.../lib/arm64/libwd2_client.so'
DllNotFoundException: Unable to load DLL 'wd2_client'. 
Tried the load the following dynamic libraries: 
Unable to load dynamic library 'wd2_client' because of 
'dlopen failed: library "wd2_client" not found'
```

特徵:
- Unity IL2CPP 應用程式
- 檔案存在且所有 `.so` 依賴都打包進 APK
- 錯誤訊息誤導性強 ("library not found")

## Root Cause

`libwd2_client.so` 依賴 Android Binder IPC 系統服務 **`IBNDService`**,該服務僅存在於 IGS 客製化的 Android 系統映像中。

### Evidence from strings analysis

```bash
$ strings libwd2_client.so | grep -i service
_ZN7android11IBNDService11asInterfaceE...
_ZN7android21defaultServiceManagerEv
_ZN7android12BpBNDService9getClientEv
```

Key symbols:
- `android::defaultServiceManager()` - 取得 ServiceManager
- `android::IBNDService` - 自訂 Binder interface
- `android::BpBNDService` - Binder proxy (client side)
- `BpBNDClient::setCommand()`, `setRotation()`, `GetSysRotation()` - 硬體控制方法

### Dependencies present in APK

```
libwd2_client.so
├─ libutils.so ✓
├─ libbinder.so ✓
│  ├─ libbase.so ✓
│  ├─ libbinderthreadstate.so ✓
│  └─ libcutils.so ✓
│     └─ libprocessgroup.so ✓
│        └─ libcgrouprc.so ✓
└─ libc++.so ✓
```

所有依賴都存在,但 `dlopen()` 仍然失敗,因為 library 載入後立即嘗試連接 `IBNDService`。

## Diagnostic Commands

```bash
# 列出設備上的系統服務
adb shell service list | grep -i bnd
# 結果: 空 (標準 Android 沒有 IBNDService)

# 檢查設備製造商
adb shell getprop ro.product.manufacturer
# 預期: "IGS" 或相關 OEM

# 檢查是否有 BND daemon
adb shell ls /system/bin/*bnd* /vendor/bin/*bnd*
# 預期: IGS 硬體上會有對應的 daemon
```

## Related Hardware Libraries

該 APK 包含 40+ IGS 硬體驅動庫:
```
libigslib_acceptor.so      (投幣機)
libigslib_dispenser.so     (出幣機)
libigslib_motor.so         (馬達控制)
libigslib_receipt_printer.so (收據印表機)
libigslib_touch.so         (觸控螢幕)
libigslib_lamp.so          (燈光)
libigslib_button.so        (按鈕)
...
```

這些都是街機/遊戲機專用硬體,不會存在於標準 Android 設備。

## Solutions

### For Deployment
APK 只能在 IGS 專用硬體上執行,需要:
- IGS 客製化 Android 系統映像
- `IBNDService` 預載於 `/system/bin/` 或 `/vendor/bin/`
- 對應的硬體驅動和 HAL

### For Development
若要在標準設備上開發測試:

1. **條件編譯** - 在 Unity 中偵測硬體並跳過載入
```csharp
#if UNITY_EDITOR || !IGS_HARDWARE
    // Skip loading libwd2_client.so
#endif
```

2. **Stub service** - 建立假的 IBNDService 回應 (需要 root)

3. **修改 native code** - 讓服務查找失敗時 gracefully degrade
```cpp
sp<IBinder> binder = defaultServiceManager()->getService(String16("bnd"));
if (binder == nullptr) {
    ALOGW("IBNDService not available, running in emulation mode");
    return;  // 不要讓 dlopen 失敗
}
```

## Lessons

1. **"library not found" 不一定是檔案缺失** - 也可能是初始化失敗
2. **檢查 `strings` 輸出的服務名稱** - `I<Name>Service` pattern 是 Binder interface
3. **硬體廠商庫通常綁定特定系統映像** - 不是通用 Android APK
4. **打包系統庫 (libbinder, libutils) 是紅旗** - 表示需要特殊系統環境
