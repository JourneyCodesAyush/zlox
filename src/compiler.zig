const std = @import("std");
const ChunkType = @import("chunk.zig");
const ScannerType = @import("scanner.zig");

const DebugType = @import("debug.zig");
const ObjectType = @import("object.zig");

const ValueType = @import("value.zig");

const HeapType = @import("heap.zig");

const DEBUG_PRINT_CODE = @import("common.zig").DEBUG_PRINT_CODE;

const Upvalue = struct {
    index: u8,
    is_local: bool,
};

const Local = struct {
    name: ScannerType.Token,
    depth: ?u32, // null = declared but not yet initialized
    is_captured: bool,
};

const ClassCompiler = struct {
    enclosing: ?*ClassCompiler,
    has_super_class: bool,
};

const Scope = struct {
    enclosing: ?*Scope,
    function: *ObjectType.ObjFunction,
    function_type: FunctionType,

    locals: [256]Local = undefined,
    count: usize = 0,
    upvalues: [256]Upvalue = undefined,
    depth: u32 = 0,

    fn init(
        enclosing: ?*Scope,
        function: *ObjectType.ObjFunction,
        function_type: FunctionType,
    ) Scope {
        var scope: Scope = .{
            .enclosing = enclosing,
            .function = function,
            .function_type = function_type,
        };

        const slot_name = if (function_type != .TYPE_FUNCTION)
            "this"
        else
            "";

        // Slot 0 holds the function being called. The empty name means
        // no identifier can ever resolve to it.
        scope.locals[0] = .{
            .name = .{ .token_type = .TOKEN_ERROR, .lexeme = slot_name, .line = 0 },
            .depth = 0,
            .is_captured = false,
        };
        scope.count = 1;

        return scope;
    }
};

