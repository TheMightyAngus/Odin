// RV32 ILP32 and Xtensa windowed ABI classification. The integer-only RV32
// profile intentionally does not reuse RV64's hard-float register rules.
namespace lbAbiEsp32 {
	gb_internal bool aggregate(LLVMTypeRef type) {
		auto kind = LLVMGetTypeKind(type);
		return kind == LLVMStructTypeKind || kind == LLVMArrayTypeKind || kind == LLVMVectorTypeKind;
	}
	gb_internal lbArgType rv32(LLVMContextRef c, LLVMTypeRef type, Type *source) {
		i64 size = lb_sizeof(type);
		if (size == 0) return lb_arg_type_ignore(type);
		if (size > 8) return lb_arg_type_indirect(type, nullptr);
		if (!aggregate(type)) return lb_arg_type_direct(type, nullptr, nullptr, lb_integer_extension_attribute(c, type, source));
		i64 alignment = source ? type_align_of(source) : lb_alignof(type);
		LLVMTypeRef coerced;
		if (size <= 4) coerced = LLVMInt32TypeInContext(c);
		else if (alignment >= 8) coerced = LLVMInt64TypeInContext(c);
		else coerced = LLVMArrayType(LLVMInt32TypeInContext(c), 2);
		return lb_arg_type_direct(type, coerced, nullptr, nullptr);
	}
	gb_internal lbArgType xtensa(LLVMContextRef c, LLVMTypeRef type, int *remaining, Type *source) {
		i64 size = lb_sizeof(type);
		if (size == 0) return lb_arg_type_ignore(type);
		i64 alignment = source ? type_align_of(source) : lb_alignof(type);
		int words = cast(int)((size+3)/4);
		if (alignment == 8) words += *remaining%2;
		bool stack = words > *remaining || alignment > 16 || (alignment == 16 && *remaining != 6);
		*remaining -= stack ? *remaining : words;
		if (stack) return lb_arg_type_indirect_byval(c, type, source);
		if (!aggregate(type)) {
			if (LLVMGetTypeKind(type) == LLVMPointerTypeKind) return lb_arg_type_direct(type);
			LLVMTypeRef bits = LLVMIntTypeInContext(c, cast(unsigned)(size*8));
			return lb_arg_type_direct(type, bits, nullptr, lb_integer_extension_attribute(c, type, source));
		}
		LLVMTypeRef coerced;
		if (size <= 4) coerced = LLVMInt32TypeInContext(c);
		else if (alignment == 8) coerced = LLVMArrayType(LLVMInt64TypeInContext(c), cast(unsigned)((size+7)/8));
		else if (alignment == 16) coerced = LLVMIntTypeInContext(c, 128);
		else coerced = LLVMArrayType(LLVMInt32TypeInContext(c), cast(unsigned)((size+3)/4));
		return lb_arg_type_direct(type, coerced, nullptr, nullptr);
	}
	gb_internal LB_ABI_COMPUTE_RETURN_TYPE(compute_return_type) {
		if (!return_is_defined) return lb_arg_type_direct(LLVMVoidTypeInContext(c));
		lbArgType ret;
		if (build_context.metrics.arch == TargetArch_riscv32) ret = rv32(c, return_type, nullptr);
		else if (lb_sizeof(return_type) <= 4) {
			ret = aggregate(return_type) ? lb_arg_type_indirect(return_type, nullptr) : lb_arg_type_direct(return_type);
		} else if (lb_sizeof(return_type) > 16) {
			ret = lb_arg_type_indirect(return_type, nullptr);
		} else {
			// Return alignment does not consume argument-register padding.
			int registers = 6;
			ret = xtensa(c, return_type, &registers, nullptr);
		}
		if (ret.kind == lbArg_Indirect) {
			LB_ABI_MODIFY_RETURN_IF_TUPLE_MACRO();
			return lb_arg_type_indirect(return_type, lb_create_enum_attribute_with_type(c, "sret", return_type));
		}
		return ret;
	}
	gb_internal LB_ABI_INFO(abi_info) {
		if (original_type && original_type->kind == Type_Proc && original_type->Proc.c_vararg) {
			gb_printf_err("C variadic procedures are not yet supported on ESP32 targets\n");
			gb_exit(1);
		}
		auto ft = permanent_alloc_item<lbFunctionType>();
		ft->ctx = m->ctx;
		ft->calling_convention = calling_convention;
		ft->args = array_make<lbArgType>(lb_function_type_args_allocator(), arg_count);
		ft->ret = compute_return_type(ft, m->ctx, return_type, return_is_defined, return_is_tuple);
		int registers = ft->ret.kind == lbArg_Indirect ? 5 : 6;
		for (unsigned i = 0, j = 0; i < arg_count; i++, j++) {
			Type *source = nullptr;
			if (original_type && original_type->kind == Type_Proc && original_type->Proc.params) {
				auto params = original_type->Proc.params->Tuple.variables;
				while (j < params.count && params[j]->kind != Entity_Variable) j++;
				if (j < params.count) source = params[j]->type;
			}
			ft->args[i] = build_context.metrics.arch == TargetArch_riscv32
				? rv32(m->ctx, arg_types[i], source) : xtensa(m->ctx, arg_types[i], &registers, source);
		}
		return ft;
	}
}
