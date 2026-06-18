# Vendor Storage Resize Trap

## Problem Summary

When a vendor_storage item already exists with a smaller size, subsequent writes with larger data trigger an expensive resize operation that may fail or cause long delays (10+ seconds observed).

## Root Cause

### Vendor Storage Write API Behavior

From `u-boot/arch/arm/mach-rockchip/vendor.c` line 708-747:

```c
int vendor_storage_write(u16 id, void *pbuf, u16 size) {
    // ... 
    item = vendor_info.item;
    /* If item already exist, update the item data */
    for (i = 0; i < vendor_info.hdr->item_num; i++) {
        if ((item + i)->id == id) {
            alloc_size = ((item + i)->size + VENDOR_BTYE_ALIGN) & (~VENDOR_BTYE_ALIGN);
            if (size > alloc_size) {
                // RESIZE PATH - expensive!
                // Requires: compacting all items, shifting data
                if (vendor_info.hdr->free_size < align_size)
                    return -EINVAL;
                // ... shift all subsequent items ...
                vendor_info.hdr->free_offset = offset + align_size;
                vendor_info.hdr->free_size -= align_size - alloc_size;
            } else {
                // FAST PATH - direct memcpy
                memcpy((vendor_info.data + offset), pbuf, size);
                (item + i)->size = size;
            }
            // ... persist to flash ...
        }
    }
}
```

**Key insight:** The first write to a vendor_storage ID determines its allocated size. Subsequent writes larger than the original allocation trigger resize.

### Vendor Storage Read API Behavior

From `u-boot/arch/arm/mach-rockchip/vendor.c` line 611-638:

```c
int vendor_storage_read(u16 id, void *pbuf, u16 size) {
    // ...
    for (i = 0; i < vendor_info.hdr->item_num; i++) {
        if ((item + i)->id == id) {
            /* Correct the size value */
            if (size > (item + i)->size)
                size = (item + i)->size;  // ← Clamps to allocated size!
            offset = (item + i)->offset;
            memcpy(pbuf, (vendor_info.data + offset), size);
            return size;  // ← Returns actual bytes read
        }
    }
    return -EINVAL;  // Item not found
}
```

**Return value = actual bytes read**, which will be min(requested_size, allocated_size).

## Real-World Case: IGS Wipe Notice

### Initial Implementation (Buggy)

**U-Boot clear function (original):**
```c
static void igs_wipe_notice_clear_vendor(void) {
    u8 clear = 0;
    vendor_storage_write(IGS_WIPE_NOTICE_VENDOR_ID, &clear, 1);
                                                              ^
    // Creates ID 31 with 1 byte allocation!
}
```

**Android write function:**
```c
static int write_wipe_notice_flag(void) {
    struct igs_wipe_notice notice;  // 288 bytes
    // ...
    igs_wipe_notice_prepare(&notice, IGS_WIPE_NOTICE_MESSAGE);
    ret = ioctl(fd, VENDOR_WRITE_IO, &req);  // Tries to write 288 bytes
    // ↑ Triggers resize! Observed 10-second delay in logs
}
```

**U-Boot read result:**
```
IGS: vendor_storage_read id 31 ret=1 expect=288
                                  ^
IGS: magic=0x00000000 version=0 wipe_complete=0x00000000
```
Only 1 byte read → structure is all zeros → invalid.

### Symptoms

1. Android log shows successful write + readback verification (len=288)
2. Android second write (after wipe) takes **10 seconds** (line 01:35:28.344 → 01:35:38.517)
3. U-Boot reads only **1 byte** (ret=1)
4. U-Boot sees structure as all zeros (invalid)

### Root Cause Timeline

1. **Some previous boot:** U-Boot called `igs_wipe_notice_clear_vendor()` → wrote 1 byte → vendor_storage allocated 1 byte for ID 31
2. **GPIO trigger:** Android writes 288 bytes → triggers resize operation
3. **Resize behavior:** 
   - Takes 10 seconds (abnormally slow)
   - May succeed in Android's view (readback shows 288 bytes)
   - But fails to persist correctly to flash
4. **Next boot:** U-Boot reads → gets only 1 byte (original allocation still active)

### Fixed Implementation

**U-Boot clear function (corrected):**
```c
static void igs_wipe_notice_clear_vendor(void) {
    struct igs_wipe_notice clear;
    memset(&clear, 0, sizeof(clear));  // 288 bytes
    
    vendor_storage_write(IGS_WIPE_NOTICE_VENDOR_ID, &clear, sizeof(clear));
                                                             ^^^^^^^^^^^^^^^
    // Now always 288 bytes - no resize needed
}
```

**Benefits:**
- First write (clear) allocates 288 bytes
- Subsequent writes (Android's wipe notice) are 288 bytes → fast path (direct memcpy)
- No resize, no 10-second delay
- U-Boot reads 288 bytes successfully

## Design Rule

**When using vendor_storage across Android and U-Boot:**

1. **Define a fixed-size structure** for the data
2. **All operations (write, clear, read) use sizeof(struct)**
3. **Never write partial data** (e.g., single byte) unless that's truly the permanent size
4. **First write determines allocation** - make it right the first time
5. **Avoid resize** - it's unreliable and slow

## Debugging Checklist

When vendor_storage read returns fewer bytes than expected:

1. Check the **return value** (not error code) - it tells you the allocated size
2. Look for any **clear/init code** that might have written a smaller size first
3. Check Android logs for **abnormally long write times** (resize in progress)
4. If ID exists with wrong size: **erase vendor_storage partition** and recreate with correct size

## Related Issues

- If `vendor_storage_write()` appears to succeed (returns positive) but `vendor_storage_read()` returns fewer bytes, resize likely failed
- Resize requires free space in vendor_storage; if partition is full, resize will fail even if write() doesn't report error
- Some Rockchip BSPs have vendor_storage bugs where resize doesn't persist correctly across reboots
