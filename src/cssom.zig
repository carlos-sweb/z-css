//! Typed CSSOM: style rules, at-rules, SupportsChecker, serialization.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tok = @import("tokenizer.zig");
const parser = @import("parser.zig");
const selector = @import("selector.zig");
const properties = @import("properties.zig");
const at_rules = @import("at_rules.zig");
const values = @import("values.zig");
const limits = @import("limits.zig");

pub const SelectorList = selector.SelectorList;
pub const TypedDeclaration = properties.TypedDeclaration;
pub const PropertyId = properties.PropertyId;
pub const ParseError = parser.ParseError;

pub const StyleRule = struct {
    selectors: SelectorList,
    declarations: []TypedDeclaration,
    child_rules: []Rule,
};

pub const MediaOm = struct {
    queries: at_rules.MediaQueryList,
    prelude: []const parser.ComponentValue,
    rules: []Rule,
};

pub const SupportsOm = struct {
    condition: at_rules.SupportsCondition,
    prelude: []const parser.ComponentValue,
    rules: []Rule,
};

pub const LayerOm = struct {
    rule: at_rules.LayerRule,
    prelude: []const parser.ComponentValue,
    rules: []Rule,
};

pub const ContainerOm = struct {
    rule: at_rules.ContainerRule,
    prelude: []const parser.ComponentValue,
    rules: []Rule,
};

pub const ScopeOm = struct {
    rule: at_rules.ScopeRule,
    prelude: []const parser.ComponentValue,
    declarations: []TypedDeclaration,
    rules: []Rule,
};

pub const StartingStyleOm = struct {
    declarations: []TypedDeclaration,
    rules: []Rule,
};

pub const AtOm = union(enum) {
    media: MediaOm,
    supports: SupportsOm,
    layer: LayerOm,
    container: ContainerOm,
    scope: ScopeOm,
    starting_style: StartingStyleOm,
    keyframes: at_rules.KeyframesRule,
    font_face: at_rules.FontFaceRule,
    import: at_rules.ImportRule,
    namespace: at_rules.NamespaceRule,
    property: at_rules.PropertyRule,
    other: parser.AtRule,
};

pub const Rule = union(enum) {
    style: StyleRule,
    at: AtOm,
};

pub const StyleSheet = struct {
    arena: std.heap.ArenaAllocator,
    source: []const u8,
    rules: []Rule,

    pub fn deinit(self: *StyleSheet) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn serialize(self: StyleSheet, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try serializeRules(self.source, self.rules, writer, 0);
    }
};

pub fn parse(gpa: Allocator, css: []const u8) ParseError!StyleSheet {
    if (css.len > std.math.maxInt(u32)) return error.SourceTooLong;

    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const perm = arena.allocator();

    const owned = try tok.prepareInput(perm, css);

    var stream = Stream.init(owned, perm, gpa);
    defer stream.deinit();

    const rules = try stream.parseTopLevelRules();
    return .{ .arena = arena, .source = owned, .rules = rules };
}

const Mark = struct {
    pos: usize,
    peeked: ?tok.Token,
};

/// L1-hot stack bump pool for temporary ComponentValues with Arena overflow.
const BumpScratch = struct {
    buf: [16384]u8 = undefined,
    used: usize = 0,
    used_overflow: bool = false,
    overflow: std.heap.ArenaAllocator,

    fn init(gpa: Allocator) BumpScratch {
        return .{ .overflow = std.heap.ArenaAllocator.init(gpa) };
    }

    fn deinit(self: *BumpScratch) void {
        self.overflow.deinit();
    }

    inline fn reset(self: *BumpScratch) void {
        self.used = 0;
        if (self.used_overflow) {
            _ = self.overflow.reset(.retain_capacity);
            self.used_overflow = false;
        }
    }

    fn allocCvs(self: *BumpScratch, n: usize) ParseError![]parser.ComponentValue {
        if (n == 0) return &.{};
        const align_mask: usize = @alignOf(parser.ComponentValue) - 1;
        const start = (self.used + align_mask) & ~align_mask;
        const bytes = n * @sizeOf(parser.ComponentValue);
        if (start + bytes <= self.buf.len) {
            self.used = start + bytes;
            const ptr: [*]parser.ComponentValue = @ptrCast(@alignCast(&self.buf[start]));
            return ptr[0..n];
        }
        self.used_overflow = true;
        return self.overflow.allocator().alloc(parser.ComponentValue, n);
    }

    fn dupeCvs(self: *BumpScratch, items: []const parser.ComponentValue) ParseError![]parser.ComponentValue {
        if (items.len == 0) return &.{};
        const out = try self.allocCvs(items.len);
        @memcpy(out, items);
        return out;
    }

    fn overflowAlloc(self: *BumpScratch) Allocator {
        self.used_overflow = true;
        return self.overflow.allocator();
    }
};

const QualifiedOutcome = union(enum) {
    no_block,
    dropped_block,
    style: StyleRule,
};

const BlockResult = struct {
    decls: []TypedDeclaration,
    rules: []Rule,
};

