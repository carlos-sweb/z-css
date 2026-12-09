//! CSS Properties and Values API Level 1 — `<syntax>` parser, validator,
//! computational-independence check, and computed-value absolutization.
const std = @import("std");
const Allocator = std.mem.Allocator;
const parser = @import("parser.zig");
const values = @import("values.zig");
const calc = @import("calc.zig");
const color_mod = @import("color.zig");
const properties = @import("properties.zig");
const limits = @import("limits.zig");

pub const ComponentValue = parser.ComponentValue;
pub const ParseError = parser.ParseError;

pub const DataType = enum {
    length,
    number,
    percentage,
    length_percentage,
    color,
    integer,
    angle,
    time,
    resolution,
    url,
    custom_ident,
    transform_function,
};

pub const Multiplier = enum {
    none,
    space, // '+'
    comma, // '#'
};

pub const SyntaxKind = union(enum) {
    data_type: DataType,
    ident: []const u8,
};

pub const SyntaxComponent = struct {
    kind: SyntaxKind,
    multiplier: Multiplier = .none,
};

pub const Syntax = union(enum) {
    universal,
    components: []SyntaxComponent,
};

const transform_fns = [_][]const u8{
    "matrix",     "matrix3d",  "translate", "translateX", "translateY",
    "translateZ", "translate3d", "scale",   "scaleX",     "scaleY",
    "scaleZ",     "scale3d",   "rotate",    "rotateX",    "rotateY",
    "rotateZ",    "rotate3d",  "skew",      "skewX",      "skewY",
    "perspective",
};

fn trimAsciiWs(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\n\r\x0c");
}

fn parseDataType(name: []const u8) ?DataType {
    if (std.ascii.eqlIgnoreCase(name, "length")) return .length;
    if (std.ascii.eqlIgnoreCase(name, "number")) return .number;
    if (std.ascii.eqlIgnoreCase(name, "percentage")) return .percentage;
    if (std.ascii.eqlIgnoreCase(name, "length-percentage")) return .length_percentage;
    if (std.ascii.eqlIgnoreCase(name, "color")) return .color;
    if (std.ascii.eqlIgnoreCase(name, "integer")) return .integer;
    if (std.ascii.eqlIgnoreCase(name, "angle")) return .angle;
    if (std.ascii.eqlIgnoreCase(name, "time")) return .time;
    if (std.ascii.eqlIgnoreCase(name, "resolution")) return .resolution;
    if (std.ascii.eqlIgnoreCase(name, "url")) return .url;
    if (std.ascii.eqlIgnoreCase(name, "custom-ident")) return .custom_ident;
    if (std.ascii.eqlIgnoreCase(name, "transform-function")) return .transform_function;
    return null;
}

fn isValidLiteralIdent(s: []const u8) bool {
    if (s.len == 0) return false;
    if (values.parseCssWideKeywordFromIdent(s) != null) return false;
    if (std.ascii.eqlIgnoreCase(s, "default")) return false;
    // Must be a single CSS ident without spaces or delimiters.
    var i: usize = 0;
    if (s[0] == '-') {
        if (s.len < 2) return false;
        i = 1;
        if (s[1] == '-') {
            // Custom property names are not valid literal idents in syntax.
            return false;
        }
    }
    const c0 = s[i];
    if (!std.ascii.isAlphabetic(c0) and c0 != '_' and c0 < 0x80) return false;
    for (s[i + 1 ..]) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-' and c < 0x80) return false;
    }
    return true;
}

/// Parses a `<syntax>` string (the unwrapped content of the `syntax` descriptor string).
pub fn parseSyntax(allocator: Allocator, raw: []const u8) ParseError!?Syntax {
    const trimmed = trimAsciiWs(raw);
    if (trimmed.len == 0) return null;
    if (std.mem.eql(u8, trimmed, "*")) return .universal;

    var comps: std.ArrayList(SyntaxComponent) = .empty;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= trimmed.len) : (i += 1) {
        if (i < trimmed.len and trimmed[i] != '|') continue;
        const part = trimAsciiWs(trimmed[start..i]);
        start = i + 1;
        const comp = parseSyntaxComponent(part) orelse return null;
        try comps.append(allocator, comp);
    }
    if (comps.items.len == 0) return null;
    return .{ .components = try comps.toOwnedSlice(allocator) };
}

