#+build freestanding
#+build arm32
// A freestanding Arm program, including every Cortex-M target, has no operating system to ask
// which instruction set extensions its core has. The feature set is fixed by the target's CPU
// and features at compile time, so report none.
// Written 17 December 2026.
package sysinfo

@(private)
_cpu_features :: proc "contextless" () -> (features: CPU_Features) {
	return {}
}
