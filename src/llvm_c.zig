// Minimal LLVM-C 23 declarations for the H-lang Stage 0 walking skeleton.

pub const Bool = c_int;
pub const ContextRef = *opaque {};
pub const ModuleRef = *opaque {};
pub const BuilderRef = *opaque {};
pub const TypeRef = *opaque {};
pub const ValueRef = *opaque {};
pub const BasicBlockRef = *opaque {};
pub const TargetRef = *opaque {};
pub const TargetMachineRef = *opaque {};
pub const TargetDataRef = *opaque {};
pub const PassBuilderOptionsRef = *opaque {};
pub const ErrorRef = ?*opaque {};

pub const VerifierFailureAction = enum(c_int) {
    abort_process = 0,
    print_message = 1,
    return_status = 2,
};

pub const CodeGenOptLevel = enum(c_int) {
    none = 0,
    less = 1,
    default = 2,
    aggressive = 3,
};

pub const RelocMode = enum(c_int) {
    default = 0,
    static = 1,
    pic = 2,
};

pub const CodeModel = enum(c_int) {
    default = 0,
};

pub const CodeGenFileType = enum(c_int) {
    assembly_file = 0,
    object_file = 1,
};

pub extern "c" fn LLVMInitializeX86TargetInfo() void;
pub extern "c" fn LLVMInitializeX86Target() void;
pub extern "c" fn LLVMInitializeX86TargetMC() void;
pub extern "c" fn LLVMInitializeX86AsmPrinter() void;
pub extern "c" fn LLVMInitializeAArch64TargetInfo() void;
pub extern "c" fn LLVMInitializeAArch64Target() void;
pub extern "c" fn LLVMInitializeAArch64TargetMC() void;
pub extern "c" fn LLVMInitializeAArch64AsmPrinter() void;

pub fn initializeTargets() void {
    LLVMInitializeX86TargetInfo();
    LLVMInitializeX86Target();
    LLVMInitializeX86TargetMC();
    LLVMInitializeX86AsmPrinter();
    LLVMInitializeAArch64TargetInfo();
    LLVMInitializeAArch64Target();
    LLVMInitializeAArch64TargetMC();
    LLVMInitializeAArch64AsmPrinter();
}

pub extern "c" fn LLVMContextCreate() ContextRef;
pub extern "c" fn LLVMContextDispose(c: ContextRef) void;
pub extern "c" fn LLVMModuleCreateWithNameInContext(name: [*:0]const u8, c: ContextRef) ModuleRef;
pub extern "c" fn LLVMDisposeModule(m: ModuleRef) void;
pub extern "c" fn LLVMPrintModuleToString(m: ModuleRef) [*:0]u8;
pub extern "c" fn LLVMDisposeMessage(msg: [*:0]u8) void;
pub extern "c" fn LLVMSetTarget(m: ModuleRef, triple: [*:0]const u8) void;
pub extern "c" fn LLVMSetDataLayout(m: ModuleRef, layout: [*:0]const u8) void;
pub extern "c" fn LLVMCreateBuilderInContext(c: ContextRef) BuilderRef;
pub extern "c" fn LLVMDisposeBuilder(b: BuilderRef) void;
pub extern "c" fn LLVMPositionBuilderAtEnd(b: BuilderRef, bb: BasicBlockRef) void;
pub extern "c" fn LLVMGetInsertBlock(b: BuilderRef) BasicBlockRef;
pub extern "c" fn LLVMGetBasicBlockTerminator(bb: BasicBlockRef) ?ValueRef;

pub extern "c" fn LLVMVoidTypeInContext(c: ContextRef) TypeRef;
pub extern "c" fn LLVMInt8TypeInContext(c: ContextRef) TypeRef;
pub extern "c" fn LLVMInt32TypeInContext(c: ContextRef) TypeRef;
pub extern "c" fn LLVMInt64TypeInContext(c: ContextRef) TypeRef;
pub extern "c" fn LLVMDoubleTypeInContext(c: ContextRef) TypeRef;
pub extern "c" fn LLVMPointerTypeInContext(c: ContextRef, address_space: c_uint) TypeRef;
pub extern "c" fn LLVMFunctionType(ret: TypeRef, params: ?[*]TypeRef, param_count: c_uint, is_vararg: Bool) TypeRef;

