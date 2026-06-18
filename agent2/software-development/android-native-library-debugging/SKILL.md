---
name: android-native-library-debugging
description: Diagnose Android APK native library loading failures (UnsatisfiedLinkError, dlopen failures, missing .so files)
triggers:
  - User reports "library not found" or UnsatisfiedLinkError on Android
  - APK crashes with native library loading errors
  - Need to analyze .so dependencies in an APK
  - Debugging dlopen failures or namespace isolation issues
platforms: [linux, wsl, macos]
tools: [terminal, read_file, write_file]
---

# Android Native Library Debugging

Systematic approach to diagnosing why an Android app can't find or load a native (.so) library at runtime.

## Quick Diagnosis Checklist

Before deep investigation, verify:

1. **Architecture mismatch** — APK contains arm64-v8a but device is armeabi-v7a (or x86)
2. **Android version** — Library compiled for API 29 but device runs API 28
3. **System service dependencies** — Library needs Binder services not present on device
4. **Namespace isolation** — Library in wrong namespace (Android 10+)

## Phase 1: Extract and Analyze APK

### 1.1 Extract APK Contents

```bash
mkdir -p /tmp/apk_analysis
cd /tmp/apk_analysis
unzip -q /path/to/app.apk
```

### 1.2 Identify Package Name

```bash
# Method 1: From strings in classes.dex
strings classes.dex | grep -E "^[Ll]com/[a-z]+/[a-zA-Z]+" | head -5

# Method 2: Look for R.java patterns
strings classes.dex | grep "R\$" | head -3
# Example output: Lcom/Igs/Miraculous/R$mipmap;
# Package is: com.Igs.Miraculous
```

### 1.3 Check Available Architectures

```bash
ls -la lib/
# Common architectures:
# - arm64-v8a (64-bit ARM, most modern devices)
# - armeabi-v7a (32-bit ARM, older devices)
# - x86 / x86_64 (emulators, some tablets)
```

**Key Point**: If APK only has arm64-v8a, it won't run on 32-bit ARM devices.

### 1.4 Find the Missing Library

```bash
find lib/ -name "lib*.so" | grep <library_name>
# Verify it exists in the APK
```

## Phase 2: Analyze Library Dependencies

### 2.1 Check ELF Dependencies

```bash
readelf -d lib/arm64-v8a/libYourLib.so | grep NEEDED
```

Example output:
```
NEEDED    Shared library: [libutils.so]
NEEDED    Shared library: [libbinder.so]
NEEDED    Shared library: [liblog.so]      # System library
NEEDED    Shared library: [libc.so]        # System library
```

### 2.2 Categorize Dependencies

```bash
# Check which dependencies are bundled vs system
for lib in libutils.so libbinder.so liblog.so libc.so libm.so libdl.so; do
  if [ -f "lib/arm64-v8a/$lib" ]; then
    echo "✓ $lib bundled"
  else
    echo "⊙ $lib (system library)"
  fi
done
```

**System libraries** (should NOT be in APK):
- libc.so, libm.so, libdl.so, liblog.so
- libandroid.so, libEGL.so, libGLESv2.so

**Vendor libraries** (may need to be bundled):
- libutils.so, libbinder.so, libcutils.so
- Custom HAL or framework libraries

### 2.3 Check Build Target

```bash
file lib/arm64-v8a/libYourLib.so
# Look for: "for Android 29" (API level)
```

### 2.4 Inspect Symbols (for service dependencies)

```bash
strings lib/arm64-v8a/libYourLib.so | grep -E "android|Service|Binder" | head -20
```

Look for patterns like:
- `android::IBNDService` — needs Binder IPC
- `vendor::` — vendor HAL dependency
- Service names — may require system permissions

## Phase 3: Logcat Analysis

### 3.1 Filter by Package Name

**DO NOT** use raw `adb logcat` — it includes all system noise.

```bash
# Best: Filter by package
adb logcat -c && adb logcat | grep -iE "com.your.package|libYourLib|UnsatisfiedLinkError"

# Better: Filter by PID (most precise)
adb shell "ps | grep com.your.package"  # Get PID
adb logcat --pid=<PID>
```

### 3.2 Key Error Patterns

