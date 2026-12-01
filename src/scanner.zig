const std = @import("std");

pub const TokenType = enum(u8) {
    // Single-character tokens.
    TOKEN_LEFT_PAREN,
    TOKEN_RIGHT_PAREN,
    TOKEN_LEFT_BRACE,
    TOKEN_RIGHT_BRACE,
    TOKEN_COMMA,
    TOKEN_DOT,
    TOKEN_MINUS,
    TOKEN_PLUS,
    TOKEN_SEMICOLON,
    TOKEN_SLASH,
    TOKEN_STAR,

    // One or two character tokens.
    TOKEN_BANG,
    TOKEN_BANG_EQUAL,
    TOKEN_EQUAL,
    TOKEN_EQUAL_EQUAL,
    TOKEN_GREATER,
    TOKEN_GREATER_EQUAL,
    TOKEN_LESS,
    TOKEN_LESS_EQUAL,

    // Literals.
    TOKEN_IDENTIFIER,
    TOKEN_STRING,
    TOKEN_NUMBER,

    // Keywords.
    TOKEN_AND,
    TOKEN_CLASS,
    TOKEN_ELSE,
    TOKEN_FALSE,
    TOKEN_FOR,
    TOKEN_FUN,
    TOKEN_IF,
    TOKEN_NIL,
    TOKEN_OR,
    TOKEN_PRINT,
    TOKEN_RETURN,
    TOKEN_SUPER,
    TOKEN_THIS,
    TOKEN_TRUE,
    TOKEN_VAR,
    TOKEN_WHILE,

    TOKEN_ERROR,
    TOKEN_EOF,
};

pub const Token = struct {
    token_type: TokenType,
    lexeme: []const u8,
    line: usize,
};

