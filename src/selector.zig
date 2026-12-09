//! Selectors Level 3/4 parser and specificity calculation (matching lives in matcher.zig).
const std = @import("std");
const Allocator = std.mem.Allocator;
const tok = @import("tokenizer.zig");
const parser = @import("parser.zig");
const limits = @import("limits.zig");

pub const Token = tok.Token;
pub const Kind = tok.Kind;
pub const ComponentValue = parser.ComponentValue;
pub const ParseError = parser.ParseError;

pub const Specificity = struct {
    a: u32 = 0,
    b: u32 = 0,
    c: u32 = 0,

    pub fn add(self: Specificity, other: Specificity) Specificity {
        return .{
            .a = self.a + other.a,
            .b = self.b + other.b,
            .c = self.c + other.c,
        };
    }

    pub fn max(self: Specificity, other: Specificity) Specificity {
        return switch (self.compare(other)) {
            .lt => other,
            .eq, .gt => self,
        };
    }

    pub fn compare(self: Specificity, other: Specificity) std.math.Order {
        if (self.a != other.a) return std.math.order(self.a, other.a);
        if (self.b != other.b) return std.math.order(self.b, other.b);
        return std.math.order(self.c, other.c);
    }

    /// Packed comparable key: `(a << 64) | (b << 32) | c`.
    pub fn order(self: Specificity) u96 {
        return (@as(u96, self.a) << 64) | (@as(u96, self.b) << 32) | @as(u96, self.c);
    }

    pub fn eql(self: Specificity, other: Specificity) bool {
        return self.compare(other) == .eq;
    }
};

pub const Combinator = enum {
    descendant,
    child,
    next_sibling,
    subsequent_sibling,

    pub fn glyph(self: Combinator) []const u8 {
        return switch (self) {
            .descendant => " ",
            .child => ">",
            .next_sibling => "+",
            .subsequent_sibling => "~",
        };
    }
};

pub const Namespace = union(enum) {
    none,
    star,
    empty,
    named: []const u8,
};

pub const WqName = struct {
    namespace: Namespace = .none,
    name: []const u8,
    universal: bool = false,
};

pub const AttrMatcher = enum {
    exists,
    exact,
    includes,
    dash,
    prefix,
    suffix,
    substring,
};

pub const AttrFlag = enum { none, i, s };

pub const AttributeSelector = struct {
    name: WqName,
    matcher: AttrMatcher = .exists,
    value: ?[]const u8 = null,
    flag: AttrFlag = .none,
};

pub const Nth = struct {
    a: i32,
    b: i32,
    of: ?SelectorList = null,
};

pub const PseudoClass = union(enum) {
    ident: []const u8,
    not: SelectorList,
    is: SelectorList,
    where: SelectorList,
    has: []RelativeSelector,
    nth_child: Nth,
    nth_last_child: Nth,
    nth_of_type: Nth,
    nth_last_of_type: Nth,
    lang: []const u8,
    dir: []const u8,
    function: struct { name: []const u8, args: []const ComponentValue },
};

pub const PseudoElement = struct {
    name: []const u8,
    functional: bool = false,
    args: []const ComponentValue = &.{},
};

pub const SimpleSelector = union(enum) {
    type: WqName,
    id: []const u8,
    class: []const u8,
    attribute: AttributeSelector,
    pseudo_class: PseudoClass,
    pseudo_element: PseudoElement,
    nesting,
};

pub const CompoundSelector = struct {
    simples: []SimpleSelector,

    pub fn specificity(self: CompoundSelector) Specificity {
        var spec: Specificity = .{};
        for (self.simples) |s| spec = spec.add(simpleSpecificity(s));
        return spec;
    }
};

pub const ComplexSelector = struct {
    compounds: []CompoundSelector,
    combinators: []Combinator,

    pub fn specificity(self: ComplexSelector) Specificity {
        var spec: Specificity = .{};
        for (self.compounds) |c| spec = spec.add(c.specificity());
        return spec;
    }
};

pub const RelativeSelector = struct {
    leading: ?Combinator = null,
    complex: ComplexSelector,

    pub fn specificity(self: RelativeSelector) Specificity {
        return self.complex.specificity();
    }
};

pub const SelectorList = struct {
    selectors: []ComplexSelector,

    pub fn specificity(self: SelectorList) Specificity {
        if (self.selectors.len == 0) return .{};
        var spec = self.selectors[0].specificity();
        for (self.selectors[1..]) |s| spec = spec.max(s.specificity());
        return spec;
    }
};

const ListMode = enum { unforgiving, forgiving };

