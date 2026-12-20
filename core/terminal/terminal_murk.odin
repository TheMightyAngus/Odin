#+build murk
// Hosted standard streams are namespace backed console streams.
// Written 23 September 2026. Modified 27 September 2026: a terminal is any
// descriptor the console serves (core:os is_tty). Modified 28 November 2026: the console
// has no size query, so the size is unknown.
package terminal

import "core:os"
import "base:runtime"

_is_terminal :: proc "contextless" (file:^os.File) -> bool {
	return os.is_tty(file)
}

_get_terminal_size :: proc "contextless" () -> (width, height: int, ok: bool) {
	return 0, 0, false
}

_init_terminal :: proc "contextless" () {
	context=runtime.default_context()
	color_depth=get_environment_color()
	is_dumb=get_is_dumb()
}

_fini_terminal :: proc "contextless" () {}

// Upstream's termination handler (15 December 2026). Written 19 December 2026. MurkOS does have Ctrl+C: the terminal
// counts presses for whoever holds its latest foreground claim (murk_terminal_claim, murk_terminal_take_interrupts_for),
// and a shell that holds it ends its foreground program with the process service's Interrupt. What a hosted program
// lacks is a way to have a handler called while it does something else: it has one thread and no signal upcall. Until
// MurkOS can call one, none is installed and the caller is told so, and Ctrl+C keeps ending the program.
_set_termination_handler :: proc(handler: Termination_Handler, user_data: rawptr) -> bool {
	return false
}
