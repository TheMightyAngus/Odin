#+build linux nocrt
package runtime

import "base:intrinsics"

// Murk fork (SN03C1): thread-local storage for `-no-crt` Linux amd64 programs, which have no C library to set it up.
//
// The program's TLS template is its PT_TLS segment. amd64 uses TLS variant II: a thread's block ends where its thread
// pointer (the FS base) points, at an offset of -align_up(p_memsz, p_align), and the thread pointer addresses a
// control block whose first word points to itself. The linker turns the program's thread-local accesses into
// FS-relative ones (local exec), so nothing more is needed at run time.
//
// `_start` (entry_unix_no_crt_amd64.asm) calls `_odin_nocrt_tls_setup` once relocations are applied and before any
// Odin code runs: it records the template and gives the main thread its block, unless a dynamic loader has already
// set the FS base. core:thread gives each new thread its block with `nocrt_tls_thread_block` and CLONE_SETTLS.
// A program built with `-no-thread-local` has no PT_TLS and nothing is done.

// Bytes above the thread pointer: the self pointer, and room for fixed FS offsets that compilers use (the stack
// protector's canary at FS:0x28).
NOCRT_TLS_TCB_SIZE :: 256

Nocrt_Tls_Template :: struct {
	image:      uintptr, // the initialised part, p_filesz bytes, at its run-time address
	file_size:  uint,
	block_size: uint,    // p_memsz rounded up to align
	align:      uint,    // at least 16
	present:    bool,
}

// Set once by `_odin_nocrt_tls_setup`, before any thread exists; read-only afterwards.
nocrt_tls_template: Nocrt_Tls_Template

// The bytes a thread needs below and above its thread pointer, plus slack to align it.
nocrt_tls_area_size :: proc "contextless" () -> uint {
	if !nocrt_tls_template.present {
		return 0
	}
	return nocrt_tls_template.block_size + NOCRT_TLS_TCB_SIZE + nocrt_tls_template.align
}

// Lays out a thread's TLS in the zeroed memory [area_low, area_high): the control block below area_high, the TLS block
// below it. Returns the thread pointer for CLONE_SETTLS, or 0 when the program has no thread-local storage.
// The block's start is at least area_high - nocrt_tls_area_size().
@(no_instrumentation)
nocrt_tls_thread_block :: proc "contextless" (area_high: uintptr) -> uintptr {
	t := &nocrt_tls_template
	if !t.present {
		return 0
	}
	tp := (area_high - NOCRT_TLS_TCB_SIZE) & ~uintptr(t.align - 1)
	block := tp - uintptr(t.block_size)
	if t.file_size > 0 {
		intrinsics.mem_copy_non_overlapping(rawptr(block), rawptr(t.image), t.file_size)
	}
	(^uintptr)(tp)^ = tp
	return tp
}

