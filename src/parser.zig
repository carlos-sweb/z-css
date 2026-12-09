//! CSS Syntax Module Level 3 parser (§5): component values, rules, declarations.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tok = @import("tokenizer.zig");
const limits = @import("limits.zig");

pub const Token = tok.Token;
pub const Kind = tok.Kind;

pub const ComponentValue = union(enum) {
    token: Token,
    function: Function,
    simple_block: SimpleBlock,
};

pub const Function = struct {
    /// Token spanning `name(` including the opening parenthesis.
    name_token: Token,
    value: []ComponentValue,
};

pub const SimpleBlock = struct {
    /// `{` `[` or `(` token that opened the block.
    associated: Token,
    value: []ComponentValue,
};

pub const Declaration = struct {
    name_token: Token,
    value: []ComponentValue,
    important: bool,
};

pub const QualifiedRule = struct {
    prelude: []ComponentValue,
    declarations: []Declaration,
    child_rules: []Rule,
};

pub const AtRule = struct {
    name_token: Token,
    prelude: []ComponentValue,
    declarations: []Declaration,
    child_rules: []Rule,
    has_block: bool,
};

pub const Rule = union(enum) {
    qualified: QualifiedRule,
    at: AtRule,
};

pub const Stylesheet = struct {
    arena: std.heap.ArenaAllocator,
    source: []const u8,
    rules: []Rule,

    pub fn deinit(self: *Stylesheet) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn nameOf(self: Stylesheet, t: Token) []const u8 {
        return t.lexeme(self.source);
    }
};

pub const ParseError = error{ OutOfMemory, SourceTooLong };

pub fn cloneComponentValues(allocator: Allocator, cvs: []const ComponentValue) ParseError![]ComponentValue {
    return cloneComponentValuesDepth(allocator, cvs, 0);
}

fn cloneComponentValuesDepth(allocator: Allocator, cvs: []const ComponentValue, depth: u32) ParseError![]ComponentValue {
    if (cvs.len == 0 or depth >= limits.MAX_PARSE_DEPTH) return &.{};
    const out = try allocator.alloc(ComponentValue, cvs.len);
    for (cvs, out) |cv, *dst| {
        dst.* = switch (cv) {
            .token => |t| .{ .token = t },
            .function => |f| .{ .function = .{
                .name_token = f.name_token,
                .value = try cloneComponentValuesDepth(allocator, f.value, depth + 1),
            } },
            .simple_block => |b| .{ .simple_block = .{
                .associated = b.associated,
                .value = try cloneComponentValuesDepth(allocator, b.value, depth + 1),
            } },
        };
    }
    return out;
}

pub fn stripImportantSlice(source: []const u8, items: []const ComponentValue) struct { len: usize, important: bool } {
    var n = items.len;
    while (n > 0) {
        switch (items[n - 1]) {
            .token => |t| if (t.kind == .whitespace) {
                n -= 1;
                continue;
            },
            else => {},
        }
        break;
    }
    if (n == 0) return .{ .len = items.len, .important = false };
    const ident = switch (items[n - 1]) {
        .token => |t| t,
        else => return .{ .len = items.len, .important = false },
    };
    if (ident.kind != .ident) return .{ .len = items.len, .important = false };
    const lex = ident.lexeme(source);
    if (lex.len != 9 or !std.ascii.eqlIgnoreCase(lex, "important")) {
        return .{ .len = items.len, .important = false };
    }
    n -= 1;
    while (n > 0) {
        switch (items[n - 1]) {
            .token => |t| if (t.kind == .whitespace) {
                n -= 1;
                continue;
            },
            else => {},
        }
        break;
    }
    if (n == 0) return .{ .len = items.len, .important = false };
    const bang = switch (items[n - 1]) {
        .token => |t| t,
        else => return .{ .len = items.len, .important = false },
    };
    if (!(bang.kind == .delim and bang.delim == '!')) {
        return .{ .len = items.len, .important = false };
    }
    n -= 1;
    while (n > 0) {
        switch (items[n - 1]) {
            .token => |t| if (t.kind == .whitespace) {
                n -= 1;
                continue;
            },
            else => {},
        }
        break;
    }
    return .{ .len = n, .important = true };
}

