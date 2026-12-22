package test_internal

import "core:testing"

@(private="file")
Phi_Kind :: enum { A, B, C, D, E }

// `base` is a `select` of whole arrays. The tests of `kind` fold into the `switch`, which then has an edge for `.A` and
// another for `.C` straight to the `phi` of `value`.
@(private="file")
phi_with_duplicate_edges :: #force_no_inline proc(kind: Phi_Kind, replace: bool, x, y: [4]f32, out: ^[4]f32) {
	base := [4]f32{1, 2, 3, 4}
	if replace { base = x }

	#partial switch kind {
	case .E:
		out[0] = -1
		return
	}
	value := base if kind == .A || kind == .C else (x if kind == .B else y)
	out^ = value
}

// Splitting the store of an aggregate `phi` made a new `select` for each edge, and LLVM rejected the `phi` as having
// different values for the same block
@(test)
phi_duplicate_edges_from_one_block :: proc(t: ^testing.T) {
	x := [4]f32{10, 20, 30, 40}
	y := [4]f32{50, 60, 70, 80}

	for replace in ([2]bool{false, true}) {
		base := x if replace else [4]f32{1, 2, 3, 4}
		expected := [Phi_Kind][4]f32{.A = base, .B = x, .C = base, .D = y, .E = {-1, 0, 0, 0}}
		for kind in Phi_Kind {
			got: [4]f32
			phi_with_duplicate_edges(kind, replace, x, y, &got)
			testing.expect_value(t, got, expected[kind])
		}
	}
}
