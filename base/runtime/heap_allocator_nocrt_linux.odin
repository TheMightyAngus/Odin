#+build linux nocrt
#+private
package runtime

// Murk fork (SN03C1): the heap of a `-no-crt` Linux program, which has no `malloc`. Blocks of up to 2 KiB come from
// eight power-of-two size classes carved out of 64 KiB `mmap` chunks and kept on per-class free lists under one spin
// lock; larger blocks are their own anonymous mappings, grown and shrunk with `mremap`. Every block has a 16-byte
// header in front of it (the class, or the mapping's length), so `_heap_free` and `_heap_resize` need no size.
// Chunks are never returned to the kernel; large mappings are, on free.

import "base:intrinsics"

when ODIN_ARCH == .amd64 {
	@(private="file") SYS_mmap        :: uintptr(9)
	@(private="file") SYS_munmap      :: uintptr(11)
	@(private="file") SYS_mremap      :: uintptr(25)
	@(private="file") SYS_sched_yield :: uintptr(24)
} else when ODIN_ARCH == .arm64 || ODIN_ARCH == .riscv64 {
	@(private="file") SYS_mmap        :: uintptr(222)
	@(private="file") SYS_munmap      :: uintptr(215)
	@(private="file") SYS_mremap      :: uintptr(216)
	@(private="file") SYS_sched_yield :: uintptr(124)
} else when ODIN_ARCH == .i386 || ODIN_ARCH == .arm32 {
	@(private="file") SYS_mmap        :: uintptr(192) // mmap2: the offset is in pages, and is always 0 here
	@(private="file") SYS_munmap      :: uintptr(91)
	@(private="file") SYS_mremap      :: uintptr(163)
	@(private="file") SYS_sched_yield :: uintptr(158)
} else {
	#panic("base/runtime: no no-CRT Linux heap syscalls for this architecture")
}

@(private="file") PROT_READ_WRITE        :: uintptr(0x1 | 0x2)
@(private="file") MAP_PRIVATE_ANONYMOUS  :: uintptr(0x02 | 0x20)
@(private="file") MREMAP_MAYMOVE         :: uintptr(1)
@(private="file") NOCRT_PAGE             :: 4096
@(private="file") NOCRT_HEADER           :: 16
@(private="file") NOCRT_CLASS_COUNT      :: 8    // 16, 32, ..., 2048 usable bytes, header excluded
@(private="file") NOCRT_SMALLEST_SHIFT   :: 4
@(private="file") NOCRT_CHUNK            :: 64 * 1024

// The header in front of every block. `tag` is a class index (below NOCRT_CLASS_COUNT) or, for a block that is its
// own mapping, the mapping's length (at least one page).
@(private="file")
Nocrt_Header :: struct #align(16) {
	tag:  uint,
	_pad: uint,
}
#assert(size_of(Nocrt_Header) == NOCRT_HEADER)

@(private="file")
Nocrt_Free :: struct {
	next: ^Nocrt_Free,
}

@(private="file")
Nocrt_Heap :: struct {
	lock:       u32,
	free:       [NOCRT_CLASS_COUNT]^Nocrt_Free,
	chunk_next: uintptr,
	chunk_end:  uintptr,
}

@(private="file")
nocrt_heap: Nocrt_Heap

@(private="file")
nocrt_syscall_failed :: #force_inline proc "contextless" (ret: uintptr) -> bool {
	return int(ret) < 0 && int(ret) > -4096
}

@(private="file")
nocrt_map :: proc "contextless" (size: uintptr) -> rawptr {
	ret := intrinsics.syscall(SYS_mmap, 0, size, PROT_READ_WRITE, MAP_PRIVATE_ANONYMOUS, ~uintptr(0), 0)
	if nocrt_syscall_failed(ret) {
		return nil
	}
	return rawptr(ret)
}

@(private="file")
nocrt_lock :: proc "contextless" () {
	for intrinsics.atomic_exchange_explicit(&nocrt_heap.lock, 1, .Acquire) != 0 {
		for intrinsics.atomic_load_explicit(&nocrt_heap.lock, .Relaxed) != 0 {
			intrinsics.syscall(SYS_sched_yield)
		}
	}
}

@(private="file")
nocrt_unlock :: proc "contextless" () {
	intrinsics.atomic_store_explicit(&nocrt_heap.lock, 0, .Release)
}