fn stripImportant(source: []const u8, value: *std.ArrayList(ComponentValue)) bool {
    const res = stripImportantSlice(source, value.items);
    if (res.important) value.items.len = res.len;
    return res.important;
}

const Parser = struct {
    source: []const u8,
    tokens: []const Token,
    i: usize = 0,
    allocator: Allocator,
    depth: u32 = 0,

    fn next(self: *Parser) Token {
        if (self.i >= self.tokens.len) {
            const end: u32 = @intCast(self.source.len);
            return .{ .kind = .eof, .start = end, .end = end };
        }
        const t = self.tokens[self.i];
        self.i += 1;
        return t;
    }

    fn peek(self: Parser) Token {
        if (self.i >= self.tokens.len) {
            const end: u32 = @intCast(self.source.len);
            return .{ .kind = .eof, .start = end, .end = end };
        }
        return self.tokens[self.i];
    }

    fn reconsume(self: *Parser) void {
        if (self.i > 0) self.i -= 1;
    }

    fn skipWhitespace(self: *Parser) void {
        while (self.peek().kind == .whitespace) _ = self.next();
    }

    fn atEof(self: Parser) bool {
        return self.peek().kind == .eof;
    }

    fn consumeComponentValue(self: *Parser) ParseError!ComponentValue {
        const t = self.next();
        return switch (t.kind) {
            .left_curly, .left_square, .left_paren => .{ .simple_block = try self.consumeSimpleBlock(t) },
            .function => .{ .function = try self.consumeFunction(t) },
            else => .{ .token = t },
        };
    }

    fn skipUntil(self: *Parser, ending: Kind) void {
        var nest: u32 = 0;
        while (true) {
            const t = self.next();
            if (t.kind == .eof) return;
            switch (t.kind) {
                .function, .left_curly, .left_square, .left_paren => nest += 1,
                .right_curly, .right_square, .right_paren => {
                    if (t.kind == ending and nest == 0) return;
                    if (nest > 0) nest -= 1;
                },
                else => {},
            }
        }
    }

    fn consumeSimpleBlock(self: *Parser, associated: Token) ParseError!SimpleBlock {
        const ending: Kind = switch (associated.kind) {
            .left_curly => .right_curly,
            .left_square => .right_square,
            .left_paren => .right_paren,
            else => .right_curly,
        };
        if (self.depth >= limits.MAX_PARSE_DEPTH) {
            self.skipUntil(ending);
            return .{ .associated = associated, .value = &.{} };
        }
        self.depth += 1;
        defer self.depth -= 1;
        var values: std.ArrayList(ComponentValue) = .empty;
        try values.ensureTotalCapacity(self.allocator, 8);
        while (true) {
            const t = self.peek();
            if (t.kind == ending) {
                _ = self.next();
                break;
            }
            if (t.kind == .eof) break; // parse error: unclosed block
            try values.append(self.allocator, try self.consumeComponentValue());
        }
        return .{
            .associated = associated,
            .value = try values.toOwnedSlice(self.allocator),
        };
    }

    fn consumeFunction(self: *Parser, name_token: Token) ParseError!Function {
        if (self.depth >= limits.MAX_PARSE_DEPTH) {
            self.skipUntil(.right_paren);
            return .{ .name_token = name_token, .value = &.{} };
        }
        self.depth += 1;
        defer self.depth -= 1;
        var values: std.ArrayList(ComponentValue) = .empty;
        try values.ensureTotalCapacity(self.allocator, 8);
        while (true) {
            const t = self.peek();
            if (t.kind == .right_paren) {
                _ = self.next();
                break;
            }
            if (t.kind == .eof) break; // parse error: unclosed function
            try values.append(self.allocator, try self.consumeComponentValue());
        }
        return .{
            .name_token = name_token,
            .value = try values.toOwnedSlice(self.allocator),
        };
    }

    fn consumeAListOfRules(self: *Parser, top_level: bool) ParseError![]Rule {
        var rules: std.ArrayList(Rule) = .empty;
        try rules.ensureTotalCapacity(self.allocator, @max(self.tokens.len / 16, 4));
        const State = enum { next, cdo_cdc, at_rule, qualified };
        sw: switch (State.next) {
            .next => {
                const t = self.next();
                switch (t.kind) {
                    .whitespace => continue :sw .next,
                    .eof => {},
                    .cdo, .cdc => continue :sw .cdo_cdc,
                    .at_keyword => continue :sw .at_rule,
                    else => continue :sw .qualified,
                }
            },
            .cdo_cdc => {
                if (top_level) continue :sw .next;
                continue :sw .qualified;
            },
            .at_rule => {
                self.reconsume();
                try rules.append(self.allocator, .{ .at = try self.consumeAtRule() });
                continue :sw .next;
            },
            .qualified => {
                self.reconsume();
                if (try self.consumeQualifiedRule()) |rule| {
                    try rules.append(self.allocator, .{ .qualified = rule });
                }
                continue :sw .next;
            },
        }
        return rules.toOwnedSlice(self.allocator);
    }

    fn consumeAtRule(self: *Parser) ParseError!AtRule {
        const name_token = self.next();
        var prelude: std.ArrayList(ComponentValue) = .empty;
        while (true) {
            const t = self.peek();
            switch (t.kind) {
                .semicolon => {
                    _ = self.next();
                    return .{
                        .name_token = name_token,
                        .prelude = try prelude.toOwnedSlice(self.allocator),
                        .declarations = &.{},
                        .child_rules = &.{},
                        .has_block = false,
                    };
                },
                .eof => {
                    return .{
                        .name_token = name_token,
                        .prelude = try prelude.toOwnedSlice(self.allocator),
                        .declarations = &.{},
                        .child_rules = &.{},
                        .has_block = false,
                    };
                },
                .left_curly => {
                    _ = self.next();
                    const block = try self.consumeStyleBlockContents(.right_curly);
                    return .{
                        .name_token = name_token,
                        .prelude = try prelude.toOwnedSlice(self.allocator),
                        .declarations = block.declarations,
                        .child_rules = block.child_rules,
                        .has_block = true,
                    };
                },
                else => {
                    try prelude.append(self.allocator, try self.consumeComponentValue());
                },
            }
        }
    }

    fn consumeQualifiedRule(self: *Parser) ParseError!?QualifiedRule {
        var prelude: std.ArrayList(ComponentValue) = .empty;
        try prelude.ensureTotalCapacity(self.allocator, 8);
        while (true) {
            const t = self.peek();
            switch (t.kind) {
                .eof => {
                    // parse error: no block
                    return null;
                },
                .left_curly => {
                    _ = self.next();
                    const block = try self.consumeStyleBlockContents(.right_curly);
                    return .{
                        .prelude = try prelude.toOwnedSlice(self.allocator),
                        .declarations = block.declarations,
                        .child_rules = block.child_rules,
                    };
                },
                else => {
                    try prelude.append(self.allocator, try self.consumeComponentValue());
                },
            }
        }
    }

    const StyleBlock = struct {
        declarations: []Declaration,
        child_rules: []Rule,
    };

    fn consumeStyleBlockContents(self: *Parser, ending: Kind) ParseError!StyleBlock {
        if (self.depth >= limits.MAX_PARSE_DEPTH) {
            self.skipUntil(ending);
            return .{ .declarations = &.{}, .child_rules = &.{} };
        }
        self.depth += 1;
        defer self.depth -= 1;
        var declarations: std.ArrayList(Declaration) = .empty;
        var child_rules: std.ArrayList(Rule) = .empty;
        const State = enum { next, at_rule, ident, nested_or_bad };
        sw: switch (State.next) {
            .next => {
                const t = self.next();
                switch (t.kind) {
                    .whitespace, .semicolon => continue :sw .next,
                    .eof => {},
                    .at_keyword => continue :sw .at_rule,
                    .ident => continue :sw .ident,
                    else => {
                        if (t.kind == ending) {} else continue :sw .nested_or_bad;
                    },
                }
            },
            .at_rule => {
                self.reconsume();
                try child_rules.append(self.allocator, .{ .at = try self.consumeAtRule() });
                continue :sw .next;
            },
            .ident => {
                self.reconsume();
                const saved = self.i;
                if (try self.tryConsumeDeclaration()) |decl| {
                    try declarations.append(self.allocator, decl);
                    continue :sw .next;
                }
                self.i = saved;
                if (try self.consumeQualifiedRuleUntil(ending)) |rule| {
                    try child_rules.append(self.allocator, .{ .qualified = rule });
                } else {
                    self.consumeBadDeclarationRemnants(ending);
                }
                continue :sw .next;
            },
            .nested_or_bad => {
                self.reconsume();
                if (try self.consumeQualifiedRuleUntil(ending)) |rule| {
                    try child_rules.append(self.allocator, .{ .qualified = rule });
                } else {
                    self.consumeBadDeclarationRemnants(ending);
                }
                continue :sw .next;
            },
        }
        return .{
            .declarations = try declarations.toOwnedSlice(self.allocator),
            .child_rules = try child_rules.toOwnedSlice(self.allocator),
        };
    }

    fn consumeQualifiedRuleUntil(self: *Parser, ending: Kind) ParseError!?QualifiedRule {
        const saved = self.i;
        var prelude: std.ArrayList(ComponentValue) = .empty;
        while (true) {
            const t = self.peek();
            if (t.kind == .eof or t.kind == ending) {
                self.i = saved;
                return null;
            }
            if (t.kind == .left_curly) {
                _ = self.next();
                const block = try self.consumeStyleBlockContents(.right_curly);
                return .{
                    .prelude = try prelude.toOwnedSlice(self.allocator),
                    .declarations = block.declarations,
                    .child_rules = block.child_rules,
                };
            }
            try prelude.append(self.allocator, try self.consumeComponentValue());
        }
    }

    fn tryConsumeDeclaration(self: *Parser) ParseError!?Declaration {
        const name = self.peek();
        if (name.kind != .ident) return null;
        _ = self.next();
        self.skipWhitespace();
        if (self.peek().kind != .colon) return null;
        _ = self.next();

        var value: std.ArrayList(ComponentValue) = .empty;
        try value.ensureTotalCapacity(self.allocator, 8);
        while (true) {
            const t = self.peek();
            if (t.kind == .eof or t.kind == .semicolon or t.kind == .right_curly) break;
            try value.append(self.allocator, try self.consumeComponentValue());
        }
        const important = stripImportant(self.source, &value);
        return .{
            .name_token = name,
            .value = try value.toOwnedSlice(self.allocator),
            .important = important,
        };
    }

    fn consumeBadDeclarationRemnants(self: *Parser, ending: Kind) void {
        var depth: usize = 0;
        while (true) {
            const t = self.next();
            switch (t.kind) {
                .eof => return,
                .semicolon => if (depth == 0) return,
                .left_curly, .left_square, .left_paren, .function => depth += 1,
                .right_curly, .right_square, .right_paren => {
                    if (t.kind == ending and depth == 0) {
                        self.reconsume();
                        return;
                    }
                    if (depth > 0) depth -= 1;
                },
                else => {},
            }
        }
    }

    fn consumeDeclarationList(self: *Parser) ParseError![]Declaration {
        var declarations: std.ArrayList(Declaration) = .empty;
        while (true) {
            const t = self.next();
            switch (t.kind) {
                .whitespace, .semicolon => continue,
                .eof => break,
                .ident => {
                    self.reconsume();
                    const saved = self.i;
                    if (try self.tryConsumeDeclaration()) |decl| {
                        try declarations.append(self.allocator, decl);
                    } else {
                        self.i = saved;
                        self.consumeBadDeclarationRemnants(.eof);
                    }
                },
                else => self.consumeBadDeclarationRemnants(.eof),
            }
        }
        return declarations.toOwnedSlice(self.allocator);
    }
};

