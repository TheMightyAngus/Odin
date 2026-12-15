#+build !linux:android
package vulkan

// Outside the Android subtarget the NDK types are opaque. See android_types.odin. Written by hand; the generator
// leaves this file alone.

ANativeWindow   :: struct {} // Opaque struct defined by the Android NDK
AHardwareBuffer :: struct {} // Opaque struct defined by the Android NDK
