//! Typed at-rules: @media, @supports, @layer, @keyframes, @font-face, @import, @namespace.
const std = @import("std");
const Allocator = std.mem.Allocator;
const parser = @import("parser.zig");
const values = @import("values.zig");
const selector = @import("selector.zig");
const limits = @import("limits.zig");
const tok = @import("tokenizer.zig");
const property_syntax = @import("property_syntax.zig");

pub const ComponentValue = parser.ComponentValue;
pub const Declaration = parser.Declaration;
pub const AtRule = parser.AtRule;
pub const Cursor = values.Cursor;
pub const ParseError = parser.ParseError;
pub const Token = parser.Token;

pub const Interpreted = union(enum) {
    media: MediaRule,
    supports: SupportsRule,
    layer: LayerRule,
    keyframes: KeyframesRule,
    font_face: FontFaceRule,
    import: ImportRule,
    namespace: NamespaceRule,
    property: PropertyRule,
    container: ContainerRule,
    scope: ScopeRule,
    starting_style: StartingStyleRule,
    other,
};

pub fn interpret(allocator: Allocator, source: []const u8, rule: AtRule) ParseError!Interpreted {
    const name = atName(source, rule.name_token);
    if (eql(name, "media")) {
        const list = try parseMediaQueryList(allocator, source, rule.prelude);
        return .{ .media = .{
            .queries = list,
            .declarations = rule.declarations,
            .child_rules = rule.child_rules,
        } };
    }
    if (eql(name, "supports")) {
        const cond = try parseSupportsCondition(allocator, source, rule.prelude) orelse SupportsCondition{ .invalid = {} };
        return .{ .supports = .{
            .condition = cond,
            .declarations = rule.declarations,
            .child_rules = rule.child_rules,
        } };
    }
    if (eql(name, "layer")) {
        return .{ .layer = try parseLayer(allocator, source, rule) };
    }
    if (eql(name, "keyframes") or eql(name, "-webkit-keyframes")) {
        return .{ .keyframes = try parseKeyframes(allocator, source, rule) };
    }
    if (eql(name, "font-face")) {
        return .{ .font_face = try parseFontFace(allocator, source, rule) };
    }
    if (eql(name, "import")) {
        const imp = try parseImport(allocator, source, rule.prelude);
        return if (imp) |v| .{ .import = v } else .other;
    }
    if (eql(name, "namespace")) {
        const ns = parseNamespace(source, rule.prelude);
        return if (ns) |v| .{ .namespace = v } else .other;
    }
    if (eql(name, "property")) {
        const prop = try parseProperty(allocator, source, rule);
        return if (prop) |v| .{ .property = v } else .other;
    }
    if (eql(name, "container")) {
        var cr = try parseContainerPrelude(allocator, source, rule.prelude);
        cr.declarations = rule.declarations;
        cr.child_rules = rule.child_rules;
        return .{ .container = cr };
    }
    if (eql(name, "scope")) {
        if (!rule.has_block) return .other;
        var sr = try parseScopePrelude(allocator, source, rule.prelude) orelse return .other;
        sr.declarations = rule.declarations;
        sr.child_rules = rule.child_rules;
        return .{ .scope = sr };
    }
    if (eql(name, "starting-style")) {
        if (!rule.has_block or !isEmptyPrelude(rule.prelude)) return .other;
        return .{ .starting_style = .{
            .declarations = rule.declarations,
            .child_rules = rule.child_rules,
        } };
    }
    return .other;
}

fn atName(source: []const u8, t: Token) []const u8 {
    const s = t.lexeme(source);
    if (s.len > 0 and s[0] == '@') return s[1..];
    return s;
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

fn identIs(source: []const u8, t: Token, name: []const u8) bool {
    return t.kind == .ident and eql(t.lexeme(source), name);
}

fn delimIs(t: Token, cp: u21) bool {
    return t.kind == .delim and t.delim == cp;
}

fn splitTopLevelComma(cvs: []const ComponentValue, allocator: Allocator) ParseError![][]const ComponentValue {
    var parts: std.ArrayList([]const ComponentValue) = .empty;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= cvs.len) : (i += 1) {
        const comma = if (i < cvs.len) switch (cvs[i]) {
            .token => |t| t.kind == .comma,
            else => false,
        } else true;
        if (!comma) continue;
        try parts.append(allocator, cvs[start..i]);
        start = i + 1;
    }
    return parts.toOwnedSlice(allocator);
}

// -----------------------------------------------------------------------------
// @media
// -----------------------------------------------------------------------------

pub const Cmp = enum { eq, lt, le, gt, ge };

pub const MfValue = union(enum) {
    ident: []const u8,
    number: f64,
    length: values.Length,
    resolution: values.Resolution,
    ratio: values.Ratio,
};

pub const MediaFeature = union(enum) {
    boolean: []const u8,
    plain: struct { name: []const u8, value: MfValue },
    range: struct {
        left: MfValue,
        left_op: Cmp,
        name: []const u8,
        right_op: ?Cmp = null,
        right: ?MfValue = null,
    },
};

pub const MediaBool = union(enum) {
    not: *MediaBool,
    and_list: []MediaBool,
    or_list: []MediaBool,
    feature: MediaFeature,
    unknown,
};

pub const MediaQuery = struct {
    invalid: bool = false,
    negated_type: bool = false,
    only: bool = false,
    media_type: ?[]const u8 = null,
    condition: ?*MediaBool = null,
};

pub const MediaQueryList = struct {
    queries: []MediaQuery,

    pub fn evaluate(self: MediaQueryList, env: MediaEnv) bool {
        if (self.queries.len == 0) return true;
        for (self.queries) |q| {
            if (evalQuery(q, env)) return true;
        }
        return false;
    }
};

pub const MediaRule = struct {
    queries: MediaQueryList,
    declarations: []Declaration,
    child_rules: []parser.Rule,
};

pub const MediaEnv = struct {
    media_type: []const u8 = "screen",
    width_px: f64 = 800,
    height_px: f64 = 600,
    color_scheme: []const u8 = "light",
    prefers_color_scheme: ?[]const u8 = null,
    orientation: []const u8 = "landscape",
    dpi: f64 = 96,
    hover: bool = true,
    color_bits: u32 = 8,

    pub fn prefersColorScheme(self: MediaEnv) []const u8 {
        return self.prefers_color_scheme orelse self.color_scheme;
    }
};

pub fn parseMediaQueryList(allocator: Allocator, source: []const u8, prelude: []const ComponentValue) ParseError!MediaQueryList {
    // Fast path: check if there are any top-level commas.
    var has_comma = false;
    for (prelude) |cv| {
        if (cv == .token and cv.token.kind == .comma) {
            has_comma = true;
            break;
        }
    }
    if (!has_comma) {
        var c = Cursor{ .source = source, .values = prelude };
        if (c.atEnd()) return .{ .queries = &.{} };
        const q = try parseMediaQuery(allocator, source, prelude);
        const queries = try allocator.alloc(MediaQuery, 1);
        queries[0] = q;
        return .{ .queries = queries };
    }
    const parts = try splitTopLevelComma(prelude, allocator);
    const queries = try allocator.alloc(MediaQuery, parts.len);
    for (parts, queries) |part, *q| {
        q.* = try parseMediaQuery(allocator, source, part);
    }
    return .{ .queries = queries };
}