pub fn parseComponentValueList(
    allocator: Allocator,
    source: []const u8,
    tokens: []const Token,
) ParseError![]ComponentValue {
    var p = Parser{
        .source = source,
        .tokens = tokens,
        .allocator = allocator,
    };
    var values: std.ArrayList(ComponentValue) = .empty;
    while (true) {
        if (p.peek().kind == .eof) break;
        try values.append(allocator, try p.consumeComponentValue());
    }
    return values.toOwnedSlice(allocator);
}

pub fn parseStylesheet(gpa: Allocator, source: []const u8) ParseError!Stylesheet {
    if (source.len > std.math.maxInt(u32)) return error.SourceTooLong;

    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();

    const owned = try tok.prepareInput(a, source);
    const tokens = try tok.tokenizeAll(a, owned);

    var p = Parser{
        .source = owned,
        .tokens = tokens,
        .allocator = a,
    };
    const rules = try p.consumeAListOfRules(true);
    return .{
        .arena = arena,
        .source = owned,
        .rules = rules,
    };
}

pub fn parseDeclarationList(gpa: Allocator, source: []const u8) ParseError!Stylesheet {
    if (source.len > std.math.maxInt(u32)) return error.SourceTooLong;

    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();

    const owned = try tok.prepareInput(a, source);
    const tokens = try tok.tokenizeAll(a, owned);

    var p = Parser{
        .source = owned,
        .tokens = tokens,
        .allocator = a,
    };
    const decls = try p.consumeDeclarationList();
    const rules = try a.alloc(Rule, 1);
    rules[0] = .{
        .qualified = .{
            .prelude = &.{},
            .declarations = decls,
            .child_rules = &.{},
        },
    };
    return .{
        .arena = arena,
        .source = owned,
        .rules = rules,
    };
}

