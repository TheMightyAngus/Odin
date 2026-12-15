#+private
#+build linux
package os

import "base:runtime"

import "core:sync"
import "core:sys/linux"

_ :: runtime
_ :: sync
_ :: linux

// The temp arenas of a -no-thread-local Linux build, one set per thread. Such a build has no thread-local storage,
// so the sets live in a table keyed by the kernel thread id. A thread finds its set under a lock and then uses it alone; a
// thread that core:thread ends frees its set through the thread-local cleaner. The first 64 threads use the static
// page; more threads map further pages, which stay mapped and are reused.

when ODIN_NO_THREAD_LOCAL {
	@(private="file")
	THREAD_TEMP_SLOTS_PER_PAGE :: 64

	@(private="file")
	Thread_Temp_Slot :: struct {
		tid:    linux.Pid, // 0 while the slot is free
		arenas: [MAX_TEMP_ARENA_COUNT]runtime.Arena,
	}

	@(private="file")
	Thread_Temp_Page :: struct {
		next:  ^Thread_Temp_Page,
		slots: [THREAD_TEMP_SLOTS_PER_PAGE]Thread_Temp_Slot,
	}

	@(private="file")
	thread_temp_first_page: Thread_Temp_Page
	@(private="file")
	thread_temp_lock: sync.Atomic_Mutex

	// Returns the calling thread's slot, claiming a free one when create is set. Call with thread_temp_lock held.
	@(private="file")
	thread_temp_slot_locked :: proc "contextless" (tid: linux.Pid, create: bool) -> ^Thread_Temp_Slot {
		free_slot: ^Thread_Temp_Slot
		last_page: ^Thread_Temp_Page
		for page := &thread_temp_first_page; page != nil; page = page.next {
			for &slot in page.slots {
				if slot.tid == tid {
					return &slot
				}
				if slot.tid == 0 && free_slot == nil {
					free_slot = &slot
				}
			}
			last_page = page
		}
		if !create {
			return nil
		}
		if free_slot == nil {
			memory, err := linux.mmap(0, size_of(Thread_Temp_Page), {.READ, .WRITE}, {.PRIVATE, .ANONYMOUS})
			if err != .NONE {
				return nil
			}
			page := (^Thread_Temp_Page)(memory) // anonymous memory is zeroed: every slot is free
			last_page.next = page
			free_slot = &page.slots[0]
		}
		free_slot.tid = tid
		return free_slot
	}

	temp_allocator_arenas :: proc "contextless" () -> ^[MAX_TEMP_ARENA_COUNT]runtime.Arena {
		tid := linux.gettid()
		sync.atomic_mutex_lock(&thread_temp_lock)
		slot := thread_temp_slot_locked(tid, true)
		sync.atomic_mutex_unlock(&thread_temp_lock)
		if slot == nil {
			runtime.trap() // out of memory for even one page of slots
		}
		return &slot.arenas
	}

	// Frees the calling thread's arenas and its slot: at thread exit through the thread-local cleaner, and for the
	// main thread at program exit.
	@(fini)
	temp_allocator_fini :: proc "contextless" () {
		tid := linux.gettid()
		sync.atomic_mutex_lock(&thread_temp_lock)
		slot := thread_temp_slot_locked(tid, false)
		if slot != nil {
			for &arena in slot.arenas {
				runtime.arena_destroy(&arena)
			}
			slot^ = {}
		}
		sync.atomic_mutex_unlock(&thread_temp_lock)
	}
}