const Cursor = struct {
    source: []const u8,
    values: []const ComponentValue,
    i: usize = 0,
    allocator: Allocator,
    depth: u32 = 0,

    fn peek(self: Cursor) ?ComponentValue {
        if (self.i >= self.values.len) return null;
        return self.values[self.i];
    }

    fn next(self: *Cursor) ?ComponentValue {
        const v = self.peek() orelse return null;
        self.i += 1;
        return v;
    }

    fn consumeWs(self: *Cursor) bool {
        var any = false;
        while (self.peek()) |v| {
            switch (v) {
                .token => |t| {
                    if (t.kind == .whitespace) {
                        _ = self.next();
                        any = true;
                        continue;
                    }
                },
                else => {},
            }
            break;
        }
        return any;
    }

    fn skipWs(self: *Cursor) void {
        _ = self.consumeWs();
    }

    fn peekToken(self: Cursor) ?Token {
        return switch (self.peek() orelse return null) {
            .token => |t| t,
            else => null,
        };
    }

    fn atEnd(self: Cursor) bool {
        var tmp = self;
        tmp.skipWs();
        return tmp.peek() == null;
    }

    fn atComma(self: Cursor) bool {
        const t = self.peekToken() orelse return false;
        return t.kind == .comma;
    }

    fn skipUntilComma(self: *Cursor) void {
        while (self.peek()) |v| {
            switch (v) {
                .token => |t| if (t.kind == .comma) return,
                else => {},
            }
            _ = self.next();
        }
    }
};

fn lex(source: []const u8, t: Token) []const u8 {
    return t.lexeme(source);
}

fn identLex(c: *Cursor, t: Token) ParseError![]const u8 {
    return tok.unescapeIdent(c.allocator, lex(c.source, t));
}

fn functionName(source: []const u8, name_token: Token) []const u8 {
    const s = lex(source, name_token);
    if (s.len > 0 and s[s.len - 1] == '(') return s[0 .. s.len - 1];
    return s;
}