fn preludeText(source: []const u8, prelude: []const ComponentValue) []const u8 {
    if (prelude.len == 0) return "";
    const start = switch (prelude[0]) {
        .token => |t| t.start,
        .function => |f| f.name_token.start,
        .simple_block => |b| b.associated.start,
    };
    const last = prelude[prelude.len - 1];
    const end: u32 = switch (last) {
        .token => |t| t.end,
        .function => |f| blk: {
            if (f.value.len == 0) break :blk f.name_token.end + 1;
            break :blk spanEnd(f.value[f.value.len - 1]) + 1;
        },
        .simple_block => |b| blk: {
            if (b.value.len == 0) break :blk b.associated.end + 1;
            break :blk spanEnd(b.value[b.value.len - 1]) + 1;
        },
    };
    const s: usize = start;
    const e: usize = @min(end, source.len);
    if (s >= e) return "";
    return source[s..e];
}

fn spanEnd(cv: ComponentValue) u32 {
    return switch (cv) {
        .token => |t| t.end,
        .function => |f| if (f.value.len == 0) f.name_token.end else spanEnd(f.value[f.value.len - 1]),
        .simple_block => |b| if (b.value.len == 0) b.associated.end else spanEnd(b.value[b.value.len - 1]),
    };
}

pub fn rulePreludeSlice(source: []const u8, prelude: []const ComponentValue) []const u8 {
    return preludeText(source, prelude);
}

