#+build linux:android
package vulkan

// The Android window and buffer types come from the NDK bindings only on the Android subtarget. `core:sys/android`
// uses `core:sys/posix` and `core:c/libc`, so importing it from every Linux build would stop `-no-crt` Linux builds
// that use Vulkan. Written by hand; the generator leaves this file alone.

import android "core:sys/android"

ANativeWindow   :: android.ANativeWindow
AHardwareBuffer :: android.AHardwareBuffer