pub extern "c" fn LLVMConstInt(int_ty: TypeRef, n: c_ulonglong, sign_extend: Bool) ValueRef;
pub extern "c" fn LLVMConstReal(real_ty: TypeRef, n: f64) ValueRef;
pub extern "c" fn LLVMAddFunction(m: ModuleRef, name: [*:0]const u8, fn_ty: TypeRef) ValueRef;
pub extern "c" fn LLVMGetParam(fn_val: ValueRef, index: c_uint) ValueRef;
pub extern "c" fn LLVMAppendBasicBlockInContext(c: ContextRef, fn_val: ValueRef, name: [*:0]const u8) BasicBlockRef;

pub extern "c" fn LLVMBuildRetVoid(b: BuilderRef) ValueRef;
pub extern "c" fn LLVMBuildRet(b: BuilderRef, v: ValueRef) ValueRef;
pub extern "c" fn LLVMBuildAlloca(b: BuilderRef, ty: TypeRef, name: [*:0]const u8) ValueRef;
pub extern "c" fn LLVMBuildLoad2(b: BuilderRef, ty: TypeRef, ptr: ValueRef, name: [*:0]const u8) ValueRef;
pub extern "c" fn LLVMBuildStore(b: BuilderRef, val: ValueRef, ptr: ValueRef) ValueRef;
pub extern "c" fn LLVMBuildGlobalStringPtr(b: BuilderRef, str: [*:0]const u8, name: [*:0]const u8) ValueRef;
pub extern "c" fn LLVMBuildAdd(b: BuilderRef, lhs: ValueRef, rhs: ValueRef, name: [*:0]const u8) ValueRef;
pub extern "c" fn LLVMBuildSub(b: BuilderRef, lhs: ValueRef, rhs: ValueRef, name: [*:0]const u8) ValueRef;
pub extern "c" fn LLVMBuildMul(b: BuilderRef, lhs: ValueRef, rhs: ValueRef, name: [*:0]const u8) ValueRef;
pub extern "c" fn LLVMBuildSDiv(b: BuilderRef, lhs: ValueRef, rhs: ValueRef, name: [*:0]const u8) ValueRef;
pub extern "c" fn LLVMBuildTrunc(b: BuilderRef, val: ValueRef, dest: TypeRef, name: [*:0]const u8) ValueRef;
pub extern "c" fn LLVMBuildCall2(b: BuilderRef, fn_ty: TypeRef, fn_val: ValueRef, args: ?[*]ValueRef, num_args: c_uint, name: [*:0]const u8) ValueRef;

pub extern "c" fn LLVMVerifyModule(m: ModuleRef, action: VerifierFailureAction, out_msg: ?*[*:0]u8) Bool;
pub extern "c" fn LLVMGetDefaultTargetTriple() [*:0]u8;
pub extern "c" fn LLVMGetTargetFromTriple(triple: [*:0]const u8, target: *TargetRef, err_msg: ?*[*:0]u8) Bool;
pub extern "c" fn LLVMCreateTargetMachine(
    t: TargetRef,
    triple: [*:0]const u8,
    cpu: [*:0]const u8,
    features: [*:0]const u8,
    level: CodeGenOptLevel,
    reloc: RelocMode,
    code_model: CodeModel,
) ?TargetMachineRef;
pub extern "c" fn LLVMDisposeTargetMachine(tm: TargetMachineRef) void;
pub extern "c" fn LLVMCreateTargetDataLayout(tm: TargetMachineRef) TargetDataRef;
pub extern "c" fn LLVMCopyStringRepOfTargetData(td: TargetDataRef) [*:0]u8;
pub extern "c" fn LLVMDisposeTargetData(td: TargetDataRef) void;
pub extern "c" fn LLVMTargetMachineEmitToFile(
    tm: TargetMachineRef,
    m: ModuleRef,
    filename: [*:0]const u8,
    codegen: CodeGenFileType,
    err_msg: ?*[*:0]u8,
) Bool;

pub extern "c" fn LLVMCreatePassBuilderOptions() PassBuilderOptionsRef;
pub extern "c" fn LLVMDisposePassBuilderOptions(opts: PassBuilderOptionsRef) void;
pub extern "c" fn LLVMRunPasses(m: ModuleRef, passes: [*:0]const u8, tm: TargetMachineRef, opts: PassBuilderOptionsRef) ErrorRef;
pub extern "c" fn LLVMGetErrorMessage(err: ErrorRef) [*:0]u8;
pub extern "c" fn LLVMDisposeErrorMessage(err_msg: [*:0]u8) void;