fn parseSyntaxComponent(part: []const u8) ?SyntaxComponent {
    if (part.len == 0) return null;
    var mult: Multiplier = .none;
    var body = part;
    const last = part[part.len - 1];
    if (last == '+') {
        mult = .space;
        body = part[0 .. part.len - 1];
    } else if (last == '#') {
        mult = .comma;
        body = part[0 .. part.len - 1];
    }
    if (body.len == 0) return null;
    // Multiplier must attach directly with no intervening whitespace.
    const body_last = body[body.len - 1];
    if (body_last == ' ' or body_last == '\t' or body_last == '\n' or body_last == '\r' or body_last == 0x0C) {
        return null;
    }

    if (body[0] == '<') {
        if (body[body.len - 1] != '>' or body.len < 3) return null;
        const dt = parseDataType(body[1 .. body.len - 1]) orelse return null;
        return .{ .kind = .{ .data_type = dt }, .multiplier = mult };
    }
    if (!isValidLiteralIdent(body)) return null;
    return .{ .kind = .{ .ident = body }, .multiplier = mult };
}

fn isWsCv(cv: ComponentValue) bool {
    return switch (cv) {
        .token => |t| t.kind == .whitespace,
        else => false,
    };
}

fn trimWsCvs(cvs: []const ComponentValue) []const ComponentValue {
    var a: usize = 0;
    var b = cvs.len;
    while (a < b and isWsCv(cvs[a])) a += 1;
    while (b > a and isWsCv(cvs[b - 1])) b -= 1;
    return cvs[a..b];
}

pub fn isCssWideCvs(source: []const u8, cvs: []const ComponentValue) ?values.CssWideKeyword {
    const t = trimWsCvs(cvs);
    if (t.len != 1) return null;
    return switch (t[0]) {
        .token => |tok| if (tok.kind == .ident) values.parseCssWideKeywordFromIdent(tok.lexeme(source)) else null,
        else => null,
    };
}

/// Returns true when `cvs` contains any dimension token with a context-relative
/// length unit (`em`, `rem`, `ex`, `ch`, `lh`, `rlh`, `vw`, `vh`, `cqw`, etc.).
fn cvsHaveRelativeLength(source: []const u8, cvs: []const ComponentValue, depth: u32) bool {
    if (depth >= limits.MAX_PARSE_DEPTH) return true;
    for (cvs) |cv| {
        switch (cv) {
            .token => |t| {
                if (t.kind == .dimension) {
                    const split = values.splitNumeric(t.lexeme(source)) orelse continue;
                    if (values.parseLengthUnit(split.unit)) |u| {
                        if (!u.isAbsolute()) return true;
                    }
                }
            },
            .function => |f| if (cvsHaveRelativeLength(source, f.value, depth + 1)) return true,
            .simple_block => |b| if (cvsHaveRelativeLength(source, b.value, depth + 1)) return true,
        }
    }
    return false;
}

const ExprCategory = enum { number, percentage, length, length_percentage, other };

fn mathExprCategory(e: calc.MathExpr, depth: u32) ExprCategory {
    if (depth >= limits.MAX_CALC_DEPTH) return .other;
    return switch (e.kind) {
        .number => .number,
        .percentage => .percentage,
        .length => .length,
        .angle, .time, .frequency, .resolution => .other,
        .add, .sub => |bin| combineAddCat(
            mathExprCategory(bin.left.*, depth + 1),
            mathExprCategory(bin.right.*, depth + 1),
        ),
        .mul => |bin| blk: {
            const l = mathExprCategory(bin.left.*, depth + 1);
            const r = mathExprCategory(bin.right.*, depth + 1);
            if (l == .number) break :blk r;
            if (r == .number) break :blk l;
            break :blk .other;
        },
        .div => |bin| blk: {
            const l = mathExprCategory(bin.left.*, depth + 1);
            const r = mathExprCategory(bin.right.*, depth + 1);
            if (r == .number) break :blk l;
            break :blk .other;
        },
        .min, .max, .hypot_op => |items| blk: {
            if (items.len == 0) break :blk .other;
            var acc = mathExprCategory(items[0], depth + 1);
            for (items[1..]) |it| {
                acc = combineAddCat(acc, mathExprCategory(it, depth + 1));
            }
            break :blk acc;
        },
        .clamp => |cl| combineAddCat(
            combineAddCat(mathExprCategory(cl.min.*, depth + 1), mathExprCategory(cl.val.*, depth + 1)),
            mathExprCategory(cl.max.*, depth + 1),
        ),
        .round => |r| if (r.b) |b|
            combineAddCat(mathExprCategory(r.a.*, depth + 1), mathExprCategory(b.*, depth + 1))
        else
            mathExprCategory(r.a.*, depth + 1),
        .mod_op, .rem_op => |bin| combineAddCat(
            mathExprCategory(bin.left.*, depth + 1),
            mathExprCategory(bin.right.*, depth + 1),
        ),
        .abs_op => |x| mathExprCategory(x.*, depth + 1),
        .sign_op, .sin_op, .cos_op, .tan_op, .pow_op, .sqrt_op, .log_op, .exp_op, .channel => .number,
        .asin_op, .acos_op, .atan_op, .atan2_op => .other,
    };
}