pub const Scanner = struct {
    source: []const u8,
    start: usize = 0,
    current: usize = 0,
    line: usize = 1,

    pub fn init(source: []const u8) Scanner {
        return .{ .source = source };
    }

    pub fn scanToken(self: *Scanner) Token {
        self.skipWhiteSpace();
        self.start = self.current;

        if (self.isAtEnd()) return self.makeToken(TokenType.TOKEN_EOF);

        const c: u8 = self.advance();
        if (isAlpha(c)) return self.identifier();
        if (std.ascii.isDigit(c)) return self.number();

        switch (c) {
            '(' => return self.makeToken(TokenType.TOKEN_LEFT_PAREN),
            ')' => return self.makeToken(TokenType.TOKEN_RIGHT_PAREN),
            '{' => return self.makeToken(TokenType.TOKEN_LEFT_BRACE),
            '}' => return self.makeToken(TokenType.TOKEN_RIGHT_BRACE),
            ';' => return self.makeToken(TokenType.TOKEN_SEMICOLON),
            ',' => return self.makeToken(TokenType.TOKEN_COMMA),
            '.' => return self.makeToken(TokenType.TOKEN_DOT),
            '-' => return self.makeToken(TokenType.TOKEN_MINUS),
            '+' => return self.makeToken(TokenType.TOKEN_PLUS),
            '*' => return self.makeToken(TokenType.TOKEN_STAR),
            '!' => return self.makeToken(if (self.match('=')) TokenType.TOKEN_BANG_EQUAL else TokenType.TOKEN_BANG),
            '=' => return self.makeToken(if (self.match('=')) TokenType.TOKEN_EQUAL_EQUAL else TokenType.TOKEN_EQUAL),
            '<' => return self.makeToken(if (self.match('=')) TokenType.TOKEN_LESS_EQUAL else TokenType.TOKEN_LESS),
            '>' => return self.makeToken(if (self.match('=')) TokenType.TOKEN_GREATER_EQUAL else TokenType.TOKEN_GREATER),
            '\n' => {
                self.line += 1;
            },
            '/' => {
                if (self.match('/')) {
                    while (self.peek() != '\n' and !self.isAtEnd()) {
                        _ = self.advance();
                    }
                } else {
                    return self.makeToken(TokenType.TOKEN_SLASH);
                }
            },
            '"' => return self.string(),
            else => return self.errorToken("Unexpected character."),
        }

        return self.errorToken("Unexpected character.");
    }

    fn skipWhiteSpace(self: *Scanner) void {
        while (true) {
            const c = self.peek();
            switch (c) {
                ' ', '\r', '\t' => _ = self.advance(),
                '\n' => {
                    self.line += 1;
                    _ = self.advance();
                },
                '/' => {
                    if (self.peekNext() == '/') {
                        // A comment goes until the end of the line.
                        while (self.peek() != '\n' and !self.isAtEnd()) _ = self.advance();
                    } else {
                        return;
                    }
                },
                else => return,
            }
        }
    }

    fn isAtEnd(self: *Scanner) bool {
        return self.current == self.source.len;
    }

    fn advance(self: *Scanner) u8 {
        self.current += 1;
        return self.source[self.current - 1];
    }

    fn peek(self: *Scanner) u8 {
        if (self.isAtEnd()) return 0;
        return self.source[self.current];
    }

    fn peekNext(self: *Scanner) u8 {
        if (self.isAtEnd() or self.current + 1 >= self.source.len) return 0;
        return self.source[self.current + 1];
    }

    fn isAlpha(c: u8) bool {
        return std.ascii.isAlphabetic(c) or c == '_';
    }

    fn match(self: *Scanner, expected: u8) bool {
        if (self.isAtEnd())
            return false;

        if (self.source[self.current] != expected)
            return false;

        self.current += 1;
        return true;
    }

    fn makeToken(self: *Scanner, token_type: TokenType) Token {
        return Token{
            .token_type = token_type,
            .lexeme = self.source[self.start..self.current],
            .line = self.line,
        };
    }

    fn errorToken(self: *Scanner, message: []const u8) Token {
        return Token{
            .token_type = TokenType.TOKEN_ERROR,
            .lexeme = message,
            .line = self.line,
        };
    }

    fn string(self: *Scanner) Token {
        while (self.peek() != '"' and !self.isAtEnd()) {
            if (self.peek() == '\n') {
                self.line += 1;
            }
            _ = self.advance();
        }
        if (self.isAtEnd()) return self.errorToken("Unterminated string.");
        _ = self.advance();
        return self.makeToken(TokenType.TOKEN_STRING);
    }

    fn number(self: *Scanner) Token {
        while (std.ascii.isDigit(self.peek())) _ = self.advance();

        // Look for a fractional part.
        if (self.peek() == '.' and std.ascii.isDigit(self.peekNext())) {
            // Consume the ".".
            _ = self.advance();

            while (std.ascii.isDigit(self.peek())) {
                _ = self.advance();
            }
        }

        return self.makeToken(TokenType.TOKEN_NUMBER);
    }

    fn identifier(self: *Scanner) Token {
        while (isAlpha(self.peek()) or std.ascii.isDigit(self.peek())) _ = self.advance();
        return self.makeToken(self.identifierType());
    }

    fn identifierType(self: *Scanner) TokenType {
        switch (self.source[self.start]) {
            'a' => return self.checkKeyword(1, 2, "nd", TokenType.TOKEN_AND),
            'c' => return self.checkKeyword(1, 4, "lass", TokenType.TOKEN_CLASS),
            'e' => return self.checkKeyword(1, 3, "lse", TokenType.TOKEN_ELSE),
            'f' => {
                if (self.current - self.start > 1) {
                    switch (self.source[self.start + 1]) {
                        'a' => return self.checkKeyword(2, 3, "lse", TokenType.TOKEN_FALSE),
                        'o' => return self.checkKeyword(2, 1, "r", TokenType.TOKEN_FOR),
                        'u' => return self.checkKeyword(2, 1, "n", TokenType.TOKEN_FUN),
                        else => {},
                    }
                }
            },
            'i' => return self.checkKeyword(1, 1, "f", TokenType.TOKEN_IF),
            'n' => return self.checkKeyword(1, 2, "il", TokenType.TOKEN_NIL),
            'o' => return self.checkKeyword(1, 1, "r", TokenType.TOKEN_OR),
            'p' => return self.checkKeyword(1, 4, "rint", TokenType.TOKEN_PRINT),
            'r' => return self.checkKeyword(1, 5, "eturn", TokenType.TOKEN_RETURN),
            's' => return self.checkKeyword(1, 4, "uper", TokenType.TOKEN_SUPER),
            't' => {
                if (self.current - self.start > 1) {
                    switch (self.source[self.start + 1]) {
                        'h' => return self.checkKeyword(2, 2, "is", TokenType.TOKEN_THIS),
                        'r' => return self.checkKeyword(2, 2, "ue", TokenType.TOKEN_TRUE),
                        else => {},
                    }
                }
            },
            'v' => return self.checkKeyword(1, 2, "ar", TokenType.TOKEN_VAR),
            'w' => return self.checkKeyword(1, 4, "hile", TokenType.TOKEN_WHILE),
            else => {},
        }
        return TokenType.TOKEN_IDENTIFIER;
    }

    fn checkKeyword(
        self: *Scanner,
        start: usize,
        length: usize,
        rest: []const u8,
        token_type: TokenType,
    ) TokenType {
        const lexeme = self.source[self.start..self.current];
        if (lexeme.len == start + length and
            std.mem.eql(u8, lexeme[start..], rest)) return token_type;

        return TokenType.TOKEN_IDENTIFIER;
    }
};

