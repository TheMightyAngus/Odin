#+build linux nocrt
#+private
package dynlib

// Murk fork (SN03C1): a `-no-crt` Linux program is static and has no dynamic loader (`dlopen` is libc's), so a
// library never loads; `last_error` says why.

import "base:runtime"

_LIBRARY_FILE_EXTENSION :: "so"

_load_library :: proc(path: string, global_symbols: bool, allocator: runtime.Allocator) -> (Library, bool) {
	return nil, false
}

_unload_library :: proc(library: Library) -> bool {
	return false
}

_symbol_address :: proc(library: Library, symbol: string, allocator: runtime.Allocator) -> (ptr: rawptr, found: bool) {
	return nil, false
}

_last_error :: proc() -> string {
	return "dynamic libraries cannot be loaded by a -no-crt program"
}