fn combineAddCat(a: ExprCategory, b: ExprCategory) ExprCategory {
    if (a == .other or b == .other) return .other;
    if (a == b) return a;
    if ((a == .length and b == .percentage) or (a == .percentage and b == .length)) return .length_percentage;
    if ((a == .length_percentage and (b == .length or b == .percentage)) or
        (b == .length_percentage and (a == .length or a == .percentage)))
        return .length_percentage;
    return .other;
}

fn isMathFn(source: []const u8, cvs: []const ComponentValue) bool {
    if (cvs.len != 1) return false;
    return switch (cvs[0]) {
        .function => |f| calc.isMathFunctionName(values.functionName(source, f.name_token)),
        else => false,
    };
}

fn matchSingle(
    allocator: Allocator,
    source: []const u8,
    kind: SyntaxKind,
    raw_cvs: []const ComponentValue,
    require_comp_indep: bool,
) ParseError!bool {
    const cvs = trimWsCvs(raw_cvs);
    if (cvs.len == 0) return false;
    if (isCssWideCvs(source, cvs) != null) return false;

    switch (kind) {
        .ident => |expected| {
            if (cvs.len != 1) return false;
            return switch (cvs[0]) {
                .token => |t| t.kind == .ident and std.mem.eql(u8, t.lexeme(source), expected),
                else => false,
            };
        },
        .data_type => |dt| switch (dt) {
            .length => {
                if (values.parseLength(source, cvs)) |l| {
                    if (require_comp_indep and !l.unit.isAbsolute()) return false;
                    return true;
                }
                if (isMathFn(source, cvs)) {
                    if (require_comp_indep and cvsHaveRelativeLength(source, cvs, 0)) return false;
                    const expr = try calc.parse(allocator, source, cvs) orelse return false;
                    return mathExprCategory(expr, 0) == .length;
                }
                return false;
            },
            .number => {
                if (values.parseNumber(source, cvs) != null) return true;
                if (isMathFn(source, cvs)) {
                    const expr = try calc.parse(allocator, source, cvs) orelse return false;
                    return mathExprCategory(expr, 0) == .number;
                }
                return false;
            },
            .percentage => {
                if (values.parsePercentage(source, cvs) != null) return true;
                if (isMathFn(source, cvs)) {
                    const expr = try calc.parse(allocator, source, cvs) orelse return false;
                    return mathExprCategory(expr, 0) == .percentage;
                }
                return false;
            },
            .length_percentage => {
                if (values.parseLengthPercentage(source, cvs)) |lp| {
                    if (require_comp_indep and lp == .length and !lp.length.unit.isAbsolute()) return false;
                    return true;
                }
                if (isMathFn(source, cvs)) {
                    if (require_comp_indep and cvsHaveRelativeLength(source, cvs, 0)) return false;
                    const expr = try calc.parse(allocator, source, cvs) orelse return false;
                    const cat = mathExprCategory(expr, 0);
                    return cat == .length or cat == .percentage or cat == .length_percentage;
                }
                return false;
            },
            .color => {
                return (try color_mod.parse(allocator, source, cvs)) != null;
            },
            .integer => {
                if (cvs.len == 1) {
                    if (cvs[0] == .token) {
                        const t = cvs[0].token;
                        if (t.kind == .number and t.numeric_type == .integer) {
                            return values.tokenNumber(source, t) != null;
                        }
                    }
                }
                if (isMathFn(source, cvs)) {
                    const expr = try calc.parse(allocator, source, cvs) orelse return false;
                    return mathExprCategory(expr, 0) == .number;
                }
                return false;
            },
            .angle => return values.parseAngle(source, cvs) != null,
            .time => return values.parseTime(source, cvs) != null,
            .resolution => return values.parseResolution(source, cvs) != null,
            .url => return values.parseUrl(source, cvs) != null,
            .custom_ident => {
                if (cvs.len != 1) return false;
                return switch (cvs[0]) {
                    .token => |t| t.kind == .ident and !std.ascii.eqlIgnoreCase(t.lexeme(source), "default"),
                    else => false,
                };
            },
            .transform_function => {
                if (cvs.len != 1) return false;
                return switch (cvs[0]) {
                    .function => |f| blk: {
                        const name = values.functionName(source, f.name_token);
                        var ok = false;
                        for (transform_fns) |tf| {
                            if (std.ascii.eqlIgnoreCase(name, tf)) {
                                ok = true;
                                break;
                            }
                        }
                        if (!ok or f.value.len == 0) break :blk false;
                        if (require_comp_indep and cvsHaveRelativeLength(source, f.value, 0)) break :blk false;
                        break :blk true;
                    },
                    else => false,
                };
            },
        },
    }
}

