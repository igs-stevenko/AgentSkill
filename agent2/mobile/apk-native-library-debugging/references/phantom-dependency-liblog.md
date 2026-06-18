# Phantom Dependency Case: libwd2_client.so + liblog.so

## Symptoms

```
Failed to load native plugin: Unable to load library '/data/app/.../lib/arm64/libwd2_client.so'
DllNotFoundException: Unable to load DLL 'wd2_client'
dlopen failed: library "wd2_client" not found
```

- File exists on device at declared path
- All NEEDED dependencies exist in APK
- All undefined symbols resolve correctly
- Unity IL2CPP P/Invoke call fails

## Root Cause

`libwd2_client.so` declared `liblog.so` in NEEDED but used **zero** symbols from it:

```bash
# Declared dependency
$ readelf -d libwd2_client.so | grep NEEDED
  NEEDED: [libutils.so]
  NEEDED: [libbinder.so]
  NEEDED: [liblog.so]      # ← phantom
  NEEDED: [libc++.so]

# Actual symbol usage
$ readelf -W -s libwd2_client.so | grep UND | grep "__android_log"
(no results)
```

Meanwhile, other bundled system libraries (`libbinder.so`, `libutils.so`, `libcutils.so`, `libbase.so`) **did** use `liblog.so` symbols and expected specific versions (`LIBLOG`, `LIBLOG_M`).

When dlopen tried to load the dependency chain:
1. Load `libwd2_client.so` → needs `libbinder.so`
2. Load `libbinder.so` (bundled, Android 29) → needs `liblog.so` with `LIBLOG`/`LIBLOG_M`
3. Load system `liblog.so` → version mismatch or namespace conflict
4. dlopen fails with generic "library not found"

## Detection Pattern

```bash
# 1. Verify all dependencies exist
find lib/arm64-v8a -name "*.so" | sort

# 2. Check dependency tree (all present)
readelf -d lib/arm64-v8a/libwd2_client.so | grep NEEDED

# 3. Check symbol resolution (all resolve)
for sym in $(readelf -W -s libwd2_client.so | grep "UND" | awk '{print $8}'); do
  # search in libutils.so, libbinder.so, etc.
done

# 4. **Key check**: Does libwd2_client.so actually USE liblog.so?
readelf -W -s lib/arm64-v8a/libwd2_client.so | grep "UND" | grep "__android_log"
# → Empty result = phantom dependency
```

## Fix

```bash
sudo apt-get install patchelf
patchelf --remove-needed liblog.so lib/arm64-v8a/libwd2_client.so
readelf -d lib/arm64-v8a/libwd2_client.so | grep NEEDED  # verify removed

# Repackage APK with modified .so
```

## Why This Happens

- Build system linked with `-llog` flag but code doesn't call `__android_log_*`
- CMake/NDK build transitively added liblog.so through another library
- Copy-paste from template that had logging enabled

## Related Issues

When an APK bundles Android system libraries (`libbinder.so`, `libutils.so` compiled for Android 29) alongside app code, phantom dependencies can trigger version conflicts with the device's actual system libraries even when the device is the "correct" hardware and Android version, because:

- System libraries expect exact symbol versions
- Linker namespace restrictions (Android 7+) block mixing bundled + system versions
- The error message "library not found" is misleading — the library exists, but dlopen fails during dependency resolution