| Error Pattern | Meaning | Likely Cause |
|---------------|---------|--------------|
| `library "libX.so" not found` | File missing | Wrong architecture or not extracted |
| `dlopen failed: cannot locate symbol` | Symbol missing | Dependency version mismatch |
| `not accessible for the namespace` | Namespace violation | Android 10+ isolation rules |
| `ServiceManager: service 'X' not found` | System service missing | Device lacks required service |

### 3.3 Diagnostic Script Template

```bash
#!/bin/bash
PACKAGE="com.your.package"
LIBRARY="libYourLib"

echo "=== Clearing logcat ==="
adb logcat -c

echo "=== Starting logcat monitor ==="
adb logcat | grep -iE "$PACKAGE|$LIBRARY|UnsatisfiedLinkError" > /tmp/app_errors.log &
LOGCAT_PID=$!

echo "=== Launching app ==="
adb shell am start -n "$PACKAGE/.MainActivity"

echo "=== Monitoring for 10 seconds ==="
sleep 10

echo "=== Stopping logcat ==="
kill $LOGCAT_PID

echo "=== Captured errors ==="
cat /tmp/app_errors.log
```

## Phase 4: On-Device Verification

### 4.1 Check Library Installation

```bash
# Find APK install path
adb shell "pm path com.your.package"
# Output: package:/data/app/~~hash~~/com.your.package-hash==/base.apk

# List installed libraries
adb shell "ls -la /data/app/*/com.your.package*/lib/arm64/"

# Verify specific library
adb shell "find /data/app -name 'libYourLib.so'"
```

### 4.2 Verify Device Architecture

```bash
adb shell getprop ro.product.cpu.abi
# Expected for 64-bit: arm64-v8a
# Expected for 32-bit: armeabi-v7a
```

### 4.3 Verify Android Version

```bash
adb shell getprop ro.build.version.sdk
# 29 = Android 10
# 30 = Android 11, etc.
```

### 4.4 Check System Services

```bash
# For Binder service dependencies
adb shell service list | grep -i <service_name>
```

## Common Root Causes

### Architecture Mismatch (60% of cases)
**Problem**: APK only has arm64-v8a libs, device is 32-bit ARM  
**Solution**: Build APK with multiple ABIs or use correct device

### Android Version Too Old (25% of cases)
**Problem**: Library needs API 29, device runs API 28  
**Solution**: Upgrade device or rebuild library for lower API level  
**Detection**: `file libX.so` shows "for Android N"

### Missing System Service (10% of cases)
**Problem**: Library calls Binder services not on device  
**Solution**: Device may need custom ROM/firmware or root access  
**Detection**: `strings` shows service names, `service list` doesn't

### Namespace Isolation (5% of cases)
**Problem**: Android 10+ prevents cross-namespace library access  
**Solution**: Bundle all non-NDK libraries in APK  
**Detection**: logcat shows "not accessible for the namespace"

## Pitfalls

- **Don't analyze Windows/iOS paths** — APKs are Android-specific, verify you're on the right platform first
- **Don't trust APK content alone** — Library may exist in APK but not extract due to AndroidManifest.xml `extractNativeLibs=false` on old Android
- **Don't ignore system libraries in NEEDED** — While libc.so won't be in APK, if readelf shows unusual system libs (libhardware.so, libcamera_client.so), device may lack them
- **Don't use `grep libX` on raw logcat** — You'll capture unrelated apps/services; always filter by package name or PID
- **System libraries that ARE sometimes needed**: libutils.so, libbinder.so, libcutils.so — these are technically system libs but Android doesn't guarantee their stability, so some apps bundle them

## Verification

After fixing:

```bash
# 1. Clear data
adb shell pm clear com.your.package

# 2. Reinstall
adb install -r /path/to/fixed.apk

# 3. Monitor clean launch
adb logcat -c && adb logcat --pid=$(adb shell pidof com.your.package)
```

Look for successful library load messages (no errors in logcat during startup).

## Reference Materials

- Android ABI Management: https://developer.android.com/ndk/guides/abis
- Namespace restrictions (Android 10+): https://source.android.com/docs/core/architecture/vndk
- readelf man page for dependency analysis