fn matchComponent(
    allocator: Allocator,
    source: []const u8,
    comp: SyntaxComponent,
    cvs: []const ComponentValue,
    require_comp_indep: bool,
) ParseError!bool {
    const trimmed = trimWsCvs(cvs);
    if (trimmed.len == 0) return false;
    switch (comp.multiplier) {
        .none => return matchSingle(allocator, source, comp.kind, trimmed, require_comp_indep),
        .space => {
            var count: usize = 0;
            for (trimmed, 0..) |cv, i| {
                if (isWsCv(cv)) continue;
                if (cv == .token and cv.token.kind == .comma) return false;
                if (!try matchSingle(allocator, source, comp.kind, trimmed[i .. i + 1], require_comp_indep)) {
                    return false;
                }
                count += 1;
            }
            return count > 0;
        },
        .comma => {
            var count: usize = 0;
            var start: usize = 0;
            var i: usize = 0;
            while (i <= trimmed.len) : (i += 1) {
                const is_comma = if (i < trimmed.len)
                    (trimmed[i] == .token and trimmed[i].token.kind == .comma)
                else
                    true;
                if (!is_comma) continue;
                const part = trimWsCvs(trimmed[start..i]);
                start = i + 1;
                if (part.len == 0) return false;
                if (!try matchSingle(allocator, source, comp.kind, part, require_comp_indep)) {
                    return false;
                }
                count += 1;
            }
            return count > 0;
        },
    }
}

/// Validates `cvs` against `syntax`.
/// When `require_comp_indep` is true (for `@property` `initial-value`), also
/// rejects `var()`, CSS-wide keywords, and context-relative length units.
pub fn validate(
    allocator: Allocator,
    source: []const u8,
    syntax: Syntax,
    cvs: []const ComponentValue,
    require_comp_indep: bool,
) ParseError!bool {
    if (require_comp_indep) {
        if (properties.containsVar(source, cvs)) return false;
        if (isCssWideCvs(source, cvs) != null) return false;
    }
    switch (syntax) {
        .universal => return true,
        .components => |comps| {
            for (comps) |comp| {
                if (try matchComponent(allocator, source, comp, cvs, require_comp_indep)) {
                    return true;
                }
            }
            return false;
        },
    }
}

/// Context needed to absolutize computed values of registered custom properties.
pub const ComputeCtx = struct {
    font_px: f64,
    root_px: f64,
    viewport_w: f64,
    viewport_h: f64,
    cq_w: f64 = 0,
    cq_h: f64 = 0,
    color_rgba: color_mod.Rgba,
    is_dark: bool = false,
};