fn parseMediaQuery(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!MediaQuery {
    var c = Cursor{ .source = source, .values = cvs };
    c.skipWs();
    if (c.peek() == null) return .{}; // empty = all
    const first = c.peekToken();
    if (first) |t| {
        if (t.kind == .ident) {
            const word = t.lexeme(source);
            const is_not = eql(word, "not");
            const is_only = eql(word, "only");
            if (is_not or is_only) {
                const saved = c.i;
                _ = c.next();
                c.skipWs();
                if (c.peek()) |v| switch (v) {
                    .simple_block => {
                        if (is_only) return .{ .invalid = true };
                        c.i = saved;
                        if (try parseMediaCondition(allocator, source, &c)) |cond| {
                            if (!c.atEnd()) return .{ .invalid = true };
                            const p = try allocator.create(MediaBool);
                            p.* = cond;
                            return .{ .condition = p };
                        }
                        return .{ .invalid = true };
                    },
                    else => {},
                };
                return try parseTypedMediaQuery(allocator, source, &c, is_not, is_only);
            }
            return try parseTypedMediaQuery(allocator, source, &c, false, false);
        }
    }
    if (try parseMediaCondition(allocator, source, &c)) |cond| {
        if (!c.atEnd()) return .{ .invalid = true };
        const p = try allocator.create(MediaBool);
        p.* = cond;
        return .{ .condition = p };
    }
    return .{ .invalid = true };
}

fn parseTypedMediaQuery(allocator: Allocator, source: []const u8, c: *Cursor, is_not: bool, is_only: bool) ParseError!MediaQuery {
    const type_tok = c.peekToken() orelse return .{ .invalid = true };
    if (type_tok.kind != .ident) return .{ .invalid = true };
    const mtype = type_tok.lexeme(source);
    _ = c.next();
    var and_cond: ?*MediaBool = null;
    c.skipWs();
    if (c.peekToken()) |and_t| {
        if (identIs(source, and_t, "and")) {
            _ = c.next();
            and_cond = try parseMediaConditionWithoutOr(allocator, source, c);
            if (and_cond == null) return .{ .invalid = true };
        }
    }
    if (!c.atEnd()) return .{ .invalid = true };
    return .{
        .negated_type = is_not,
        .only = is_only,
        .media_type = mtype,
        .condition = and_cond,
    };
}

fn parseMediaCondition(allocator: Allocator, source: []const u8, c: *Cursor) ParseError!?MediaBool {
    c.skipWs();
    if (c.peekToken()) |t| {
        if (identIs(source, t, "not")) {
            _ = c.next();
            const inner = try parseMediaInParens(allocator, source, c) orelse return null;
            const p = try allocator.create(MediaBool);
            p.* = inner;
            return .{ .not = p };
        }
    }
    const first = try parseMediaInParens(allocator, source, c) orelse return null;
    c.skipWs();
    if (c.peekToken()) |t| {
        if (identIs(source, t, "and")) return try parseMediaAndOr(allocator, source, c, first, .and_list);
        if (identIs(source, t, "or")) return try parseMediaAndOr(allocator, source, c, first, .or_list);
    }
    return first;
}

fn parseMediaConditionWithoutOr(allocator: Allocator, source: []const u8, c: *Cursor) ParseError!?*MediaBool {
    const cond = try parseMediaCondition(allocator, source, c) orelse return null;
    switch (cond) {
        .or_list => return null,
        else => {},
    }
    const p = try allocator.create(MediaBool);
    p.* = cond;
    return p;
}

const AndOr = enum { and_list, or_list };

fn parseMediaAndOr(allocator: Allocator, source: []const u8, c: *Cursor, first: MediaBool, which: AndOr) ParseError!?MediaBool {
    var items: std.ArrayList(MediaBool) = .empty;
    try items.append(allocator, first);
    const kw: []const u8 = if (which == .and_list) "and" else "or";
    while (true) {
        c.skipWs();
        const t = c.peekToken() orelse break;
        if (!identIs(source, t, kw)) break;
        _ = c.next();
        const next_item = try parseMediaInParens(allocator, source, c) orelse return null;
        try items.append(allocator, next_item);
    }
    const slice = try items.toOwnedSlice(allocator);
    return switch (which) {
        .and_list => .{ .and_list = slice },
        .or_list => .{ .or_list = slice },
    };
}

fn parseMediaInParens(allocator: Allocator, source: []const u8, c: *Cursor) ParseError!?MediaBool {
    c.skipWs();
    const v = c.peek() orelse return null;
    switch (v) {
        .simple_block => |b| {
            if (b.associated.kind != .left_paren) return null;
            _ = c.next();
            var inner = Cursor{ .source = source, .values = b.value };
            inner.skipWs();
            if (try parseMediaCondition(allocator, source, &inner)) |cond| {
                if (inner.atEnd()) return cond;
            }
            inner = Cursor{ .source = source, .values = b.value };
            if (parseMediaFeature(source, &inner)) |feat| {
                if (inner.atEnd()) return .{ .feature = feat };
            }
            return null;
        },
        .function => {
            _ = c.next();
            return .unknown;
        },
        else => return null,
    }
}

fn parseMediaFeature(source: []const u8, c: *Cursor) ?MediaFeature {
    c.skipWs();
    if (parseMfRange(source, c)) |r| return r;
    c.skipWs();
    const name_tok = c.peekToken() orelse return null;
    if (name_tok.kind != .ident) return null;
    const name = name_tok.lexeme(source);
    _ = c.next();
    c.skipWs();
    if (c.peek() == null) return .{ .boolean = name };
    const colon = c.peekToken() orelse return null;
    if (colon.kind != .colon) return null;
    _ = c.next();
    const value = parseMfValue(source, c) orelse return null;
    return .{ .plain = .{ .name = name, .value = value } };
}

fn parseMfRange(source: []const u8, c: *Cursor) ?MediaFeature {
    const saved = c.i;
    if (parseMfValue(source, c)) |left| {
        c.skipWs();
        if (parseCmp(c)) |op1| {
            c.skipWs();
            if (c.peekToken()) |name_tok| {
                if (name_tok.kind == .ident) {
                    const name = name_tok.lexeme(source);
                    _ = c.next();
                    c.skipWs();
                    if (parseCmp(c)) |op2| {
                        if (sameDirection(op1, op2)) {
                            c.skipWs();
                            if (parseMfValue(source, c)) |right| {
                                return .{ .range = .{ .left = left, .left_op = op1, .name = name, .right_op = op2, .right = right } };
                            }
                        }
                    } else {
                        return .{ .range = .{ .left = left, .left_op = op1, .name = name } };
                    }
                }
            }
        }
    }
    c.i = saved;
    const name_tok = c.peekToken() orelse return null;
    if (name_tok.kind != .ident) return null;
    const name = name_tok.lexeme(source);
    _ = c.next();
    c.skipWs();
    const op = parseCmp(c) orelse {
        c.i = saved;
        return null;
    };
    c.skipWs();
    const right = parseMfValue(source, c) orelse {
        c.i = saved;
        return null;
    };
    return .{ .range = .{ .left = right, .left_op = flipCmp(op), .name = name } };
}

fn flipCmp(op: Cmp) Cmp {
    return switch (op) {
        .eq => .eq,
        .lt => .gt,
        .le => .ge,
        .gt => .lt,
        .ge => .le,
    };
}

fn sameDirection(a: Cmp, b: Cmp) bool {
    return switch (a) {
        .lt, .le => b == .lt or b == .le,
        .gt, .ge => b == .gt or b == .ge,
        .eq => false,
    };
}

fn parseCmp(c: *Cursor) ?Cmp {
    const t = c.peekToken() orelse return null;
    if (delimIs(t, '=')) {
        _ = c.next();
        return .eq;
    }
    if (delimIs(t, '<')) {
        _ = c.next();
        if (c.peekToken()) |n| {
            if (delimIs(n, '=')) {
                _ = c.next();
                return .le;
            }
        }
        return .lt;
    }
    if (delimIs(t, '>')) {
        _ = c.next();
        if (c.peekToken()) |n| {
            if (delimIs(n, '=')) {
                _ = c.next();
                return .ge;
            }
        }
        return .gt;
    }
    return null;
}

fn parseMfValue(source: []const u8, c: *Cursor) ?MfValue {
    c.skipWs();
    const t = c.peekToken() orelse return null;
    if (t.kind == .ident) {
        _ = c.next();
        return .{ .ident = t.lexeme(source) };
    }
    if (t.kind == .number) {
        const n = values.tokenNumber(source, t) orelse return null;
        _ = c.next();
        const saved = c.i;
        c.skipWs();
        if (c.peekToken()) |slash| {
            if (delimIs(slash, '/')) {
                _ = c.next();
                c.skipWs();
                const d = c.peekToken() orelse {
                    c.i = saved;
                    return .{ .number = n };
                };
                if (d.kind == .number) {
                    const den = values.tokenNumber(source, d) orelse {
                        c.i = saved;
                        return .{ .number = n };
                    };
                    if (den == 0) {
                        c.i = saved;
                        return .{ .number = n };
                    }
                    _ = c.next();
                    return .{ .ratio = .{ .numerator = n, .denominator = den } };
                }
            }
        }
        c.i = saved;
        return .{ .number = n };
    }
    if (t.kind == .dimension) {
        const split = values.splitNumeric(t.lexeme(source)) orelse return null;
        _ = c.next();
        if (values.parseLengthUnit(split.unit)) |u| {
            return .{ .length = .{ .value = split.value, .unit = u } };
        }
        if (values.parseResolutionUnit(split.unit)) |u| {
            return .{ .resolution = .{ .value = split.value, .unit = u } };
        }
        return null;
    }
    return null;
}

fn evalQuery(q: MediaQuery, env: MediaEnv) bool {
    if (q.invalid) return false;
    if (q.media_type) |t| {
        const type_ok = matchMediaType(t, env.media_type);
        const ok = if (q.negated_type) !type_ok else type_ok;
        if (!ok) return false;
        if (q.condition) |cond| return evalMediaBool(cond.*, env);
        return true;
    }
    if (q.condition) |cond| return evalMediaBool(cond.*, env);
    return true;
}

fn matchMediaType(query: []const u8, env: []const u8) bool {
    if (eql(query, "all")) return true;
    return eql(query, env);
}

fn evalMediaBool(b: MediaBool, env: MediaEnv) bool {
    return switch (b) {
        .not => |p| !evalMediaBool(p.*, env),
        .and_list => |items| {
            for (items) |it| if (!evalMediaBool(it, env)) return false;
            return true;
        },
        .or_list => |items| {
            for (items) |it| if (evalMediaBool(it, env)) return true;
            return false;
        },
        .feature => |f| evalFeature(f, env),
        .unknown => false,
    };
}

fn evalFeature(f: MediaFeature, env: MediaEnv) bool {
    return switch (f) {
        .boolean => |name| evalBoolean(name, env),
        .plain => |p| evalPlain(p.name, p.value, env),
        .range => |r| evalRange(r, env),
    };
}

fn evalBoolean(name: []const u8, env: MediaEnv) bool {
    if (eql(name, "hover")) return env.hover;
    if (eql(name, "color")) return env.color_bits > 0;
    if (eql(name, "orientation")) return true;
    return false;
}

fn evalPlain(name: []const u8, value: MfValue, env: MediaEnv) bool {
    if (stripPrefix(name, "min-")) |base| {
        const actual = featureNumber(base, env) orelse return false;
        const wanted = mfToNumber(base, value, env) orelse return false;
        return actual >= wanted;
    }
    if (stripPrefix(name, "max-")) |base| {
        const actual = featureNumber(base, env) orelse return false;
        const wanted = mfToNumber(base, value, env) orelse return false;
        return actual <= wanted;
    }
    if (eql(name, "prefers-color-scheme")) {
        return switch (value) {
            .ident => |id| eql(id, env.prefersColorScheme()),
            else => false,
        };
    }
    if (eql(name, "orientation")) {
        return switch (value) {
            .ident => |id| eql(id, env.orientation),
            else => false,
        };
    }
    const actual = featureNumber(name, env) orelse return false;
    const wanted = mfToNumber(name, value, env) orelse return false;
    return actual == wanted;
}

fn evalRange(r: anytype, env: MediaEnv) bool {
    const actual = featureNumber(r.name, env) orelse return false;
    const left = mfToNumber(r.name, r.left, env) orelse return false;
    if (!compare(left, r.left_op, actual)) return false;
    if (r.right_op) |op| {
        const right = mfToNumber(r.name, r.right orelse return false, env) orelse return false;
        return compare(actual, op, right);
    }
    return true;
}

fn compare(left: f64, op: Cmp, right: f64) bool {
    return switch (op) {
        .eq => left == right,
        .lt => left < right,
        .le => left <= right,
        .gt => left > right,
        .ge => left >= right,
    };
}

fn stripPrefix(name: []const u8, prefix: []const u8) ?[]const u8 {
    if (name.len <= prefix.len) return null;
    if (!eql(name[0..prefix.len], prefix)) return null;
    return name[prefix.len..];
}

fn featureNumber(name: []const u8, env: MediaEnv) ?f64 {
    if (eql(name, "width")) return env.width_px;
    if (eql(name, "height")) return env.height_px;
    if (eql(name, "resolution")) return env.dpi / 96.0;
    if (eql(name, "color")) return @floatFromInt(env.color_bits);
    if (eql(name, "aspect-ratio")) {
        if (env.height_px == 0) return null;
        return env.width_px / env.height_px;
    }
    return null;
}

fn mfToNumber(feature: []const u8, value: MfValue, env: MediaEnv) ?f64 {
    _ = env;
    return switch (value) {
        .number => |n| n,
        .length => |l| l.toPx(),
        .resolution => |r| r.unit.toDppx(r.value),
        .ratio => |r| r.numerator / r.denominator,
        .ident => |id| {
            if (eql(feature, "orientation") or eql(feature, "prefers-color-scheme")) return null;
            _ = id;
            return null;
        },
    };
}

// -----------------------------------------------------------------------------
// @supports
// -----------------------------------------------------------------------------

pub const SupportsDecl = struct {
    property: []const u8,
    value: []const ComponentValue,
};

pub const SupportsCondition = union(enum) {
    not: *SupportsCondition,
    and_list: []SupportsCondition,
    or_list: []SupportsCondition,
    declaration: SupportsDecl,
    selector_args: []const ComponentValue,
    unknown,
    invalid,
};

pub const SupportsRule = struct {
    condition: SupportsCondition,
    declarations: []Declaration,
    child_rules: []parser.Rule,
};

pub const SupportsChecker = struct {
    ctx: ?*anyopaque = null,
    supports_property: ?*const fn (ctx: ?*anyopaque, property: []const u8, value: []const ComponentValue, source: []const u8) bool = null,
    supports_selector: ?*const fn (ctx: ?*anyopaque, source: []const u8, args: []const ComponentValue) bool = null,

    pub fn eval(self: SupportsChecker, allocator: Allocator, source: []const u8, cond: SupportsCondition) bool {
        return evalSupports(cond, self, allocator, source, 0);
    }
};

pub fn parseSupportsCondition(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?SupportsCondition {
    var c = Cursor{ .source = source, .values = cvs };
    return parseSupportsCond(allocator, source, &c);
}

fn parseSupportsCond(allocator: Allocator, source: []const u8, c: *Cursor) ParseError!?SupportsCondition {
    c.skipWs();
    if (c.peekToken()) |t| {
        if (identIs(source, t, "not")) {
            _ = c.next();
            const inner = try parseSupportsInParens(allocator, source, c) orelse return null;
            const p = try allocator.create(SupportsCondition);
            p.* = inner;
            return .{ .not = p };
        }
    }
    const first = try parseSupportsInParens(allocator, source, c) orelse return null;
    c.skipWs();
    if (c.peekToken()) |t| {
        if (identIs(source, t, "and")) return try parseSupportsAndOr(allocator, source, c, first, true);
        if (identIs(source, t, "or")) return try parseSupportsAndOr(allocator, source, c, first, false);
    }
    if (!c.atEnd()) return null;
    return first;
}

fn parseSupportsAndOr(allocator: Allocator, source: []const u8, c: *Cursor, first: SupportsCondition, is_and: bool) ParseError!?SupportsCondition {
    var items: std.ArrayList(SupportsCondition) = .empty;
    try items.append(allocator, first);
    const kw: []const u8 = if (is_and) "and" else "or";
    while (true) {
        c.skipWs();
        const t = c.peekToken() orelse break;
        if (!identIs(source, t, kw)) {
            if (identIs(source, t, "and") or identIs(source, t, "or")) return null;
            break;
        }
        _ = c.next();
        const next_item = try parseSupportsInParens(allocator, source, c) orelse return null;
        try items.append(allocator, next_item);
    }
    if (!c.atEnd()) return null;
    const slice = try items.toOwnedSlice(allocator);
    return if (is_and) .{ .and_list = slice } else .{ .or_list = slice };
}

fn parseSupportsInParens(allocator: Allocator, source: []const u8, c: *Cursor) ParseError!?SupportsCondition {
    c.skipWs();
    const v = c.peek() orelse return null;
    switch (v) {
        .simple_block => |b| {
            if (b.associated.kind != .left_paren) return null;
            _ = c.next();
            var inner = Cursor{ .source = source, .values = b.value };
            if (try parseSupportsCond(allocator, source, &inner)) |cond| {
                if (inner.atEnd()) return cond;
            }
            if (parseSupportsDecl(source, b.value)) |decl| return .{ .declaration = decl };
            return .unknown;
        },
        .function => |f| {
            _ = c.next();
            const fname = values.functionName(source, f.name_token);
            if (eql(fname, "selector")) return .{ .selector_args = f.value };
            return .unknown;
        },
        else => return null,
    }
}

fn parseSupportsDecl(source: []const u8, cvs: []const ComponentValue) ?SupportsDecl {
    var c = Cursor{ .source = source, .values = cvs };
    c.skipWs();
    const name_tok = c.peekToken() orelse return null;
    if (name_tok.kind != .ident) return null;
    const property = name_tok.lexeme(source);
    _ = c.next();
    c.skipWs();
    const colon = c.peekToken() orelse return null;
    if (colon.kind != .colon) return null;
    _ = c.next();
    const start = c.i;
    while (c.peek() != null) _ = c.next();
    var end = c.values.len;
    while (end > start) {
        switch (c.values[end - 1]) {
            .token => |t| if (t.kind == .whitespace) {
                end -= 1;
                continue;
            },
            else => {},
        }
        break;
    }
    if (start >= end) return null;
    return .{ .property = property, .value = c.values[start..end] };
}

fn evalSupports(cond: SupportsCondition, checker: SupportsChecker, allocator: Allocator, source: []const u8, depth: u32) bool {
    if (depth >= limits.MAX_PARSE_DEPTH) return false;
    return switch (cond) {
        .not => |p| !evalSupports(p.*, checker, allocator, source, depth + 1),
        .and_list => |items| {
            for (items) |it| if (!evalSupports(it, checker, allocator, source, depth + 1)) return false;
            return true;
        },
        .or_list => |items| {
            for (items) |it| if (evalSupports(it, checker, allocator, source, depth + 1)) return true;
            return false;
        },
        .declaration => |d| {
            if (checker.supports_property) |f| return f(checker.ctx, d.property, d.value, source);
            return d.property.len > 0;
        },
        .selector_args => |args| {
            if (checker.supports_selector) |f| return f(checker.ctx, source, args);
            const list = selector.parseSelectorListFromValues(allocator, source, args) catch return false;
            return list != null;
        },
        .unknown, .invalid => false,
    };
}

// -----------------------------------------------------------------------------
// @layer
// -----------------------------------------------------------------------------

pub const LayerName = []const []const u8;

pub const LayerRule = union(enum) {
    statement: []LayerName,
    block: struct {
        name: ?LayerName,
        declarations: []Declaration,
        child_rules: []parser.Rule,
    },
};

pub fn parseLayerBlockName(allocator: Allocator, source: []const u8, prelude: []const ComponentValue) ?LayerName {
    var c = Cursor{ .source = source, .values = prelude };
    c.skipWs();
    if (c.peek() == null) return null;
    return parseLayerName(allocator, source, &c);
}

pub fn parseLayerStatement(allocator: Allocator, source: []const u8, prelude: []const ComponentValue) ParseError![]LayerName {
    var names: std.ArrayList(LayerName) = .empty;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= prelude.len) : (i += 1) {
        const comma = if (i < prelude.len) switch (prelude[i]) {
            .token => |t| t.kind == .comma,
            else => false,
        } else true;
        if (!comma) continue;
        var c = Cursor{ .source = source, .values = prelude[start..i] };
        start = i + 1;
        const n = parseLayerName(allocator, source, &c) orelse continue;
        if (!c.atEnd()) continue;
        try names.append(allocator, n);
    }
    return names.toOwnedSlice(allocator);
}

fn parseLayer(allocator: Allocator, source: []const u8, rule: AtRule) ParseError!LayerRule {
    if (rule.has_block) {
        return .{ .block = .{
            .name = parseLayerBlockName(allocator, source, rule.prelude),
            .declarations = rule.declarations,
            .child_rules = rule.child_rules,
        } };
    }
    return .{ .statement = try parseLayerStatement(allocator, source, rule.prelude) };
}

fn parseLayerName(allocator: Allocator, source: []const u8, c: *Cursor) ?LayerName {
    c.skipWs();
    var buf: [8][]const u8 = undefined;
    var len: usize = 0;
    var spill: std.ArrayList([]const u8) = .empty;
    var spilled = false;

    const first = c.peekToken() orelse return null;
    if (first.kind != .ident) return null;
    buf[0] = first.lexeme(source);
    len = 1;
    _ = c.next();
    while (true) {
        c.skipWs();
        const d = c.peekToken() orelse break;
        if (!delimIs(d, '.')) break;
        _ = c.next();
        c.skipWs();
        const next_t = c.peekToken() orelse return null;
        if (next_t.kind != .ident) return null;
        const seg = next_t.lexeme(source);
        if (!spilled) {
            if (len < buf.len) {
                buf[len] = seg;
                len += 1;
            } else {
                spill.ensureTotalCapacity(allocator, 16) catch return null;
                spill.appendSliceAssumeCapacity(buf[0..len]);
                spill.append(allocator, seg) catch return null;
                spilled = true;
            }
        } else {
            spill.append(allocator, seg) catch return null;
        }
        _ = c.next();
    }
    if (spilled) return spill.toOwnedSlice(allocator) catch null;
    return allocator.dupe([]const u8, buf[0..len]) catch null;
}

// -----------------------------------------------------------------------------
// @keyframes
// -----------------------------------------------------------------------------

pub const KeyframeSelector = union(enum) {
    from,
    to,
    percent: f64,
};

pub const KeyframeBlock = struct {
    selectors: []KeyframeSelector,
    declarations: []Declaration,
};

pub const KeyframesRule = struct {
    name: []const u8,
    blocks: []KeyframeBlock,
};

fn parseKeyframes(allocator: Allocator, source: []const u8, rule: AtRule) ParseError!KeyframesRule {
    var c = Cursor{ .source = source, .values = rule.prelude };
    c.skipWs();
    const name = blk: {
        const t = c.peekToken() orelse break :blk "";
        if (t.kind == .ident) {
            const n = t.lexeme(source);
            if (eql(n, "none")) break :blk "";
            _ = c.next();
            break :blk n;
        }
        if (t.kind == .string) {
            _ = c.next();
            break :blk values.unwrapString(t.lexeme(source));
        }
        break :blk "";
    };
    var blocks: std.ArrayList(KeyframeBlock) = .empty;
    for (rule.child_rules) |child| {
        switch (child) {
            .qualified => |q| {
                const sels = parseKeyframeSelectors(allocator, source, q.prelude) orelse continue;
                try blocks.append(allocator, .{ .selectors = sels, .declarations = q.declarations });
            },
            .at => {},
        }
    }
    return .{ .name = name, .blocks = try blocks.toOwnedSlice(allocator) };
}

fn parseKeyframeSelectors(allocator: Allocator, source: []const u8, prelude: []const ComponentValue) ?[]KeyframeSelector {
    const parts = splitTopLevelComma(prelude, allocator) catch return null;
    var sels: std.ArrayList(KeyframeSelector) = .empty;
    for (parts) |part| {
        var c = Cursor{ .source = source, .values = part };
        c.skipWs();
        const t = c.peekToken() orelse return null;
        if (t.kind == .ident and eql(t.lexeme(source), "from")) {
            sels.append(allocator, .from) catch return null;
        } else if (t.kind == .ident and eql(t.lexeme(source), "to")) {
            sels.append(allocator, .to) catch return null;
        } else if (t.kind == .percentage) {
            const n = values.tokenNumber(source, t) orelse return null;
            sels.append(allocator, .{ .percent = n }) catch return null;
        } else return null;
        _ = c.next();
        if (!c.atEnd()) return null;
    }
    return sels.toOwnedSlice(allocator) catch null;
}

// -----------------------------------------------------------------------------
// @font-face
// -----------------------------------------------------------------------------

pub const FontFaceSrc = struct {
    kind: enum { url, local },
    value: []const u8,
    format: ?[]const u8 = null,
};

pub const FontWeight = struct {
    min: f64,
    max: f64,
};

pub const UnicodeRange = struct {
    start: u32,
    end: u32,
};

pub const FontFaceRule = struct {
    family: ?[]const u8 = null,
    src: []FontFaceSrc = &.{},
    weight: ?FontWeight = null,
    style: ?[]const u8 = null,
    display: ?[]const u8 = null,
    unicode_range: []UnicodeRange = &.{},
};

fn parseFontFace(allocator: Allocator, source: []const u8, rule: AtRule) ParseError!FontFaceRule {
    var out: FontFaceRule = .{};
    for (rule.declarations) |d| {
        const prop = d.name_token.lexeme(source);
        if (eql(prop, "font-family")) {
            out.family = parseFamilyName(source, d.value);
        } else if (eql(prop, "src")) {
            out.src = try parseFontSrcList(allocator, source, d.value);
        } else if (eql(prop, "font-weight")) {
            out.weight = parseFontWeight(source, d.value);
        } else if (eql(prop, "font-style")) {
            out.style = firstIdent(source, d.value);
        } else if (eql(prop, "font-display")) {
            out.display = firstIdent(source, d.value);
        } else if (eql(prop, "unicode-range")) {
            out.unicode_range = try parseUnicodeRanges(allocator, source, d.value);
        }
    }
    return out;
}

fn parseFamilyName(source: []const u8, cvs: []const ComponentValue) ?[]const u8 {
    var c = Cursor{ .source = source, .values = cvs };
    c.skipWs();
    const t = c.peekToken() orelse return null;
    if (t.kind == .string) return values.unwrapString(t.lexeme(source));
    if (t.kind == .ident) return t.lexeme(source);
    return null;
}

fn firstIdent(source: []const u8, cvs: []const ComponentValue) ?[]const u8 {
    var c = Cursor{ .source = source, .values = cvs };
    c.skipWs();
    const t = c.peekToken() orelse return null;
    if (t.kind != .ident) return null;
    return t.lexeme(source);
}

fn parseFontWeight(source: []const u8, cvs: []const ComponentValue) ?FontWeight {
    var c = Cursor{ .source = source, .values = cvs };
    c.skipWs();
    const n1 = parseWeightToken(source, &c) orelse return null;
    c.skipWs();
    if (parseWeightToken(source, &c)) |n2| {
        return .{ .min = @min(n1, n2), .max = @max(n1, n2) };
    }
    return .{ .min = n1, .max = n1 };
}

fn parseWeightToken(source: []const u8, c: *Cursor) ?f64 {
    const t = c.peekToken() orelse return null;
    if (t.kind == .ident) {
        const n = t.lexeme(source);
        _ = c.next();
        if (eql(n, "normal")) return 400;
        if (eql(n, "bold")) return 700;
        return null;
    }
    if (t.kind == .number) {
        const v = values.tokenNumber(source, t) orelse return null;
        _ = c.next();
        return v;
    }
    return null;
}

fn parseFontSrcList(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError![]FontFaceSrc {
    const parts = try splitTopLevelComma(cvs, allocator);
    var list: std.ArrayList(FontFaceSrc) = .empty;
    for (parts) |part| {
        if (parseFontSrc(source, part)) |s| try list.append(allocator, s);
    }
    return list.toOwnedSlice(allocator);
}

fn parseFontSrc(source: []const u8, cvs: []const ComponentValue) ?FontFaceSrc {
    var c = Cursor{ .source = source, .values = cvs };
    c.skipWs();
    const v = c.peek() orelse return null;
    var item: FontFaceSrc = undefined;
    switch (v) {
        .token => |t| {
            if (t.kind != .url) return null;
            _ = c.next();
            const lex = t.lexeme(source);
            if (lex.len < 5) return null;
            item = .{ .kind = .url, .value = values.unwrapString(std.mem.trim(u8, lex[4 .. lex.len - 1], " \t\n")) };
        },
        .function => |f| {
            _ = c.next();
            const fname = values.functionName(source, f.name_token);
            if (eql(fname, "url") or eql(fname, "src")) {
                var ic = Cursor{ .source = source, .values = f.value };
                ic.skipWs();
                const t = ic.peekToken() orelse return null;
                item = .{ .kind = .url, .value = values.unwrapString(t.lexeme(source)) };
            } else if (eql(fname, "local")) {
                var ic = Cursor{ .source = source, .values = f.value };
                ic.skipWs();
                const t = ic.peekToken() orelse return null;
                item = .{ .kind = .local, .value = values.unwrapString(t.lexeme(source)) };
            } else return null;
        },
        else => return null,
    }
    c.skipWs();
    if (c.peek()) |fmt_v| switch (fmt_v) {
        .function => |f| {
            if (eql(values.functionName(source, f.name_token), "format")) {
                _ = c.next();
                var ic = Cursor{ .source = source, .values = f.value };
                ic.skipWs();
                if (ic.peekToken()) |t| item.format = values.unwrapString(t.lexeme(source));
            }
        },
        else => {},
    };
    return item;
}

fn parseUnicodeRanges(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError![]UnicodeRange {
    const parts = try splitTopLevelComma(cvs, allocator);
    var list: std.ArrayList(UnicodeRange) = .empty;
    for (parts) |part| {
        if (parseOneUnicodeRange(source, part)) |r| try list.append(allocator, r);
    }
    return list.toOwnedSlice(allocator);
}

fn parseOneUnicodeRange(source: []const u8, cvs: []const ComponentValue) ?UnicodeRange {
    var buf: [64]u8 = undefined;
    var n: usize = 0;
    for (cvs) |cv| {
        switch (cv) {
            .token => |t| {
                if (t.kind == .whitespace) continue;
                const lex = t.lexeme(source);
                if (n + lex.len > buf.len) return null;
                @memcpy(buf[n..][0..lex.len], lex);
                n += lex.len;
            },
            else => return null,
        }
    }
    return parseUnicodeRangeString(buf[0..n]);
}

fn parseUnicodeRangeString(s: []const u8) ?UnicodeRange {
    if (s.len < 3) return null;
    if (!(s[0] == 'U' or s[0] == 'u') or s[1] != '+') return null;
    const rest = s[2..];
    var dash: ?usize = null;
    for (rest, 0..) |ch, i| {
        if (ch == '-') dash = i;
    }
    if (dash) |d| {
        const start = parseHexQ(rest[0..d]) orelse return null;
        const end = parseHexQ(rest[d + 1 ..]) orelse return null;
        return .{ .start = start.start, .end = end.end };
    }
    return parseHexQ(rest);
}

fn parseHexQ(s: []const u8) ?UnicodeRange {
    if (s.len == 0 or s.len > 6) return null;
    var start: u32 = 0;
    var end: u32 = 0;
    var seen_q = false;
    for (s) |ch| {
        const nibble: u32 = switch (ch) {
            '0'...'9' => ch - '0',
            'a'...'f' => ch - 'a' + 10,
            'A'...'F' => ch - 'A' + 10,
            '?' => 0,
            else => return null,
        };
        if (ch == '?') {
            seen_q = true;
            start = start << 4;
            end = (end << 4) | 0xF;
        } else {
            if (seen_q) return null;
            start = (start << 4) | nibble;
            end = (end << 4) | nibble;
        }
    }
    return .{ .start = start, .end = end };
}

// -----------------------------------------------------------------------------
// @import / @namespace
// -----------------------------------------------------------------------------

pub const ImportLayer = union(enum) {
    none,
    anonymous,
    named: LayerName,
};

pub const ImportRule = struct {
    href: []const u8,
    layer: ImportLayer = .none,
    supports: ?SupportsCondition = null,
    media: MediaQueryList,
};

pub const NamespaceRule = struct {
    prefix: ?[]const u8,
    uri: []const u8,
};

pub fn parseImport(allocator: Allocator, source: []const u8, prelude: []const ComponentValue) ParseError!?ImportRule {
    var c = Cursor{ .source = source, .values = prelude };
    const href = parseHref(source, &c) orelse return null;
    var layer: ImportLayer = .none;
    var supports_cond: ?SupportsCondition = null;
    c.skipWs();
    if (c.peek()) |v| switch (v) {
        .token => |t| {
            if (identIs(source, t, "layer")) {
                _ = c.next();
                layer = .anonymous;
            }
        },
        .function => |f| {
            const fname = values.functionName(source, f.name_token);
            if (eql(fname, "layer")) {
                _ = c.next();
                var lc = Cursor{ .source = source, .values = f.value };
                layer = if (parseLayerName(allocator, source, &lc)) |n| .{ .named = n } else .anonymous;
            }
        },
        else => {},
    };
    c.skipWs();
    if (c.peek()) |v| switch (v) {
        .function => |f| {
            if (eql(values.functionName(source, f.name_token), "supports")) {
                _ = c.next();
                if (try parseSupportsCondition(allocator, source, f.value)) |cond| {
                    supports_cond = cond;
                } else if (parseSupportsDecl(source, f.value)) |decl| {
                    supports_cond = .{ .declaration = decl };
                } else {
                    supports_cond = .invalid;
                }
            }
        },
        else => {},
    };
    const rest = c.values[c.i..];
    const media = try parseMediaQueryList(allocator, source, rest);
    return .{ .href = href, .layer = layer, .supports = supports_cond, .media = media };
}

fn parseHref(source: []const u8, c: *Cursor) ?[]const u8 {
    c.skipWs();
    const v = c.peek() orelse return null;
    switch (v) {
        .token => |t| {
            if (t.kind == .string) {
                _ = c.next();
                return values.unwrapString(t.lexeme(source));
            }
            if (t.kind == .url) {
                _ = c.next();
                const lex = t.lexeme(source);
                if (lex.len < 5) return null;
                return values.unwrapString(std.mem.trim(u8, lex[4 .. lex.len - 1], " \t\n"));
            }
            return null;
        },
        .function => |f| {
            if (!eql(values.functionName(source, f.name_token), "url") and
                !eql(values.functionName(source, f.name_token), "src")) return null;
            _ = c.next();
            var ic = Cursor{ .source = source, .values = f.value };
            ic.skipWs();
            const t = ic.peekToken() orelse return null;
            return values.unwrapString(t.lexeme(source));
        },
        else => return null,
    }
}

pub fn parseNamespace(source: []const u8, prelude: []const ComponentValue) ?NamespaceRule {
    var c = Cursor{ .source = source, .values = prelude };
    c.skipWs();
    var prefix: ?[]const u8 = null;
    if (c.peekToken()) |t| {
        if (t.kind == .ident) {
            prefix = t.lexeme(source);
            _ = c.next();
            c.skipWs();
        }
    }
    const uri = parseHref(source, &c) orelse return null;
    if (!c.atEnd()) return null;
    return .{ .prefix = prefix, .uri = uri };
}

// -----------------------------------------------------------------------------
// @property (CSS Properties and Values API Level 1)
// -----------------------------------------------------------------------------

pub const PropertyRule = struct {
    name: []const u8,
    syntax_raw: []const u8,
    syntax: property_syntax.Syntax,
    inherits: bool,
    initial_value: ?[]const ComponentValue = null,
};

fn trimWsCvs(cvs: []const ComponentValue) []const ComponentValue {
    var a: usize = 0;
    var b = cvs.len;
    while (a < b and cvs[a] == .token and cvs[a].token.kind == .whitespace) a += 1;
    while (b > a and cvs[b - 1] == .token and cvs[b - 1].token.kind == .whitespace) b -= 1;
    return cvs[a..b];
}

pub fn parseProperty(allocator: Allocator, source: []const u8, rule: AtRule) ParseError!?PropertyRule {
    if (!rule.has_block) return null;

    var c = Cursor{ .source = source, .values = rule.prelude };
    c.skipWs();
    const name_tok = c.peekToken() orelse return null;
    if (name_tok.kind != .ident) return null;
    _ = c.next();
    if (!c.atEnd()) return null;

    const name = try tok.unescapeIdent(allocator, name_tok.lexeme(source));
    if (name.len <= 2 or name[0] != '-' or name[1] != '-') return null;

    var syntax_raw: ?[]const u8 = null;
    var syntax: ?property_syntax.Syntax = null;
    var inherits: ?bool = null;
    var has_initial = false;
    var initial_cvs: []const ComponentValue = &.{};

    for (rule.declarations) |d| {
        if (d.important) continue;
        const prop = d.name_token.lexeme(source);
        if (eql(prop, "syntax")) {
            const tv = trimWsCvs(d.value);
            if (tv.len != 1 or tv[0] != .token or tv[0].token.kind != .string) continue;
            const raw = values.unwrapString(tv[0].token.lexeme(source));
            const parsed = try property_syntax.parseSyntax(allocator, raw) orelse continue;
            syntax_raw = raw;
            syntax = parsed;
        } else if (eql(prop, "inherits")) {
            const tv = trimWsCvs(d.value);
            if (tv.len != 1 or tv[0] != .token or tv[0].token.kind != .ident) continue;
            const kw = tv[0].token.lexeme(source);
            if (eql(kw, "true")) {
                inherits = true;
            } else if (eql(kw, "false")) {
                inherits = false;
            }
        } else if (eql(prop, "initial-value")) {
            has_initial = true;
            initial_cvs = trimWsCvs(d.value);
        }
    }

    const syn = syntax orelse return null;
    const raw_syn = syntax_raw orelse return null;
    const inh = inherits orelse return null;

    switch (syn) {
        .universal => {
            if (has_initial) {
                if (!try property_syntax.validate(allocator, source, syn, initial_cvs, true)) return null;
                return .{
                    .name = name,
                    .syntax_raw = raw_syn,
                    .syntax = syn,
                    .inherits = inh,
                    .initial_value = initial_cvs,
                };
            }
            return .{
                .name = name,
                .syntax_raw = raw_syn,
                .syntax = syn,
                .inherits = inh,
                .initial_value = null,
            };
        },
        .components => {
            if (!has_initial) return null;
            if (!try property_syntax.validate(allocator, source, syn, initial_cvs, true)) return null;
            return .{
                .name = name,
                .syntax_raw = raw_syn,
                .syntax = syn,
                .inherits = inh,
                .initial_value = initial_cvs,
            };
        },
    }
}

// -----------------------------------------------------------------------------
// @container (CSS Containment Module Level 3)
// -----------------------------------------------------------------------------

pub const Kleene = enum {
    true_,
    false_,
    unknown,

    pub fn not(self: Kleene) Kleene {
        return switch (self) {
            .true_ => .false_,
            .false_ => .true_,
            .unknown => .unknown,
        };
    }

    pub fn andOp(a: Kleene, b: Kleene) Kleene {
        if (a == .false_ or b == .false_) return .false_;
        if (a == .true_ and b == .true_) return .true_;
        return .unknown;
    }

    pub fn orOp(a: Kleene, b: Kleene) Kleene {
        if (a == .true_ or b == .true_) return .true_;
        if (a == .false_ and b == .false_) return .false_;
        return .unknown;
    }

    pub fn isTrue(self: Kleene) bool {
        return self == .true_;
    }
};

pub const StyleQuery = union(enum) {
    not: *StyleQuery,
    and_list: []StyleQuery,
    or_list: []StyleQuery,
    boolean: []const u8,
    decl: struct {
        name: []const u8,
        value: []const ComponentValue,
    },
    unknown,
};

pub const ContainerCondition = union(enum) {
    not: *ContainerCondition,
    and_list: []ContainerCondition,
    or_list: []ContainerCondition,
    size: MediaFeature,
    style: StyleQuery,
    unknown,
};

pub const ContainerRule = struct {
    name: ?[]const u8 = null,
    condition: ?ContainerCondition = null,
    declarations: []Declaration = &.{},
    child_rules: []parser.Rule = &.{},
};

fn isReservedContainerName(name: []const u8) bool {
    return eql(name, "none") or
        eql(name, "and") or
        eql(name, "not") or
        eql(name, "or") or
        eql(name, "default") or
        values.parseCssWideKeywordFromIdent(name) != null;
}

pub fn parseContainerPrelude(
    allocator: Allocator,
    source: []const u8,
    prelude: []const ComponentValue,
) ParseError!ContainerRule {
    var c = Cursor{ .source = source, .values = prelude };
    c.skipWs();

    var name: ?[]const u8 = null;
    if (c.peekToken()) |t| {
        if (t.kind == .ident) {
            const word = t.lexeme(source);
            if (!eql(word, "not")) {
                if (isReservedContainerName(word)) {
                    return .{};
                }
                name = word;
                _ = c.next();
            }
        }
    }

    const cond = try parseContainerCond(allocator, source, &c, 0) orelse return .{ .name = name };
    if (!c.atEnd()) return .{ .name = name };
    return .{ .name = name, .condition = cond };
}

fn parseContainerCond(
    allocator: Allocator,
    source: []const u8,
    c: *Cursor,
    depth: u32,
) ParseError!?ContainerCondition {
    if (depth >= limits.MAX_PARSE_DEPTH) return .unknown;
    c.skipWs();
    if (c.peekToken()) |t| {
        if (identIs(source, t, "not")) {
            _ = c.next();
            const inner = try parseContainerInParens(allocator, source, c, depth + 1) orelse return null;
            const p = try allocator.create(ContainerCondition);
            p.* = inner;
            return .{ .not = p };
        }
    }
    const first = try parseContainerInParens(allocator, source, c, depth + 1) orelse return null;
    c.skipWs();
    if (c.peekToken()) |t| {
        if (identIs(source, t, "and")) return try parseContainerAndOr(allocator, source, c, first, true, depth);
        if (identIs(source, t, "or")) return try parseContainerAndOr(allocator, source, c, first, false, depth);
    }
    return first;
}

fn parseContainerAndOr(
    allocator: Allocator,
    source: []const u8,
    c: *Cursor,
    first: ContainerCondition,
    is_and: bool,
    depth: u32,
) ParseError!?ContainerCondition {
    var items: std.ArrayList(ContainerCondition) = .empty;
    try items.append(allocator, first);
    const kw: []const u8 = if (is_and) "and" else "or";
    const other_kw: []const u8 = if (is_and) "or" else "and";
    while (true) {
        c.skipWs();
        const t = c.peekToken() orelse break;
        if (identIs(source, t, other_kw)) return null;
        if (!identIs(source, t, kw)) break;
        _ = c.next();
        c.skipWs();
        var item: ContainerCondition = undefined;
        if (c.peekToken()) |nt| {
            if (identIs(source, nt, "not")) {
                _ = c.next();
                const inner = try parseContainerInParens(allocator, source, c, depth + 1) orelse return null;
                const p = try allocator.create(ContainerCondition);
                p.* = inner;
                item = .{ .not = p };
            } else {
                item = try parseContainerInParens(allocator, source, c, depth + 1) orelse return null;
            }
        } else {
            item = try parseContainerInParens(allocator, source, c, depth + 1) orelse return null;
        }
        try items.append(allocator, item);
    }
    const slice = try items.toOwnedSlice(allocator);
    return if (is_and) .{ .and_list = slice } else .{ .or_list = slice };
}

fn parseContainerInParens(
    allocator: Allocator,
    source: []const u8,
    c: *Cursor,
    depth: u32,
) ParseError!?ContainerCondition {
    if (depth >= limits.MAX_PARSE_DEPTH) return .unknown;
    c.skipWs();
    const v = c.peek() orelse return null;
    switch (v) {
        .simple_block => |b| {
            if (b.associated.kind != .left_paren) return null;
            _ = c.next();
            var inner = Cursor{ .source = source, .values = b.value };
            if (try parseContainerCond(allocator, source, &inner, depth + 1)) |cond| {
                if (inner.atEnd()) return cond;
            }
            inner = Cursor{ .source = source, .values = b.value };
            if (parseMediaFeature(source, &inner)) |feat| {
                if (inner.atEnd()) return .{ .size = feat };
            }
            return .unknown;
        },
        .function => |f| {
            _ = c.next();
            const fname = values.functionName(source, f.name_token);
            if (eql(fname, "style")) {
                const sq = try parseStyleQuery(allocator, source, f.value, depth + 1) orelse return .unknown;
                return .{ .style = sq };
            }
            return .unknown;
        },
        else => return null,
    }
}

fn parseStyleQuery(
    allocator: Allocator,
    source: []const u8,
    cvs: []const ComponentValue,
    depth: u32,
) ParseError!?StyleQuery {
    if (depth >= limits.MAX_PARSE_DEPTH) return .unknown;
    var c = Cursor{ .source = source, .values = cvs };
    if (try parseStyleQueryCond(allocator, source, &c, depth)) |sq| {
        if (c.atEnd()) return sq;
    }
    return parseStyleFeature(source, cvs);
}

fn parseStyleQueryCond(
    allocator: Allocator,
    source: []const u8,
    c: *Cursor,
    depth: u32,
) ParseError!?StyleQuery {
    if (depth >= limits.MAX_PARSE_DEPTH) return .unknown;
    c.skipWs();
    if (c.peekToken()) |t| {
        if (identIs(source, t, "not")) {
            _ = c.next();
            const inner = try parseStyleInParens(allocator, source, c, depth + 1) orelse return null;
            const p = try allocator.create(StyleQuery);
            p.* = inner;
            return .{ .not = p };
        }
    }
    const first = try parseStyleInParens(allocator, source, c, depth + 1) orelse return null;
    c.skipWs();
    if (c.peekToken()) |t| {
        if (identIs(source, t, "and")) return try parseStyleAndOr(allocator, source, c, first, true, depth);
        if (identIs(source, t, "or")) return try parseStyleAndOr(allocator, source, c, first, false, depth);
    }
    return first;
}

fn parseStyleAndOr(
    allocator: Allocator,
    source: []const u8,
    c: *Cursor,
    first: StyleQuery,
    is_and: bool,
    depth: u32,
) ParseError!?StyleQuery {
    var items: std.ArrayList(StyleQuery) = .empty;
    try items.append(allocator, first);
    const kw: []const u8 = if (is_and) "and" else "or";
    const other_kw: []const u8 = if (is_and) "or" else "and";
    while (true) {
        c.skipWs();
        const t = c.peekToken() orelse break;
        if (identIs(source, t, other_kw)) return null;
        if (!identIs(source, t, kw)) break;
        _ = c.next();
        c.skipWs();
        var item: StyleQuery = undefined;
        if (c.peekToken()) |nt| {
            if (identIs(source, nt, "not")) {
                _ = c.next();
                const inner = try parseStyleInParens(allocator, source, c, depth + 1) orelse return null;
                const p = try allocator.create(StyleQuery);
                p.* = inner;
                item = .{ .not = p };
            } else {
                item = try parseStyleInParens(allocator, source, c, depth + 1) orelse return null;
            }
        } else {
            item = try parseStyleInParens(allocator, source, c, depth + 1) orelse return null;
        }
        try items.append(allocator, item);
    }
    const slice = try items.toOwnedSlice(allocator);
    return if (is_and) .{ .and_list = slice } else .{ .or_list = slice };
}

fn parseStyleInParens(
    allocator: Allocator,
    source: []const u8,
    c: *Cursor,
    depth: u32,
) ParseError!?StyleQuery {
    if (depth >= limits.MAX_PARSE_DEPTH) return .unknown;
    c.skipWs();
    const v = c.peek() orelse return null;
    switch (v) {
        .simple_block => |b| {
            if (b.associated.kind != .left_paren) return null;
            _ = c.next();
            var inner = Cursor{ .source = source, .values = b.value };
            if (try parseStyleQueryCond(allocator, source, &inner, depth + 1)) |sq| {
                if (inner.atEnd()) return sq;
            }
            if (parseStyleFeature(source, b.value)) |feat| return feat;
            return .unknown;
        },
        else => return null,
    }
}

fn parseStyleFeature(source: []const u8, cvs: []const ComponentValue) ?StyleQuery {
    const trimmed = trimWsCvs(cvs);
    if (trimmed.len == 0) return null;
    const first = switch (trimmed[0]) {
        .token => |t| t,
        else => return null,
    };
    if (first.kind != .ident) return null;
    const name = first.lexeme(source);
    // Non-custom property style queries evaluate to unknown.
    if (name.len <= 2 or name[0] != '-' or name[1] != '-') return .unknown;

    var i: usize = 1;
    while (i < trimmed.len and trimmed[i] == .token and trimmed[i].token.kind == .whitespace) i += 1;
    if (i >= trimmed.len) {
        return .{ .boolean = name };
    }
    if (trimmed[i] != .token or trimmed[i].token.kind != .colon) return null;
    const val = trimWsCvs(trimmed[i + 1 ..]);
    return .{ .decl = .{ .name = name, .value = val } };
}

pub const SizeAxis = enum { inline_only, block_or_both, unknown };

pub fn sizeFeatureAxis(feat: MediaFeature) SizeAxis {
    const raw_name = switch (feat) {
        .boolean => |n| n,
        .plain => |p| p.name,
        .range => |r| r.name,
    };
    const base = stripPrefix(raw_name, "min-") orelse stripPrefix(raw_name, "max-") orelse raw_name;
    if (eql(base, "width") or eql(base, "inline-size")) return .inline_only;
    if (eql(base, "height") or eql(base, "block-size") or eql(base, "aspect-ratio") or eql(base, "orientation")) return .block_or_both;
    return .unknown;
}

pub fn evalContainerSizeFeature(
    feat: MediaFeature,
    width_px: f64,
    height_px: ?f64,
    font_px: f64,
    root_px: f64,
    env: MediaEnv,
) Kleene {
    switch (feat) {
        .boolean => |name| {
            if (eql(name, "width") or eql(name, "inline-size")) {
                return if (width_px > 0) .true_ else .false_;
            }
            if (eql(name, "height") or eql(name, "block-size")) {
                const h = height_px orelse return .unknown;
                return if (h > 0) .true_ else .false_;
            }
            if (eql(name, "aspect-ratio")) {
                const h = height_px orelse return .unknown;
                return if (width_px > 0 and h > 0) .true_ else .false_;
            }
            if (eql(name, "orientation")) {
                _ = height_px orelse return .unknown;
                return .true_;
            }
            return .unknown;
        },
        .plain => |p| {
            if (stripPrefix(p.name, "min-")) |base| {
                const actual = containerFeatureNumber(base, width_px, height_px) orelse return .unknown;
                const wanted = containerMfToNumber(base, p.value, font_px, root_px, env) orelse return .unknown;
                return if (actual >= wanted) .true_ else .false_;
            }
            if (stripPrefix(p.name, "max-")) |base| {
                const actual = containerFeatureNumber(base, width_px, height_px) orelse return .unknown;
                const wanted = containerMfToNumber(base, p.value, font_px, root_px, env) orelse return .unknown;
                return if (actual <= wanted) .true_ else .false_;
            }
            if (eql(p.name, "orientation")) {
                const h = height_px orelse return .unknown;
                const id = switch (p.value) {
                    .ident => |s| s,
                    else => return .unknown,
                };
                if (eql(id, "portrait")) return if (h >= width_px) .true_ else .false_;
                if (eql(id, "landscape")) return if (width_px > h) .true_ else .false_;
                return .unknown;
            }
            const actual = containerFeatureNumber(p.name, width_px, height_px) orelse return .unknown;
            const wanted = containerMfToNumber(p.name, p.value, font_px, root_px, env) orelse return .unknown;
            return if (actual == wanted) .true_ else .false_;
        },
        .range => |r| {
            const actual = containerFeatureNumber(r.name, width_px, height_px) orelse return .unknown;
            const left = containerMfToNumber(r.name, r.left, font_px, root_px, env) orelse return .unknown;
            if (!compare(left, r.left_op, actual)) return .false_;
            if (r.right_op) |op| {
                const right = containerMfToNumber(r.name, r.right orelse return .unknown, font_px, root_px, env) orelse return .unknown;
                if (!compare(actual, op, right)) return .false_;
            }
            return .true_;
        },
    }
}

fn containerFeatureNumber(name: []const u8, width_px: f64, height_px: ?f64) ?f64 {
    if (eql(name, "width") or eql(name, "inline-size")) return width_px;
    if (eql(name, "height") or eql(name, "block-size")) return height_px;
    if (eql(name, "aspect-ratio")) {
        const h = height_px orelse return null;
        if (h == 0) return null;
        return width_px / h;
    }
    return null;
}

fn containerMfToNumber(feature: []const u8, value: MfValue, font_px: f64, root_px: f64, env: MediaEnv) ?f64 {
    if (eql(feature, "aspect-ratio")) {
        return switch (value) {
            .ratio => |r| if (r.denominator == 0) null else r.numerator / r.denominator,
            .number => |n| n,
            else => null,
        };
    }
    return switch (value) {
        .length => |l| blk: {
            if (l.toPx()) |px| break :blk px;
            break :blk switch (l.unit) {
                .em => l.value * font_px,
                .rem => l.value * root_px,
                .vw => l.value / 100.0 * env.width_px,
                .vh => l.value / 100.0 * env.height_px,
                .vmin => l.value / 100.0 * @min(env.width_px, env.height_px),
                .vmax => l.value / 100.0 * @max(env.width_px, env.height_px),
                else => null,
            };
        },
        .number => |n| if (n == 0) 0 else null,
        else => null,
    };
}

// -----------------------------------------------------------------------------
// @scope (CSS Cascading and Inheritance Level 6) & @starting-style (Transitions 2)
// -----------------------------------------------------------------------------

pub const ScopeRule = struct {
    start: ?selector.SelectorList = null,
    end: ?[]selector.RelativeSelector = null,
    declarations: []Declaration = &.{},
    child_rules: []parser.Rule = &.{},
};

pub const StartingStyleRule = struct {
    declarations: []Declaration = &.{},
    child_rules: []parser.Rule = &.{},
};

pub fn isEmptyPrelude(prelude: []const ComponentValue) bool {
    for (prelude) |cv| {
        if (cv != .token or cv.token.kind != .whitespace) return false;
    }
    return true;
}

/// Parses `@scope [ (<scope-start>) ]? [ to (<scope-end>) ]?`.
/// Returns `null` when the prelude is malformed.
pub fn parseScopePrelude(
    allocator: Allocator,
    source: []const u8,
    prelude: []const ComponentValue,
) ParseError!?ScopeRule {
    var c = Cursor{ .source = source, .values = prelude };
    c.skipWs();
    if (c.peek() == null) {
        return .{ .start = null, .end = null };
    }

    var start_list: ?selector.SelectorList = null;
    if (c.peek()) |v| {
        if (v == .simple_block and v.simple_block.associated.kind == .left_paren) {
            _ = c.next();
            start_list = try selector.parseForgivingSelectorListFromValues(allocator, source, v.simple_block.value);
            c.skipWs();
        }
    }

    var end_list: ?[]selector.RelativeSelector = null;
    if (c.peekToken()) |t| {
        if (identIs(source, t, "to")) {
            _ = c.next();
            c.skipWs();
            const ev = c.peek() orelse return null;
            if (ev != .simple_block or ev.simple_block.associated.kind != .left_paren) return null;
            _ = c.next();
            end_list = try selector.parseForgivingRelativeSelectorListFromValues(allocator, source, ev.simple_block.value);
            c.skipWs();
        }
    }

    if (!c.atEnd()) return null;
    return .{ .start = start_list, .end = end_list };
}

// -----------------------------------------------------------------------------
// tests
// -----------------------------------------------------------------------------

fn parseSheet(gpa: Allocator, css: []const u8) !parser.Stylesheet {
    return parser.parseStylesheet(gpa, css);
}

fn interpFirst(sheet: *parser.Stylesheet) !Interpreted {
    return interpret(sheet.arena.allocator(), sheet.source, sheet.rules[0].at);
}

test "@media classic range not and or evaluate" {
    const gpa = std.testing.allocator;
    var s1 = try parseSheet(gpa, "@media screen and (min-width: 600px) { a { x: 1 } }");
    defer s1.deinit();
    const m1 = (try interpFirst(&s1)).media;
    const wide = MediaEnv{ .width_px = 800 };
    const narrow = MediaEnv{ .width_px = 400 };
    try std.testing.expect(m1.queries.evaluate(wide));
    try std.testing.expect(!m1.queries.evaluate(narrow));
    try std.testing.expectEqual(@as(usize, 1), m1.child_rules.len);

    var s2 = try parseSheet(gpa, "@media (width >= 600px) { }");
    defer s2.deinit();
    const m2 = (try interpFirst(&s2)).media;
    try std.testing.expect(m2.queries.evaluate(wide));
    try std.testing.expect(!m2.queries.evaluate(narrow));

    var s3 = try parseSheet(gpa, "@media (400px <= width <= 1000px) { }");
    defer s3.deinit();
    const m3 = (try interpFirst(&s3)).media;
    try std.testing.expect(m3.queries.evaluate(.{ .width_px = 500 }));
    try std.testing.expect(!m3.queries.evaluate(.{ .width_px = 200 }));

    var s4 = try parseSheet(gpa, "@media not print { }");
    defer s4.deinit();
    const m4 = (try interpFirst(&s4)).media;
    try std.testing.expect(m4.queries.evaluate(.{ .media_type = "screen" }));
    try std.testing.expect(!m4.queries.evaluate(.{ .media_type = "print" }));

    var s5 = try parseSheet(gpa, "@media (prefers-color-scheme: dark) or (orientation: landscape) { }");
    defer s5.deinit();
    const m5 = (try interpFirst(&s5)).media;
    try std.testing.expect(m5.queries.evaluate(.{ .color_scheme = "light", .orientation = "landscape" }));
    try std.testing.expect(m5.queries.evaluate(.{ .color_scheme = "dark", .orientation = "portrait" }));
    try std.testing.expect(!m5.queries.evaluate(.{ .color_scheme = "light", .orientation = "portrait" }));

    var s6 = try parseSheet(gpa, "@media screen and (min-width: 1px) and (hover) { }");
    defer s6.deinit();
    const m6 = (try interpFirst(&s6)).media;
    try std.testing.expect(m6.queries.evaluate(.{ .hover = true }));
    try std.testing.expect(!m6.queries.evaluate(.{ .hover = false }));
}

test "@media invalid query is not all" {
    const gpa = std.testing.allocator;
    var sheet = try parseSheet(gpa, "@media (width:), screen { }");
    defer sheet.deinit();
    const media = (try interpFirst(&sheet)).media;
    try std.testing.expectEqual(@as(usize, 2), media.queries.queries.len);
    try std.testing.expect(media.queries.queries[0].invalid);
    try std.testing.expect(media.queries.evaluate(.{ .media_type = "screen" }));
    try std.testing.expect(!media.queries.evaluate(.{ .media_type = "print" }));
}

test "@supports declaration selector not and or" {
    const gpa = std.testing.allocator;
    var s1 = try parseSheet(gpa, "@supports (display: flex) { }");
    defer s1.deinit();
    const sup1 = (try interpFirst(&s1)).supports;
    const checker = SupportsChecker{};
    try std.testing.expect(checker.eval(s1.arena.allocator(), s1.source, sup1.condition));

    var s2 = try parseSheet(gpa, "@supports selector(:hover) { }");
    defer s2.deinit();
    const sup2 = (try interpFirst(&s2)).supports;
    try std.testing.expect(checker.eval(s2.arena.allocator(), s2.source, sup2.condition));

    var s3 = try parseSheet(gpa, "@supports (not (foo: bar)) and (display: grid) { }");
    defer s3.deinit();
    const sup3 = (try interpFirst(&s3)).supports;
    try std.testing.expect(sup3.condition == .and_list);

    var s4 = try parseSheet(gpa, "@supports (display: flex) or (display: grid) { }");
    defer s4.deinit();
    const sup4 = (try interpFirst(&s4)).supports;
    try std.testing.expect(checker.eval(s4.arena.allocator(), s4.source, sup4.condition));

    const deny_foo = struct {
        fn prop(ctx: ?*anyopaque, property: []const u8, value: []const ComponentValue, source: []const u8) bool {
            _ = ctx;
            _ = value;
            _ = source;
            return !std.ascii.eqlIgnoreCase(property, "foo");
        }
    };
    var s5 = try parseSheet(gpa, "@supports (foo: bar) { }");
    defer s5.deinit();
    const deny = SupportsChecker{ .supports_property = &deny_foo.prop };
    try std.testing.expect(!deny.eval(s5.arena.allocator(), s5.source, (try interpFirst(&s5)).supports.condition));
}

test "@layer statement block anonymous hierarchical" {
    const gpa = std.testing.allocator;
    var s1 = try parseSheet(gpa, "@layer reset, base, utilities;");
    defer s1.deinit();
    const l1 = (try interpFirst(&s1)).layer;
    try std.testing.expectEqual(@as(usize, 3), l1.statement.len);
    try std.testing.expectEqualStrings("reset", l1.statement[0][0]);

    var s2 = try parseSheet(gpa, "@layer theme { a { x: 1 } }");
    defer s2.deinit();
    const l2 = (try interpFirst(&s2)).layer.block;
    try std.testing.expectEqualStrings("theme", l2.name.?[0]);
    try std.testing.expectEqual(@as(usize, 1), l2.child_rules.len);

    var s3 = try parseSheet(gpa, "@layer { }");
    defer s3.deinit();
    try std.testing.expect((try interpFirst(&s3)).layer.block.name == null);

    var s4 = try parseSheet(gpa, "@layer framework.theme { }");
    defer s4.deinit();
    const l4 = (try interpFirst(&s4)).layer.block.name.?;
    try std.testing.expectEqual(@as(usize, 2), l4.len);
    try std.testing.expectEqualStrings("framework", l4[0]);
    try std.testing.expectEqualStrings("theme", l4[1]);
}

test "@keyframes from to percentages" {
    const gpa = std.testing.allocator;
    var sheet = try parseSheet(gpa,
        \\@keyframes fade {
        \\  from { opacity: 0 }
        \\  50% { opacity: 0.5 }
        \\  to { opacity: 1 }
        \\}
    );
    defer sheet.deinit();
    const kf = (try interpFirst(&sheet)).keyframes;
    try std.testing.expectEqualStrings("fade", kf.name);
    try std.testing.expectEqual(@as(usize, 3), kf.blocks.len);
    try std.testing.expect(kf.blocks[0].selectors[0] == .from);
    try std.testing.expectEqual(@as(f64, 50), kf.blocks[1].selectors[0].percent);
    try std.testing.expect(kf.blocks[2].selectors[0] == .to);
}

test "@font-face descriptors" {
    const gpa = std.testing.allocator;
    var sheet = try parseSheet(gpa,
        \\@font-face {
        \\  font-family: "Foo";
        \\  src: url(foo.woff2) format("woff2"), local("Arial");
        \\  font-weight: 100 900;
        \\  font-style: italic;
        \\  font-display: swap;
        \\  unicode-range: U+0-7F, U+4??;
        \\}
    );
    defer sheet.deinit();
    const ff = (try interpFirst(&sheet)).font_face;
    try std.testing.expectEqualStrings("Foo", ff.family.?);
    try std.testing.expectEqual(@as(usize, 2), ff.src.len);
    try std.testing.expectEqualStrings("foo.woff2", ff.src[0].value);
    try std.testing.expectEqualStrings("woff2", ff.src[0].format.?);
    try std.testing.expect(ff.src[1].kind == .local);
    try std.testing.expectEqual(@as(f64, 100), ff.weight.?.min);
    try std.testing.expectEqual(@as(f64, 900), ff.weight.?.max);
    try std.testing.expectEqualStrings("italic", ff.style.?);
    try std.testing.expectEqualStrings("swap", ff.display.?);
    try std.testing.expectEqual(@as(u32, 0), ff.unicode_range[0].start);
    try std.testing.expectEqual(@as(u32, 0x7F), ff.unicode_range[0].end);
    try std.testing.expectEqual(@as(u32, 0x400), ff.unicode_range[1].start);
    try std.testing.expectEqual(@as(u32, 0x4FF), ff.unicode_range[1].end);
}

test "@import and @namespace" {
    const gpa = std.testing.allocator;
    var s1 = try parseSheet(gpa, "@import url(base.css) layer(framework.theme) screen;");
    defer s1.deinit();
    const imp = (try interpFirst(&s1)).import;
    try std.testing.expectEqualStrings("base.css", imp.href);
    try std.testing.expectEqualStrings("framework", imp.layer.named[0]);
    try std.testing.expect(imp.media.evaluate(.{ .media_type = "screen" }));
    try std.testing.expect(!imp.media.evaluate(.{ .media_type = "print" }));

    var s2 = try parseSheet(gpa, "@import \"x.css\" layer supports(display: flex);");
    defer s2.deinit();
    const imp2 = (try interpFirst(&s2)).import;
    try std.testing.expectEqualStrings("x.css", imp2.href);
    try std.testing.expect(imp2.layer == .anonymous);
    try std.testing.expect(imp2.supports != null);

    var s3 = try parseSheet(gpa, "@namespace svg url(http://www.w3.org/2000/svg);");
    defer s3.deinit();
    const ns = (try interpFirst(&s3)).namespace;
    try std.testing.expectEqualStrings("svg", ns.prefix.?);
    try std.testing.expectEqualStrings("http://www.w3.org/2000/svg", ns.uri);

    var s4 = try parseSheet(gpa, "@namespace \"http://example.com\";");
    defer s4.deinit();
    const ns4 = (try interpFirst(&s4)).namespace;
    try std.testing.expect(ns4.prefix == null);
}

test "malformed at-rules do not abort" {
    const gpa = std.testing.allocator;
    var s1 = try parseSheet(gpa, "@media (>>>>) { a { x: 1 } }");
    defer s1.deinit();
    const m = (try interpFirst(&s1)).media;
    try std.testing.expect(!m.queries.evaluate(.{}));

    var s2 = try parseSheet(gpa, "@supports oops { }");
    defer s2.deinit();
    const sup = (try interpFirst(&s2)).supports;
    const checker = SupportsChecker{};
    try std.testing.expect(!checker.eval(s2.arena.allocator(), s2.source, sup.condition));

    var s3 = try parseSheet(gpa, "@import;");
    defer s3.deinit();
    try std.testing.expect((try interpFirst(&s3)) == .other);
}