fn eqlAscii(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

fn isLegacyPseudoElement(name: []const u8) bool {
    return eqlAscii(name, "before") or eqlAscii(name, "after") or
        eqlAscii(name, "first-line") or eqlAscii(name, "first-letter");
}

fn delimIs(t: Token, cp: u21) bool {
    return t.kind == .delim and t.delim == cp;
}

fn SmallBuf(comptime T: type, comptime N: usize) type {
    return struct {
        inline_buf: [N]T = undefined,
        len: usize = 0,
        spill: std.ArrayList(T) = .empty,
        spilled: bool = false,

        fn append(self: *@This(), allocator: Allocator, item: T) ParseError!void {
            if (!self.spilled) {
                if (self.len < N) {
                    self.inline_buf[self.len] = item;
                    self.len += 1;
                    return;
                }
                try self.spill.ensureTotalCapacity(allocator, N * 2);
                self.spill.appendSliceAssumeCapacity(self.inline_buf[0..self.len]);
                self.spilled = true;
            }
            try self.spill.append(allocator, item);
        }

        fn count(self: @This()) usize {
            return if (self.spilled) self.spill.items.len else self.len;
        }

        fn toOwned(self: *@This(), allocator: Allocator) ParseError![]T {
            if (self.spilled) return self.spill.toOwnedSlice(allocator);
            if (self.len == 0) return &.{};
            return allocator.dupe(T, self.inline_buf[0..self.len]);
        }
    };
}

fn parseSelectorListInner(c: *Cursor, mode: ListMode) ParseError!?SelectorList {
    var selectors: SmallBuf(ComplexSelector, 4) = .{};
    c.skipWs();
    if (c.peek() == null) {
        return switch (mode) {
            .forgiving => .{ .selectors = &.{} },
            .unforgiving => null,
        };
    }

    while (true) {
        c.skipWs();
        if (c.peek() == null) break;
        if (c.atComma()) {
            _ = c.next();
            if (mode == .unforgiving) return null;
            continue;
        }

        const saved = c.i;
        if (try parseComplexSelector(c)) |complex| {
            c.skipWs();
            if (c.peek() != null and !c.atComma()) {
                if (mode == .unforgiving) return null;
                c.i = saved;
                c.skipUntilComma();
            } else {
                try selectors.append(c.allocator, complex);
            }
        } else {
            if (mode == .unforgiving) return null;
            c.i = saved;
            c.skipUntilComma();
        }

        c.skipWs();
        if (c.atComma()) {
            _ = c.next();
            continue;
        }
        if (c.peek() == null) break;
        if (mode == .unforgiving) return null;
        c.skipUntilComma();
        if (c.atComma()) _ = c.next();
    }

    if (selectors.count() == 0 and mode == .unforgiving) return null;
    return .{ .selectors = try selectors.toOwned(c.allocator) };
}

fn parseComplexSelector(c: *Cursor) ParseError!?ComplexSelector {
    c.skipWs();
    const first = try parseCompoundSelector(c) orelse return null;

    var compounds: SmallBuf(CompoundSelector, 4) = .{};
    var combinators: SmallBuf(Combinator, 4) = .{};
    try compounds.append(c.allocator, first);

    while (true) {
        const had_ws = c.consumeWs();
        if (c.peek() == null or c.atComma()) break;

        const comb: Combinator = blk: {
            if (c.peekToken()) |t| {
                if (delimIs(t, '>')) {
                    _ = c.next();
                    c.skipWs();
                    break :blk .child;
                }
                if (delimIs(t, '+')) {
                    _ = c.next();
                    c.skipWs();
                    break :blk .next_sibling;
                }
                if (delimIs(t, '~')) {
                    _ = c.next();
                    c.skipWs();
                    break :blk .subsequent_sibling;
                }
            }
            if (had_ws) break :blk .descendant;
            return null;
        };

        const next_compound = try parseCompoundSelector(c) orelse return null;
        try combinators.append(c.allocator, comb);
        try compounds.append(c.allocator, next_compound);
    }

    return .{
        .compounds = try compounds.toOwned(c.allocator),
        .combinators = try combinators.toOwned(c.allocator),
    };
}

fn parseRelativeSelector(c: *Cursor) ParseError!?RelativeSelector {
    c.skipWs();
    var leading: ?Combinator = null;
    if (c.peekToken()) |t| {
        if (delimIs(t, '>')) {
            _ = c.next();
            leading = .child;
            c.skipWs();
        } else if (delimIs(t, '+')) {
            _ = c.next();
            leading = .next_sibling;
            c.skipWs();
        } else if (delimIs(t, '~')) {
            _ = c.next();
            leading = .subsequent_sibling;
            c.skipWs();
        }
    }
    const complex = try parseComplexSelector(c) orelse return null;
    return .{ .leading = leading, .complex = complex };
}

fn parseForgivingRelativeList(c: *Cursor) ParseError![]RelativeSelector {
    var list: std.ArrayList(RelativeSelector) = .empty;
    while (true) {
        c.skipWs();
        if (c.peek() == null) break;
        if (c.atComma()) {
            _ = c.next();
            continue;
        }
        const saved = c.i;
        if (try parseRelativeSelector(c)) |rel| {
            c.skipWs();
            if (c.peek() != null and !c.atComma()) {
                c.i = saved;
                c.skipUntilComma();
            } else {
                try list.append(c.allocator, rel);
            }
        } else {
            c.i = saved;
            c.skipUntilComma();
        }
        c.skipWs();
        if (c.atComma()) {
            _ = c.next();
            continue;
        }
        if (c.peek() == null) break;
        c.skipUntilComma();
        if (c.atComma()) _ = c.next();
    }
    return list.toOwnedSlice(c.allocator);
}

fn looksLikeWqName(c: Cursor) bool {
    const t = c.peekToken() orelse return false;
    if (t.kind == .ident) return true;
    if (delimIs(t, '*') or delimIs(t, '|')) return true;
    return false;
}

fn parseCompoundSelector(c: *Cursor) ParseError!?CompoundSelector {
    var simples: SmallBuf(SimpleSelector, 6) = .{};

    if (looksLikeWqName(c.*)) {
        const name = (try parseWqName(c)) orelse return null;
        try simples.append(c.allocator, .{ .type = name });
    }

    while (true) {
        const simple = try parseSimpleSuffix(c) orelse break;
        try simples.append(c.allocator, simple);
    }

    if (simples.count() == 0) return null;
    return .{ .simples = try simples.toOwned(c.allocator) };
}

fn parseWqName(c: *Cursor) ParseError!?WqName {
    const first = c.peekToken() orelse return null;

    if (delimIs(first, '|')) {
        _ = c.next();
        return parseWqNameAfterBar(c, .empty);
    }

    if (delimIs(first, '*')) {
        _ = c.next();
        if (isNamespaceBar(c.*)) {
            _ = c.next();
            return parseWqNameAfterBar(c, .star);
        }
        return .{ .namespace = .none, .name = "*", .universal = true };
    }

    if (first.kind == .ident) {
        _ = c.next();
        const ns_name = try identLex(c, first);
        if (isNamespaceBar(c.*)) {
            _ = c.next();
            return parseWqNameAfterBar(c, .{ .named = ns_name });
        }
        return .{ .namespace = .none, .name = ns_name, .universal = false };
    }

    return null;
}

fn isNamespaceBar(c: Cursor) bool {
    const t = c.peekToken() orelse return false;
    if (!delimIs(t, '|')) return false;
    var look = c;
    _ = look.next();
    const after = look.peekToken() orelse return false;
    return after.kind == .ident or delimIs(after, '*');
}

fn parseWqNameAfterBar(c: *Cursor, ns: Namespace) ParseError!?WqName {
    const t = c.peekToken() orelse return null;
    if (delimIs(t, '*')) {
        _ = c.next();
        return .{ .namespace = ns, .name = "*", .universal = true };
    }
    if (t.kind == .ident) {
        _ = c.next();
        return .{ .namespace = ns, .name = try identLex(c, t), .universal = false };
    }
    return null;
}

fn parseSimpleSuffix(c: *Cursor) ParseError!?SimpleSelector {
    const v = c.peek() orelse return null;
    switch (v) {
        .token => |t| {
            if (t.kind == .hash) {
                _ = c.next();
                const raw = lex(c.source, t);
                const name = if (raw.len > 0 and raw[0] == '#') raw[1..] else raw;
                return .{ .id = try tok.unescapeIdent(c.allocator, name) };
            }
            if (delimIs(t, '.')) {
                _ = c.next();
                const ident = c.peekToken() orelse return null;
                if (ident.kind != .ident) return null;
                _ = c.next();
                return .{ .class = try identLex(c, ident) };
            }
            if (delimIs(t, '&')) {
                _ = c.next();
                return .nesting;
            }
            if (t.kind == .colon) {
                return try parsePseudo(c);
            }
            return null;
        },
        .simple_block => |b| {
            if (b.associated.kind != .left_square) return null;
            _ = c.next();
            const attr = (try parseAttribute(c.allocator, c.source, b.value)) orelse return null;
            return .{ .attribute = attr };
        },
        .function => return null,
    }
}

fn parseAttribute(allocator: Allocator, source: []const u8, values: []const ComponentValue) ParseError!?AttributeSelector {
    var c = Cursor{ .source = source, .values = values, .allocator = allocator };
    c.skipWs();
    const name = (try parseWqName(&c)) orelse return null;
    c.skipWs();

    if (c.peek() == null) {
        return .{ .name = name, .matcher = .exists };
    }

    const matcher = parseAttrMatcher(&c) orelse return null;
    c.skipWs();
    const val_tok = c.peekToken() orelse return null;
    if (val_tok.kind != .string and val_tok.kind != .ident) return null;
    _ = c.next();
    const value = lex(source, val_tok);
    c.skipWs();

    var flag: AttrFlag = .none;
    if (c.peekToken()) |ft| {
        if (ft.kind == .ident) {
            const fl = lex(source, ft);
            if (eqlAscii(fl, "i")) {
                flag = .i;
                _ = c.next();
            } else if (eqlAscii(fl, "s")) {
                flag = .s;
                _ = c.next();
            } else return null;
        }
    }
    c.skipWs();
    if (c.peek() != null) return null;
    return .{ .name = name, .matcher = matcher, .value = value, .flag = flag };
}

fn parseAttrMatcher(c: *Cursor) ?AttrMatcher {
    const t = c.peekToken() orelse return null;
    if (delimIs(t, '=')) {
        _ = c.next();
        return .exact;
    }
    if (delimIs(t, '~') or delimIs(t, '|') or delimIs(t, '^') or delimIs(t, '$') or delimIs(t, '*')) {
        const cp = t.delim;
        _ = c.next();
        const eq = c.peekToken() orelse return null;
        if (!delimIs(eq, '=')) return null;
        _ = c.next();
        return switch (cp) {
            '~' => .includes,
            '|' => .dash,
            '^' => .prefix,
            '$' => .suffix,
            '*' => .substring,
            else => null,
        };
    }
    return null;
}

fn parsePseudo(c: *Cursor) ParseError!?SimpleSelector {
    const colon1 = c.peekToken() orelse return null;
    if (colon1.kind != .colon) return null;
    _ = c.next();

    var element = false;
    if (c.peekToken()) |t| {
        if (t.kind == .colon) {
            _ = c.next();
            element = true;
        }
    }

    if (c.peek()) |v| {
        switch (v) {
            .token => |t| {
                if (t.kind != .ident) return null;
                _ = c.next();
                const name = lex(c.source, t);
                if (element or isLegacyPseudoElement(name)) {
                    return .{ .pseudo_element = .{ .name = name } };
                }
                return .{ .pseudo_class = .{ .ident = name } };
            },
            .function => |f| {
                _ = c.next();
                const name = functionName(c.source, f.name_token);
                if (element) {
                    return .{ .pseudo_element = .{
                        .name = name,
                        .functional = true,
                        .args = try parser.cloneComponentValues(c.allocator, f.value),
                    } };
                }
                const pc = try parseFunctionalPseudo(c, name, f.value) orelse return null;
                return .{ .pseudo_class = pc };
            },
            else => return null,
        }
    }
    return null;
}

fn parseFunctionalPseudo(
    c: *Cursor,
    name: []const u8,
    args: []const ComponentValue,
) ParseError!?PseudoClass {
    if (c.depth >= limits.MAX_SELECTOR_DEPTH) return null;
    const allocator = c.allocator;
    const source = c.source;
    const next_depth = c.depth + 1;
    if (eqlAscii(name, "not")) {
        var inner = Cursor{ .source = source, .values = args, .allocator = allocator, .depth = next_depth };
        const list = try parseSelectorListInner(&inner, .unforgiving) orelse return null;
        inner.skipWs();
        if (inner.peek() != null) return null;
        return .{ .not = list };
    }
    if (eqlAscii(name, "is")) {
        var inner = Cursor{ .source = source, .values = args, .allocator = allocator, .depth = next_depth };
        const list = try parseSelectorListInner(&inner, .forgiving) orelse return null;
        return .{ .is = list };
    }
    if (eqlAscii(name, "where")) {
        var inner = Cursor{ .source = source, .values = args, .allocator = allocator, .depth = next_depth };
        const list = try parseSelectorListInner(&inner, .forgiving) orelse return null;
        return .{ .where = list };
    }
    if (eqlAscii(name, "has")) {
        var inner = Cursor{ .source = source, .values = args, .allocator = allocator, .depth = next_depth };
        const rel = try parseForgivingRelativeList(&inner);
        return .{ .has = rel };
    }
    if (eqlAscii(name, "nth-child")) {
        return .{ .nth_child = try parseNth(allocator, source, args, true, next_depth) orelse return null };
    }
    if (eqlAscii(name, "nth-last-child")) {
        return .{ .nth_last_child = try parseNth(allocator, source, args, true, next_depth) orelse return null };
    }
    if (eqlAscii(name, "nth-of-type")) {
        return .{ .nth_of_type = try parseNth(allocator, source, args, false, next_depth) orelse return null };
    }
    if (eqlAscii(name, "nth-last-of-type")) {
        return .{ .nth_last_of_type = try parseNth(allocator, source, args, false, next_depth) orelse return null };
    }
    if (eqlAscii(name, "lang") or eqlAscii(name, "dir")) {
        var inner = Cursor{ .source = source, .values = args, .allocator = allocator, .depth = next_depth };
        inner.skipWs();
        const t = inner.peekToken() orelse return null;
        if (t.kind != .ident and t.kind != .string) return null;
        _ = inner.next();
        inner.skipWs();
        if (inner.peek() != null) return null;
        const val = lex(source, t);
        if (eqlAscii(name, "lang")) return .{ .lang = val };
        return .{ .dir = val };
    }
    return .{ .function = .{ .name = name, .args = try parser.cloneComponentValues(allocator, args) } };
}

fn parseNth(
    allocator: Allocator,
    source: []const u8,
    args: []const ComponentValue,
    allow_of: bool,
    depth: u32,
) ParseError!?Nth {
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        switch (args[i]) {
            .token => |t| if (t.kind == .whitespace) continue else break,
            else => break,
        }
    }

    var buf: [128]u8 = undefined;
    var n: usize = 0;
    var of_index: ?usize = null;

    var j = i;
    while (j < args.len) : (j += 1) {
        switch (args[j]) {
            .token => |t| {
                if (t.kind == .whitespace) continue;
                if (allow_of and t.kind == .ident and eqlAscii(lex(source, t), "of")) {
                    of_index = j;
                    break;
                }
                const piece = lex(source, t);
                if (n + piece.len > buf.len) return null;
                @memcpy(buf[n..][0..piece.len], piece);
                n += piece.len;
            },
            else => return null,
        }
    }
    if (n == 0) return null;
    const ab = parseAnBString(buf[0..n]) orelse return null;

    var of_list: ?SelectorList = null;
    if (of_index) |oi| {
        if (!allow_of) return null;
        const rest = args[oi + 1 ..];
        var inner = Cursor{ .source = source, .values = rest, .allocator = allocator, .depth = depth };
        of_list = try parseSelectorListInner(&inner, .unforgiving) orelse return null;
        inner.skipWs();
        if (inner.peek() != null) return null;
    }
    return .{ .a = ab.a, .b = ab.b, .of = of_list };
}