fn resolveLengthPx(len: values.Length, ctx: ComputeCtx) ?f64 {
    if (len.toPx()) |px| return px;
    const cw = if (ctx.cq_w > 0) ctx.cq_w else ctx.viewport_w;
    const ch = if (ctx.cq_h > 0) ctx.cq_h else ctx.viewport_h;
    return switch (len.unit) {
        .em => len.value * ctx.font_px,
        .rem => len.value * ctx.root_px,
        .vw => len.value / 100.0 * ctx.viewport_w,
        .vh => len.value / 100.0 * ctx.viewport_h,
        .vmin => len.value / 100.0 * @min(ctx.viewport_w, ctx.viewport_h),
        .vmax => len.value / 100.0 * @max(ctx.viewport_w, ctx.viewport_h),
        .cqw, .cqi => len.value / 100.0 * cw,
        .cqh, .cqb => len.value / 100.0 * ch,
        .cqmin => len.value / 100.0 * @min(cw, ch),
        .cqmax => len.value / 100.0 * @max(cw, ch),
        else => null,
    };
}

fn evalMathPx(e: calc.MathExpr, ctx: ComputeCtx, depth: u32) ?f64 {
    const Helper = struct {
        fn lenPx(c: ComputeCtx, l: values.Length) ?f64 {
            return resolveLengthPx(l, c);
        }
    };
    return calc.evalToPx(e, ctx, Helper.lenPx, depth);
}

fn writeRgba(rgba: color_mod.Rgba, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const c = rgba.clamp01();
    try writer.print("rgb({d} {d} {d}", .{ c.r * 255.0, c.g * 255.0, c.b * 255.0 });
    if (c.a != 1) try writer.print(" / {d}", .{c.a});
    try writer.writeByte(')');
}

fn absolutizeSingle(
    allocator: Allocator,
    source: []const u8,
    kind: SyntaxKind,
    raw_cvs: []const ComponentValue,
    ctx: ComputeCtx,
    writer: *std.Io.Writer,
) !bool {
    const cvs = trimWsCvs(raw_cvs);
    switch (kind) {
        .data_type => |dt| switch (dt) {
            .length, .length_percentage => {
                if (values.parseLength(source, cvs)) |l| {
                    if (l.unit == .px) return false;
                    if (resolveLengthPx(l, ctx)) |px| {
                        try writer.print("{d}px", .{px});
                        return true;
                    }
                    return false;
                }
                if (isMathFn(source, cvs)) {
                    const expr = (try calc.parse(allocator, source, cvs)) orelse return false;
                    if (evalMathPx(expr, ctx, 0)) |px| {
                        try writer.print("{d}px", .{px});
                        return true;
                    }
                }
                return false;
            },
            .color => {
                const c = (try color_mod.parse(allocator, source, cvs)) orelse return false;
                const rgba = c.resolve(.{ .current_color = ctx.color_rgba, .is_dark = ctx.is_dark }) orelse return false;
                try writeRgba(rgba, writer);
                return true;
            },
            else => return false,
        },
        .ident => return false,
    }
}

/// If `cvs` matches a component in `syntax` whose computed value should be
/// absolutized (`<length>`, `<length-percentage>`, `<color>`, including `+`/`#`
/// lists), returns the serialized computed string allocated from `allocator`.
/// Returns `null` when no absolutization is needed.
pub fn absolutize(
    allocator: Allocator,
    source: []const u8,
    cvs: []const ComponentValue,
    syntax: Syntax,
    ctx: ComputeCtx,
) !?[]u8 {
    const comps = switch (syntax) {
        .universal => return null,
        .components => |c| c,
    };
    const trimmed = trimWsCvs(cvs);
    if (trimmed.len == 0) return null;

    for (comps) |comp| {
        if (!try matchComponent(allocator, source, comp, trimmed, false)) continue;
        // Only length / length-percentage / color need computed-value absolutization.
        const needs_abs = switch (comp.kind) {
            .data_type => |dt| dt == .length or dt == .length_percentage or dt == .color,
            .ident => false,
        };
        if (!needs_abs) return null;

        var aw: std.Io.Writer.Allocating = .init(allocator);
        errdefer aw.deinit();
        var any_changed = false;

        switch (comp.multiplier) {
            .none => {
                any_changed = try absolutizeSingle(allocator, source, comp.kind, trimmed, ctx, &aw.writer);
            },
            .space => {
                var first = true;
                for (trimmed, 0..) |cv, i| {
                    if (isWsCv(cv)) continue;
                    if (!first) try aw.writer.writeByte(' ');
                    first = false;
                    const slice = trimmed[i .. i + 1];
                    if (try absolutizeSingle(allocator, source, comp.kind, slice, ctx, &aw.writer)) {
                        any_changed = true;
                    } else {
                        try properties.serializeCvs(source, slice, &aw.writer);
                    }
                }
            },
            .comma => {
                var first = true;
                var start: usize = 0;
                var i: usize = 0;
                while (i <= trimmed.len) : (i += 1) {
                    const is_comma = if (i < trimmed.len)
                        (trimmed[i] == .token and trimmed[i].token.kind == .comma)
                    else
                        true;
                    if (!is_comma) continue;
                    const part = trimWsCvs(trimmed[start..i]);
                    start = i + 1;
                    if (!first) try aw.writer.writeAll(", ");
                    first = false;
                    if (try absolutizeSingle(allocator, source, comp.kind, part, ctx, &aw.writer)) {
                        any_changed = true;
                    } else {
                        try properties.serializeCvs(source, part, &aw.writer);
                    }
                }
            },
        }
        if (!any_changed) {
            aw.deinit();
            return null;
        }
        return try aw.toOwnedSlice();
    }
    return null;
}