test "parse simple style rule" {
    const gpa = std.testing.allocator;
    var sheet = try parseStylesheet(gpa, "h1 { color: red; }");
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 1), sheet.rules.len);
    const rule = sheet.rules[0].qualified;
    try std.testing.expectEqual(@as(usize, 1), rule.declarations.len);
    try std.testing.expectEqualStrings("color", rule.declarations[0].name_token.lexeme(sheet.source));
    try std.testing.expect(!rule.declarations[0].important);
}

test "parse important and custom properties" {
    const gpa = std.testing.allocator;
    var sheet = try parseStylesheet(gpa, ".x { --a: 1; margin: 0 !important; }");
    defer sheet.deinit();
    const decls = sheet.rules[0].qualified.declarations;
    try std.testing.expectEqual(@as(usize, 2), decls.len);
    try std.testing.expectEqualStrings("--a", decls[0].name_token.lexeme(sheet.source));
    try std.testing.expect(decls[1].important);
}

test "parse at-rule with nested style rule" {
    const gpa = std.testing.allocator;
    var sheet = try parseStylesheet(gpa, "@media screen { a { color: blue } }");
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 1), sheet.rules.len);
    const at = sheet.rules[0].at;
    try std.testing.expect(at.has_block);
    try std.testing.expectEqual(@as(usize, 1), at.child_rules.len);
    try std.testing.expectEqual(@as(usize, 1), at.child_rules[0].qualified.declarations.len);
}

