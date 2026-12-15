#+private
#+build linux nocrt
package testing

// `-no-crt` Linux builds have no libc `signal(3)`, so the runner installs no handlers there: a test that
// crashes or receives a signal ends the whole run, as it would without the runner. This matches
// `signal_handler_other.odin`, which the platforms without a signal handler use.

_setup_signal_handler :: proc() {
	// Do nothing.
}

_setup_task_signal_handler :: proc(test_index: int) {
	// Do nothing.
}

_should_stop_runner :: proc() -> bool {
	return false
}

_should_stop_test :: proc() -> (test_index: int, reason: Stop_Reason, ok: bool) {
	return 0, {}, false
}