test "parseSyntax core types, universal, alternatives, multipliers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    try std.testing.expect((try parseSyntax(a, "*")).? == .universal);
    try std.testing.expect((try parseSyntax(a, "  *  ")).? == .universal);

    const s1 = (try parseSyntax(a, "<color> | none")).?;
    try std.testing.expectEqual(@as(usize, 2), s1.components.len);
    try std.testing.expectEqual(DataType.color, s1.components[0].kind.data_type);
    try std.testing.expectEqualStrings("none", s1.components[1].kind.ident);

    const s2 = (try parseSyntax(a, "<length>+")).?;
    try std.testing.expectEqual(Multiplier.space, s2.components[0].multiplier);

    const s3 = (try parseSyntax(a, "<color>#")).?;
    try std.testing.expectEqual(Multiplier.comma, s3.components[0].multiplier);

    // Invalid syntaxes
    try std.testing.expect(try parseSyntax(a, "") == null);
    try std.testing.expect(try parseSyntax(a, "<unknown>") == null);
    try std.testing.expect(try parseSyntax(a, "<length> +") == null);
    try std.testing.expect(try parseSyntax(a, "<color> |") == null);
    try std.testing.expect(try parseSyntax(a, "| <color>") == null);
    try std.testing.expect(try parseSyntax(a, "initial") == null);
}

test "validate syntax types and computational independence" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const len_syn = (try parseSyntax(a, "<length>")).?;
    const px_sv = try values.parseSource(a, "12px");
    try std.testing.expect(try validate(a, px_sv.source, len_syn, px_sv.values, true));

    const em_sv = try values.parseSource(a, "1em");
    try std.testing.expect(!try validate(a, em_sv.source, len_syn, em_sv.values, true));
    try std.testing.expect(try validate(a, em_sv.source, len_syn, em_sv.values, false));

    const vw_sv = try values.parseSource(a, "10vw");
    try std.testing.expect(!try validate(a, vw_sv.source, len_syn, vw_sv.values, true));
    try std.testing.expect(try validate(a, vw_sv.source, len_syn, vw_sv.values, false));

    const var_sv = try values.parseSource(a, "var(--x)");
    try std.testing.expect(!try validate(a, var_sv.source, len_syn, var_sv.values, true));

    const list_syn = (try parseSyntax(a, "<length>+")).?;
    const l2_sv = try values.parseSource(a, "4px 8px 12px");
    try std.testing.expect(try validate(a, l2_sv.source, list_syn, l2_sv.values, true));
    const l2_bad = try values.parseSource(a, "4px red");
    try std.testing.expect(!try validate(a, l2_bad.source, list_syn, l2_bad.values, true));

    const col_list = (try parseSyntax(a, "<color>#")).?;
    const c_ok = try values.parseSource(a, "red, #00ff00, rgb(0 0 255)");
    try std.testing.expect(try validate(a, c_ok.source, col_list, c_ok.values, true));
    const c_bad = try values.parseSource(a, "red, ");
    try std.testing.expect(!try validate(a, c_bad.source, col_list, c_bad.values, true));
}