when ODIN_ARCH == .amd64 {
	@(private="file") NOCRT_AT_NULL    :: 0
	@(private="file") NOCRT_AT_PHDR    :: 3
	@(private="file") NOCRT_AT_PHNUM   :: 5
	@(private="file") NOCRT_AT_PAGESZ  :: 6
	@(private="file") NOCRT_PT_LOAD    :: 1
	@(private="file") NOCRT_PT_PHDR    :: 6
	@(private="file") NOCRT_PT_TLS     :: 7
	@(private="file") NOCRT_SYS_mmap   :: 9
	@(private="file") NOCRT_SYS_arch_prctl :: 158
	@(private="file") NOCRT_ARCH_SET_FS :: 0x1002
	@(private="file") NOCRT_ARCH_GET_FS :: 0x1003

	@(private="file")
	Nocrt_Elf64_Phdr :: struct {
		p_type:   u32,
		p_flags:  u32,
		p_offset: u64,
		p_vaddr:  u64,
		p_paddr:  u64,
		p_filesz: u64,
		p_memsz:  u64,
		p_align:  u64,
	}

	// The ELF header fields this file reads.
	@(private="file")
	Nocrt_Elf64_Ehdr_Start :: struct {
		e_ident: [16]u8,
		e_type, e_machine: u16,
		e_version: u32,
		e_entry, e_phoff: u64,
	}

	// stack points at argc on the initial process stack, as the kernel left it.
	@(export, link_name="_odin_nocrt_tls_setup", require, no_instrumentation)
	_odin_nocrt_tls_setup :: proc "c" (stack: [^]uintptr) {
		#no_bounds_check {
			argc := stack[0]
			envp := stack[1 + argc + 1:]
			i := 0
			for envp[i] != 0 {
				i += 1
			}
			auxv := envp[i + 1:]

			phdr_addr, phnum, page_size: uintptr = 0, 0, 4096
			for j := 0; auxv[j] != NOCRT_AT_NULL; j += 2 {
				switch auxv[j] {
				case NOCRT_AT_PHDR:   phdr_addr = auxv[j + 1]
				case NOCRT_AT_PHNUM:  phnum     = auxv[j + 1]
				case NOCRT_AT_PAGESZ: page_size = auxv[j + 1]
				}
			}
			if phdr_addr == 0 {
				return
			}
			phdrs := ([^]Nocrt_Elf64_Phdr)(phdr_addr)

			// The load bias: from PT_PHDR when there is one; otherwise (a static PIE) from the ELF header that the
			// offset-zero PT_LOAD maps, in the page that holds the program headers.
			tls: ^Nocrt_Elf64_Phdr
			bias: uintptr
			bias_known := false
			for k in 0..<int(phnum) {
				ph := &phdrs[k]
				switch ph.p_type {
				case NOCRT_PT_TLS:
					tls = ph
				case NOCRT_PT_PHDR:
					bias = phdr_addr - uintptr(ph.p_vaddr)
					bias_known = true
				}
			}
			if tls == nil || tls.p_memsz == 0 {
				return
			}
			if !bias_known {
				for k in 0..<int(phnum) {
					ph := &phdrs[k]
					if ph.p_type == NOCRT_PT_LOAD && ph.p_offset == 0 {
						ehdr_addr := phdr_addr & ~(page_size - 1)
						ehdr := (^Nocrt_Elf64_Ehdr_Start)(ehdr_addr)
						if ehdr.e_ident[0] == 0x7f && ehdr.e_ident[1] == 'E' && ehdr.e_ident[2] == 'L' && ehdr.e_ident[3] == 'F' &&
						   ehdr_addr + uintptr(ehdr.e_phoff) == phdr_addr {
							bias = ehdr_addr - uintptr(ph.p_vaddr)
							bias_known = true
						}
						break
					}
				}
			}
			if !bias_known {
				intrinsics.trap()
			}

			align := max(uint(tls.p_align), 16)
			t := &nocrt_tls_template
			t.image      = bias + uintptr(tls.p_vaddr)
			t.file_size  = uint(tls.p_filesz)
			t.block_size = (uint(tls.p_memsz) + align - 1) & ~(align - 1)
			t.align      = align
			t.present    = true

			// A dynamic loader that ran before us has given the main thread its block already.
			fs: uintptr
			intrinsics.syscall(NOCRT_SYS_arch_prctl, NOCRT_ARCH_GET_FS, uintptr(&fs))
			if fs != 0 {
				return
			}

			size := (uintptr(nocrt_tls_area_size()) + page_size - 1) & ~(page_size - 1)
			// PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANONYMOUS
			area := intrinsics.syscall(NOCRT_SYS_mmap, 0, uintptr(size), 0x3, 0x22, ~uintptr(0), 0)
			if area > ~uintptr(4095) { // -errno
				intrinsics.trap()
			}
			tp := nocrt_tls_thread_block(area + uintptr(size))
			if intrinsics.syscall(NOCRT_SYS_arch_prctl, NOCRT_ARCH_SET_FS, tp) != 0 {
				intrinsics.trap()
			}
		}
	}
}
