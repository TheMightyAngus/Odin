#+build linux nocrt
#+private
package thread

// Murk fork (SN03C1): core:thread for `-no-crt` Linux programs, which have no pthreads. A thread is a clone(2) of
// the process's memory, files and signal handlers on an anonymous mmap stack with a guard page below it; the kernel
// writes the thread's id into the stack's record on creation (CLONE_PARENT_SETTID), clears it and wakes its futex on
// exit (CLONE_CHILD_CLEARTID), and that is what `join` waits on. When the program has thread-local storage, the
// thread's TLS block and control block sit between the stack and that record, and CLONE_SETTLS points the thread at
// them (base/runtime/tls_nocrt_linux.odin lays them out).
//
// A thread cannot unmap the stack it is running on, so a self-cleaning thread puts its stack on a list that later
// `create` and `join` calls unmap once the kernel has cleared its id.
//
// Priority is not applied: pthreads on Linux create threads with SCHED_OTHER, where the minimum and maximum static
// priority are both 0, so the pthread backend's priority is a no-op there too. `terminate` is not supported (Linux has
// no way to cancel another thread without the C library's signal machinery).

import "base:runtime"
import "core:strings"
import "core:sync"
import "core:sys/linux"

#assert(ODIN_ARCH == .amd64 || ODIN_ARCH == .arm64 || ODIN_ARCH == .riscv64, "core:thread has no -no-crt clone entry for this architecture")

when ODIN_ARCH == .amd64 {
	foreign import nocrt_clone "thread_clone_nocrt_amd64.asm"
} else when ODIN_ARCH == .arm64 {
	foreign import nocrt_clone "thread_clone_nocrt_arm64.asm"
} else {
	foreign import nocrt_clone "thread_clone_nocrt_riscv64.asm"
}

@(default_calling_convention="c")
foreign nocrt_clone {
	_odin_nocrt_thread_clone :: proc(fn: proc "c" (arg: rawptr), arg: rawptr, stack_top: rawptr, flags: u64, ptid, ctid: ^i32, tls: uintptr) -> int ---
}

_IS_SUPPORTED :: true

_MAX_THREAD_NAME_LENGTH :: 16 // the kernel's TASK_COMM_LEN, terminating NUL included

@(private="file") CLONE_VM             :: u64(0x00000100)
@(private="file") CLONE_FS             :: u64(0x00000200)
@(private="file") CLONE_FILES          :: u64(0x00000400)
@(private="file") CLONE_SIGHAND        :: u64(0x00000800)
@(private="file") CLONE_THREAD         :: u64(0x00010000)
@(private="file") CLONE_SYSVSEM        :: u64(0x00040000)
@(private="file") CLONE_PARENT_SETTID  :: u64(0x00100000)
@(private="file") CLONE_SETTLS         :: u64(0x00080000)
@(private="file") CLONE_CHILD_CLEARTID :: u64(0x00200000)
@(private="file") CLONE_FLAGS :: CLONE_VM | CLONE_FS | CLONE_FILES | CLONE_SIGHAND | CLONE_THREAD | CLONE_SYSVSEM | CLONE_PARENT_SETTID | CLONE_CHILD_CLEARTID

@(private="file") PR_SET_NAME :: i32(15)
@(private="file") PR_GET_NAME :: i32(16)

@(private="file") DEFAULT_STACK_SIZE :: uint(8 << 20) // glibc's default when RLIMIT_STACK is unlimited or absurd
@(private="file") MAX_STACK_SIZE     :: uint(1 << 30)
@(private="file") GUARD_SIZE         :: uint(64 << 10)

// The record at the top of a thread's stack mapping. It lives in the mapping, not in the Thread, so the kernel's
// clear of `tid` on exit never writes into freed memory, whoever frees the Thread.
@(private="file")
Nocrt_Stack :: struct #align(64) {
	tid:  i32,
	base: rawptr,
	size: uint,
	next: ^Nocrt_Stack,
	// The thread's own default temporary allocator. In a `-no-thread-local` build the runtime's
	// `global_default_temp_allocator_data` is one arena shared by every thread; each thread gets this one instead.
	temp: runtime.Default_Temp_Allocator,
}