const Stream = struct {
    source: []const u8,
    pos: usize = 0,
    peeked: ?tok.Token = null,
    perm: Allocator,
    gpa: Allocator,
    cv_scratch: BumpScratch,
    decls_scratch: std.ArrayList(TypedDeclaration) = .empty,
    rules_scratch: std.ArrayList(Rule) = .empty,
    depth: u32 = 0,

    fn init(source: []const u8, perm: Allocator, gpa: Allocator) Stream {
        return .{
            .source = source,
            .perm = perm,
            .gpa = gpa,
            .cv_scratch = BumpScratch.init(gpa),
        };
    }

    fn deinit(self: *Stream) void {
        self.cv_scratch.deinit();
        self.decls_scratch.deinit(self.gpa);
        self.rules_scratch.deinit(self.gpa);
    }

    inline fn next(self: *Stream) tok.Token {
        if (self.peeked) |t| {
            self.peeked = null;
            return t;
        }
        return tok.nextToken(self.source, &self.pos);
    }

    inline fn peek(self: *Stream) tok.Token {
        if (self.peeked) |t| return t;
        const t = tok.nextToken(self.source, &self.pos);
        self.peeked = t;
        return t;
    }

    inline fn reconsume(self: *Stream, t: tok.Token) void {
        self.peeked = t;
    }

    inline fn mark(self: Stream) Mark {
        return .{ .pos = self.pos, .peeked = self.peeked };
    }

    inline fn restore(self: *Stream, m: Mark) void {
        self.pos = m.pos;
        self.peeked = m.peeked;
    }

    inline fn skipWhitespace(self: *Stream) void {
        while (self.peek().kind == .whitespace) _ = self.next();
    }

    fn skipUntil(self: *Stream, ending: tok.Kind) void {
        var nest: u32 = 0;
        while (true) {
            const t = self.next();
            switch (t.kind) {
                .eof => return,
                .function, .left_curly, .left_square, .left_paren => nest += 1,
                .right_curly, .right_square, .right_paren => {
                    if (t.kind == ending and nest == 0) return;
                    if (nest > 0) nest -= 1;
                },
                else => {},
            }
        }
    }

    fn consumeBadDeclarationRemnants(self: *Stream, ending: tok.Kind) void {
        var depth: usize = 0;
        while (true) {
            const t = self.next();
            switch (t.kind) {
                .eof => return,
                .semicolon => if (depth == 0) return,
                .left_curly, .left_square, .left_paren, .function => depth += 1,
                .right_curly, .right_square, .right_paren => {
                    if (t.kind == ending and depth == 0) {
                        self.reconsume(t);
                        return;
                    }
                    if (depth > 0) depth -= 1;
                },
                else => {},
            }
        }
    }

    inline fn isVarFuncToken(source: []const u8, t: tok.Token) bool {
        const lex = t.lexeme(source);
        return lex.len == 4 and
            (lex[0] | 32) == 'v' and
            (lex[1] | 32) == 'a' and
            (lex[2] | 32) == 'r' and
            lex[3] == '(';
    }

    inline fn consumeCvFromToken(self: *Stream, t: tok.Token, has_var: ?*bool) ParseError!parser.ComponentValue {
        return switch (t.kind) {
            .left_curly, .left_square, .left_paren => .{ .simple_block = try self.consumeSimpleBlockScratch(t, has_var) },
            .function => blk: {
                if (has_var) |hv| {
                    if (isVarFuncToken(self.source, t)) hv.* = true;
                }
                break :blk .{ .function = try self.consumeFunctionScratch(t, has_var) };
            },
            else => .{ .token = t },
        };
    }

    fn consumeSimpleBlockScratch(self: *Stream, associated: tok.Token, has_var: ?*bool) ParseError!parser.SimpleBlock {
        const ending: tok.Kind = switch (associated.kind) {
            .left_curly => .right_curly,
            .left_square => .right_square,
            .left_paren => .right_paren,
            else => .right_curly,
        };
        if (self.depth >= limits.MAX_PARSE_DEPTH) {
            if (has_var) |hv| hv.* = true;
            self.skipUntil(ending);
            return .{ .associated = associated, .value = &.{} };
        }
        self.depth += 1;
        defer self.depth -= 1;

        var buf: [24]parser.ComponentValue = undefined;
        var len: usize = 0;
        var spill: std.ArrayList(parser.ComponentValue) = .empty;
        var spilled = false;

        while (true) {
            const t = self.next();
            if (t.kind == ending) break;
            if (t.kind == .eof) {
                self.reconsume(t);
                break;
            }
            const cv = try self.consumeCvFromToken(t, has_var);
            if (!spilled) {
                if (len < buf.len) {
                    buf[len] = cv;
                    len += 1;
                } else {
                    const oa = self.cv_scratch.overflowAlloc();
                    try spill.ensureTotalCapacity(oa, 48);
                    spill.appendSliceAssumeCapacity(buf[0..len]);
                    try spill.append(oa, cv);
                    spilled = true;
                }
            } else {
                try spill.append(self.cv_scratch.overflowAlloc(), cv);
            }
        }
        return .{
            .associated = associated,
            .value = if (spilled) spill.items else try self.cv_scratch.dupeCvs(buf[0..len]),
        };
    }

    fn consumeFunctionScratch(self: *Stream, name_token: tok.Token, has_var: ?*bool) ParseError!parser.Function {
        if (self.depth >= limits.MAX_PARSE_DEPTH) {
            if (has_var) |hv| hv.* = true;
            self.skipUntil(.right_paren);
            return .{ .name_token = name_token, .value = &.{} };
        }
        self.depth += 1;
        defer self.depth -= 1;

        var buf: [24]parser.ComponentValue = undefined;
        var len: usize = 0;
        var spill: std.ArrayList(parser.ComponentValue) = .empty;
        var spilled = false;

        while (true) {
            const t = self.next();
            if (t.kind == .right_paren) break;
            if (t.kind == .eof) {
                self.reconsume(t);
                break;
            }
            const cv = try self.consumeCvFromToken(t, has_var);
            if (!spilled) {
                if (len < buf.len) {
                    buf[len] = cv;
                    len += 1;
                } else {
                    const oa = self.cv_scratch.overflowAlloc();
                    try spill.ensureTotalCapacity(oa, 48);
                    spill.appendSliceAssumeCapacity(buf[0..len]);
                    try spill.append(oa, cv);
                    spilled = true;
                }
            } else {
                try spill.append(self.cv_scratch.overflowAlloc(), cv);
            }
        }
        return .{
            .name_token = name_token,
            .value = if (spilled) spill.items else try self.cv_scratch.dupeCvs(buf[0..len]),
        };
    }

    fn parseTopLevelRules(self: *Stream) ParseError![]Rule {
        const est_rules = @max(self.source.len / 140, 8);
        try self.rules_scratch.ensureTotalCapacity(self.gpa, est_rules);
        try self.decls_scratch.ensureTotalCapacity(self.gpa, 32);

        const base = self.rules_scratch.items.len;
        const State = enum { next, at_rule, qualified };
        var cur_tok: tok.Token = undefined;

        sw: switch (State.next) {
            .next => {
                const t = self.next();
                switch (t.kind) {
                    .whitespace, .cdo, .cdc => continue :sw .next,
                    .eof => {},
                    .at_keyword => {
                        cur_tok = t;
                        continue :sw .at_rule;
                    },
                    else => {
                        self.reconsume(t);
                        continue :sw .qualified;
                    },
                }
            },
            .at_rule => {
                if (try self.parseAtRule(cur_tok)) |at_om| {
                    try self.rules_scratch.append(self.gpa, .{ .at = at_om });
                }
                continue :sw .next;
            },
            .qualified => {
                if (try self.parseQualifiedRuleTop()) |sr| {
                    try self.rules_scratch.append(self.gpa, .{ .style = sr });
                }
                continue :sw .next;
            },
        }

        const slice = self.rules_scratch.items[base..];
        const out: []Rule = if (slice.len == 0) &.{} else try self.perm.dupe(Rule, slice);
        self.rules_scratch.items.len = base;
        return out;
    }

    fn parseQualifiedRuleTop(self: *Stream) ParseError!?StyleRule {
        var buf: [32]parser.ComponentValue = undefined;
        var len: usize = 0;
        var spill: std.ArrayList(parser.ComponentValue) = .empty;
        var spilled = false;

        while (true) {
            const t = self.next();
            switch (t.kind) {
                .eof => {
                    self.reconsume(t);
                    self.cv_scratch.reset();
                    return null;
                },
                .left_curly => {
                    const prelude = if (spilled) spill.items else buf[0..len];
                    const sels = try selector.parseSelectorListFromValues(self.perm, self.source, prelude);
                    self.cv_scratch.reset();
                    if (sels) |sl| {
                        const block = try self.parseStyleBlock(true, .right_curly);
                        return .{
                            .selectors = sl,
                            .declarations = block.decls,
                            .child_rules = block.rules,
                        };
                    }
                    self.skipUntil(.right_curly);
                    return null;
                },
                else => {
                    const cv = try self.consumeCvFromToken(t, null);
                    if (!spilled) {
                        if (len < buf.len) {
                            buf[len] = cv;
                            len += 1;
                        } else {
                            const oa = self.cv_scratch.overflowAlloc();
                            try spill.ensureTotalCapacity(oa, 64);
                            spill.appendSliceAssumeCapacity(buf[0..len]);
                            try spill.append(oa, cv);
                            spilled = true;
                        }
                    } else {
                        try spill.append(self.cv_scratch.overflowAlloc(), cv);
                    }
                },
            }
        }
    }

    fn parseQualifiedRuleUntil(self: *Stream, ending: tok.Kind, first_tok: ?tok.Token) ParseError!QualifiedOutcome {
        var buf: [32]parser.ComponentValue = undefined;
        var len: usize = 0;
        var spill: std.ArrayList(parser.ComponentValue) = .empty;
        var spilled = false;

        if (first_tok) |ft| {
            buf[0] = .{ .token = ft };
            len = 1;
        }

        while (true) {
            const t = self.next();
            if (t.kind == .eof or t.kind == ending) {
                self.reconsume(t);
                self.cv_scratch.reset();
                return .no_block;
            }
            if (t.kind == .left_curly) {
                const prelude = if (spilled) spill.items else buf[0..len];
                const sels = try selector.parseSelectorListFromValues(self.perm, self.source, prelude);
                self.cv_scratch.reset();
                if (sels) |sl| {
                    const block = try self.parseStyleBlock(true, .right_curly);
                    return .{ .style = .{
                        .selectors = sl,
                        .declarations = block.decls,
                        .child_rules = block.rules,
                    } };
                }
                self.skipUntil(.right_curly);
                return .dropped_block;
            }
            const cv = try self.consumeCvFromToken(t, null);
            if (!spilled) {
                if (len < buf.len) {
                    buf[len] = cv;
                    len += 1;
                } else {
                    const oa = self.cv_scratch.overflowAlloc();
                    try spill.ensureTotalCapacity(oa, 64);
                    spill.appendSliceAssumeCapacity(buf[0..len]);
                    try spill.append(oa, cv);
                    spilled = true;
                }
            } else {
                try spill.append(self.cv_scratch.overflowAlloc(), cv);
            }
        }
    }

    fn parseStyleBlock(self: *Stream, comptime collect_decls: bool, ending: tok.Kind) ParseError!BlockResult {
        if (self.depth >= limits.MAX_PARSE_DEPTH) {
            self.skipUntil(ending);
            return .{ .decls = &.{}, .rules = &.{} };
        }
        self.depth += 1;
        defer self.depth -= 1;

        const decls_base = self.decls_scratch.items.len;
        const rules_base = self.rules_scratch.items.len;

        const State = enum { next, at_rule, ident, nested_or_bad };
        var cur_tok: tok.Token = undefined;

        sw: switch (State.next) {
            .next => {
                const t = self.next();
                switch (t.kind) {
                    .whitespace, .semicolon => continue :sw .next,
                    .eof => {},
                    .at_keyword => {
                        cur_tok = t;
                        continue :sw .at_rule;
                    },
                    .ident => {
                        cur_tok = t;
                        continue :sw .ident;
                    },
                    else => {
                        if (t.kind == ending) {} else {
                            self.reconsume(t);
                            continue :sw .nested_or_bad;
                        }
                    },
                }
            },
            .at_rule => {
                if (try self.parseAtRule(cur_tok)) |at_om| {
                    try self.rules_scratch.append(self.gpa, .{ .at = at_om });
                }
                continue :sw .next;
            },
            .ident => {
                const after_ident = self.mark();
                self.skipWhitespace();
                if (self.peek().kind == .colon) {
                    _ = self.next();
                    try self.consumeDeclarationBody(collect_decls, cur_tok);
                    continue :sw .next;
                }
                self.restore(after_ident);
                switch (try self.parseQualifiedRuleUntil(ending, cur_tok)) {
                    .style => |sr| try self.rules_scratch.append(self.gpa, .{ .style = sr }),
                    .dropped_block => {},
                    .no_block => {
                        self.restore(after_ident);
                        self.consumeBadDeclarationRemnants(ending);
                    },
                }
                continue :sw .next;
            },
            .nested_or_bad => {
                const saved = self.mark();
                switch (try self.parseQualifiedRuleUntil(ending, null)) {
                    .style => |sr| try self.rules_scratch.append(self.gpa, .{ .style = sr }),
                    .dropped_block => {},
                    .no_block => {
                        self.restore(saved);
                        self.consumeBadDeclarationRemnants(ending);
                    },
                }
                continue :sw .next;
            },
        }

        const decls_slice = self.decls_scratch.items[decls_base..];
        const final_decls: []TypedDeclaration = if (!collect_decls or decls_slice.len == 0) &.{} else try self.perm.dupe(TypedDeclaration, decls_slice);
        self.decls_scratch.items.len = decls_base;

        const rules_slice = self.rules_scratch.items[rules_base..];
        const final_rules: []Rule = if (rules_slice.len == 0) &.{} else try self.perm.dupe(Rule, rules_slice);
        self.rules_scratch.items.len = rules_base;

        return .{ .decls = final_decls, .rules = final_rules };
    }

    fn consumeDeclarationBody(self: *Stream, comptime collect_decls: bool, name_token: tok.Token) ParseError!void {
        var buf: [32]parser.ComponentValue = undefined;
        var len: usize = 0;
        var spill: std.ArrayList(parser.ComponentValue) = .empty;
        var spilled = false;
        var has_var = false;

        while (true) {
            const t = self.next();
            if (t.kind == .semicolon) break;
            if (t.kind == .right_curly or t.kind == .eof) {
                self.reconsume(t);
                break;
            }
            const cv = try self.consumeCvFromToken(t, &has_var);
            if (!collect_decls) continue;
            if (!spilled) {
                if (len < buf.len) {
                    buf[len] = cv;
                    len += 1;
                } else {
                    const oa = self.cv_scratch.overflowAlloc();
                    try spill.ensureTotalCapacity(oa, 64);
                    spill.appendSliceAssumeCapacity(buf[0..len]);
                    try spill.append(oa, cv);
                    spilled = true;
                }
            } else {
                try spill.append(self.cv_scratch.overflowAlloc(), cv);
            }
        }

        if (collect_decls) {
            const raw_slice = if (spilled) spill.items else buf[0..len];
            const imp = parser.stripImportantSlice(self.source, raw_slice);
            const val_slice = raw_slice[0..imp.len];
            try properties.parseNamedDeclarationInto(
                self.perm,
                self.source,
                name_token.lexeme(self.source),
                val_slice,
                imp.important,
                has_var,
                true,
                &self.decls_scratch,
                self.gpa,
            );
        }
        self.cv_scratch.reset();
    }

    fn atName(source: []const u8, t: tok.Token) []const u8 {
        const s = t.lexeme(source);
        if (s.len > 0 and s[0] == '@') return s[1..];
        return s;
    }

    fn consumeAtPreludeScratch(self: *Stream) ParseError!struct {
        cvs: []const parser.ComponentValue,
        has_block: bool,
    } {
        var buf: [32]parser.ComponentValue = undefined;
        var len: usize = 0;
        var spill: std.ArrayList(parser.ComponentValue) = .empty;
        var spilled = false;

        while (true) {
            const t = self.next();
            switch (t.kind) {
                .semicolon => {
                    const slice = if (spilled) spill.items else try self.cv_scratch.dupeCvs(buf[0..len]);
                    return .{ .cvs = slice, .has_block = false };
                },
                .eof => {
                    self.reconsume(t);
                    const slice = if (spilled) spill.items else try self.cv_scratch.dupeCvs(buf[0..len]);
                    return .{ .cvs = slice, .has_block = false };
                },
                .left_curly => {
                    const slice = if (spilled) spill.items else try self.cv_scratch.dupeCvs(buf[0..len]);
                    return .{ .cvs = slice, .has_block = true };
                },
                else => {
                    const cv = try self.consumeCvFromToken(t, null);
                    if (!spilled) {
                        if (len < buf.len) {
                            buf[len] = cv;
                            len += 1;
                        } else {
                            const oa = self.cv_scratch.overflowAlloc();
                            try spill.ensureTotalCapacity(oa, 64);
                            spill.appendSliceAssumeCapacity(buf[0..len]);
                            try spill.append(oa, cv);
                            spilled = true;
                        }
                    } else {
                        try spill.append(self.cv_scratch.overflowAlloc(), cv);
                    }
                },
            }
        }
    }

    fn parseAtRule(self: *Stream, name_token: tok.Token) ParseError!?AtOm {
        const name = atName(self.source, name_token);
        const pre = try self.consumeAtPreludeScratch();

        if (std.ascii.eqlIgnoreCase(name, "media")) {
            const prelude_perm = try parser.cloneComponentValues(self.perm, pre.cvs);
            self.cv_scratch.reset();
            const queries = try at_rules.parseMediaQueryList(self.perm, self.source, prelude_perm);
            const rules: []Rule = if (pre.has_block) (try self.parseStyleBlock(false, .right_curly)).rules else &.{};
            return .{ .media = .{
                .queries = queries,
                .prelude = prelude_perm,
                .rules = rules,
            } };
        }

        if (std.ascii.eqlIgnoreCase(name, "layer")) {
            const prelude_perm = try parser.cloneComponentValues(self.perm, pre.cvs);
            self.cv_scratch.reset();
            if (pre.has_block) {
                const lname = at_rules.parseLayerBlockName(self.perm, self.source, prelude_perm);
                const rules = (try self.parseStyleBlock(false, .right_curly)).rules;
                return .{ .layer = .{
                    .rule = .{ .block = .{ .name = lname, .declarations = &.{}, .child_rules = &.{} } },
                    .prelude = prelude_perm,
                    .rules = rules,
                } };
            }
            const names = try at_rules.parseLayerStatement(self.perm, self.source, prelude_perm);
            return .{ .layer = .{
                .rule = .{ .statement = names },
                .prelude = prelude_perm,
                .rules = &.{},
            } };
        }

        if (std.ascii.eqlIgnoreCase(name, "supports")) {
            const prelude_perm = try parser.cloneComponentValues(self.perm, pre.cvs);
            self.cv_scratch.reset();
            const cond = try at_rules.parseSupportsCondition(self.perm, self.source, prelude_perm) orelse at_rules.SupportsCondition{ .invalid = {} };
            const rules: []Rule = if (pre.has_block) (try self.parseStyleBlock(false, .right_curly)).rules else &.{};
            return .{ .supports = .{
                .condition = cond,
                .prelude = prelude_perm,
                .rules = rules,
            } };
        }

        if (std.ascii.eqlIgnoreCase(name, "container")) {
            const prelude_perm = try parser.cloneComponentValues(self.perm, pre.cvs);
            self.cv_scratch.reset();
            const crule = try at_rules.parseContainerPrelude(self.perm, self.source, prelude_perm);
            const rules: []Rule = if (pre.has_block) (try self.parseStyleBlock(false, .right_curly)).rules else &.{};
            return .{ .container = .{
                .rule = crule,
                .prelude = prelude_perm,
                .rules = rules,
            } };
        }

        if (std.ascii.eqlIgnoreCase(name, "scope")) {
            if (!pre.has_block) {
                self.cv_scratch.reset();
                return null;
            }
            const prelude_perm = try parser.cloneComponentValues(self.perm, pre.cvs);
            self.cv_scratch.reset();
            const srule = try at_rules.parseScopePrelude(self.perm, self.source, prelude_perm) orelse {
                self.skipUntil(.right_curly);
                return null;
            };
            const blk = try self.parseStyleBlock(true, .right_curly);
            return .{ .scope = .{
                .rule = srule,
                .prelude = prelude_perm,
                .declarations = blk.decls,
                .rules = blk.rules,
            } };
        }

        if (std.ascii.eqlIgnoreCase(name, "starting-style")) {
            const empty_pre = at_rules.isEmptyPrelude(pre.cvs);
            self.cv_scratch.reset();
            if (!pre.has_block or !empty_pre) {
                if (pre.has_block) self.skipUntil(.right_curly);
                return null;
            }
            const blk = try self.parseStyleBlock(true, .right_curly);
            return .{ .starting_style = .{
                .declarations = blk.decls,
                .rules = blk.rules,
            } };
        }

        if (std.ascii.eqlIgnoreCase(name, "import")) {
            const prelude_perm = try parser.cloneComponentValues(self.perm, pre.cvs);
            self.cv_scratch.reset();
            if (try at_rules.parseImport(self.perm, self.source, prelude_perm)) |imp| {
                if (pre.has_block) self.skipUntil(.right_curly);
                return .{ .import = imp };
            }
            const raw_at = try self.finishRawAtRule(name_token, prelude_perm, pre.has_block);
            return .{ .other = raw_at };
        }

        if (std.ascii.eqlIgnoreCase(name, "namespace")) {
            if (at_rules.parseNamespace(self.source, pre.cvs)) |ns| {
                self.cv_scratch.reset();
                if (pre.has_block) self.skipUntil(.right_curly);
                return .{ .namespace = ns };
            }
            const prelude_perm = try parser.cloneComponentValues(self.perm, pre.cvs);
            self.cv_scratch.reset();
            const raw_at = try self.finishRawAtRule(name_token, prelude_perm, pre.has_block);
            return .{ .other = raw_at };
        }

        if (std.ascii.eqlIgnoreCase(name, "property")) {
            const prelude_perm = try parser.cloneComponentValues(self.perm, pre.cvs);
            self.cv_scratch.reset();
            const raw_at = try self.finishRawAtRule(name_token, prelude_perm, pre.has_block);
            if (try at_rules.parseProperty(self.perm, self.source, raw_at)) |prop| {
                return .{ .property = prop };
            }
            return null;
        }

        // Rare at-rules (@keyframes, @font-face, unknown @*): materialize raw Syntax-3 AtRule
        const prelude_perm = try parser.cloneComponentValues(self.perm, pre.cvs);
        self.cv_scratch.reset();
        const raw_at = try self.finishRawAtRule(name_token, prelude_perm, pre.has_block);
        const interpreted = try at_rules.interpret(self.perm, self.source, raw_at);
        return switch (interpreted) {
            .keyframes => |k| .{ .keyframes = k },
            .font_face => |f| .{ .font_face = f },
            .import => |i| .{ .import = i },
            .namespace => |n| .{ .namespace = n },
            else => .{ .other = raw_at },
        };
    }

    fn finishRawAtRule(
        self: *Stream,
        name_token: tok.Token,
        prelude_perm: []parser.ComponentValue,
        has_block: bool,
    ) ParseError!parser.AtRule {
        if (!has_block) {
            return .{
                .name_token = name_token,
                .prelude = prelude_perm,
                .declarations = &.{},
                .child_rules = &.{},
                .has_block = false,
            };
        }
        const blk = try self.consumeRawStyleBlock(.right_curly);
        return .{
            .name_token = name_token,
            .prelude = prelude_perm,
            .declarations = blk.declarations,
            .child_rules = blk.child_rules,
            .has_block = true,
        };
    }

    fn consumeRawCv(self: *Stream) ParseError!parser.ComponentValue {
        const t = self.next();
        return switch (t.kind) {
            .left_curly, .left_square, .left_paren => .{ .simple_block = try self.consumeRawSimpleBlock(t) },
            .function => .{ .function = try self.consumeRawFunction(t) },
            else => .{ .token = t },
        };
    }

    fn consumeRawSimpleBlock(self: *Stream, associated: tok.Token) ParseError!parser.SimpleBlock {
        const ending: tok.Kind = switch (associated.kind) {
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
        var vals: std.ArrayList(parser.ComponentValue) = .empty;
        while (true) {
            const t = self.peek();
            if (t.kind == ending) {
                _ = self.next();
                break;
            }
            if (t.kind == .eof) break;
            try vals.append(self.perm, try self.consumeRawCv());
        }
        return .{ .associated = associated, .value = try vals.toOwnedSlice(self.perm) };
    }

    fn consumeRawFunction(self: *Stream, name_token: tok.Token) ParseError!parser.Function {
        if (self.depth >= limits.MAX_PARSE_DEPTH) {
            self.skipUntil(.right_paren);
            return .{ .name_token = name_token, .value = &.{} };
        }
        self.depth += 1;
        defer self.depth -= 1;
        var vals: std.ArrayList(parser.ComponentValue) = .empty;
        while (true) {
            const t = self.peek();
            if (t.kind == .right_paren) {
                _ = self.next();
                break;
            }
            if (t.kind == .eof) break;
            try vals.append(self.perm, try self.consumeRawCv());
        }
        return .{ .name_token = name_token, .value = try vals.toOwnedSlice(self.perm) };
    }

    const RawBlock = struct {
        declarations: []parser.Declaration,
        child_rules: []parser.Rule,
    };

    fn consumeRawStyleBlock(self: *Stream, ending: tok.Kind) ParseError!RawBlock {
        if (self.depth >= limits.MAX_PARSE_DEPTH) {
            self.skipUntil(ending);
            return .{ .declarations = &.{}, .child_rules = &.{} };
        }
        self.depth += 1;
        defer self.depth -= 1;
        var declarations: std.ArrayList(parser.Declaration) = .empty;
        var child_rules: std.ArrayList(parser.Rule) = .empty;
        while (true) {
            const t = self.next();
            switch (t.kind) {
                .whitespace, .semicolon => continue,
                .eof => break,
                .at_keyword => {
                    var prelude: std.ArrayList(parser.ComponentValue) = .empty;
                    var has_blk = false;
                    while (true) {
                        const pt = self.peek();
                        if (pt.kind == .semicolon) {
                            _ = self.next();
                            break;
                        }
                        if (pt.kind == .eof) break;
                        if (pt.kind == .left_curly) {
                            _ = self.next();
                            has_blk = true;
                            break;
                        }
                        try prelude.append(self.perm, try self.consumeRawCv());
                    }
                    const child_at = try self.finishRawAtRule(t, try prelude.toOwnedSlice(self.perm), has_blk);
                    try child_rules.append(self.perm, .{ .at = child_at });
                },
                .ident => {
                    const after_ident = self.mark();
                    self.skipWhitespace();
                    if (self.peek().kind == .colon) {
                        _ = self.next();
                        var val: std.ArrayList(parser.ComponentValue) = .empty;
                        while (true) {
                            const vt = self.peek();
                            if (vt.kind == .eof or vt.kind == .semicolon or vt.kind == .right_curly) break;
                            try val.append(self.perm, try self.consumeRawCv());
                        }
                        const imp = parser.stripImportantSlice(self.source, val.items);
                        val.items.len = imp.len;
                        try declarations.append(self.perm, .{
                            .name_token = t,
                            .value = try val.toOwnedSlice(self.perm),
                            .important = imp.important,
                        });
                        continue;
                    }
                    self.restore(after_ident);
                    self.reconsume(t);
                    if (try self.consumeRawQualifiedRuleUntil(ending)) |q| {
                        try child_rules.append(self.perm, .{ .qualified = q });
                    } else {
                        self.restore(after_ident);
                        self.consumeBadDeclarationRemnants(ending);
                    }
                },
                else => {
                    if (t.kind == ending) break;
                    self.reconsume(t);
                    const saved = self.mark();
                    if (try self.consumeRawQualifiedRuleUntil(ending)) |q| {
                        try child_rules.append(self.perm, .{ .qualified = q });
                    } else {
                        self.restore(saved);
                        self.consumeBadDeclarationRemnants(ending);
                    }
                },
            }
        }
        return .{
            .declarations = try declarations.toOwnedSlice(self.perm),
            .child_rules = try child_rules.toOwnedSlice(self.perm),
        };
    }

    fn consumeRawQualifiedRuleUntil(self: *Stream, ending: tok.Kind) ParseError!?parser.QualifiedRule {
        var prelude: std.ArrayList(parser.ComponentValue) = .empty;
        while (true) {
            const t = self.peek();
            if (t.kind == .eof or t.kind == ending) return null;
            if (t.kind == .left_curly) {
                _ = self.next();
                const blk = try self.consumeRawStyleBlock(.right_curly);
                return .{
                    .prelude = try prelude.toOwnedSlice(self.perm),
                    .declarations = blk.declarations,
                    .child_rules = blk.child_rules,
                };
            }
            try prelude.append(self.perm, try self.consumeRawCv());
        }
    }
};

pub const CheckerAlloc = struct { allocator: Allocator };

fn supportsProperty(
    ctx: ?*anyopaque,
    property: []const u8,
    value: []const parser.ComponentValue,
    source: []const u8,
) bool {
    const ca: *const CheckerAlloc = @ptrCast(@alignCast(ctx orelse return false));
    const typed = properties.parseNamedDeclaration(ca.allocator, source, property, value, false) catch return false;
    return typed.len > 0;
}

fn supportsSelector(
    ctx: ?*anyopaque,
    source: []const u8,
    args: []const parser.ComponentValue,
) bool {
    const ca: *const CheckerAlloc = @ptrCast(@alignCast(ctx orelse return false));
    const list = selector.parseSelectorListFromValues(ca.allocator, source, args) catch return false;
    return list != null;
}

pub fn supportsChecker(alloc_holder: *CheckerAlloc) at_rules.SupportsChecker {
    return .{
        .ctx = alloc_holder,
        .supports_property = &supportsProperty,
        .supports_selector = &supportsSelector,
    };
}

pub fn makeSupportsChecker(allocator: Allocator) struct { holder: CheckerAlloc, checker: at_rules.SupportsChecker } {
    var holder = CheckerAlloc{ .allocator = allocator };
    return .{ .holder = holder, .checker = supportsChecker(&holder) };
}

fn serializeRules(source: []const u8, rules: []const Rule, writer: *std.Io.Writer, indent: usize) std.Io.Writer.Error!void {
    for (rules) |rule| {
        try writeIndent(writer, indent);
        switch (rule) {
            .style => |s| try serializeStyle(source, s, writer, indent),
            .at => |a| try serializeAt(source, a, writer, indent),
        }
    }
}

fn writeIndent(writer: *std.Io.Writer, indent: usize) std.Io.Writer.Error!void {
    var i: usize = 0;
    while (i < indent) : (i += 1) try writer.writeAll("  ");
}

fn serializeDecls(source: []const u8, decls: []const TypedDeclaration, writer: *std.Io.Writer, indent: usize) std.Io.Writer.Error!void {
    for (decls) |d| {
        try writeIndent(writer, indent);
        if (d.custom_name) |n| {
            try writer.writeAll(n);
        } else {
            try writer.writeAll(properties.cssName(d.id));
        }
        try writer.writeAll(": ");
        try properties.serializeValue(source, d.value, writer);
        if (d.important) try writer.writeAll(" !important");
        try writer.writeAll(";\n");
    }
}

fn serializeStyle(source: []const u8, s: StyleRule, writer: *std.Io.Writer, indent: usize) std.Io.Writer.Error!void {
    try selector.formatSelectorList(s.selectors, writer);
    try writer.writeAll(" {");
    if (s.declarations.len == 0 and s.child_rules.len == 0) {
        try writer.writeAll(" }\n");
        return;
    }
    try writer.writeByte('\n');
    try serializeDecls(source, s.declarations, writer, indent + 1);
    try serializeRules(source, s.child_rules, writer, indent + 1);
    try writeIndent(writer, indent);
    try writer.writeAll("}\n");
}

fn serializeAt(source: []const u8, a: AtOm, writer: *std.Io.Writer, indent: usize) std.Io.Writer.Error!void {
    switch (a) {
        .media => |m| {
            try writer.writeAll("@media");
            if (m.prelude.len > 0) {
                try writer.writeByte(' ');
                try properties.serializeCvs(source, m.prelude, writer);
            }
            try writer.writeAll(" {\n");
            try serializeRules(source, m.rules, writer, indent + 1);
            try writeIndent(writer, indent);
            try writer.writeAll("}\n");
        },
        .supports => |s| {
            try writer.writeAll("@supports");
            if (s.prelude.len > 0) {
                try writer.writeByte(' ');
                try properties.serializeCvs(source, s.prelude, writer);
            }
            try writer.writeAll(" {\n");
            try serializeRules(source, s.rules, writer, indent + 1);
            try writeIndent(writer, indent);
            try writer.writeAll("}\n");
        },
        .layer => |l| {
            try writer.writeAll("@layer");
            if (l.prelude.len > 0) {
                try writer.writeByte(' ');
                try properties.serializeCvs(source, l.prelude, writer);
            }
            switch (l.rule) {
                .statement => try writer.writeAll(";\n"),
                .block => {
                    try writer.writeAll(" {\n");
                    try serializeRules(source, l.rules, writer, indent + 1);
                    try writeIndent(writer, indent);
                    try writer.writeAll("}\n");
                },
            }
        },
        .container => |c| {
            try writer.writeAll("@container");
            var lo: usize = 0;
            var hi = c.prelude.len;
            while (lo < hi and c.prelude[lo] == .token and c.prelude[lo].token.kind == .whitespace) lo += 1;
            while (hi > lo and c.prelude[hi - 1] == .token and c.prelude[hi - 1].token.kind == .whitespace) hi -= 1;
            if (lo < hi) {
                try writer.writeByte(' ');
                try properties.serializeCvs(source, c.prelude[lo..hi], writer);
            }
            try writer.writeAll(" {\n");
            try serializeRules(source, c.rules, writer, indent + 1);
            try writeIndent(writer, indent);
            try writer.writeAll("}\n");
        },
        .scope => |sc| {
            try writer.writeAll("@scope");
            var lo: usize = 0;
            var hi = sc.prelude.len;
            while (lo < hi and sc.prelude[lo] == .token and sc.prelude[lo].token.kind == .whitespace) lo += 1;
            while (hi > lo and sc.prelude[hi - 1] == .token and sc.prelude[hi - 1].token.kind == .whitespace) hi -= 1;
            if (lo < hi) {
                try writer.writeByte(' ');
                try properties.serializeCvs(source, sc.prelude[lo..hi], writer);
            }
            try writer.writeAll(" {\n");
            try serializeDecls(source, sc.declarations, writer, indent + 1);
            try serializeRules(source, sc.rules, writer, indent + 1);
            try writeIndent(writer, indent);
            try writer.writeAll("}\n");
        },
        .starting_style => |ss| {
            try writer.writeAll("@starting-style {\n");
            try serializeDecls(source, ss.declarations, writer, indent + 1);
            try serializeRules(source, ss.rules, writer, indent + 1);
            try writeIndent(writer, indent);
            try writer.writeAll("}\n");
        },
        .keyframes => |k| try serializeKeyframes(source, k, writer, indent),
        .font_face => |f| try serializeFontFace(f, writer, indent),
        .import => |i| {
            try writer.print("@import url({s});\n", .{i.href});
        },
        .namespace => |n| {
            if (n.prefix) |p| {
                try writer.print("@namespace {s} url({s});\n", .{ p, n.uri });
            } else {
                try writer.print("@namespace url({s});\n", .{n.uri});
            }
        },
        .property => |p| try serializeProperty(source, p, writer, indent),
        .other => |at| {
            try writer.writeAll(at.name_token.lexeme(source));
            try writer.writeAll(" {}\n");
        },
    }
}

fn serializeKeyframes(
    source: []const u8,
    k: at_rules.KeyframesRule,
    writer: *std.Io.Writer,
    indent: usize,
) std.Io.Writer.Error!void {
    try writer.print("@keyframes {s} {{\n", .{k.name});
    for (k.blocks) |block| {
        try writeIndent(writer, indent + 1);
        for (block.selectors, 0..) |sel, i| {
            if (i != 0) try writer.writeAll(", ");
            switch (sel) {
                .from => try writer.writeAll("from"),
                .to => try writer.writeAll("to"),
                .percent => |p| try writer.print("{d}%", .{p}),
            }
        }
        try writer.writeAll(" {\n");
        for (block.declarations) |d| {
            try writeIndent(writer, indent + 2);
            try writer.writeAll(d.name_token.lexeme(source));
            try writer.writeAll(": ");
            try properties.serializeCvs(source, d.value, writer);
            if (d.important) try writer.writeAll(" !important");
            try writer.writeAll(";\n");
        }
        try writeIndent(writer, indent + 1);
        try writer.writeAll("}\n");
    }
    try writeIndent(writer, indent);
    try writer.writeAll("}\n");
}

fn serializeProperty(
    source: []const u8,
    p: at_rules.PropertyRule,
    writer: *std.Io.Writer,
    indent: usize,
) std.Io.Writer.Error!void {
    try writer.print("@property {s} {{\n", .{p.name});
    try writeIndent(writer, indent + 1);
    try writer.print("syntax: \"{s}\";\n", .{p.syntax_raw});
    try writeIndent(writer, indent + 1);
    try writer.print("inherits: {s};\n", .{if (p.inherits) "true" else "false"});
    if (p.initial_value) |iv| {
        try writeIndent(writer, indent + 1);
        try writer.writeAll("initial-value: ");
        try properties.serializeCvs(source, iv, writer);
        try writer.writeAll(";\n");
    }
    try writeIndent(writer, indent);
    try writer.writeAll("}\n");
}

fn serializeFontFace(
    f: at_rules.FontFaceRule,
    writer: *std.Io.Writer,
    indent: usize,
) std.Io.Writer.Error!void {
    try writer.writeAll("@font-face {\n");
    if (f.family) |fam| {
        try writeIndent(writer, indent + 1);
        try writer.writeAll("font-family: ");
        try writeCssIdentOrString(fam, writer);
        try writer.writeAll(";\n");
    }
    if (f.src.len > 0) {
        try writeIndent(writer, indent + 1);
        try writer.writeAll("src: ");
        for (f.src, 0..) |s, i| {
            if (i != 0) try writer.writeAll(", ");
            switch (s.kind) {
                .url => try writer.print("url({s})", .{s.value}),
                .local => try writer.print("local(\"{s}\")", .{s.value}),
            }
            if (s.format) |fmt| try writer.print(" format(\"{s}\")", .{fmt});
        }
        try writer.writeAll(";\n");
    }
    if (f.weight) |w| {
        try writeIndent(writer, indent + 1);
        if (w.min == w.max) {
            try writer.print("font-weight: {d};\n", .{w.min});
        } else {
            try writer.print("font-weight: {d} {d};\n", .{ w.min, w.max });
        }
    }
    if (f.style) |st| {
        try writeIndent(writer, indent + 1);
        try writer.print("font-style: {s};\n", .{st});
    }
    if (f.display) |d| {
        try writeIndent(writer, indent + 1);
        try writer.print("font-display: {s};\n", .{d});
    }
    if (f.unicode_range.len > 0) {
        try writeIndent(writer, indent + 1);
        try writer.writeAll("unicode-range: ");
        for (f.unicode_range, 0..) |r, i| {
            if (i != 0) try writer.writeAll(", ");
            if (r.start == r.end) {
                try writer.print("U+{X}", .{r.start});
            } else {
                try writer.print("U+{X}-{X}", .{ r.start, r.end });
            }
        }
        try writer.writeAll(";\n");
    }
    try writeIndent(writer, indent);
    try writer.writeAll("}\n");
}

fn writeCssIdentOrString(name: []const u8, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    if (isCssIdent(name)) {
        try writer.writeAll(name);
        return;
    }
    try writer.writeByte('"');
    try writer.writeAll(name);
    try writer.writeByte('"');
}

fn isCssIdent(name: []const u8) bool {
    if (name.len == 0) return false;
    const c0 = name[0];
    if (!std.ascii.isAlphabetic(c0) and c0 != '_' and c0 != '-') return false;
    for (name[1..]) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return false;
    }
    return true;
}