fn parseAnBString(raw: []const u8) ?struct { a: i32, b: i32 } {
    if (raw.len == 0) return null;
    if (eqlAscii(raw, "odd")) return .{ .a = 2, .b = 1 };
    if (eqlAscii(raw, "even")) return .{ .a = 2, .b = 0 };

    var i: usize = 0;
    var sign: i32 = 1;
    if (raw[i] == '+') {
        i += 1;
    } else if (raw[i] == '-') {
        sign = -1;
        i += 1;
    }
    if (i >= raw.len) return null;

    var digits: i32 = 0;
    var saw_digits = false;
    while (i < raw.len and raw[i] >= '0' and raw[i] <= '9') : (i += 1) {
        saw_digits = true;
        const d: i32 = raw[i] - '0';
        digits = digits * 10 + d;
    }

    if (i < raw.len and (raw[i] == 'n' or raw[i] == 'N')) {
        i += 1;
        const a: i32 = if (saw_digits) sign * digits else sign;
        if (i == raw.len) return .{ .a = a, .b = 0 };
        var bsign: i32 = 1;
        if (raw[i] == '+') {
            i += 1;
        } else if (raw[i] == '-') {
            bsign = -1;
            i += 1;
        } else return null;
        if (i >= raw.len) return null;
        var b: i32 = 0;
        var any_b = false;
        while (i < raw.len and raw[i] >= '0' and raw[i] <= '9') : (i += 1) {
            any_b = true;
            b = b * 10 + (raw[i] - '0');
        }
        if (!any_b or i != raw.len) return null;
        return .{ .a = a, .b = bsign * b };
    }

    if (!saw_digits or i != raw.len) return null;
    return .{ .a = 0, .b = sign * digits };
}

