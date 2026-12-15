#+private
package terminal

import "core:sys/linux"

_get_terminal_size :: proc "contextless" () -> (width, height: int, ok: bool) {
	Winsize :: struct {
		row, col, xpixel, ypixel: u16,
	}

	ws: Winsize

	if linux.ioctl(linux.Fd(1), linux.TIOCGWINSZ, uintptr(&ws)) == 0 {
		width = int(ws.col)
		height = int(ws.row)
		ok = width > 0 && height > 0
	}

	return width, height, ok
}