/// Only 4 possible values, hence `u2`
const FunctionType = enum(u2) {
    TYPE_FUNCTION,
    TYPE_INITIALIZER,
    TYPE_METHOD,
    TYPE_SCRIPT,
};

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
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,

    scope: *Scope = undefined,
    current_class: ?*ClassCompiler = null,

    const ParseFn = *const fn (*Compiler, bool) anyerror!void;

    const ParseRule = struct {
        prefix: ?ParseFn,
        infix: ?ParseFn,
        precedence: Precedence,
    };

    const rules = [_]ParseRule{
        // Single-character tokens.
        .{ .prefix = grouping, .infix = call, .precedence = .PREC_CALL }, // LEFT_PAREN
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // RIGHT_PAREN
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // LEFT_BRACE
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // RIGHT_BRACE
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // COMMA
        .{ .prefix = null, .infix = dot, .precedence = .PREC_CALL }, // DOT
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
        .{ .prefix = null, .infix = logicalAnd, .precedence = .PREC_AND }, // AND
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // CLASS
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // ELSE
        .{ .prefix = literal, .infix = null, .precedence = .PREC_NONE }, // FALSE
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // FOR
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // FUN
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // IF
        .{ .prefix = literal, .infix = null, .precedence = .PREC_NONE }, // NIL
        .{ .prefix = null, .infix = logicalOr, .precedence = .PREC_OR }, // OR
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // PRINT
        .{ .prefix = null, .infix = null, .precedence = .PREC_NONE }, // RETURN
        .{ .prefix = super, .infix = null, .precedence = .PREC_NONE }, // SUPER
        .{ .prefix = this, .infix = null, .precedence = .PREC_NONE }, // THIS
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
            .allocator = allocator,
            .writer = writer,
        };
    }

    pub fn compile(self: *Compiler) !?*ObjectType.ObjFunction {
        var script = Scope.init(null, try self.heap.newFunction(), .TYPE_SCRIPT);
        self.scope = &script;

        try self.advance();
        while (true) {
            if (try self.match(.TOKEN_EOF)) break;
            try self.declaration();
        }
        const compiled = try self.endCompiler();
        if (self.parser.had_error) {
            return null;
        }
        return compiled;
    }

    fn currentChunk(self: *Compiler) *ChunkType.Chunk {
        return &self.scope.function.chunk;
    }

    fn declaration(self: *Compiler) !void {
        if (try self.match(.TOKEN_CLASS)) {
            try self.classDeclaration();
        } else if (try self.match(.TOKEN_FUN)) {
            try self.funDeclaration();
        } else if (try self.match(.TOKEN_VAR)) {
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
        } else if (try self.match(.TOKEN_FOR)) {
            try self.forStatement();
        } else if (try self.match(.TOKEN_IF)) {
            try self.ifStatement();
        } else if (try self.match(.TOKEN_RETURN)) {
            try self.returnStatement();
        } else if (try self.match(.TOKEN_WHILE)) {
            try self.whileStatement();
        } else if (try self.match(.TOKEN_LEFT_BRACE)) {
            self.beginScope();
            try self.block();
            try self.endScope();
        } else {
            try self.expressionStatement();
        }
    }

    fn printStatement(self: *Compiler) !void {
        try self.expression();
        try self.consume(.TOKEN_SEMICOLON, "Expect ';' after value.");
        try self.emitOpCode(.OP_PRINT);
    }

    fn returnStatement(self: *Compiler) !void {
        if (self.scope.function_type == .TYPE_SCRIPT) {
            try self.errorAt(self.parser.previous, "Can't return from top-level code.");
        }
        if (try self.match(.TOKEN_SEMICOLON)) {
            try self.emitReturn();
        } else {
            if (self.scope.function_type == .TYPE_INITIALIZER) {
                try self.errorAt(self.parser.previous, "Can't return a value from an initializer");
            }
            try self.expression();
            try self.consume(.TOKEN_SEMICOLON, "Expect ';' after return value.");
            try self.emitOpCode(.OP_RETURN);
        }
    }

    /// Work-around `anyerror` to break dependency loop
    ///
    /// TODO: replace with an exhaustive error-set
    fn whileStatement(self: *Compiler) anyerror!void {
        const loop_start = self.currentChunk().code.items.len;

        try self.consume(.TOKEN_LEFT_PAREN, "Expect '(' after 'while'.");
        try self.expression();
        try self.consume(.TOKEN_RIGHT_PAREN, "Expect ')' after condition.");

        const exit_jump = try self.emitJump(.OP_JUMP_IF_FALSE);
        try self.emitOpCode(.OP_POP);
        try self.statement();

        try self.emitLoop(loop_start);

        try self.patchJump(exit_jump);
        try self.emitOpCode(.OP_POP);
    }

    /// Work-around `anyerror` to break dependency loop
    ///
    /// TODO: replace with an exhaustive error-set
    fn forStatement(self: *Compiler) anyerror!void {
        // syntatic-sugar over `while` loops
        // for(var i = 0;i < 5;i+=1)
        // same as
        // {
        //  var i = 0;
        //  while(i < 5) {
        //      i += 1;
        //   }
        // }

        self.beginScope();

        try self.consume(.TOKEN_LEFT_PAREN, "Expect '(' after 'for'.");

        if (try self.match(.TOKEN_SEMICOLON)) {
            // no initializer
        } else if (try self.match(.TOKEN_VAR)) {
            try self.varDeclaration();
        } else {
            try self.expressionStatement();
        }

        var loop_start = self.currentChunk().code.items.len;

        var exit_jump: ?usize = null;
        if (!try self.match(.TOKEN_SEMICOLON)) {
            try self.expression();
            try self.consume(.TOKEN_SEMICOLON, "Expect ';' after loop condition.");

            // jump out of the loop if the condition is false
            exit_jump = try self.emitJump(.OP_JUMP_IF_FALSE);
            try self.emitOpCode(.OP_POP);
        }

        if (!try self.match(.TOKEN_RIGHT_PAREN)) {
            const body_jump = try self.emitJump(.OP_JUMP);
            const increment_start = self.currentChunk().code.items.len;

            try self.expression();

            try self.emitOpCode(.OP_POP);
            try self.consume(.TOKEN_RIGHT_PAREN, "Expect ')' after for clauses.");

            try self.emitLoop(loop_start);

            loop_start = increment_start;
            try self.patchJump(body_jump);
        }

        try self.statement();
        try self.emitLoop(loop_start);

        if (exit_jump) |jump| {
            try self.patchJump(jump);
            try self.emitOpCode(.OP_POP); // Condition
        }

        try self.endScope();
    }

    fn ifStatement(self: *Compiler) anyerror!void {
        try self.consume(.TOKEN_LEFT_PAREN, "Expect '(' after 'if'.");
        try self.expression();
        try self.consume(.TOKEN_RIGHT_PAREN, "Expect ')' after condition.");

        const thenJump = try self.emitJump(.OP_JUMP_IF_FALSE);
        try self.emitOpCode(.OP_POP);
        try self.statement();

        const elseJump = try self.emitJump(.OP_JUMP);

        try self.patchJump(thenJump);
        try self.emitOpCode(.OP_POP);

        if (try self.match(.TOKEN_ELSE)) try self.statement();

        try self.patchJump(elseJump);
    }

    fn emitLoop(self: *Compiler, loop_start: usize) !void {
        try self.emitOpCode(.OP_LOOP);

        const offset = self.currentChunk().code.items.len - loop_start + 2;
        if (offset > std.math.maxInt(u16)) {
            try self.errorAt(self.parser.previous, "Loop body too large.");
            return;
        }

        try self.emitByte(@intCast((offset >> 8) & 0xff));
        try self.emitByte(@intCast(offset & 0xff));
    }

    fn emitJump(self: *Compiler, instruction: ChunkType.OpCode) !usize {
        try self.emitOpCode(instruction);
        try self.emitByte(0xff);
        try self.emitByte(0xff);

        return self.currentChunk().code.items.len - 2;
    }

    fn patchJump(self: *Compiler, offset: usize) !void {
        const jump = self.currentChunk().code.items.len - offset - 2;
        if (jump > std.math.maxInt(u16)) {
            try self.errorAt(self.parser.previous, "Too much code to jump over.");
            return;
        }

        self.currentChunk().code.items[offset] = @intCast((jump >> 8) & 0xff);
        self.currentChunk().code.items[offset + 1] = @intCast(jump & 0xff);
    }

    fn logicalAnd(self: *Compiler, _: bool) !void {
        const end_jump = try self.emitJump(.OP_JUMP_IF_FALSE);
        try self.emitOpCode(.OP_POP);
        try self.parsePrecedence(.PREC_AND);
        try self.patchJump(end_jump);
    }

    fn logicalOr(self: *Compiler, _: bool) !void {
        const else_jump = try self.emitJump(.OP_JUMP_IF_FALSE);
        const end_jump = try self.emitJump(.OP_JUMP);

        try self.patchJump(else_jump);
        try self.emitOpCode(.OP_POP);

        try self.parsePrecedence(.PREC_OR);
        try self.patchJump(end_jump);
    }

    fn dot(self: *Compiler, can_assign: bool) !void {
        try self.consume(.TOKEN_IDENTIFIER, "Expect property name after '.'.");

        const name = try self.identifierConstant(self.parser.previous);

        if (can_assign and try self.match(.TOKEN_EQUAL)) {
            try self.expression();
            try self.emitOpCode(.OP_SET_PROPERTY);
            try self.emitByte(name);
        } else if (try self.match(.TOKEN_LEFT_PAREN)) {
            const arg_count = try self.argumentList();
            try self.emitOpCode(.OP_INVOKE);
            try self.emitByte(name);
            try self.emitByte(arg_count);
        } else {
            try self.emitOpCode(.OP_GET_PROPERTY);
            try self.emitByte(name);
        }
    }

    fn expressionStatement(self: *Compiler) !void {
        try self.expression();
        try self.consume(.TOKEN_SEMICOLON, "Expect ';' after expression.");
        try self.emitOpCode(.OP_POP);
    }

    fn beginScope(self: *Compiler) void {
        self.scope.depth += 1;
    }

    /// Work-around `anyerror` to break dependency loop
    ///
    /// TODO: replace with an exhaustive error-set
    fn block(self: *Compiler) anyerror!void {
        while (!self.check(.TOKEN_RIGHT_BRACE) and !self.check(.TOKEN_EOF)) {
            try self.declaration();
        }
        try self.consume(.TOKEN_RIGHT_BRACE, "Expect '}' after block.");
    }

    fn endScope(self: *Compiler) !void {
        self.scope.depth -= 1;

        while (self.scope.count > 0) {
            const depth = self.scope.locals[self.scope.count - 1].depth orelse break;
            if (depth <= self.scope.depth) break;

            if (self.scope.locals[self.scope.count - 1].is_captured) {
                try self.emitOpCode(.OP_CLOSE_UPVALUE);
            } else {
                try self.emitOpCode(.OP_POP);
            }
            self.scope.count -= 1;
        }
    }

    fn classDeclaration(self: *Compiler) !void {
        try self.consume(.TOKEN_IDENTIFIER, "Expect class name.");

        const class_name = self.parser.previous;

        const name_constant = try self.identifierConstant(self.parser.previous);

        try self.declareVariable();

        try self.emitOpCode(.OP_CLASS);
        try self.emitByte(name_constant);

        try self.defineVariable(name_constant);

        var class_compiler: ClassCompiler = .{ .enclosing = self.current_class, .has_super_class = false };
        self.current_class = &class_compiler;

        if (try self.match(.TOKEN_LESS)) {
            try self.consume(.TOKEN_IDENTIFIER, "Expect superclass name.");
            try self.variable(false);

            if (identifiersEqual(class_name, self.parser.previous)) {
                try self.errorAt(self.parser.previous, "A class can't inherit from itself.");
            }

            self.beginScope();
            try self.addLocal(syntheticToken("super"));
            try self.defineVariable(0);

            try self.namedVariable(class_name, false);
            try self.emitOpCode(.OP_INHERIT);
            self.current_class.?.has_super_class = true;
        }

        try self.namedVariable(class_name, false);
        try self.consume(.TOKEN_LEFT_BRACE, "Expect '{' before class body.");

        while (!self.check(.TOKEN_RIGHT_BRACE) and !self.check(.TOKEN_EOF)) {
            try self.method();
        }

        try self.consume(.TOKEN_RIGHT_BRACE, "Expect '}' after class body.");
        try self.emitOpCode(.OP_POP);

        if (self.current_class.?.has_super_class) {
            try self.endScope();
        }

        self.current_class = self.current_class.?.enclosing;
    }

    fn syntheticToken(comptime text: []const u8) ScannerType.Token {
        const token: ScannerType.Token = .{
            .token_type = .TOKEN_IDENTIFIER,
            .lexeme = text,
            .line = 0,
        };
        return token;
    }

    fn super(self: *Compiler, _: bool) !void {
        if (self.current_class) |class| {
            if (!class.has_super_class) {
                try self.errorAt(self.parser.previous, "Can't use 'super' in a class with no superclass.");
            }
        } else {
            try self.errorAt(self.parser.previous, "Can't use 'super' outside of a class.");
        }

        try self.consume(.TOKEN_DOT, "Expect '.' after 'super'.");
        try self.consume(.TOKEN_IDENTIFIER, "Expect superclass method name.");
        const name = try self.identifierConstant(self.parser.previous);

        try self.namedVariable(syntheticToken("this"), false);
        if (try self.match(.TOKEN_LEFT_PAREN)) {
            const arg_count = try self.argumentList();
            try self.namedVariable(syntheticToken("super"), false);
            try self.emitOpCode(.OP_SUPER_INVOKE);
            try self.emitByte(name);
            try self.emitByte(arg_count);
        } else {
            try self.namedVariable(syntheticToken("super"), false);
            try self.emitOpCode(.OP_GET_SUPER);
            try self.emitByte(name);
        }
    }

    fn method(self: *Compiler) !void {
        try self.consume(.TOKEN_IDENTIFIER, "Expect method name.");

        const constant = try self.identifierConstant(self.parser.previous);

        var function_type: FunctionType = .TYPE_METHOD;
        if (self.parser.previous.lexeme.len == 4 and std.mem.eql(u8, "init", self.parser.previous
            .lexeme))
        {
            function_type = .TYPE_INITIALIZER;
        }
        try self.functionBody(function_type);

        try self.emitOpCode(.OP_METHOD);
        try self.emitByte(constant);
    }

    fn this(self: *Compiler, _: bool) !void {
        if (self.current_class == null) {
            try self.errorAt(self.parser.previous, "Can't use 'this' outside of a class.");
            return;
        }
        try self.variable(false);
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

    fn funDeclaration(self: *Compiler) !void {
        const global = try self.parseVariable("Expect function name.");
        self.markInitialized();

        try self.functionBody(.TYPE_FUNCTION);
        try self.defineVariable(global);
    }

    fn functionBody(self: *Compiler, function_type: FunctionType) !void {
        var scope: Scope = Scope.init(self.scope, try self.heap.newFunction(), function_type);
        self.scope = &scope;

        if (function_type != .TYPE_SCRIPT) {
            self.scope.function.name = try self.heap.copyString(self.parser.previous.lexeme);
        }

        self.beginScope();

        try self.consume(.TOKEN_LEFT_PAREN, "Expect '(' after function name.");

        if (!self.check(.TOKEN_RIGHT_PAREN)) {
            while (true) {
                if (self.scope.function.arity == 255) {
                    try self.errorAtCurrent("Can't have more than 255 parameters.");
                } else {
                    self.scope.function.arity += 1;
                }
                const constant = try self.parseVariable("Expect parameter name.");
                try self.defineVariable(constant);
                if (!try self.match(.TOKEN_COMMA)) break;
            }
        }

        try self.consume(.TOKEN_RIGHT_PAREN, "Expect ')' after parameters.");
        try self.consume(.TOKEN_LEFT_BRACE, "Expect '{' before function body.");

        try self.block();

        const compiled = try self.endCompiler();

        try self.emitOpCode(.OP_CLOSURE);
        try self.emitByte(try self.makeConstant(ValueType.objVal(&compiled.obj)));

        for (scope.upvalues[0..scope.function.upvalue_count]) |upvalue| {
            try self.emitByte(if (upvalue.is_local) 1 else 0);
            try self.emitByte(upvalue.index);
        }
    }

    fn parseVariable(self: *Compiler, error_message: []const u8) !u8 {
        try self.consume(.TOKEN_IDENTIFIER, error_message);

        try self.declareVariable();
        if (self.scope.depth > 0) {
            return 0;
        }

        return try self.identifierConstant(self.parser.previous);
    }

    fn declareVariable(self: *Compiler) !void {
        if (self.scope.depth == 0) {
            return;
        }

        var i = self.scope.count;
        while (i > 0) {
            i -= 1;
            const local = &self.scope.locals[i];
            if (local.depth) |d| {
                if (d < self.scope.depth) break;
            }
            if (identifiersEqual(self.parser.previous, local.name)) {
                try self.errorAt(self.parser.previous, "Already a variable with this name in this scope.");
            }
        }

        try self.addLocal(self.parser.previous);
    }

    fn call(self: *Compiler, _: bool) !void {
        const arg_count = try self.argumentList();
        try self.emitOpCode(.OP_CALL);
        try self.emitByte(arg_count);
    }

    fn argumentList(self: *Compiler) !u8 {
        var arg_count: u8 = 0;
        if (!self.check(.TOKEN_RIGHT_PAREN)) {
            while (true) {
                try self.expression();
                if (arg_count == 255) {
                    try self.errorAt(self.parser.previous, "Can't have more than 255 arguments.");
                } else {
                    arg_count += 1;
                }
                if (!try self.match(.TOKEN_COMMA)) break;
            }
        }
        try self.consume(.TOKEN_RIGHT_PAREN, "Expect ')' after arguments.");
        return arg_count;
    }

    fn identifiersEqual(a: ScannerType.Token, b: ScannerType.Token) bool {
        if (a.lexeme.len != b.lexeme.len) return false;
        return std.mem.eql(u8, a.lexeme, b.lexeme);
    }

    fn addLocal(self: *Compiler, name: ScannerType.Token) !void {
        if (self.scope.count == self.scope.locals.len) {
            try self.errorAt(self.parser.previous, "Too many local variables in function.");
            return;
        }
        self.scope.locals[self.scope.count] = .{ .name = name, .depth = null, .is_captured = false };
        self.scope.count += 1;
    }

    fn defineVariable(self: *Compiler, global: u8) !void {
        if (self.scope.depth > 0) {
            self.markInitialized();
            return;
        }
        try self.emitBytes(.OP_DEFINE_GLOBAL, global);
    }

    fn markInitialized(self: *Compiler) void {
        if (self.scope.depth == 0) return;
        self.scope.locals[self.scope.count - 1].depth = self.scope.depth;
    }

    fn identifierConstant(self: *Compiler, name: ScannerType.Token) !u8 {
        const string_object = try self.heap.copyString(name.lexeme);

        return try self.makeConstant(ValueType.objVal(&string_object.obj));
    }

    fn variable(self: *Compiler, can_assign: bool) !void {
        try self.namedVariable(self.parser.previous, can_assign);
    }

    fn namedVariable(self: *Compiler, name: ScannerType.Token, can_assign: bool) !void {
        var arg: u8 = undefined;

        var get_op: ChunkType.OpCode = undefined;
        var set_op: ChunkType.OpCode = undefined;

        if (try self.resolveLocal(self.scope, name)) |slot| {
            arg = slot;
            get_op = .OP_GET_LOCAL;
            set_op = .OP_SET_LOCAL;
        } else if (try self.resolveUpvalue(self.scope, name)) |slot| {
            arg = slot;
            get_op = .OP_GET_UPVALUE;
            set_op = .OP_SET_UPVALUE;
        } else {
            arg = try self.identifierConstant(name);
            get_op = .OP_GET_GLOBAL;
            set_op = .OP_SET_GLOBAL;
        }

        if (can_assign and try self.match(.TOKEN_EQUAL)) {
            try self.expression();
            try self.emitOpCode(set_op);
            try self.emitByte(arg);
        } else {
            try self.emitOpCode(get_op);
            try self.emitByte(arg);
        }
    }

    fn resolveLocal(self: *Compiler, scope: *Scope, name: ScannerType.Token) !?u8 {
        var i = scope.count;

        while (i > 0) {
            i -= 1;
            const local = &scope.locals[i];

            if (identifiersEqual(name, local.name)) {
                if (local.depth == null) {
                    try self.errorAt(self.parser.previous, "Can't read local variable in its own initializer.");
                }
                return @intCast(i);
            }
        }
        return null;
    }

    fn resolveUpvalue(self: *Compiler, scope: *Scope, name: ScannerType.Token) !?u8 {
        const enclosing = scope.enclosing orelse return null;

        // Is the variable a local in the enclosing function?
        if (try self.resolveLocal(enclosing, name)) |local| {
            enclosing.locals[local].is_captured = true;
            return try self.addUpvalue(scope, local, true);
        }

        // Is the variable an upvalue of the enclosing function?
        if (try self.resolveUpvalue(enclosing, name)) |upvalue| {
            return try self.addUpvalue(scope, upvalue, false);
        }

        return null;
    }

    fn addUpvalue(self: *Compiler, scope: *Scope, index: u8, is_local: bool) !u8 {
        const upvalue_count = scope.function.upvalue_count;

        // Check if the function already has an upvalue that closes over the variable
        for (0..upvalue_count) |i| {
            const upvalue = scope.upvalues[i];

            if (upvalue.index == index and upvalue.is_local == is_local) {
                return @intCast(i);
            }
        }

        if (upvalue_count >= 256) {
            try self.errorAt(
                self.parser.previous,
                "Too many closure variables in function.",
            );
            return 0;
        }

        scope.upvalues[upvalue_count] = .{
            .index = index,
            .is_local = is_local,
        };

        scope.function.upvalue_count += 1;

        return @intCast(upvalue_count);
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
        try self.currentChunk().write(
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

    fn endCompiler(self: *Compiler) !*ObjectType.ObjFunction {
        try self.emitReturn();
        if (comptime DEBUG_PRINT_CODE) {
            if (!self.parser.had_error) {
                var disassembler = DebugType.Disassembler.init(self.writer);

                const name = if (self.scope.function.name) |name|
                    name.chars
                else
                    "<script>";

                _ = try disassembler.disassembleChunk(
                    self.currentChunk().*,
                    name,
                );
            }
        }
        const function = self.scope.function;
        if (self.scope.enclosing) |enclosing| self.scope = enclosing;
        return function;
    }

    fn makeConstant(self: *Compiler, value: ValueType.Value) !u8 {
        const constant = try self.currentChunk().addConstant(self.allocator, value);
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
        if (self.scope.function_type == .TYPE_INITIALIZER) {
            try self.emitOpCode(.OP_GET_LOCAL);
            try self.emitByte(0);
        } else {
            try self.emitOpCode(.OP_NIL);
        }

        try self.emitOpCode(ChunkType.OpCode.OP_RETURN);
    }
};
