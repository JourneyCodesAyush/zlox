const std = @import("std");
const ChunkType = @import("chunk.zig");
const ScannerType = @import("scanner.zig");

const ValueType = @import("value.zig");

pub const Parser = struct {
    current: ScannerType.Token,
    previous: ScannerType.Token,
    had_error: bool,
    panic_mode: bool,
};

pub const Compiler = struct {
    scanner: ScannerType.Scanner,
    parser: Parser,

    chunk: *ChunkType.Chunk,
    allocator: std.mem.Allocator,

    pub fn init(
        allocator: std.mem.Allocator,
        scanner: ScannerType.Scanner,
        chunk: *ChunkType.Chunk,
    ) Compiler {
        const initial_token: ScannerType.Token = .{
            .token_type = .TOKEN_ERROR,
            .lexeme = "",
            .line = 0,
        };
        return .{
            .scanner = scanner,
            .parser = .{
                .previous = initial_token,
                .current = initial_token,
                .had_error = false,
                .panic_mode = false,
            },
            .chunk = chunk,
            .allocator = allocator,
        };
    }

    pub fn compile(self: *Compiler) bool {
        self.advance();
        self.expression();
        self.consume(ScannerType.TokenType.TOKEN_EOF, "Expect end of expression.");

        try self.endCompiler();
        return !self.parser.had_error;
    }

    fn expression(self: *Compiler) void {
        _ = self;
    }

    fn number(self: *Compiler) !void {
        const value = try std.fmt.parseFloat(f64, self.parser.previous.lexeme);
        try self.emitConstant(value);
    }

    fn advance(self: *Compiler) void {
        self.parser.previous = self.parser.current;

        while (true) {
            self.parser.current = self.scanner.scanToken();
            if (self.parser.current.token_type != .TOKEN_ERROR) {
                break;
            }
            self.errorAtCurrent("Unexpected token.");
        }
    }

    fn errorAtCurrent(self: *Compiler, message: []const u8) void {
        self.errorAt(message);
    }

    fn errorAt(self: *Compiler, message: []const u8) void {
        if (self.parser.panic_mode) return;

        self.parser.panic_mode = true;
        std.debug.print("[line {d}] Error", .{self.parser.current.line});

        if (self.parser.current.token_type == .TOKEN_EOF) {
            std.debug.print(" at end", .{});
        } else if (self.parser.current.token_type == .TOKEN_ERROR) {
            // Nothing.
        } else {
            std.debug.print(" at '{s}'", .{self.parser.current.lexeme});
        }

        std.debug.print(": {s}\n", .{message});
        self.parser.had_error = true;
    }

    fn consume(self: *Compiler, token_type: ScannerType.TokenType, message: []const u8) void {
        if (self.parser.current.token_type == token_type) {
            self.advance();
            return;
        }

        self.errorAtCurrent(message);
    }

    fn check(self: *Compiler, token_type: ScannerType.TokenType) bool {
        return self.parser.current.token_type == token_type;
    }

    fn match(self: *Compiler, token_type: ScannerType.TokenType) bool {
        if (!self.check(token_type)) return false;

        self.advance();
        return true;
    }

    fn emitOpCode(
        self: *Compiler,
        opcode: ChunkType.OpCode,
    ) !void {
        try self.emitByte(@backingInt(opcode));
    }

    fn emitByte(self: *Compiler, byte: u8) !void {
        try self.chunk.write(
            self.allocator,
            byte,
            self.parser.previous.line,
        );
    }

    fn emitBytes(
        self: *Compiler,
        opcode: ChunkType.OpCode,
        operand: u8,
    ) !void {
        try self.emitOpCode(opcode);
        try self.emitByte(operand);
    }

    fn endCompiler(self: *Compiler) !void {
        try self.emitReturn();
    }

    fn makeConstant(self: *Compiler, value: ValueType.Value) !u8 {
        const constant = try self.chunk.addConstant(self.allocator, value);
        if (constant > std.math.maxInt(u8)) {
            self.errorAt("Too many constants in one chunk.");
            return 0;
        }
        return @intCast(constant);
    }

    fn emitConstant(self: *Compiler, value: ValueType.Value) !void {
        const constant = try self.makeConstant(value);
        try self.emitBytes(.OP_CONSTANT, constant);
    }

    fn emitReturn(self: *Compiler) !void {
        try self.emitByte(.OP_RETURN);
    }
};