test "parse @import without block" {
    const gpa = std.testing.allocator;
    var sheet = try parseStylesheet(gpa, "@import url(x.css); h1{x:1}");
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 2), sheet.rules.len);
    try std.testing.expect(!sheet.rules[0].at.has_block);
}

test "malformed rule without block is dropped" {
    const gpa = std.testing.allocator;
    var sheet = try parseStylesheet(gpa, "h1 color: red");
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 0), sheet.rules.len);
}

test "bad declaration recovered; next declaration kept" {
    const gpa = std.testing.allocator;
    var sheet = try parseStylesheet(gpa, "a { :oops; color: green; }");
    defer sheet.deinit();
    const decls = sheet.rules[0].qualified.declarations;
    try std.testing.expectEqual(@as(usize, 1), decls.len);
    try std.testing.expectEqualStrings("color", decls[0].name_token.lexeme(sheet.source));
}

test "unclosed block still yields rule" {
    const gpa = std.testing.allocator;
    var sheet = try parseStylesheet(gpa, "div { color: red");
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 1), sheet.rules.len);
    try std.testing.expectEqual(@as(usize, 1), sheet.rules[0].qualified.declarations.len);
}

test "nested style rule" {
    const gpa = std.testing.allocator;
    var sheet = try parseStylesheet(gpa, "div { span { color: red } }");
    defer sheet.deinit();
    const q = sheet.rules[0].qualified;
    try std.testing.expectEqual(@as(usize, 1), q.child_rules.len);
    try std.testing.expectEqual(@as(usize, 1), q.child_rules[0].qualified.declarations.len);
}

test "CDO CDC ignored at top level" {
    const gpa = std.testing.allocator;
    var sheet = try parseStylesheet(gpa, "<!-- a {x:1} -->");
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 1), sheet.rules.len);
}

test "parse declaration list (style attribute)" {
    const gpa = std.testing.allocator;
    var sheet = try parseDeclarationList(gpa, "color: red; font-size: 12px");
    defer sheet.deinit();
    const decls = sheet.rules[0].qualified.declarations;
    try std.testing.expectEqual(@as(usize, 2), decls.len);
}

test "empty stylesheet" {
    const gpa = std.testing.allocator;
    var sheet = try parseStylesheet(gpa, "");
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 0), sheet.rules.len);
}

test "garbage input does not abort" {
    const gpa = std.testing.allocator;
    var sheet = try parseStylesheet(gpa, "@@@ {{{ ;;; \x00 \xff");
    defer sheet.deinit();
}

test "extreme nesting is capped without overflow" {
    const gpa = std.testing.allocator;
    var braces: [1000]u8 = @splat('{');
    var sheet = try parseStylesheet(gpa, &braces);
    defer sheet.deinit();
}

test "sample fixture shape" {
    const gpa = std.testing.allocator;
    const css =
        \\:root { --accent: oklch(0.7 0.12 40); }
        \\h1, h2.foo { color: #c00; margin: 0 !important; }
        \\@media screen { a { color: blue } }
        \\div { span { opacity: 0.5 } }
    ;
    var sheet = try parseStylesheet(gpa, css);
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 4), sheet.rules.len);
    try std.testing.expect(sheet.rules[1].qualified.declarations[1].important);
    try std.testing.expectEqual(@as(usize, 1), sheet.rules[2].at.child_rules.len);
    try std.testing.expectEqual(@as(usize, 1), sheet.rules[3].qualified.child_rules.len);
}