@(private="file") _reap_mutex: sync.Mutex
@(private="file") _reap_list:  ^Nocrt_Stack

Thread_Os_Specific :: struct #align(16) {
	stack:    ^Nocrt_Stack,
	start_ok: sync.Sema,
}

// Unmap the stacks of self-cleaning threads that have exited.
@(private="file")
_reap :: proc() {
	sync.guard(&_reap_mutex)
	link := &_reap_list
	for link^ != nil {
		s := link^
		if sync.atomic_load_explicit(&s.tid, .Acquire) == 0 {
			link^ = s.next
			linux.munmap(s.base, s.size)
		} else {
			link = &s.next
		}
	}
}

@(private="file")
_stack_size :: proc() -> uint {
	limit: linux.RLimit
	if linux.getrlimit(.STACK, &limit) == .NONE && limit.cur > 0 && limit.cur <= MAX_STACK_SIZE {
		return (limit.cur + 4095) &~ 4095
	}
	return DEFAULT_STACK_SIZE
}

@(private="file")
_thread_entry :: proc "c" (arg: rawptr) {
	t := (^Thread)(arg)
	context = runtime.default_context()

	t.id = int(linux.gettid())

	for (.Started not_in sync.atomic_load(&t.flags)) {
		sync.wait(&t.start_ok)
	}

	{
		init_context := t.init_context

		// As on the pthread backend: select the context only after start, so `init_context` can be set until then.
		// `context` changes last only to the end of their block, so the thread's context is built first.
		ctx := _select_context_for_thread(init_context)
		stack := t.stack
		when !runtime.NO_DEFAULT_TEMP_ALLOCATOR {
			if ctx.temp_allocator.procedure == runtime.default_temp_allocator_proc {
				ctx.temp_allocator.data = &stack.temp
			}
		}
		context = ctx
		defer {
			_maybe_destroy_default_temp_allocator(init_context)
			when !runtime.NO_DEFAULT_TEMP_ALLOCATOR {
				runtime.default_temp_allocator_destroy(&stack.temp)
			}
			runtime.run_thread_local_cleaners()
		}

		_set_name(t)

		t.procedure(t)
	}

	sync.atomic_or(&t.flags, { .Done })

	if .Self_Cleanup in sync.atomic_load(&t.flags) {
		stack := t.stack
		{
			sync.guard(&_reap_mutex)
			stack.next = _reap_list
			_reap_list = stack
		}
		t.stack = nil
		context = {}
		free(t, t.creation_allocator)
	}
	// Returning ends the thread (exit(0) in the clone entry).
}

_create :: proc(procedure: Thread_Proc, priority: Thread_Priority, name: Maybe(string)) -> ^Thread {
	_ = priority
	_reap()

	tls_size := (runtime.nocrt_tls_area_size() + 4095) &~ 4095
	stack_size := _stack_size()
	map_size := GUARD_SIZE + stack_size + tls_size
	base, map_err := linux.mmap(0, map_size, {.READ, .WRITE}, {.PRIVATE, .ANONYMOUS, .STACK})
	if map_err != .NONE || base == nil {
		return nil
	}
	if linux.mprotect(base, GUARD_SIZE, {}) != .NONE {
		linux.munmap(base, map_size)
		return nil
	}

	stack := (^Nocrt_Stack)(uintptr(base) + uintptr(map_size) - size_of(Nocrt_Stack))
	stack.base = base
	stack.size = map_size

	thread := new(Thread)
	if thread == nil {
		linux.munmap(base, map_size)
		return nil
	}
	thread.creation_allocator = context.allocator
	thread.procedure = procedure
	thread.name = name
	thread.stack = stack

	// The TLS area is the top tls_size bytes below the record; the stack starts below whatever it uses.
	flags := CLONE_FLAGS
	stack_top := uintptr(stack)
	tp := runtime.nocrt_tls_thread_block(uintptr(stack))
	if tp != 0 {
		flags |= CLONE_SETTLS
		stack_top = uintptr(stack) - uintptr(tls_size)
	}
	ret := _odin_nocrt_thread_clone(_thread_entry, thread, rawptr(stack_top), flags, &stack.tid, &stack.tid, tp)
	if ret < 0 {
		free(thread, thread.creation_allocator)
		linux.munmap(base, map_size)
		return nil
	}
	return thread
}

