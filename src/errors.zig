pub const HostError = error{WriteFailed};

pub const CompilerError = error{
    OutOfMemory,
} || HostError;

pub const InterpretError = error{
    CompileError,
    RuntimeError,
    OutOfMemory,
} || HostError;
