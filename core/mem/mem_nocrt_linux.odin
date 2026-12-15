#+build linux nocrt
package mem

// Murk fork (SN03C1): a `-no-crt` Linux program has no `sysconf`. The kernel puts the page size in the auxiliary
// vector, which follows the environment on the initial stack: argv[0..argc), NULL, envp..., NULL, then (type, value)
// pairs up to AT_NULL. The no-CRT entry point keeps argv in `runtime.args__`.

import "base:runtime"

@(init, private, no_sanitize_address)
query_page_size_init :: proc "contextless" () {
	AT_NULL   :: uintptr(0)
	AT_PAGESZ :: uintptr(6)

	args, have_args := runtime.args__.([]cstring)
	if have_args && len(args) > 0 {
		#no_bounds_check words := ([^]uintptr)(&args[len(args)])
		i := 1 // words[0] is argv's terminating NULL
		for words[i] != 0 {
			i += 1
		}
		i += 1 // past envp's terminating NULL
		for words[i] != AT_NULL {
			if words[i] == AT_PAGESZ {
				PAGE_SIZE = max(PAGE_SIZE, int(words[i + 1]))
				break
			}
			i += 2
		}
	}

	// is power of two
	assert_contextless(PAGE_SIZE != 0 && (PAGE_SIZE & (PAGE_SIZE-1)) == 0)
}