pub fn serializeToString(allocator: Allocator, sheet: StyleSheet) ![]u8 {
    var aw: std.Io.Writer.Allocating = .init(allocator);
    errdefer aw.deinit();
    try sheet.serialize(&aw.writer);
    return aw.toOwnedSlice();
}

test "cssom parse typed style rules and nested" {
    const gpa = std.testing.allocator;
    var sheet = try parse(gpa, "div { color: red; span { margin: 1px; } }");
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 1), sheet.rules.len);
    const style = sheet.rules[0].style;
    try std.testing.expectEqual(@as(usize, 1), style.declarations.len);
    try std.testing.expectEqual(PropertyId.color, style.declarations[0].id);
    try std.testing.expectEqual(@as(usize, 1), style.child_rules.len);
    try std.testing.expectEqual(@as(usize, 4), style.child_rules[0].style.declarations.len);
}

test "cssom supports checker against properties and selectors" {
    const gpa = std.testing.allocator;

    var ast = try parser.parseStylesheet(gpa, "@supports (display: flex) { }");
    defer ast.deinit();
    var holder = CheckerAlloc{ .allocator = ast.arena.allocator() };
    const checker = supportsChecker(&holder);
    const interp = try at_rules.interpret(ast.arena.allocator(), ast.source, ast.rules[0].at);
    try std.testing.expect(checker.eval(ast.arena.allocator(), ast.source, interp.supports.condition));

    var ast2 = try parser.parseStylesheet(gpa, "@supports (display: not-a-value) { }");
    defer ast2.deinit();
    var holder2 = CheckerAlloc{ .allocator = ast2.arena.allocator() };
    const checker2 = supportsChecker(&holder2);
    const interp2 = try at_rules.interpret(ast2.arena.allocator(), ast2.source, ast2.rules[0].at);
    try std.testing.expect(!checker2.eval(ast2.arena.allocator(), ast2.source, interp2.supports.condition));

    var ast3 = try parser.parseStylesheet(gpa, "@supports selector(:hover) { }");
    defer ast3.deinit();
    var holder3 = CheckerAlloc{ .allocator = ast3.arena.allocator() };
    const checker3 = supportsChecker(&holder3);
    const interp3 = try at_rules.interpret(ast3.arena.allocator(), ast3.source, ast3.rules[0].at);
    try std.testing.expect(checker3.eval(ast3.arena.allocator(), ast3.source, interp3.supports.condition));

    var ast4 = try parser.parseStylesheet(gpa, "@supports (cursor: pointer) and (transform: translate(1px)) { }");
    defer ast4.deinit();
    var holder4 = CheckerAlloc{ .allocator = ast4.arena.allocator() };
    const checker4 = supportsChecker(&holder4);
    const interp4 = try at_rules.interpret(ast4.arena.allocator(), ast4.source, ast4.rules[0].at);
    try std.testing.expect(checker4.eval(ast4.arena.allocator(), ast4.source, interp4.supports.condition));

    var ast5 = try parser.parseStylesheet(gpa, "@supports (cursor: 1px) { }");
    defer ast5.deinit();
    var holder5 = CheckerAlloc{ .allocator = ast5.arena.allocator() };
    const checker5 = supportsChecker(&holder5);
    const interp5 = try at_rules.interpret(ast5.arena.allocator(), ast5.source, ast5.rules[0].at);
    try std.testing.expect(!checker5.eval(ast5.arena.allocator(), ast5.source, interp5.supports.condition));
}