_start :: proc(t: ^Thread) {
	sync.atomic_or(&t.flags, { .Started })
	sync.post(&t.start_ok)
}

_is_done :: proc(t: ^Thread) -> bool {
	return .Done in sync.atomic_load(&t.flags)
}

_join :: proc(t: ^Thread) {
	stack := t.stack
	if stack == nil || i32(linux.gettid()) == sync.atomic_load_explicit(&stack.tid, .Acquire) {
		return
	}

	// If the previous value was already `Joined`, then we can return.
	if .Joined in sync.atomic_or(&t.flags, {.Joined}) {
		return
	}

	// Prevent non-started threads from blocking main thread with initial wait
	// condition.
	for (.Started not_in sync.atomic_load(&t.flags)) {
		_start(t)
	}

	for {
		tid := sync.atomic_load_explicit(&stack.tid, .Acquire)
		if tid == 0 {
			break
		}
		// The kernel's wake on CLONE_CHILD_CLEARTID is not a private futex wake.
		linux.futex((^linux.Futex)(&stack.tid), linux.FUTEX_WAIT, {}, u32(tid))
	}
	t.stack = nil
	linux.munmap(stack.base, stack.size)
	_reap()
}

_join_multiple :: proc(threads: ..^Thread) {
	for t in threads {
		_join(t)
	}
}

_destroy :: proc(t: ^Thread) {
	_join(t)
	free(t, t.creation_allocator)
}

_terminate :: proc(t: ^Thread, exit_code: int) {
	unimplemented("core:thread: `terminate` is not supported in -no-crt Linux programs")
}

_yield :: proc() {
	linux.sched_yield()
}

_get_name :: proc(thread: ^Thread, allocator: runtime.Allocator, loc: runtime.Source_Code_Location) -> (name: string, err: runtime.Allocator_Error) {
	buf: [_MAX_THREAD_NAME_LENGTH]u8
	n := 0

	if thread == nil {
		linux.prctl(PR_GET_NAME, uint(uintptr(&buf[0])), 0, 0, 0)
		for n < len(buf) && buf[n] != 0 {
			n += 1
		}
	} else {
		// /proc/self/task/<tid>/comm holds the name and a newline.
		path_buf: [64]u8
		prefix :: "/proc/self/task/"
		suffix :: "/comm"
		p := copy(path_buf[:], prefix)
		tid := thread.stack.tid if thread.stack != nil else 0
		digits: [12]u8
		d := len(digits)
		for {
			d -= 1
			digits[d] = u8('0' + tid % 10)
			tid /= 10
			if tid == 0 {
				break
			}
		}
		p += copy(path_buf[p:], digits[d:])
		p += copy(path_buf[p:], suffix)
		path_buf[p] = 0

		fd, open_err := linux.open(cstring(&path_buf[0]), {})
		if open_err == .NONE {
			read, _ := linux.read(fd, buf[:])
			linux.close(fd)
			n = max(read, 0)
			for n > 0 && (buf[n-1] == '\n' || buf[n-1] == 0) {
				n -= 1
			}
		}
	}

	return strings.clone(string(buf[:n]), allocator, loc)
}

// Runs on the new thread: Linux names only the calling thread with prctl.
_set_name :: proc(thread: ^Thread) {
	name, ok := thread.name.?
	if !ok {
		return
	}
	buf: [_MAX_THREAD_NAME_LENGTH]u8
	copy(buf[:len(buf) - 1], name)
	linux.prctl(PR_SET_NAME, uint(uintptr(&buf[0])), 0, 0, 0)
}
