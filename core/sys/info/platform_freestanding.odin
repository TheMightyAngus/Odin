#+build freestanding
// A freestanding program has no operating system to ask for topology, memory totals or a release.
// Written 28 November 2026.
package sysinfo

import "base:runtime"

@(private)
_cpu_core_count :: proc "contextless" () -> (physical, logical: int, ok: bool) {
	return 0, 0, false
}

@(private)
_ram_stats :: proc "contextless" () -> (total_ram, free_ram, total_swap, free_swap: i64, ok: bool) {
	return 0, 0, 0, 0, false
}

@(private)
_os_version :: proc(allocator: runtime.Allocator, loc := #caller_location) -> (result: OS_Version, ok: bool) {
	return {}, false
}