test "cssom serialize expanded shorthands" {
    const gpa = std.testing.allocator;
    var sheet = try parse(gpa, "div { margin: 1px 2px; color: red; }");
    defer sheet.deinit();
    const text = try serializeToString(gpa, sheet);
    defer gpa.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "margin-top:") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "margin-right:") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "color:") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "div") != null);
}

test "cssom keyframes and font-face serialize roundtrip" {
    const gpa = std.testing.allocator;
    const css =
        \\@keyframes fade {
        \\  from { opacity: 0; }
        \\  50% { opacity: 0.5; }
        \\  to { opacity: 1; }
        \\}
        \\@font-face {
        \\  font-family: "Foo";
        \\  src: url(foo.woff2) format("woff2"), local("Arial");
        \\  font-weight: 100 900;
        \\  font-style: italic;
        \\  font-display: swap;
        \\  unicode-range: U+0-7F, U+400-4FF;
        \\}
    ;
    var sheet = try parse(gpa, css);
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 2), sheet.rules.len);

    const text = try serializeToString(gpa, sheet);
    defer gpa.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "@keyframes fade") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "from") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "50%") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "opacity") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "@font-face") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "font-family") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "foo.woff2") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "local(\"Arial\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "font-weight") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "italic") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "swap") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "U+") != null);

    var again = try parse(gpa, text);
    defer again.deinit();
    try std.testing.expectEqual(@as(usize, 2), again.rules.len);
    const kf = again.rules[0].at.keyframes;
    try std.testing.expectEqualStrings("fade", kf.name);
    try std.testing.expectEqual(@as(usize, 3), kf.blocks.len);
    try std.testing.expect(kf.blocks[0].selectors[0] == .from);
    try std.testing.expectEqual(@as(f64, 50), kf.blocks[1].selectors[0].percent);
    try std.testing.expect(kf.blocks[2].selectors[0] == .to);
    try std.testing.expectEqual(@as(usize, 1), kf.blocks[0].declarations.len);

    const ff = again.rules[1].at.font_face;
    try std.testing.expectEqualStrings("Foo", ff.family.?);
    try std.testing.expectEqual(@as(usize, 2), ff.src.len);
    try std.testing.expectEqualStrings("foo.woff2", ff.src[0].value);
    try std.testing.expectEqualStrings("woff2", ff.src[0].format.?);
    try std.testing.expect(ff.src[1].kind == .local);
    try std.testing.expectEqualStrings("Arial", ff.src[1].value);
    try std.testing.expectEqual(@as(f64, 100), ff.weight.?.min);
    try std.testing.expectEqual(@as(f64, 900), ff.weight.?.max);
    try std.testing.expectEqualStrings("italic", ff.style.?);
    try std.testing.expectEqualStrings("swap", ff.display.?);
    try std.testing.expectEqual(@as(u32, 0), ff.unicode_range[0].start);
    try std.testing.expectEqual(@as(u32, 0x7F), ff.unicode_range[0].end);
    try std.testing.expectEqual(@as(u32, 0x400), ff.unicode_range[1].start);
    try std.testing.expectEqual(@as(u32, 0x4FF), ff.unicode_range[1].end);
}