fn simpleSpecificity(s: SimpleSelector) Specificity {
    return switch (s) {
        .type => |wq| if (wq.universal) .{} else .{ .c = 1 },
        .id => .{ .a = 1 },
        .class, .attribute => .{ .b = 1 },
        .nesting => .{},
        .pseudo_element => .{ .c = 1 },
        .pseudo_class => |pc| pseudoClassSpecificity(pc),
    };
}

fn pseudoClassSpecificity(pc: PseudoClass) Specificity {
    const one_b = Specificity{ .b = 1 };
    return switch (pc) {
        .ident => one_b,
        .lang, .dir, .function => one_b,
        .where => .{},
        .is => |list| list.specificity(),
        .not => |list| list.specificity(),
        .has => |rels| blk: {
            if (rels.len == 0) break :blk .{};
            var spec = rels[0].specificity();
            for (rels[1..]) |r| spec = spec.max(r.specificity());
            break :blk spec;
        },
        .nth_child, .nth_last_child => |nth| blk: {
            var spec = one_b;
            if (nth.of) |list| spec = spec.add(list.specificity());
            break :blk spec;
        },
        .nth_of_type, .nth_last_of_type => one_b,
    };
}

pub fn parseSelectorListFromValues(
    allocator: Allocator,
    source: []const u8,
    values: []const ComponentValue,
) ParseError!?SelectorList {
    var c = Cursor{ .source = source, .values = values, .allocator = allocator };
    return parseSelectorListInner(&c, .unforgiving);
}

