const std = @import("std");
const ChunkType = @import("chunk.zig");
const ScannerType = @import("scanner.zig");

const DebugType = @import("debug.zig");

const ValueType = @import("value.zig");

const HeapType = @import("heap.zig");

const DEBUG_PRINT_CODE = @import("common.zig").DEBUG_PRINT_CODE;

pub const Parser = struct {
    current: ScannerType.Token,
    previous: ScannerType.Token,
    had_error: bool,
    panic_mode: bool,
};

pub const Precedence = enum(u8) {
    PREC_NONE,
    PREC_ASSIGNMENT, // =
    PREC_OR, // or
    PREC_AND, // and
    PREC_EQUALITY, // == !=
    PREC_COMPARISON, // < > <= >=
    PREC_TERM, // + -
    PREC_FACTOR, // * /
    PREC_UNARY, // ! -
    PREC_CALL, // . ()
    PREC_PRIMARY,
};

pub const Compiler = struct {
    scanner: ScannerType.Scanner,
    parser: Parser,

    heap: *HeapType.Heap,
    chunk: *ChunkType.Chunk,
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,

    const ParseFn = *const fn (*Compiler, bool) anyerror!void;

    const ParseRule = struct {
        prefix: ?ParseFn,
        infix: ?ParseFn,
        precedence: Precedence,
    };

    const rules = [_]ParseRule{
        // Single-character tokens.
        .{ .prefix = grouping, .infix = null, .precedence = .PREC_NONE }, // LEFT_PAREN
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // RIGHT_PAREN
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // LEFT_BRACE
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // RIGHT_BRACE
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // COMMA
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // DOT
        .{ .prefix = unary, .infix = binary, .precedence = .PREC_TERM }, // MINUS
        .{ .prefix = null, .infix = binary, .precedence = .PREC_TERM }, // PLUS
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // SEMICOLON
        .{ .prefix = null, .infix = binary, .precedence = .PREC_FACTOR }, // SLASH
        .{ .prefix = null, .infix = binary, .precedence = .PREC_FACTOR }, // STAR

        // One or two character tokens.
        .{ .prefix = unary, .infix = null, .precedence = .PREC_NONE }, // BANG
        .{ .prefix = null, .infix = binary, .precedence = .PREC_EQUALITY }, // BANG_EQUAL
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // EQUAL
        .{ .prefix = null, .infix = binary, .precedence = .PREC_EQUALITY }, // EQUAL_EQUAL
        .{ .prefix = null, .infix = binary, .precedence = .PREC_COMPARISON }, // GREATER
        .{ .prefix = null, .infix = binary, .precedence = .PREC_COMPARISON }, // GREATER_EQUAL
        .{ .prefix = null, .infix = binary, .precedence = .PREC_COMPARISON }, // LESS
        .{ .prefix = null, .infix = binary, .precedence = .PREC_COMPARISON }, // LESS_EQUAL

        // Literals.
        .{ .prefix = variable, .infix = null, .precedence = .PREC_NONE }, // IDENTIFIER
        .{ .prefix = string, .infix = null, .precedence = .PREC_NONE }, // STRING
        .{ .prefix = number, .infix = null, .precedence = .PREC_NONE }, // NUMBER

        // Keywords.
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // AND
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // CLASS
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // ELSE
        .{ .prefix = literal, .infix = null, .precedence = .PREC_NONE }, // FALSE
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // FOR
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // FUN
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // IF
        .{ .prefix = literal, .infix = null, .precedence = .PREC_NONE }, // NIL
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // OR
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // PRINT
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // RETURN
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // SUPER
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // THIS
        .{ .prefix = literal, .infix = null, .precedence = .PREC_NONE }, // TRUE
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // VAR
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // WHILE

        // Special tokens.
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // ERROR
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // EOF
    };

    pub fn init(
        allocator: std.mem.Allocator,
        writer: *std.Io.Writer,
        scanner: ScannerType.Scanner,
        chunk: *ChunkType.Chunk,
        heap: *HeapType.Heap,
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
            .heap = heap,
            .chunk = chunk,
            .allocator = allocator,
            .writer = writer,
        };
    }

    pub fn compile(self: *Compiler) !bool {
        try self.advance();
        while (true) {
            if (try self.match(.TOKEN_EOF)) break;
            try self.declaration();
        }
        try self.endCompiler();
        return !self.parser.had_error;
    }

    fn declaration(self: *Compiler) !void {
        if (try self.match(.TOKEN_VAR)) {
            try self.varDeclaration();
        } else {
            try self.statement();
        }
        if (self.parser.panic_mode) {
            try self.synchronize();
        }
    }

    fn statement(self: *Compiler) !void {
        if (try self.match(.TOKEN_PRINT)) {
            try self.printStatement();
        } else {
            try self.expressionStatement();
        }
    }

    fn printStatement(self: *Compiler) !void {
        try self.expression();
        try self.consume(.TOKEN_SEMICOLON, "Expect ';' after value.");
        try self.emitOpCode(.OP_PRINT);
    }

    fn expressionStatement(self: *Compiler) !void {
        try self.expression();
        try self.consume(.TOKEN_SEMICOLON, "Expect ';' after expression.");
        try self.emitOpCode(.OP_POP);
    }

    fn varDeclaration(self: *Compiler) !void {
        const global = try self.parseVariable("Expect variable name.");
        if (try self.match(.TOKEN_EQUAL)) {
            try self.expression();
        } else {
            try self.emitOpCode(.OP_NIL);
        }
        try self.consume(.TOKEN_SEMICOLON, "Expect ';' after variable declaration.");

        try self.defineVariable(global);
    }

    fn parseVariable(self: *Compiler, error_message: []const u8) !u8 {
        try self.consume(.TOKEN_IDENTIFIER, error_message);
        return try self.identifierConstant();
    }

    fn defineVariable(self: *Compiler, global: u8) !void {
        try self.emitBytes(.OP_DEFINE_GLOBAL, global);
    }

    fn identifierConstant(self: *Compiler) !u8 {
        const string_object = try self.heap.copyString(self.parser.previous.lexeme);

        return try self.makeConstant(ValueType.objVal(&string_object.obj));
    }

    fn variable(self: *Compiler, can_assign: bool) !void {
        try self.namedVariable(can_assign);
    }

    fn namedVariable(self: *Compiler, can_assign: bool) !void {
        const arg = try self.identifierConstant();
        if (can_assign and try self.match(.TOKEN_EQUAL)) {
            try self.expression();
            try self.emitBytes(.OP_SET_GLOBAL, arg);
        } else {
            try self.emitBytes(.OP_GET_GLOBAL, arg);
        }
    }

    fn expression(self: *Compiler) !void {
        try self.parsePrecedence(Precedence.PREC_ASSIGNMENT);
    }

    fn grouping(self: *Compiler, _: bool) !void {
        try self.expression();
        try self.consume(.TOKEN_RIGHT_PAREN, "Expect ')' after expression.");
    }

    fn unary(self: *Compiler, _: bool) !void {
        const operatorType = self.parser.previous.token_type;

        try self.parsePrecedence(.PREC_UNARY);

        switch (operatorType) {
            .TOKEN_BANG => try self.emitOpCode(.OP_NOT),
            .TOKEN_MINUS => try self.emitOpCode(.OP_NEGATE),
            else => unreachable,
        }
    }

    fn nextPrecedence(precedence: Precedence) Precedence {
        return @fromBackingInt(@intCast(@backingInt(precedence) + 1));
    }

    fn binary(self: *Compiler, _: bool) !void {
        const operator_type = self.parser.previous.token_type;
        const rule = getRule(operator_type);

        try self.parsePrecedence(nextPrecedence(rule.precedence));

        switch (operator_type) {
            .TOKEN_BANG_EQUAL => {
                try self.emitOpCode(ChunkType.OpCode.OP_EQUAL);
                try self.emitOpCode(ChunkType.OpCode.OP_NOT);
            },
            .TOKEN_EQUAL_EQUAL => try self.emitOpCode(ChunkType.OpCode.OP_EQUAL),
            .TOKEN_GREATER => try self.emitOpCode(ChunkType.OpCode.OP_GREATER),
            .TOKEN_GREATER_EQUAL => {
                try self.emitOpCode(ChunkType.OpCode.OP_LESS);
                try self.emitOpCode(ChunkType.OpCode.OP_NOT);
            },
            .TOKEN_LESS => try self.emitOpCode(ChunkType.OpCode.OP_LESS),
            .TOKEN_LESS_EQUAL => {
                try self.emitOpCode(ChunkType.OpCode.OP_GREATER);
                try self.emitOpCode(ChunkType.OpCode.OP_NOT);
            },
            .TOKEN_PLUS => try self.emitOpCode(ChunkType.OpCode.OP_ADD),
            .TOKEN_MINUS => try self.emitOpCode(ChunkType.OpCode.OP_SUBTRACT),
            .TOKEN_STAR => try self.emitOpCode(ChunkType.OpCode.OP_MULTIPLY),
            .TOKEN_SLASH => try self.emitOpCode(ChunkType.OpCode.OP_DIVIDE),
            else => unreachable, // Unreachable.
        }
    }

    fn getRule(token_type: ScannerType.TokenType) *const ParseRule {
        return &rules[@backingInt(token_type)];
    }

    fn parsePrecedence(
        self: *Compiler,
        precedence: Precedence,
    ) !void {
        try self.advance();

        const can_assign = @backingInt(precedence) <= @backingInt(Precedence.PREC_ASSIGNMENT);

        const rule = getRule(self.parser.previous.token_type);

        if (rule.prefix) |prefix| {
            try prefix(self, can_assign);
        } else {
            try self.errorAt(self.parser.previous, "Expect expression.");
            return;
        }

        while (@backingInt(precedence) <=
            @backingInt(getRule(
                self.parser.current.token_type,
            ).precedence))
        {
            try self.advance();

            const infix_rule = getRule(
                self.parser.previous.token_type,
            );

            if (infix_rule.infix) |infix| {
                try infix(self, can_assign);
            }
        }

        if (can_assign and try self.match(.TOKEN_EQUAL)) {
            try self.errorAt(self.parser.current, "Invalid assignment target.");
        }
    }

    fn string(self: *Compiler, _: bool) !void {
        const objectString = try self.heap.copyString(self.parser.previous.lexeme[1 .. self.parser.previous.lexeme.len - 1]);
        try self.emitConstant(ValueType.objVal(&objectString.obj));
    }

    fn number(self: *Compiler, _: bool) !void {
        const value = try std.fmt.parseFloat(f64, self.parser.previous.lexeme);
        try self.emitConstant(ValueType.numberVal(value));
    }

    fn literal(self: *Compiler, _: bool) !void {
        switch (self.parser.previous.token_type) {
            .TOKEN_FALSE => try self.emitOpCode(.OP_FALSE),
            .TOKEN_NIL => try self.emitOpCode(.OP_NIL),
            .TOKEN_TRUE => try self.emitOpCode(.OP_TRUE),
            else => return,
        }
    }

    fn advance(self: *Compiler) !void {
        self.parser.previous = self.parser.current;

        while (true) {
            self.parser.current = self.scanner.scanToken();
            if (self.parser.current.token_type != .TOKEN_ERROR) {
                break;
            }
            try self.errorAtCurrent("Unexpected token.");
        }
    }

    fn errorAtCurrent(self: *Compiler, message: []const u8) !void {
        try self.errorAt(self.parser.current, message);
    }

    fn errorAt(self: *Compiler, token: ScannerType.Token, message: []const u8) !void {
        if (self.parser.panic_mode) return;

        self.parser.panic_mode = true;
        try self.writer.print("[line {d}] Error", .{token.line});

        if (token.token_type == .TOKEN_EOF) {
            try self.writer.print(" at end", .{});
        } else if (token.token_type == .TOKEN_ERROR) {
            // Nothing.
        } else {
            try self.writer.print(" at '{s}'", .{token.lexeme});
        }

        try self.writer.print(": {s}\n", .{message});
        self.parser.had_error = true;
    }

    fn consume(self: *Compiler, token_type: ScannerType.TokenType, message: []const u8) !void {
        if (self.parser.current.token_type == token_type) {
            try self.advance();
            return;
        }

        try self.errorAtCurrent(message);
    }

    fn check(self: *Compiler, token_type: ScannerType.TokenType) bool {
        return self.parser.current.token_type == token_type;
    }

    fn match(self: *Compiler, token_type: ScannerType.TokenType) !bool {
        if (!self.check(token_type)) return false;

        try self.advance();
        return true;
    }

    fn synchronize(self: *Compiler) !void {
        self.parser.panic_mode = false;
        while (self.parser.current.token_type != .TOKEN_EOF) {
            if (self.parser.previous.token_type == .TOKEN_SEMICOLON) {
                return;
            }
            switch (self.parser.current.token_type) {
                .TOKEN_CLASS, .TOKEN_FUN, .TOKEN_VAR, .TOKEN_FOR, .TOKEN_IF, .TOKEN_WHILE, .TOKEN_PRINT, .TOKEN_RETURN => return,
                else => {
                    // do nothing
                },
            }
            try self.advance();
        }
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
        if (comptime DEBUG_PRINT_CODE) {
            if (!self.parser.had_error) {
                var disassembler = DebugType.Disassembler.init(self.writer);

                _ = try disassembler.disassembleChunk(
                    self.chunk.*,
                    "code",
                );
            }
        }
        try self.emitReturn();
    }

    fn makeConstant(self: *Compiler, value: ValueType.Value) !u8 {
        const constant = try self.chunk.addConstant(self.allocator, value);
        if (constant > std.math.maxInt(u8)) {
            try self.errorAtCurrent("Too many constants in one chunk.");
            return 0;
        }
        return @intCast(constant);
    }

    fn emitConstant(self: *Compiler, value: ValueType.Value) !void {
        const constant = try self.makeConstant(value);
        try self.emitBytes(.OP_CONSTANT, constant);
    }

    fn emitReturn(self: *Compiler) !void {
        try self.emitOpCode(ChunkType.OpCode.OP_RETURN);
    }
};