test "cssom media wrapping style rules" {
    const gpa = std.testing.allocator;
    var sheet = try parse(gpa, "@media screen { a { display: block } }");
    defer sheet.deinit();
    try std.testing.expect(sheet.rules[0] == .at);
    try std.testing.expectEqual(@as(usize, 1), sheet.rules[0].at.media.rules.len);
    try std.testing.expectEqual(PropertyId.display, sheet.rules[0].at.media.rules[0].style.declarations[0].id);
}

test "cssom @property valid, invalid discard, and serialize roundtrip" {
    const gpa = std.testing.allocator;
    const css =
        \\@property --accent {
        \\  syntax: "<color>";
        \\  inherits: true;
        \\  initial-value: tomato;
        \\}
        \\@property --any {
        \\  syntax: "*";
        \\  inherits: false;
        \\}
        \\@property --missing-inherits {
        \\  syntax: "<length>";
        \\  initial-value: 10px;
        \\}
        \\@property --missing-initial {
        \\  syntax: "<length>";
        \\  inherits: false;
        \\}
        \\@property --relative-initial {
        \\  syntax: "<length>";
        \\  inherits: true;
        \\  initial-value: 1em;
        \\}
        \\@property --var-initial {
        \\  syntax: "<color>";
        \\  inherits: true;
        \\  initial-value: var(--accent);
        \\}
        \\@property --wrong-type {
        \\  syntax: "<color>";
        \\  inherits: true;
        \\  initial-value: 12px;
        \\}
        \\@property not-custom {
        \\  syntax: "<color>";
        \\  inherits: true;
        \\  initial-value: red;
        \\}
        \\@property --no-block;
        \\@property --sizes {
        \\  syntax: "<length>+";
        \\  inherits: false;
        \\  initial-value: 4px 8px;
        \\}
    ;
    var sheet = try parse(gpa, css);
    defer sheet.deinit();
    // Only --accent, --any, and --sizes are valid; all 7 invalid rules are discarded cleanly.
    try std.testing.expectEqual(@as(usize, 3), sheet.rules.len);

    const p0 = sheet.rules[0].at.property;
    try std.testing.expectEqualStrings("--accent", p0.name);
    try std.testing.expectEqualStrings("<color>", p0.syntax_raw);
    try std.testing.expect(p0.inherits);
    try std.testing.expect(p0.initial_value != null);

    const p1 = sheet.rules[1].at.property;
    try std.testing.expectEqualStrings("--any", p1.name);
    try std.testing.expect(p1.syntax == .universal);
    try std.testing.expect(!p1.inherits);
    try std.testing.expect(p1.initial_value == null);

    const p2 = sheet.rules[2].at.property;
    try std.testing.expectEqualStrings("--sizes", p2.name);
    try std.testing.expect(!p2.inherits);

    // Roundtrip: serialize -> re-parse
    const text = try serializeToString(gpa, sheet);
    defer gpa.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "@property --accent") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "syntax: \"<color>\";") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "inherits: true;") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "initial-value: tomato;") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "@property --any") != null);

    var again = try parse(gpa, text);
    defer again.deinit();
    try std.testing.expectEqual(@as(usize, 3), again.rules.len);
    try std.testing.expectEqualStrings("--accent", again.rules[0].at.property.name);
    try std.testing.expect(again.rules[0].at.property.inherits);
    try std.testing.expectEqualStrings("--any", again.rules[1].at.property.name);
    try std.testing.expect(again.rules[1].at.property.syntax == .universal);
    try std.testing.expect(again.rules[1].at.property.initial_value == null);
    try std.testing.expectEqualStrings("--sizes", again.rules[2].at.property.name);
}