pub fn parseForgivingSelectorListFromValues(
    allocator: Allocator,
    source: []const u8,
    values: []const ComponentValue,
) ParseError!SelectorList {
    var c = Cursor{ .source = source, .values = values, .allocator = allocator };
    return (try parseSelectorListInner(&c, .forgiving)) orelse .{ .selectors = &.{} };
}

pub fn parseForgivingRelativeSelectorListFromValues(
    allocator: Allocator,
    source: []const u8,
    values: []const ComponentValue,
) ParseError![]RelativeSelector {
    var c = Cursor{ .source = source, .values = values, .allocator = allocator };
    return parseForgivingRelativeList(&c);
}

/// Builds a `:scope` selector list with specificity `(0, 1, 0)` on `allocator`.
pub fn makeScopeSelectorList(allocator: Allocator) ParseError!SelectorList {
    const simples = try allocator.alloc(SimpleSelector, 1);
    simples[0] = .{ .pseudo_class = .{ .ident = "scope" } };
    const compounds = try allocator.alloc(CompoundSelector, 1);
    compounds[0] = .{ .simples = simples };
    const complexes = try allocator.alloc(ComplexSelector, 1);
    complexes[0] = .{ .compounds = compounds, .combinators = &.{} };
    return .{ .selectors = complexes };
}

pub fn parseSelectorList(allocator: Allocator, source: []const u8) ParseError!?SelectorList {
    if (source.len > std.math.maxInt(u32)) return error.SourceTooLong;
    const pre = try tok.preprocess(allocator, source);
    const tokens = try tok.tokenizeAll(allocator, pre);
    const values = try parser.parseComponentValueList(allocator, pre, tokens);
    return parseSelectorListFromValues(allocator, pre, values);
}

const Writer = std.Io.Writer;

pub fn formatCombinator(comb: Combinator, writer: *Writer) Writer.Error!void {
    switch (comb) {
        .descendant => try writer.writeAll(" "),
        .child => try writer.writeAll(" > "),
        .next_sibling => try writer.writeAll(" + "),
        .subsequent_sibling => try writer.writeAll(" ~ "),
    }
}

pub fn formatWqName(wq: WqName, writer: *Writer) Writer.Error!void {
    switch (wq.namespace) {
        .none => {},
        .star => try writer.writeAll("*|"),
        .empty => try writer.writeAll("|"),
        .named => |n| {
            try writer.writeAll(n);
            try writer.writeAll("|");
        },
    }
    try writer.writeAll(wq.name);
}

pub fn formatSimple(simple: SimpleSelector, writer: *Writer) Writer.Error!void {
    switch (simple) {
        .type => |wq| try formatWqName(wq, writer),
        .id => |n| {
            try writer.writeByte('#');
            try writer.writeAll(n);
        },
        .class => |n| {
            try writer.writeByte('.');
            try writer.writeAll(n);
        },
        .nesting => try writer.writeByte('&'),
        .attribute => |a| {
            try writer.writeByte('[');
            try formatWqName(a.name, writer);
            const op: []const u8 = switch (a.matcher) {
                .exists => "",
                .exact => "=",
                .includes => "~=",
                .dash => "|=",
                .prefix => "^=",
                .suffix => "$=",
                .substring => "*=",
            };
            if (a.matcher != .exists) {
                try writer.writeAll(op);
                try writer.writeAll(a.value orelse "");
            }
            switch (a.flag) {
                .none => {},
                .i => try writer.writeAll(" i"),
                .s => try writer.writeAll(" s"),
            }
            try writer.writeByte(']');
        },
        .pseudo_element => |pe| {
            try writer.writeAll("::");
            try writer.writeAll(pe.name);
            if (pe.functional) try writer.writeAll("()");
        },
        .pseudo_class => |pc| try formatPseudoClass(pc, writer),
    }
}

