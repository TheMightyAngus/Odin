#+build murk
#+private
package os

// The directory-relative calls (open_at, stat_at, ...) that upstream added on 15 December 2026, for the murk target.
// Written 19 December 2026. As on UEFI, a path below the directory is joined to the absolute path the directory was
// opened by and handed to the ordinary call. The path is cleaned first, so "..", an absolute path and an empty name
// cannot leave the directory by name; a symbolic link inside it is still followed by the namespace service, unlike
// Linux's openat2 confinement.

import "base:runtime"

_open_at :: proc(dir: ^File, path: string, flags: File_Flags, perm: Permissions) -> (f: ^File, err: Error) {
	temp_allocator := TEMP_ALLOCATOR_GUARD({})
	full, _ := _murk_confined_path(dir, path, temp_allocator) or_return
	wants_dir := _confine_wants_dir(path)
	if wants_dir && flags & {.Write, .Append, .Trunc, .Create} != {} {
		return nil, .Is_Dir
	}
	f = _open(full, flags, perm) or_return
	if wants_dir && (^File_Impl)(f.impl).fd != -1 {
		close(f)
		return nil, .Invalid_Dir
	}
	return f, nil
}

_stat_at :: proc(dir: ^File, path: string, follow: bool, allocator: runtime.Allocator) -> (fi: File_Info, err: Error) {
	temp_allocator := TEMP_ALLOCATOR_GUARD({allocator})
	full, _ := _murk_confined_path(dir, path, temp_allocator) or_return
	if follow {
		fi = _stat(full, allocator) or_return
	} else {
		fi = _lstat(full, allocator) or_return
	}
	if _confine_wants_dir(path) && fi.type != .Directory {
		file_info_delete(fi, allocator)
		return {}, .Invalid_Dir
	}
	return fi, nil
}

_mkdir_at :: proc(dir: ^File, path: string, perm: Permissions) -> Error {
	temp_allocator := TEMP_ALLOCATOR_GUARD({})
	full, is_self := _murk_confined_path(dir, path, temp_allocator) or_return
	if is_self {
		return .Exist
	}
	return _mkdir(full, perm)
}

_remove_at :: proc(dir: ^File, path: string) -> Error {
	temp_allocator := TEMP_ALLOCATOR_GUARD({})
	full, is_self := _murk_confined_path(dir, path, temp_allocator) or_return
	if is_self {
		return .Permission_Denied
	}
	return _remove(full)
}

_rename_at :: proc(old_dir: ^File, old_path: string, new_dir: ^File, new_path: string) -> Error {
	temp_allocator := TEMP_ALLOCATOR_GUARD({})
	old_full, old_self := _murk_confined_path(old_dir, old_path, temp_allocator) or_return
	new_full, new_self := _murk_confined_path(new_dir, new_path, temp_allocator) or_return
	if old_self || new_self {
		return .Invalid_Path
	}
	return _rename(old_full, new_full)
}

_get_absolute_path_at :: proc(dir: ^File, path: string, allocator: runtime.Allocator) -> (res: string, err: Error) {
	temp_allocator := TEMP_ALLOCATOR_GUARD({allocator})
	full, _ := _murk_confined_path(dir, path, temp_allocator) or_return
	return _get_absolute_path(full, allocator)
}

// full is the directory's absolute path joined with the cleaned path; is_self says the path named the directory.
@(private="file")
_murk_confined_path :: proc(dir: ^File, path: string, allocator: runtime.Allocator) -> (full: string, is_self: bool, err: Error) {
	if dir == nil || dir.impl == nil {
		return "", false, .Invalid_File
	}
	impl := (^File_Impl)(dir.impl)
	if impl.fd != -1 || impl.name == "" {
		return "", false, .Invalid_Dir
	}
	_confine_validate_input(path) or_return
	rel := vfs_clean_relative_path(path, allocator) or_return
	if rel == "" {
		return impl.name, true, nil
	}
	separator := "" if impl.name[len(impl.name)-1] == '/' else "/"
	full = concatenate({impl.name, separator, rel}, allocator) or_return
	return full, false, nil
}