test "cssom @container parse, malformed recovery, and serialize roundtrip" {
    const gpa = std.testing.allocator;
    const css =
        \\@container sidebar (width >= 300px) and (300px <= inline-size < 700px) {
        \\  .card { display: grid; }
        \\}
        \\@container style((--a: 1) and not (--b: 2)) {
        \\  .item { color: red; }
        \\}
        \\@container (>>>>) {
        \\  .bad { width: 1px; }
        \\}
    ;
    var sheet = try parse(gpa, css);
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 3), sheet.rules.len);
    const c0 = sheet.rules[0].at.container;
    try std.testing.expectEqualStrings("sidebar", c0.rule.name.?);
    try std.testing.expect(c0.rule.condition != null);
    try std.testing.expectEqual(@as(usize, 1), c0.rules.len);

    const c1 = sheet.rules[1].at.container;
    try std.testing.expect(c1.rule.name == null);
    try std.testing.expect(c1.rule.condition != null);
    try std.testing.expect(c1.rule.condition.? == .style);

    // Malformed general-enclosed parses cleanly as .unknown without aborting
    const c2 = sheet.rules[2].at.container;
    try std.testing.expect(c2.rule.condition != null);
    try std.testing.expect(c2.rule.condition.? == .unknown);

    const text = try serializeToString(gpa, sheet);
    defer gpa.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "@container sidebar (width >= 300px)") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "style((--a: 1) and not (--b: 2))") != null);

    var again = try parse(gpa, text);
    defer again.deinit();
    try std.testing.expectEqual(@as(usize, 3), again.rules.len);
    try std.testing.expectEqualStrings("sidebar", again.rules[0].at.container.rule.name.?);
    try std.testing.expect(again.rules[0].at.container.rule.condition != null);
    try std.testing.expect(again.rules[1].at.container.rule.condition.? == .style);
}

