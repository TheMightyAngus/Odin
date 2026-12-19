#+private
#+build linux nocrt
package os

import "core:sys/linux"

// Android's app user names come from bionic's getpwuid_r(3), and a `-no-crt` program has no libc to ask,
// so the username is left unset. Other Linux targets read `/etc/passwd` and never call this.
_android_username :: proc(uid: linux.Uid) -> (name: string, ok: bool) {
	return
}