fn formatPseudoClass(pc: PseudoClass, writer: *Writer) Writer.Error!void {
    switch (pc) {
        .ident => |n| {
            try writer.writeByte(':');
            try writer.writeAll(n);
        },
        .not => |list| {
            try writer.writeAll(":not(");
            try formatSelectorList(list, writer);
            try writer.writeByte(')');
        },
        .is => |list| {
            try writer.writeAll(":is(");
            try formatSelectorList(list, writer);
            try writer.writeByte(')');
        },
        .where => |list| {
            try writer.writeAll(":where(");
            try formatSelectorList(list, writer);
            try writer.writeByte(')');
        },
        .has => |rels| {
            try writer.writeAll(":has(");
            for (rels, 0..) |rel, idx| {
                if (idx != 0) try writer.writeAll(", ");
                if (rel.leading) |comb| {
                    try writer.writeAll(comb.glyph());
                    if (comb != .descendant) try writer.writeByte(' ');
                }
                try formatComplex(rel.complex, writer);
            }
            try writer.writeByte(')');
        },
        .nth_child => |nth| try formatNth(":nth-child", nth, writer),
        .nth_last_child => |nth| try formatNth(":nth-last-child", nth, writer),
        .nth_of_type => |nth| try formatNth(":nth-of-type", nth, writer),
        .nth_last_of_type => |nth| try formatNth(":nth-last-of-type", nth, writer),
        .lang => |v| {
            try writer.writeAll(":lang(");
            try writer.writeAll(v);
            try writer.writeByte(')');
        },
        .dir => |v| {
            try writer.writeAll(":dir(");
            try writer.writeAll(v);
            try writer.writeByte(')');
        },
        .function => |f| {
            try writer.writeByte(':');
            try writer.writeAll(f.name);
            try writer.writeAll("()");
        },
    }
}

fn formatNth(name: []const u8, nth: Nth, writer: *Writer) Writer.Error!void {
    try writer.writeAll(name);
    try writer.writeByte('(');
    if (nth.b >= 0) {
        try writer.print("{d}n+{d}", .{ nth.a, nth.b });
    } else {
        try writer.print("{d}n{d}", .{ nth.a, nth.b });
    }
    if (nth.of) |list| {
        try writer.writeAll(" of ");
        try formatSelectorList(list, writer);
    }
    try writer.writeByte(')');
}

pub fn formatCompound(compound: CompoundSelector, writer: *Writer) Writer.Error!void {
    for (compound.simples) |s| try formatSimple(s, writer);
}

pub fn formatComplex(complex: ComplexSelector, writer: *Writer) Writer.Error!void {
    if (complex.compounds.len == 0) return;
    try formatCompound(complex.compounds[0], writer);
    for (complex.combinators, 0..) |comb, i| {
        try formatCombinator(comb, writer);
        if (i + 1 < complex.compounds.len) try formatCompound(complex.compounds[i + 1], writer);
    }
}

pub fn formatSelectorList(list: SelectorList, writer: *Writer) Writer.Error!void {
    for (list.selectors, 0..) |sel, i| {
        if (i != 0) try writer.writeAll(", ");
        try formatComplex(sel, writer);
    }
}

pub fn formatSelectorListAlloc(allocator: Allocator, list: SelectorList) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    try formatSelectorList(list, &out.writer);
    return out.toOwnedSlice();
}

fn parseOk(allocator: Allocator, src: []const u8) !SelectorList {
    return (try parseSelectorList(allocator, src)) orelse error.InvalidSelector;
}

test "type class id combinators" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const list = try parseOk(a, "div.foo > #bar + span ~ p");
    try std.testing.expectEqual(@as(usize, 1), list.selectors.len);
    const c = list.selectors[0];
    try std.testing.expectEqual(@as(usize, 4), c.compounds.len);
    try std.testing.expectEqual(Combinator.child, c.combinators[0]);
    try std.testing.expectEqual(Combinator.next_sibling, c.combinators[1]);
    try std.testing.expectEqual(Combinator.subsequent_sibling, c.combinators[2]);
    try std.testing.expectEqual(Specificity{ .a = 1, .b = 1, .c = 3 }, c.specificity());
}

test "descendant combinator and selector list" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const list = try parseOk(arena.allocator(), "h1, h2.foo");
    try std.testing.expectEqual(@as(usize, 2), list.selectors.len);
    try std.testing.expect(list.selectors[0].specificity().eql(.{ .c = 1 }));
    try std.testing.expect(list.selectors[1].specificity().eql(.{ .b = 1, .c = 1 }));
}

test "universal and namespaces" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const star = try parseOk(a, "*");
    try std.testing.expect(star.selectors[0].specificity().eql(.{}));
    const ns = try parseOk(a, "svg|a, *|div, |span");
    try std.testing.expectEqual(@as(usize, 3), ns.selectors.len);
    try std.testing.expect(ns.selectors[0].compounds[0].simples[0].type.namespace == .named);
    try std.testing.expect(ns.selectors[1].compounds[0].simples[0].type.namespace == .star);
    try std.testing.expect(ns.selectors[2].compounds[0].simples[0].type.namespace == .empty);
}