test "cssom @scope and @starting-style parse, invalid discard, and roundtrip" {
    const gpa = std.testing.allocator;
    const css =
        \\@scope (.card) to (> .nested) {
        \\  color: red;
        \\  :scope > p { margin-top: 4px; }
        \\}
        \\@scope {
        \\  p { width: 10px; }
        \\}
        \\@scope to (.stop) {
        \\  span { height: 5px; }
        \\}
        \\@scope invalid-prelude { .x { color: blue; } }
        \\@scope (.card) to { .x { color: blue; } }
        \\@starting-style {
        \\  .box { opacity: 0; }
        \\}
        \\.box {
        \\  opacity: 1;
        \\  @starting-style {
        \\    opacity: 0;
        \\  }
        \\}
        \\@starting-style bogus { .box { opacity: 0; } }
    ;
    var sheet = try parse(gpa, css);
    defer sheet.deinit();
    // 3 valid @scope + 1 top-level @starting-style + 1 .box (with nested @starting-style) = 5 rules
    try std.testing.expectEqual(@as(usize, 5), sheet.rules.len);

    const sc0 = sheet.rules[0].at.scope;
    try std.testing.expect(sc0.rule.start != null);
    try std.testing.expect(sc0.rule.end != null);
    try std.testing.expectEqual(@as(usize, 1), sc0.declarations.len);
    try std.testing.expectEqual(@as(usize, 1), sc0.rules.len);

    const sc1 = sheet.rules[1].at.scope;
    try std.testing.expect(sc1.rule.start == null);
    try std.testing.expect(sc1.rule.end == null);

    const sc2 = sheet.rules[2].at.scope;
    try std.testing.expect(sc2.rule.start == null);
    try std.testing.expect(sc2.rule.end != null);

    const ss0 = sheet.rules[3].at.starting_style;
    try std.testing.expectEqual(@as(usize, 1), ss0.rules.len);

    const box = sheet.rules[4].style;
    try std.testing.expectEqual(@as(usize, 1), box.child_rules.len);
    try std.testing.expectEqual(@as(usize, 1), box.child_rules[0].at.starting_style.declarations.len);

    // Roundtrip: serialize -> re-parse
    const text = try serializeToString(gpa, sheet);
    defer gpa.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "@scope (.card) to (> .nested)") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "@starting-style {") != null);

    var again = try parse(gpa, text);
    defer again.deinit();
    try std.testing.expectEqual(@as(usize, 5), again.rules.len);
    try std.testing.expect(again.rules[0].at.scope.rule.start != null);
    try std.testing.expect(again.rules[0].at.scope.rule.end != null);
    try std.testing.expectEqual(@as(usize, 1), again.rules[0].at.scope.declarations.len);
    try std.testing.expectEqual(@as(usize, 1), again.rules[3].at.starting_style.rules.len);
    try std.testing.expectEqual(@as(usize, 1), again.rules[4].style.child_rules[0].at.starting_style.declarations.len);
}