test "scanner produces expected tokens" {
    const testing = std.testing;

    var scanner = Scanner.init("()");

    const left = scanner.scanToken();
    try testing.expectEqual(TokenType.TOKEN_LEFT_PAREN, left.token_type);
    try testing.expectEqualStrings("(", left.lexeme);

    const right = scanner.scanToken();
    try testing.expectEqual(TokenType.TOKEN_RIGHT_PAREN, right.token_type);
    try testing.expectEqualStrings(")", right.lexeme);

    const eof = scanner.scanToken();
    try testing.expectEqual(TokenType.TOKEN_EOF, eof.token_type);
}

test "single character tokens" {
    const testing = std.testing;

    var scanner = Scanner.init("(){};,.-+/*");

    const expected = [_]TokenType{
        .TOKEN_LEFT_PAREN,
        .TOKEN_RIGHT_PAREN,
        .TOKEN_LEFT_BRACE,
        .TOKEN_RIGHT_BRACE,
        .TOKEN_SEMICOLON,
        .TOKEN_COMMA,
        .TOKEN_DOT,
        .TOKEN_MINUS,
        .TOKEN_PLUS,
        .TOKEN_SLASH,
        .TOKEN_STAR,
        .TOKEN_EOF,
    };

    for (expected) |token_type| {
        const token = scanner.scanToken();
        try testing.expectEqual(token_type, token.token_type);
    }
}

test "one and two character operators" {
    const testing = std.testing;

    var scanner = Scanner.init("! != = == < <= > >=");

    const expected = [_]TokenType{
        .TOKEN_BANG,
        .TOKEN_BANG_EQUAL,
        .TOKEN_EQUAL,
        .TOKEN_EQUAL_EQUAL,
        .TOKEN_LESS,
        .TOKEN_LESS_EQUAL,
        .TOKEN_GREATER,
        .TOKEN_GREATER_EQUAL,
        .TOKEN_EOF,
    };

    for (expected) |token_type| {
        const token = scanner.scanToken();
        try testing.expectEqual(token_type, token.token_type);
    }
}

test "all keywords" {
    const testing = std.testing;

    var scanner = Scanner.init(
        "and class else false for fun if nil or print return super this true var while",
    );

    const expected = [_]TokenType{
        .TOKEN_AND,
        .TOKEN_CLASS,
        .TOKEN_ELSE,
        .TOKEN_FALSE,
        .TOKEN_FOR,
        .TOKEN_FUN,
        .TOKEN_IF,
        .TOKEN_NIL,
        .TOKEN_OR,
        .TOKEN_PRINT,
        .TOKEN_RETURN,
        .TOKEN_SUPER,
        .TOKEN_THIS,
        .TOKEN_TRUE,
        .TOKEN_VAR,
        .TOKEN_WHILE,
        .TOKEN_EOF,
    };

    for (expected) |token_type| {
        const token = scanner.scanToken();
        try testing.expectEqual(token_type, token.token_type);
    }
}

test "identifiers resembling keywords" {
    const testing = std.testing;

    var scanner = Scanner.init(
        "android classy elsewhere falsehood forget function " ++
            "iffy nils orange printer returns superclass " ++
            "thisIs trueValue variable whileLoop",
    );

    while (true) {
        const token = scanner.scanToken();

        if (token.token_type == .TOKEN_EOF) break;

        try testing.expectEqual(TokenType.TOKEN_IDENTIFIER, token.token_type);
    }
}

test "short keyword prefixes are identifiers" {
    const testing = std.testing;

    var scanner = Scanner.init("a c e f fo fu i n o p r s t th tr v w");

    while (true) {
        const token = scanner.scanToken();

        if (token.token_type == .TOKEN_EOF) break;

        try testing.expectEqual(TokenType.TOKEN_IDENTIFIER, token.token_type);
    }
}

test "integer numbers" {
    const testing = std.testing;

    var scanner = Scanner.init("0 1 123 999999");

    for (0..4) |_| {
        const token = scanner.scanToken();
        try testing.expectEqual(TokenType.TOKEN_NUMBER, token.token_type);
    }

    try testing.expectEqual(TokenType.TOKEN_EOF, scanner.scanToken().token_type);
}