test "all attribute matchers and flags" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_]struct { src: []const u8, m: AttrMatcher, flag: AttrFlag }{
        .{ .src = "[attr]", .m = .exists, .flag = .none },
        .{ .src = "[attr=val]", .m = .exact, .flag = .none },
        .{ .src = "[attr~=val]", .m = .includes, .flag = .none },
        .{ .src = "[attr|=val]", .m = .dash, .flag = .none },
        .{ .src = "[attr^=val]", .m = .prefix, .flag = .none },
        .{ .src = "[attr$=val]", .m = .suffix, .flag = .none },
        .{ .src = "[attr*=val]", .m = .substring, .flag = .none },
        .{ .src = "[attr=\"https\" i]", .m = .exact, .flag = .i },
        .{ .src = "[attr=val s]", .m = .exact, .flag = .s },
    };
    for (cases) |case| {
        const list = try parseOk(a, case.src);
        const attr = list.selectors[0].compounds[0].simples[0].attribute;
        try std.testing.expectEqual(case.m, attr.matcher);
        try std.testing.expectEqual(case.flag, attr.flag);
        try std.testing.expect(list.selectors[0].specificity().eql(.{ .b = 1 }));
    }
}

test "An+B odd even 2n+1 -n+3" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const odd = try parseOk(a, ":nth-child(odd)");
    const nth_odd = odd.selectors[0].compounds[0].simples[0].pseudo_class.nth_child;
    try std.testing.expectEqual(@as(i32, 2), nth_odd.a);
    try std.testing.expectEqual(@as(i32, 1), nth_odd.b);

    const even = try parseOk(a, ":nth-child(even)");
    const nth_even = even.selectors[0].compounds[0].simples[0].pseudo_class.nth_child;
    try std.testing.expectEqual(@as(i32, 2), nth_even.a);
    try std.testing.expectEqual(@as(i32, 0), nth_even.b);

    const an = try parseOk(a, ":nth-child(2n+1)");
    const nth_an = an.selectors[0].compounds[0].simples[0].pseudo_class.nth_child;
    try std.testing.expectEqual(@as(i32, 2), nth_an.a);
    try std.testing.expectEqual(@as(i32, 1), nth_an.b);

    const neg = try parseOk(a, ":nth-child(-n+3)");
    const nth_neg = neg.selectors[0].compounds[0].simples[0].pseudo_class.nth_child;
    try std.testing.expectEqual(@as(i32, -1), nth_neg.a);
    try std.testing.expectEqual(@as(i32, 3), nth_neg.b);

    const of = try parseOk(a, ":nth-child(2n+1 of div.foo)");
    const nth_of = of.selectors[0].compounds[0].simples[0].pseudo_class.nth_child;
    try std.testing.expect(nth_of.of != null);
    try std.testing.expect(of.selectors[0].specificity().eql(.{ .b = 2, .c = 1 }));
}

test "specificity is where not has" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const is_sel = try parseOk(a, ":is(div, #id, .c)");
    try std.testing.expect(is_sel.selectors[0].specificity().eql(.{ .a = 1 }));

    const where_sel = try parseOk(a, ":where(#id, div.foo)");
    try std.testing.expect(where_sel.selectors[0].specificity().eql(.{}));

    const not_sel = try parseOk(a, "div:not(#id)");
    try std.testing.expect(not_sel.selectors[0].specificity().eql(.{ .a = 1, .c = 1 }));

    const has_sel = try parseOk(a, ":has(> .foo, #x)");
    try std.testing.expect(has_sel.selectors[0].specificity().eql(.{ .a = 1 }));
}

test "forgiving is/where vs unforgiving list" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const is_sel = try parseOk(a, ":is(div, >>>, .foo)");
    try std.testing.expectEqual(@as(usize, 2), is_sel.selectors[0].compounds[0].simples[0].pseudo_class.is.selectors.len);

    const where_sel = try parseOk(a, ":where(#, .ok)");
    try std.testing.expectEqual(@as(usize, 1), where_sel.selectors[0].compounds[0].simples[0].pseudo_class.where.selectors.len);

    try std.testing.expect(try parseSelectorList(a, "div, >>>") == null);
    try std.testing.expect(try parseSelectorList(a, "") == null);
    try std.testing.expect(try parseSelectorList(a, "div >") == null);
    try std.testing.expect(try parseSelectorList(a, ". ") == null);
}

test "nesting selector and pseudo-elements" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const nest = try parseOk(a, "&.foo, &:hover");
    try std.testing.expectEqual(@as(usize, 2), nest.selectors.len);
    try std.testing.expect(nest.selectors[0].compounds[0].simples[0] == .nesting);
    try std.testing.expect(nest.selectors[0].specificity().eql(.{ .b = 1 }));

    const pe = try parseOk(a, "div::before, p:after");
    try std.testing.expect(pe.selectors[0].specificity().eql(.{ .c = 2 }));
    try std.testing.expect(pe.selectors[1].compounds[0].simples[1] == .pseudo_element);
}

test "specificity order comparison" {
    const low = Specificity{ .c = 1 };
    const mid = Specificity{ .b = 1 };
    const high = Specificity{ .a = 1 };
    try std.testing.expectEqual(std.math.Order.lt, low.compare(mid));
    try std.testing.expectEqual(std.math.Order.lt, mid.compare(high));
    try std.testing.expect(high.order() > mid.order());
}

test "malformed selectors do not abort" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expect(try parseSelectorList(a, "[attr=") == null);
    try std.testing.expect(try parseSelectorList(a, ":nth-child(n+)") == null);
    try std.testing.expect(try parseSelectorList(a, "div + + span") == null);
    try std.testing.expect(try parseSelectorList(a, ":not(") == null);
}