test "cssom color 5 and values 4 serialize roundtrip" {
    const gpa = std.testing.allocator;
    const css =
        \\.theme {
        \\  color-scheme: light dark;
        \\  color: light-dark(black, white);
        \\  background-color: oklch(from #3b82f6 calc(l + 0.1) c h / 0.8);
        \\  border-top-color: oklch(from currentcolor l c h / 0.5);
        \\  border-bottom-color: color-mix(in oklch longer hue, red 20%, blue 20%);
        \\  width: hypot(3px, 4px);
        \\  height: calc(100% - 20px);
        \\}
    ;
    var sheet = try parse(gpa, css);
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 1), sheet.rules.len);
    const decls = sheet.rules[0].style.declarations;
    try std.testing.expectEqual(@as(usize, 7), decls.len);

    const text = try serializeToString(gpa, sheet);
    defer gpa.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "color-scheme: light dark;") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "light-dark(") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "oklch(from ") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "color-mix(in oklch longer hue,") != null);

    var again = try parse(gpa, text);
    defer again.deinit();
    try std.testing.expectEqual(@as(usize, 1), again.rules.len);
    try std.testing.expectEqual(@as(usize, 7), again.rules[0].style.declarations.len);
    try std.testing.expectApproxEqAbs(@as(f64, 5), again.rules[0].style.declarations[5].value.length_percentage.length.value, 1e-6);
}