test "floating point numbers" {
    const testing = std.testing;

    var scanner = Scanner.init("1.2 123.456 0.5");

    const expected = [_][]const u8{
        "1.2",
        "123.456",
        "0.5",
    };

    for (expected) |lexeme| {
        const token = scanner.scanToken();
        try testing.expectEqual(TokenType.TOKEN_NUMBER, token.token_type);
        try testing.expectEqualStrings(lexeme, token.lexeme);
    }
}

test "trailing decimal point is a separate token" {
    const testing = std.testing;

    var scanner = Scanner.init("123.");

    const number = scanner.scanToken();
    try testing.expectEqual(TokenType.TOKEN_NUMBER, number.token_type);
    try testing.expectEqualStrings("123", number.lexeme);

    const dot = scanner.scanToken();
    try testing.expectEqual(TokenType.TOKEN_DOT, dot.token_type);
}

test "string literals" {
    const testing = std.testing;

    var scanner = Scanner.init("\"hello\" \"world\"");

    const first = scanner.scanToken();
    try testing.expectEqual(TokenType.TOKEN_STRING, first.token_type);
    try testing.expectEqualStrings("\"hello\"", first.lexeme);

    const second = scanner.scanToken();
    try testing.expectEqual(TokenType.TOKEN_STRING, second.token_type);
    try testing.expectEqualStrings("\"world\"", second.lexeme);
}

test "empty string" {
    const testing = std.testing;

    var scanner = Scanner.init("\"\"");

    const token = scanner.scanToken();

    try testing.expectEqual(TokenType.TOKEN_STRING, token.token_type);
    try testing.expectEqualStrings("\"\"", token.lexeme);
}

test "unterminated string" {
    const testing = std.testing;

    var scanner = Scanner.init("\"hello");

    const token = scanner.scanToken();

    try testing.expectEqual(TokenType.TOKEN_ERROR, token.token_type);
    try testing.expectEqualStrings("Unterminated string.", token.lexeme);
}

test "single line comments" {
    const testing = std.testing;

    var scanner = Scanner.init("123 // this is a comment\n456");

    const first = scanner.scanToken();
    try testing.expectEqualStrings("123", first.lexeme);

    const second = scanner.scanToken();

    try testing.expectEqualStrings("456", second.lexeme);
}

test "whitespace between tokens" {
    const testing = std.testing;

    var scanner = Scanner.init("   123     +     456   ");

    try testing.expectEqual(TokenType.TOKEN_NUMBER, scanner.scanToken().token_type);
    try testing.expectEqual(TokenType.TOKEN_PLUS, scanner.scanToken().token_type);
    try testing.expectEqual(TokenType.TOKEN_NUMBER, scanner.scanToken().token_type);
    try testing.expectEqual(TokenType.TOKEN_EOF, scanner.scanToken().token_type);
}

test "line numbers are tracked" {
    const testing = std.testing;

    var scanner = Scanner.init("123\n456\n789");

    const first = scanner.scanToken();
    try testing.expectEqual(@as(usize, 1), first.line);

    const second = scanner.scanToken();
    try testing.expectEqual(@as(usize, 2), second.line);

    const third = scanner.scanToken();
    try testing.expectEqual(@as(usize, 3), third.line);
}

test "multiline strings update line numbers" {
    const testing = std.testing;

    var scanner = Scanner.init("\"hello\nworld\"\n123");

    const string_token = scanner.scanToken();

    try testing.expectEqual(TokenType.TOKEN_STRING, string_token.token_type);
    try testing.expectEqual(@as(usize, 2), string_token.line);

    const number = scanner.scanToken();

    try testing.expectEqual(@as(usize, 3), number.line);
}

test "empty source produces EOF" {
    const testing = std.testing;

    var scanner = Scanner.init("");

    const token = scanner.scanToken();

    try testing.expectEqual(TokenType.TOKEN_EOF, token.token_type);
    try testing.expectEqualStrings("", token.lexeme);
}

test "EOF remains stable" {
    const testing = std.testing;

    var scanner = Scanner.init("");

    for (0..5) |_| {
        try testing.expectEqual(
            TokenType.TOKEN_EOF,
            scanner.scanToken().token_type,
        );
    }
}

test "unexpected characters produce errors" {
    const testing = std.testing;

    var scanner = Scanner.init("@");

    const token = scanner.scanToken();

    try testing.expectEqual(TokenType.TOKEN_ERROR, token.token_type);
    try testing.expectEqualStrings("Unexpected character.", token.lexeme);
}

test "comment followed by token on next line" {
    const testing = std.testing;

    var scanner = Scanner.init("// comment\nvar");

    const token = scanner.scanToken();

    try testing.expectEqual(TokenType.TOKEN_VAR, token.token_type);
    try testing.expectEqual(@as(usize, 2), token.line);
}