@(private="file")
nocrt_class_for :: proc "contextless" (size: int) -> (class: uint, ok: bool) {
	for c in 0..<uint(NOCRT_CLASS_COUNT) {
		if size <= 1 << (c + NOCRT_SMALLEST_SHIFT) {
			return c, true
		}
	}
	return 0, false
}

@(private="file")
nocrt_class_capacity :: #force_inline proc "contextless" (class: uint) -> int {
	return 1 << (class + NOCRT_SMALLEST_SHIFT)
}

@(private="file")
nocrt_page_round :: #force_inline proc "contextless" (n: uintptr) -> uintptr {
	return (n + NOCRT_PAGE - 1) &~ uintptr(NOCRT_PAGE - 1)
}

@(private="file")
nocrt_alloc_small :: proc "contextless" (class: uint) -> rawptr {
	block_size := uintptr(NOCRT_HEADER + nocrt_class_capacity(class))

	nocrt_lock()
	defer nocrt_unlock()

	if f := nocrt_heap.free[class]; f != nil {
		nocrt_heap.free[class] = f.next
		return rawptr(f)
	}
	if nocrt_heap.chunk_end - nocrt_heap.chunk_next < block_size {
		chunk := nocrt_map(NOCRT_CHUNK)
		if chunk == nil {
			return nil
		}
		// The unused tail of the previous chunk is abandoned; at most 2 KiB plus a header per chunk.
		nocrt_heap.chunk_next = uintptr(chunk)
		nocrt_heap.chunk_end  = uintptr(chunk) + NOCRT_CHUNK
	}
	header := (^Nocrt_Header)(nocrt_heap.chunk_next)
	nocrt_heap.chunk_next += block_size
	header.tag = class
	return rawptr(uintptr(header) + NOCRT_HEADER)
}

_heap_alloc :: proc "contextless" (size: int, zero_memory := true) -> rawptr {
	if size <= 0 {
		return nil
	}
	if class, small := nocrt_class_for(size); small {
		ptr := nocrt_alloc_small(class)
		if ptr != nil && zero_memory {
			// A block from a fresh chunk is already zero; one from a free list is not.
			intrinsics.mem_zero(ptr, nocrt_class_capacity(class))
		}
		return ptr
	}
	length := nocrt_page_round(uintptr(size) + NOCRT_HEADER)
	base := nocrt_map(length)
	if base == nil {
		return nil
	}
	header := (^Nocrt_Header)(base)
	header.tag = uint(length)
	return rawptr(uintptr(base) + NOCRT_HEADER) // anonymous mappings are already zero
}

_heap_resize :: proc "contextless" (ptr: rawptr, new_size: int) -> rawptr {
	if ptr == nil {
		return _heap_alloc(new_size, false)
	}
	if new_size <= 0 {
		_heap_free(ptr)
		return nil
	}
	header := (^Nocrt_Header)(uintptr(ptr) - NOCRT_HEADER)
	if header.tag < NOCRT_CLASS_COUNT {
		old_capacity := nocrt_class_capacity(header.tag)
		if new_size <= old_capacity {
			return ptr
		}
		new_ptr := _heap_alloc(new_size, false)
		if new_ptr == nil {
			return nil
		}
		intrinsics.mem_copy_non_overlapping(new_ptr, ptr, old_capacity)
		_heap_free(ptr)
		return new_ptr
	}
	old_length := uintptr(header.tag)
	new_length := nocrt_page_round(uintptr(new_size) + NOCRT_HEADER)
	if new_length == old_length {
		return ptr
	}
	ret := intrinsics.syscall(SYS_mremap, uintptr(header), old_length, new_length, MREMAP_MAYMOVE)
	if nocrt_syscall_failed(ret) {
		return nil
	}
	header = (^Nocrt_Header)(ret)
	header.tag = uint(new_length)
	return rawptr(ret + NOCRT_HEADER)
}

_heap_free :: proc "contextless" (ptr: rawptr) {
	if ptr == nil {
		return
	}
	header := (^Nocrt_Header)(uintptr(ptr) - NOCRT_HEADER)
	if header.tag < NOCRT_CLASS_COUNT {
		class := header.tag
		nocrt_lock()
		f := (^Nocrt_Free)(ptr)
		f.next = nocrt_heap.free[class]
		nocrt_heap.free[class] = f
		nocrt_unlock()
		return
	}
	intrinsics.syscall(SYS_munmap, uintptr(header), uintptr(header.tag))
}
