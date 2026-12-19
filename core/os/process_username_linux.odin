#+private
#+build linux !nocrt
package os

import "core:sys/linux"
import "core:sys/posix"

// Looks up an app user's name through bionic's getpwuid_r(3), which makes the names up (`u0_a184`), since
// Android's `/etc/passwd` is empty. The returned string lives in thread-local storage until the next call.
// `-no-crt` builds use `process_username_nocrt_linux.odin`, which has no libc to ask.
_android_username :: proc(uid: linux.Uid) -> (name: string, ok: bool) {
	@(thread_local) buf: [1024]byte
	pwd: posix.passwd
	result: ^posix.passwd
	if posix.getpwuid_r(posix.uid_t(uid), &pwd, &buf[0], len(buf), &result) != .NONE || result == nil {
		return
	}
	return string(pwd.pw_name), true
}
