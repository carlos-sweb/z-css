//! Parsers for Snapshot 2026 extras: logical, grid/alignment, visual, motion, type.
const std = @import("std");
const Allocator = std.mem.Allocator;
const parser = @import("parser.zig");
const values = @import("values.zig");
const calc = @import("calc.zig");
const color_mod = @import("color.zig");
const properties = @import("properties.zig");

const ComponentValue = parser.ComponentValue;
const PropertyId = properties.PropertyId;
const PropertyValue = properties.PropertyValue;
const TypedDeclaration = properties.TypedDeclaration;
const ParseError = parser.ParseError;
const Cursor = values.Cursor;

fn identIn(name: []const u8, comptime list: []const []const u8) bool {
    for (list) |item| {
        if (std.ascii.eqlIgnoreCase(name, item)) return true;
    }
    return false;
}

fn isWs(cv: ComponentValue) bool {
    return switch (cv) {
        .token => |t| t.kind == .whitespace,
        else => false,
    };
}

fn isComma(cv: ComponentValue) bool {
    return switch (cv) {
        .token => |t| t.kind == .comma,
        else => false,
    };
}

fn isSlash(cv: ComponentValue) bool {
    return switch (cv) {
        .token => |t| t.kind == .delim and t.delim == '/',
        else => false,
    };
}

fn trimWs(cvs: []const ComponentValue) []const ComponentValue {
    var a: usize = 0;
    var b = cvs.len;
    while (a < b and isWs(cvs[a])) a += 1;
    while (b > a and isWs(cvs[b - 1])) b -= 1;
    return cvs[a..b];
}

fn onlyIdent(source: []const u8, cvs: []const ComponentValue) ?[]const u8 {
    const t = trimWs(cvs);
    if (t.len != 1) return null;
    return switch (t[0]) {
        .token => |tok| if (tok.kind == .ident) tok.lexeme(source) else null,
        else => null,
    };
}

fn keywordValue(source: []const u8, cvs: []const ComponentValue, comptime allowed: []const []const u8) ?PropertyValue {
    const name = onlyIdent(source, cvs) orelse return null;
    if (identIn(name, allowed)) return .{ .keyword = name };
    return null;
}

fn lpOrCalc(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    const t = trimWs(cvs);
    if (values.parseLengthPercentage(source, t)) |lp| return .{ .length_percentage = lp };
    if (try calc.parse(allocator, source, t)) |e| {
        return try properties.boxCalc(allocator, e);
    }
    return null;
}

fn lpAutoOrCalc(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"auto"})) return .auto;
    }
    return lpOrCalc(allocator, source, cvs);
}

fn parseColorVal(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    const c = try color_mod.parse(allocator, source, trimWs(cvs)) orelse return null;
    return .{ .color = try properties.compactColor(allocator, c) };
}

const CommaSplit = struct {
    inline_buf: [8][]const ComponentValue = undefined,
    len: usize = 0,
    spill: []const []const ComponentValue = &.{},

    fn slice(self: *const CommaSplit) []const []const ComponentValue {
        return if (self.spill.len > 0) self.spill else self.inline_buf[0..self.len];
    }
};

fn splitCommaFast(allocator: Allocator, cvs: []const ComponentValue) ParseError!CommaSplit {
    var res: CommaSplit = .{};
    var start: usize = 0;
    var i: usize = 0;
    var dyn: std.ArrayList([]const ComponentValue) = .empty;
    var spilled = false;
    while (i <= cvs.len) : (i += 1) {
        const comma = if (i < cvs.len) isComma(cvs[i]) else true;
        if (!comma) continue;
        const part = trimWs(cvs[start..i]);
        start = i + 1;
        if (!spilled) {
            if (res.len < res.inline_buf.len) {
                res.inline_buf[res.len] = part;
                res.len += 1;
            } else {
                try dyn.ensureTotalCapacity(allocator, 16);
                dyn.appendSliceAssumeCapacity(res.inline_buf[0..res.len]);
                try dyn.append(allocator, part);
                spilled = true;
            }
        } else {
            try dyn.append(allocator, part);
        }
    }
    if (spilled) res.spill = try dyn.toOwnedSlice(allocator);
    return res;
}

fn splitSlash(cvs: []const ComponentValue) ?struct { left: []const ComponentValue, right: []const ComponentValue } {
    const t = trimWs(cvs);
    for (t, 0..) |cv, i| {
        if (isSlash(cv)) return .{ .left = trimWs(t[0..i]), .right = trimWs(t[i + 1 ..]) };
    }
    return null;
}

fn collectWsArgs(cvs: []const ComponentValue, comptime max: usize) struct { args: [max][]const ComponentValue, len: usize } {
    var args: [max][]const ComponentValue = undefined;
    var n: usize = 0;
    var i: usize = 0;
    const t = trimWs(cvs);
    while (i < t.len and n < max) {
        if (isWs(t[i])) {
            i += 1;
            continue;
        }
        const start = i;
        i += 1;
        args[n] = t[start..i];
        n += 1;
    }
    return .{ .args = args, .len = n };
}

fn nonempty(cvs: []const ComponentValue) bool {
    return trimWs(cvs).len > 0;
}

const size_min_kw = [_][]const u8{ "auto", "min-content", "max-content" };
const size_max_kw = [_][]const u8{"none"};
const align_kw = [_][]const u8{ "normal", "stretch", "flex-start", "flex-end", "center", "baseline", "start", "end", "self-start", "self-end", "space-between", "space-around", "space-evenly" };
const align_self_kw = [_][]const u8{ "auto", "normal", "stretch", "flex-start", "flex-end", "center", "baseline", "start", "end", "self-start", "self-end" };
const justify_kw = [_][]const u8{ "normal", "flex-start", "flex-end", "center", "space-between", "space-around", "space-evenly", "start", "end", "stretch", "left", "right", "baseline" };
const justify_self_kw = [_][]const u8{ "auto", "normal", "stretch", "flex-start", "flex-end", "center", "baseline", "start", "end", "self-start", "self-end", "left", "right" };
const object_fit_kw = [_][]const u8{ "fill", "contain", "cover", "none", "scale-down" };
const cursor_kw = [_][]const u8{ "auto", "default", "none", "context-menu", "help", "pointer", "progress", "wait", "cell", "crosshair", "text", "vertical-text", "alias", "copy", "move", "no-drop", "not-allowed", "grab", "grabbing", "e-resize", "n-resize", "ne-resize", "nw-resize", "s-resize", "se-resize", "sw-resize", "w-resize", "ew-resize", "ns-resize", "nesw-resize", "nwse-resize", "col-resize", "row-resize", "all-scroll", "zoom-in", "zoom-out" };
const pointer_events_kw = [_][]const u8{ "auto", "none", "visiblePainted", "visibleFill", "visibleStroke", "visible", "painted", "fill", "stroke", "all" };
const user_select_kw = [_][]const u8{ "auto", "none", "text", "all", "contain" };
const white_space_kw = [_][]const u8{ "normal", "nowrap", "pre", "pre-wrap", "pre-line", "break-spaces" };
const text_transform_kw = [_][]const u8{ "none", "capitalize", "uppercase", "lowercase", "full-width", "full-size-kana" };
const text_overflow_kw = [_][]const u8{ "clip", "ellipsis" };
const word_break_kw = [_][]const u8{ "normal", "break-all", "keep-all", "break-word" };
const overflow_wrap_kw = [_][]const u8{ "normal", "break-word", "anywhere" };
const bg_repeat_kw = [_][]const u8{ "repeat", "repeat-x", "repeat-y", "no-repeat", "space", "round" };
const bg_size_kw = [_][]const u8{ "auto", "cover", "contain" };
const bg_pos_kw = [_][]const u8{ "left", "right", "top", "bottom", "center" };
const timing_kw = [_][]const u8{ "ease", "linear", "ease-in", "ease-out", "ease-in-out", "step-start", "step-end" };
const anim_dir_kw = [_][]const u8{ "normal", "reverse", "alternate", "alternate-reverse" };
const anim_fill_kw = [_][]const u8{ "none", "forwards", "backwards", "both" };
const anim_play_kw = [_][]const u8{ "running", "paused" };
const font_size_kw = [_][]const u8{ "xx-small", "x-small", "small", "medium", "large", "x-large", "xx-large", "xxx-large", "smaller", "larger" };
const font_style_kw = [_][]const u8{ "normal", "italic", "oblique" };
const font_weight_kw = [_][]const u8{ "normal", "bold", "bolder", "lighter" };
const gradient_names = [_][]const u8{ "linear-gradient", "radial-gradient", "conic-gradient", "repeating-linear-gradient", "repeating-radial-gradient", "repeating-conic-gradient" };
const transform_fns = [_][]const u8{ "matrix", "matrix3d", "translate", "translateX", "translateY", "translateZ", "translate3d", "scale", "scaleX", "scaleY", "scaleZ", "scale3d", "rotate", "rotateX", "rotateY", "rotateZ", "rotate3d", "skew", "skewX", "skewY", "perspective" };

fn parseMinSize(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (keywordValue(source, cvs, &size_min_kw)) |v| return v;
    return lpOrCalc(allocator, source, cvs);
}

fn parseMaxSize(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (keywordValue(source, cvs, &size_max_kw)) |v| return v;
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"none"})) return .none;
    }
    return lpOrCalc(allocator, source, cvs);
}

fn parseTimeOne(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (values.parseTime(source, trimWs(cvs))) |t| return .{ .time = t };
    return null;
}

fn parseNumberOne(source: []const u8, cvs: []const ComponentValue) ?f64 {
    return values.parseNumber(source, trimWs(cvs));
}

fn isImageFn(source: []const u8, name: []const u8) bool {
    if (identIn(name, &gradient_names)) return true;
    if (std.ascii.eqlIgnoreCase(name, "url") or std.ascii.eqlIgnoreCase(name, "src")) return true;
    _ = source;
    return false;
}

fn isImageCv(source: []const u8, cv: ComponentValue) bool {
    return switch (cv) {
        .token => |t| t.kind == .url or (t.kind == .ident and identIn(t.lexeme(source), &.{"none"})),
        .function => |f| isImageFn(source, values.functionName(source, f.name_token)) and f.value.len > 0,
        else => false,
    };
}

fn parseImageList(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    const t = trimWs(cvs);
    if (t.len == 0) return null;
    if (onlyIdent(source, t)) |id| {
        if (identIn(id, &.{"none"})) return .none;
    }
    var i: usize = 0;
    var expect_image = true;
    while (i < t.len) : (i += 1) {
        if (isWs(t[i])) continue;
        if (expect_image) {
            if (!isImageCv(source, t[i])) return null;
            expect_image = false;
        } else {
            if (!isComma(t[i])) return null;
            expect_image = true;
        }
    }
    if (expect_image) return null;
    return .{ .raw = t };
}

fn parseRepeat(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (keywordValue(source, cvs, &bg_repeat_kw)) |v| return v;
    const args = collectWsArgs(cvs, 2);
    if (args.len != 2) return null;
    const a = onlyIdent(source, args.args[0]) orelse return null;
    const b = onlyIdent(source, args.args[1]) orelse return null;
    const pair = [_][]const u8{ "repeat", "space", "round", "no-repeat" };
    if (!identIn(a, &pair) or !identIn(b, &pair)) return null;
    return .{ .raw = trimWs(cvs) };
}

fn parseBgSize(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (keywordValue(source, cvs, &bg_size_kw)) |v| return v;
    const args = collectWsArgs(cvs, 2);
    if (args.len < 1 or args.len > 2) return null;
    for (args.args[0..args.len]) |arg| {
        if (onlyIdent(source, arg)) |id| {
            if (identIn(id, &.{"auto"})) continue;
            return null;
        }
        if (try lpOrCalc(allocator, source, arg) == null) return null;
    }
    return .{ .raw = trimWs(cvs) };
}

fn parseBgPosition(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    const args = collectWsArgs(cvs, 4);
    if (args.len < 1 or args.len > 4) return null;
    for (args.args[0..args.len]) |arg| {
        if (keywordValue(source, arg, &bg_pos_kw) != null) continue;
        if (try lpOrCalc(allocator, source, arg) != null) continue;
        return null;
    }
    if (args.len == 1) {
        if (keywordValue(source, cvs, &bg_pos_kw)) |v| return v;
        return lpOrCalc(allocator, source, cvs);
    }
    return .{ .raw = trimWs(cvs) };
}

fn parseShadowList(allocator: Allocator, source: []const u8, cvs: []const ComponentValue, comptime allow_inset: bool) ParseError!?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"none"})) return .none;
    }
    const split = try splitCommaFast(allocator, cvs);
    const parts = split.slice();
    if (parts.len == 0) return null;
    for (parts) |part| {
        if (!try validShadow(allocator, source, part, allow_inset)) return null;
    }
    return .{ .raw = trimWs(cvs) };
}

fn validShadow(allocator: Allocator, source: []const u8, cvs: []const ComponentValue, comptime allow_inset: bool) ParseError!bool {
    const args = collectWsArgs(cvs, 8);
    if (args.len == 0) return false;
    var lengths: usize = 0;
    var color = false;
    var inset = false;
    for (args.args[0..args.len]) |arg| {
        if (arg.len == 1) switch (arg[0]) {
            .token => |t| {
                if (t.kind == .number or t.kind == .dimension or t.kind == .percentage) {
                    if (values.parseLengthPercentage(source, arg) != null) {
                        lengths += 1;
                        continue;
                    }
                    return false;
                }
                if (allow_inset and t.kind == .ident and identIn(t.lexeme(source), &.{"inset"})) {
                    if (inset) return false;
                    inset = true;
                    continue;
                }
            },
            else => {},
        };
        if (try color_mod.parse(allocator, source, arg)) |_| {
            if (color) return false;
            color = true;
            continue;
        }
        if (try calc.parse(allocator, source, arg)) |_| {
            lengths += 1;
            continue;
        }
        return false;
    }
    const min_l: usize = 2;
    const max_l: usize = if (allow_inset) 4 else 3;
    return lengths >= min_l and lengths <= max_l;
}

fn parseTransform(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"none"})) return .none;
    }
    const t = trimWs(cvs);
    if (t.len == 0) return null;
    for (t) |cv| {
        if (isWs(cv)) continue;
        switch (cv) {
            .function => |f| {
                const name = values.functionName(source, f.name_token);
                if (!identIn(name, &transform_fns)) return null;
                if (f.value.len == 0) return null;
            },
            else => return null,
        }
    }
    return .{ .raw = t };
}

fn parseOrigin(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    const args = collectWsArgs(cvs, 3);
    if (args.len < 1 or args.len > 3) return null;
    for (args.args[0..args.len]) |arg| {
        if (keywordValue(source, arg, &bg_pos_kw) != null) continue;
        if (try lpOrCalc(allocator, source, arg) != null) continue;
        return null;
    }
    if (args.len == 1) {
        if (keywordValue(source, cvs, &bg_pos_kw)) |v| return v;
        return lpOrCalc(allocator, source, cvs);
    }
    return .{ .raw = trimWs(cvs) };
}

fn parseTiming(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (keywordValue(source, cvs, &timing_kw)) |v| return v;
    const t = trimWs(cvs);
    if (t.len != 1) return null;
    switch (t[0]) {
        .function => |f| {
            const name = values.functionName(source, f.name_token);
            if (std.ascii.eqlIgnoreCase(name, "cubic-bezier")) {
                return if (validCubicBezier(source, f.value)) .{ .raw = t } else null;
            }
            if (std.ascii.eqlIgnoreCase(name, "steps")) {
                return if (validSteps(source, f.value)) .{ .raw = t } else null;
            }
            return null;
        },
        else => return null,
    }
}

fn commaNumbers(source: []const u8, args: []const ComponentValue, comptime n: usize) ?[n]f64 {
    var out: [n]f64 = undefined;
    var idx: usize = 0;
    var i: usize = 0;
    var expect_num = true;
    while (i < args.len) : (i += 1) {
        if (isWs(args[i])) continue;
        if (expect_num) {
            switch (args[i]) {
                .token => |tok| {
                    if (tok.kind != .number and tok.kind != .percentage) return null;
                    const v = values.tokenNumber(source, tok) orelse return null;
                    if (idx >= n) return null;
                    out[idx] = v;
                    idx += 1;
                    expect_num = false;
                },
                else => return null,
            }
        } else {
            if (!isComma(args[i])) return null;
            expect_num = true;
        }
    }
    if (expect_num or idx != n) return null;
    return out;
}

fn validCubicBezier(source: []const u8, args: []const ComponentValue) bool {
    const nums = commaNumbers(source, args, 4) orelse return false;
    return nums[0] >= 0 and nums[0] <= 1 and nums[2] >= 0 and nums[2] <= 1;
}

fn validSteps(source: []const u8, args: []const ComponentValue) bool {
    var c = Cursor{ .source = source, .values = args };
    c.skipWs();
    const t = c.peekToken() orelse return false;
    if (t.kind != .number) return false;
    const n = values.tokenNumber(source, t) orelse return false;
    if (n <= 0 or @floor(n) != n) return false;
    _ = c.next();
    c.skipWs();
    if (c.peekToken()) |comma| {
        if (comma.kind != .comma) return false;
        _ = c.next();
        c.skipWs();
        const k = c.peekToken() orelse return false;
        if (k.kind != .ident) return false;
        const name = k.lexeme(source);
        if (!identIn(name, &.{ "start", "end", "jump-start", "jump-end", "jump-none", "jump-both" })) return false;
        _ = c.next();
    }
    c.skipWs();
    return c.peek() == null;
}

fn parseTimeList(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    const t = trimWs(cvs);
    if (parseTimeOne(source, t) != null) return parseTimeOne(source, t);
    var expect = true;
    for (t) |cv| {
        if (isWs(cv)) continue;
        if (expect) {
            switch (cv) {
                .token => |tok| {
                    if (tok.kind != .dimension) return null;
                    const split = values.splitNumeric(tok.lexeme(source)) orelse return null;
                    if (values.parseTimeUnit(split.unit) == null) return null;
                },
                else => return null,
            }
            expect = false;
        } else {
            if (!isComma(cv)) return null;
            expect = true;
        }
    }
    if (expect) return null;
    return .{ .raw = t };
}

fn parseCustomIdentList(source: []const u8, cvs: []const ComponentValue, comptime none_all: bool) ?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"none"})) return .none;
        if (none_all and identIn(id, &.{"all"})) return .{ .keyword = id };
        if (values.parseCssWideKeywordFromIdent(id) != null) return null;
        return .{ .keyword = id };
    }
    const t = trimWs(cvs);
    var expect = true;
    for (t) |cv| {
        if (isWs(cv)) continue;
        if (expect) {
            switch (cv) {
                .token => |tok| {
                    if (tok.kind != .ident) return null;
                    const name = tok.lexeme(source);
                    if (values.parseCssWideKeywordFromIdent(name) != null) return null;
                },
                else => return null,
            }
            expect = false;
        } else {
            if (!isComma(cv)) return null;
            expect = true;
        }
    }
    if (expect) return null;
    return .{ .raw = t };
}

fn parseIterCount(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"infinite"})) return .{ .keyword = id };
    }
    if (parseNumberOne(source, cvs)) |n| {
        if (n < 0) return null;
        return .{ .number = n };
    }
    const t = trimWs(cvs);
    var expect = true;
    for (t) |cv| {
        if (isWs(cv)) continue;
        if (expect) {
            switch (cv) {
                .token => |tok| {
                    if (tok.kind == .ident) {
                        if (!identIn(tok.lexeme(source), &.{"infinite"})) return null;
                    } else if (tok.kind == .number) {
                        const n = values.tokenNumber(source, tok) orelse return null;
                        if (n < 0) return null;
                    } else return null;
                },
                else => return null,
            }
            expect = false;
        } else {
            if (!isComma(cv)) return null;
            expect = true;
        }
    }
    if (expect) return null;
    return .{ .raw = t };
}

fn parseGridLine(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"auto"})) return .auto;
        if (identIn(id, &.{"span"})) return null;
        return .{ .keyword = id };
    }
    if (values.parseNumber(source, trimWs(cvs))) |n| {
        if (@floor(n) != n) return null;
        return .{ .integer = @intFromFloat(n) };
    }
    const args = collectWsArgs(cvs, 3);
    if (args.len == 0) return null;
    if (onlyIdent(source, args.args[0])) |first| {
        if (identIn(first, &.{"span"})) {
            if (args.len < 2 or args.len > 3) return null;
            return .{ .raw = trimWs(cvs) };
        }
    }
    if (args.len >= 1 and args.len <= 2) return .{ .raw = trimWs(cvs) };
    return null;
}

fn parseGridAutoFlow(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (keywordValue(source, cvs, &.{ "row", "column", "dense" })) |v| return v;
    const args = collectWsArgs(cvs, 2);
    if (args.len != 2) return null;
    const a = onlyIdent(source, args.args[0]) orelse return null;
    const b = onlyIdent(source, args.args[1]) orelse return null;
    if ((identIn(a, &.{ "row", "column" }) and identIn(b, &.{"dense"})) or
        (identIn(a, &.{"dense"}) and identIn(b, &.{ "row", "column" })))
        return .{ .raw = trimWs(cvs) };
    return null;
}

fn parseTrackList(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{ "auto", "min-content", "max-content" })) return .{ .keyword = id };
    }
    if (!nonempty(cvs)) return null;
    return .{ .raw = trimWs(cvs) };
}

fn parseAspectRatio(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"auto"})) return .auto;
    }
    if (values.parseRatio(source, trimWs(cvs))) |_| return .{ .raw = trimWs(cvs) };
    if (parseNumberOne(source, cvs)) |n| return .{ .number = n };
    const args = collectWsArgs(cvs, 3);
    if (args.len >= 2) {
        if (onlyIdent(source, args.args[0])) |id| {
            if (identIn(id, &.{"auto"})) return .{ .raw = trimWs(cvs) };
        }
    }
    return null;
}

fn parseLetterSpacing(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"normal"})) return .normal;
    }
    return lpOrCalc(allocator, source, cvs);
}

fn parseContainerType(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    const id = onlyIdent(source, cvs) orelse return null;
    if (std.ascii.eqlIgnoreCase(id, "normal")) return .normal;
    if (std.ascii.eqlIgnoreCase(id, "size") or std.ascii.eqlIgnoreCase(id, "inline-size")) {
        return .{ .keyword = id };
    }
    return null;
}

fn isReservedContainerName(name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(name, "none") or
        std.ascii.eqlIgnoreCase(name, "and") or
        std.ascii.eqlIgnoreCase(name, "not") or
        std.ascii.eqlIgnoreCase(name, "or") or
        std.ascii.eqlIgnoreCase(name, "default") or
        values.parseCssWideKeywordFromIdent(name) != null;
}

fn parseContainerName(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    const t = trimWs(cvs);
    if (t.len == 0) return null;
    if (onlyIdent(source, t)) |id| {
        if (std.ascii.eqlIgnoreCase(id, "none")) return .none;
        if (isReservedContainerName(id)) return null;
        return .{ .keyword = id };
    }
    var count: usize = 0;
    var first_start: u32 = 0;
    var last_end: u32 = 0;
    var contiguous = true;
    var prev_end: u32 = 0;
    for (t) |cv| {
        switch (cv) {
            .token => |tok| {
                if (tok.kind == .whitespace) {
                    if (count > 0 and tok.start != prev_end) contiguous = false;
                    prev_end = tok.end;
                    continue;
                }
                if (tok.kind != .ident) return null;
                if (isReservedContainerName(tok.lexeme(source))) return null;
                if (count == 0) {
                    first_start = tok.start;
                } else if (tok.start != prev_end) {
                    contiguous = false;
                }
                last_end = tok.end;
                prev_end = tok.end;
                count += 1;
            },
            else => return null,
        }
    }
    if (count == 0) return null;
    if (contiguous and last_end <= source.len and first_start < last_end) {
        return .{ .keyword = source[first_start..last_end] };
    }
    var out: std.ArrayList(u8) = .empty;
    var first = true;
    for (t) |cv| {
        if (cv == .token and cv.token.kind == .ident) {
            if (!first) try out.append(allocator, ' ');
            first = false;
            try out.appendSlice(allocator, cv.token.lexeme(source));
        }
    }
    return .{ .keyword = try out.toOwnedSlice(allocator) };
}

fn parseColorScheme(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    const t = trimWs(cvs);
    if (t.len == 0) return null;
    if (onlyIdent(source, t)) |id| {
        if (std.ascii.eqlIgnoreCase(id, "normal")) return .normal;
        if (std.ascii.eqlIgnoreCase(id, "only") or std.ascii.eqlIgnoreCase(id, "default") or
            values.parseCssWideKeywordFromIdent(id) != null) return null;
        return .{ .keyword = id };
    }
    var count: usize = 0;
    var scheme_count: usize = 0;
    var only_seen = false;
    var only_pos: usize = 0;
    var first_start: u32 = 0;
    var last_end: u32 = 0;
    var contiguous = true;
    var prev_end: u32 = 0;
    for (t) |cv| {
        switch (cv) {
            .token => |tok| {
                if (tok.kind == .whitespace) {
                    if (count > 0 and tok.start != prev_end) contiguous = false;
                    prev_end = tok.end;
                    continue;
                }
                if (tok.kind != .ident) return null;
                const w = tok.lexeme(source);
                if (std.ascii.eqlIgnoreCase(w, "normal") or std.ascii.eqlIgnoreCase(w, "default") or
                    values.parseCssWideKeywordFromIdent(w) != null) return null;
                if (std.ascii.eqlIgnoreCase(w, "only")) {
                    if (only_seen) return null;
                    only_seen = true;
                    only_pos = count;
                } else {
                    scheme_count += 1;
                }
                if (count == 0) {
                    first_start = tok.start;
                } else if (tok.start != prev_end) {
                    contiguous = false;
                }
                last_end = tok.end;
                prev_end = tok.end;
                count += 1;
            },
            else => return null,
        }
    }
    if (scheme_count == 0) return null;
    // `only` is valid only at the start (`only light`) or end (`light dark only`), never in the middle.
    if (only_seen and only_pos != 0 and only_pos != count - 1) return null;
    if (contiguous and last_end <= source.len and first_start < last_end) {
        return .{ .keyword = source[first_start..last_end] };
    }
    var out: std.ArrayList(u8) = .empty;
    var first = true;
    for (t) |cv| {
        if (cv == .token and cv.token.kind == .ident) {
            if (!first) try out.append(allocator, ' ');
            first = false;
            try out.appendSlice(allocator, cv.token.lexeme(source));
        }
    }
    return .{ .keyword = try out.toOwnedSlice(allocator) };
}

pub fn parseLonghand(allocator: Allocator, source: []const u8, id: PropertyId, cvs: []const ComponentValue) ParseError!?PropertyValue {
    return switch (id) {
        .inline_size, .block_size, .margin_inline_start, .margin_inline_end, .margin_block_start, .margin_block_end, .inset_inline_start, .inset_inline_end, .inset_block_start, .inset_block_end => try lpAutoOrCalc(allocator, source, cvs),
        .padding_inline_start, .padding_inline_end, .padding_block_start, .padding_block_end => try lpOrCalc(allocator, source, cvs),
        .min_inline_size, .min_block_size => try parseMinSize(allocator, source, cvs),
        .max_inline_size, .max_block_size => try parseMaxSize(allocator, source, cvs),
        .grid_column_start, .grid_column_end, .grid_row_start, .grid_row_end => parseGridLine(source, cvs),
        .grid_auto_flow => parseGridAutoFlow(source, cvs),
        .grid_auto_columns, .grid_auto_rows => parseTrackList(source, cvs),
        .justify_items => keywordValue(source, cvs, &justify_kw) orelse keywordValue(source, cvs, &align_kw),
        .justify_self => keywordValue(source, cvs, &justify_self_kw),
        .align_content => keywordValue(source, cvs, &align_kw),
        .background_image => parseImageList(source, cvs),
        .background_position => try parseBgPosition(allocator, source, cvs),
        .background_size => try parseBgSize(allocator, source, cvs),
        .background_repeat => parseRepeat(source, cvs),
        .box_shadow => try parseShadowList(allocator, source, cvs, true),
        .text_shadow => try parseShadowList(allocator, source, cvs, false),
        .aspect_ratio => parseAspectRatio(source, cvs),
        .object_fit => keywordValue(source, cvs, &object_fit_kw),
        .cursor => keywordValue(source, cvs, &cursor_kw),
        .pointer_events => keywordValue(source, cvs, &pointer_events_kw),
        .user_select => keywordValue(source, cvs, &user_select_kw),
        .transform => parseTransform(source, cvs),
        .transform_origin => try parseOrigin(allocator, source, cvs),
        .transition_property => parseCustomIdentList(source, cvs, true),
        .transition_duration, .transition_delay, .animation_duration, .animation_delay => parseTimeList(source, cvs),
        .transition_timing_function, .animation_timing_function => parseTiming(source, cvs),
        .animation_name => parseCustomIdentList(source, cvs, false),
        .animation_iteration_count => parseIterCount(source, cvs),
        .animation_direction => keywordValue(source, cvs, &anim_dir_kw),
        .animation_fill_mode => keywordValue(source, cvs, &anim_fill_kw),
        .animation_play_state => keywordValue(source, cvs, &anim_play_kw),
        .letter_spacing, .word_spacing => try parseLetterSpacing(allocator, source, cvs),
        .white_space => keywordValue(source, cvs, &white_space_kw),
        .text_transform => keywordValue(source, cvs, &text_transform_kw),
        .text_overflow => keywordValue(source, cvs, &text_overflow_kw),
        .word_break => keywordValue(source, cvs, &word_break_kw),
        .overflow_wrap => keywordValue(source, cvs, &overflow_wrap_kw),
        .container_type => parseContainerType(source, cvs),
        .container_name => try parseContainerName(allocator, source, cvs),
        .color_scheme => try parseColorScheme(allocator, source, cvs),
        else => null,
    };
}

fn appendTwo(
    out: *std.ArrayList(TypedDeclaration),
    out_alloc: Allocator,
    ids: [2]PropertyId,
    vals: [2]PropertyValue,
    important: bool,
) ParseError!void {
    try out.ensureUnusedCapacity(out_alloc, 2);
    out.appendAssumeCapacity(.{ .id = ids[0], .value = vals[0], .important = important });
    out.appendAssumeCapacity(.{ .id = ids[1], .value = vals[1], .important = important });
}

fn parsePairLp(allocator: Allocator, source: []const u8, cvs: []const ComponentValue, comptime allow_auto: bool) ParseError!?[2]PropertyValue {
    const args = collectWsArgs(cvs, 2);
    if (args.len < 1 or args.len > 2) return null;
    var parsed: [2]PropertyValue = undefined;
    for (args.args[0..args.len], 0..) |arg, i| {
        const v = if (allow_auto)
            try lpAutoOrCalc(allocator, source, arg)
        else
            try lpOrCalc(allocator, source, arg);
        parsed[i] = v orelse return null;
    }
    if (args.len == 1) parsed[1] = parsed[0];
    return parsed;
}

fn parseSlashLines(source: []const u8, cvs: []const ComponentValue) ?[2]PropertyValue {
    if (splitSlash(cvs)) |pair| {
        const a = parseGridLine(source, pair.left) orelse return null;
        const b = parseGridLine(source, pair.right) orelse return null;
        return .{ a, b };
    }
    const a = parseGridLine(source, cvs) orelse return null;
    return .{ a, .auto };
}

fn parsePlace(source: []const u8, cvs: []const ComponentValue, comptime first: []const []const u8, comptime second: []const []const u8) ?[2]PropertyValue {
    const args = collectWsArgs(cvs, 2);
    if (args.len < 1 or args.len > 2) return null;
    const a = keywordValue(source, args.args[0], first) orelse return null;
    const b = if (args.len == 2) keywordValue(source, args.args[1], second) orelse return null else a;
    return .{ a, b };
}

const LayerTrans = struct {
    property: PropertyValue = .{ .keyword = "all" },
    duration: PropertyValue = .{ .time = .{ .value = 0, .unit = .s } },
    timing: PropertyValue = .{ .keyword = "ease" },
    delay: PropertyValue = .{ .time = .{ .value = 0, .unit = .s } },
};

fn parseOneTransition(source: []const u8, cvs: []const ComponentValue) ?LayerTrans {
    const args = collectWsArgs(cvs, 8);
    if (args.len == 0) return null;
    var out: LayerTrans = .{};
    var times: usize = 0;
    var got_prop = false;
    var got_timing = false;
    for (args.args[0..args.len]) |arg| {
        if (parseTimeOne(source, arg)) |tm| {
            if (times == 0) out.duration = tm else if (times == 1) out.delay = tm else return null;
            times += 1;
            continue;
        }
        if (!got_timing) {
            if (parseTiming(source, arg)) |tf| {
                out.timing = tf;
                got_timing = true;
                continue;
            }
        }
        if (!got_prop) {
            if (parseCustomIdentList(source, arg, true)) |p| {
                out.property = p;
                got_prop = true;
                continue;
            }
        }
        return null;
    }
    return out;
}

const LayerAnim = struct {
    name: PropertyValue = .none,
    duration: PropertyValue = .{ .time = .{ .value = 0, .unit = .s } },
    timing: PropertyValue = .{ .keyword = "ease" },
    delay: PropertyValue = .{ .time = .{ .value = 0, .unit = .s } },
    iter: PropertyValue = .{ .number = 1 },
    direction: PropertyValue = .{ .keyword = "normal" },
    fill: PropertyValue = .none,
    play: PropertyValue = .{ .keyword = "running" },
};

fn parseOneAnimation(source: []const u8, cvs: []const ComponentValue) ?LayerAnim {
    const args = collectWsArgs(cvs, 12);
    if (args.len == 0) return null;
    var out: LayerAnim = .{};
    var times: usize = 0;
    var got_name = false;
    var got_timing = false;
    var got_iter = false;
    var got_dir = false;
    var got_fill = false;
    var got_play = false;
    for (args.args[0..args.len]) |arg| {
        if (parseTimeOne(source, arg)) |tm| {
            if (times == 0) out.duration = tm else if (times == 1) out.delay = tm else return null;
            times += 1;
            continue;
        }
        if (!got_timing) {
            if (parseTiming(source, arg)) |tf| {
                out.timing = tf;
                got_timing = true;
                continue;
            }
        }
        if (!got_iter) {
            if (parseIterCount(source, arg)) |ic| {
                out.iter = ic;
                got_iter = true;
                continue;
            }
        }
        if (!got_dir) {
            if (keywordValue(source, arg, &anim_dir_kw)) |d| {
                out.direction = d;
                got_dir = true;
                continue;
            }
        }
        if (!got_fill) {
            if (keywordValue(source, arg, &anim_fill_kw)) |f| {
                out.fill = f;
                got_fill = true;
                continue;
            }
        }
        if (!got_play) {
            if (keywordValue(source, arg, &anim_play_kw)) |p| {
                out.play = p;
                got_play = true;
                continue;
            }
        }
        if (!got_name) {
            if (parseCustomIdentList(source, arg, false)) |n| {
                out.name = n;
                got_name = true;
                continue;
            }
        }
        return null;
    }
    return out;
}

const BgLayer = struct {
    image: PropertyValue = .none,
    position: PropertyValue = .{ .keyword = "0%" },
    size: PropertyValue = .auto,
    repeat: PropertyValue = .{ .keyword = "repeat" },
    color: ?PropertyValue = null,
};

fn parseOneBgLayer(allocator: Allocator, source: []const u8, cvs: []const ComponentValue, last: bool) ParseError!?BgLayer {
    var layer: BgLayer = .{};
    var rest = trimWs(cvs);
    if (rest.len == 0) return null;
    var used_image = false;
    var used_repeat = false;
    var used_pos = false;
    var used_color = false;
    var i: usize = 0;
    while (i < rest.len) {
        if (isWs(rest[i])) {
            i += 1;
            continue;
        }
        if (isSlash(rest[i])) {
            i += 1;
            while (i < rest.len and isWs(rest[i])) i += 1;
            const size_start = i;
            while (i < rest.len and !isWs(rest[i]) and !isSlash(rest[i])) i += 1;
            if (size_start >= i) return null;
            layer.size = try parseBgSize(allocator, source, rest[size_start..i]) orelse return null;
            used_pos = true;
            continue;
        }
        const start = i;
        i += 1;
        const piece = rest[start..i];
        if (!used_image and isImageCv(source, piece[0])) {
            layer.image = parseImageList(source, piece) orelse return null;
            used_image = true;
            continue;
        }
        if (!used_repeat) {
            if (parseRepeat(source, piece)) |r| {
                layer.repeat = r;
                used_repeat = true;
                continue;
            }
        }
        if (last and !used_color) {
            if (try parseColorVal(allocator, source, piece)) |c| {
                layer.color = c;
                used_color = true;
                continue;
            }
        }
        if (!used_pos or true) {
            if (try parseBgPosition(allocator, source, piece)) |p| {
                layer.position = p;
                used_pos = true;
                continue;
            }
        }
        return null;
    }
    return layer;
}

fn parseFontShorthand(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?struct {
    style: PropertyValue,
    weight: PropertyValue,
    size: PropertyValue,
    line_height: PropertyValue,
    family: PropertyValue,
} {
    var c = Cursor{ .source = source, .values = cvs };
    c.skipWs();
    var style: PropertyValue = .{ .keyword = "normal" };
    var weight: PropertyValue = .{ .keyword = "normal" };
    var got_style = false;
    var got_weight = false;
    while (c.peekToken()) |t| {
        if (t.kind != .ident) break;
        const name = t.lexeme(source);
        if (!got_style and identIn(name, &font_style_kw)) {
            style = .{ .keyword = name };
            got_style = true;
            _ = c.next();
            c.skipWs();
            continue;
        }
        if (!got_weight and identIn(name, &font_weight_kw)) {
            weight = .{ .keyword = name };
            got_weight = true;
            _ = c.next();
            c.skipWs();
            continue;
        }
        if (!got_weight) {
            if (t.kind == .number) {
                const n = values.tokenNumber(source, t) orelse break;
                if (n >= 1 and n <= 1000) {
                    weight = .{ .number = n };
                    got_weight = true;
                    _ = c.next();
                    c.skipWs();
                    continue;
                }
            }
        }
        break;
    }
    const size_start = c.i;
    if (c.peek()) |_| {
        _ = c.next();
    } else return null;
    const size_cvs = trimWs(cvs[size_start..c.i]);
    const size = keywordValue(source, size_cvs, &font_size_kw) orelse try lpOrCalc(allocator, source, size_cvs) orelse return null;
    c.skipWs();
    var line_height: PropertyValue = .normal;
    if (c.peekToken()) |sl| {
        if (sl.kind == .delim and sl.delim == '/') {
            _ = c.next();
            c.skipWs();
            const lh_start = c.i;
            if (c.peek() == null) return null;
            _ = c.next();
            const lh_cvs = trimWs(cvs[lh_start..c.i]);
            if (onlyIdent(source, lh_cvs)) |id| {
                if (identIn(id, &.{"normal"})) {
                    line_height = .normal;
                } else return null;
            } else if (parseNumberOne(source, lh_cvs)) |n| {
                line_height = .{ .number = n };
            } else {
                line_height = try lpOrCalc(allocator, source, lh_cvs) orelse return null;
            }
        }
    }
    c.skipWs();
    if (c.peek() == null) return null;
    const family_cvs = trimWs(cvs[c.i..]);
    const family = try properties.parseFontFamily(allocator, source, family_cvs) orelse return null;
    return .{ .style = style, .weight = weight, .size = size, .line_height = line_height, .family = family };
}

pub fn parseShorthandInto(
    allocator: Allocator,
    source: []const u8,
    id: PropertyId,
    cvs: []const ComponentValue,
    important: bool,
    out: *std.ArrayList(TypedDeclaration),
    out_alloc: Allocator,
) ParseError!bool {
    switch (id) {
        .margin_inline => {
            const vals = try parsePairLp(allocator, source, cvs, true) orelse return true;
            try appendTwo(out, out_alloc, .{ .margin_inline_start, .margin_inline_end }, vals, important);
            return true;
        },
        .margin_block => {
            const vals = try parsePairLp(allocator, source, cvs, true) orelse return true;
            try appendTwo(out, out_alloc, .{ .margin_block_start, .margin_block_end }, vals, important);
            return true;
        },
        .padding_inline => {
            const vals = try parsePairLp(allocator, source, cvs, false) orelse return true;
            try appendTwo(out, out_alloc, .{ .padding_inline_start, .padding_inline_end }, vals, important);
            return true;
        },
        .padding_block => {
            const vals = try parsePairLp(allocator, source, cvs, false) orelse return true;
            try appendTwo(out, out_alloc, .{ .padding_block_start, .padding_block_end }, vals, important);
            return true;
        },
        .inset_inline => {
            const vals = try parsePairLp(allocator, source, cvs, true) orelse return true;
            try appendTwo(out, out_alloc, .{ .inset_inline_start, .inset_inline_end }, vals, important);
            return true;
        },
        .inset_block => {
            const vals = try parsePairLp(allocator, source, cvs, true) orelse return true;
            try appendTwo(out, out_alloc, .{ .inset_block_start, .inset_block_end }, vals, important);
            return true;
        },
        .grid_column => {
            const vals = parseSlashLines(source, cvs) orelse return true;
            try appendTwo(out, out_alloc, .{ .grid_column_start, .grid_column_end }, vals, important);
            return true;
        },
        .grid_row => {
            const vals = parseSlashLines(source, cvs) orelse return true;
            try appendTwo(out, out_alloc, .{ .grid_row_start, .grid_row_end }, vals, important);
            return true;
        },
        .grid_area => {
            var vals: [4]PropertyValue = .{ .auto, .auto, .auto, .auto };
            var remaining: []const ComponentValue = trimWs(cvs);
            var n: usize = 0;
            while (n < 4) {
                if (splitSlash(remaining)) |pair| {
                    vals[n] = parseGridLine(source, pair.left) orelse return true;
                    remaining = pair.right;
                    n += 1;
                } else {
                    vals[n] = parseGridLine(source, remaining) orelse return true;
                    n += 1;
                    break;
                }
            }
            const ids = [_]PropertyId{ .grid_row_start, .grid_column_start, .grid_row_end, .grid_column_end };
            try out.ensureUnusedCapacity(out_alloc, 4);
            for (ids, vals) |pid, v| out.appendAssumeCapacity(.{ .id = pid, .value = v, .important = important });
            return true;
        },
        .place_items => {
            const vals = parsePlace(source, cvs, &align_kw, &justify_kw) orelse return true;
            try appendTwo(out, out_alloc, .{ .align_items, .justify_items }, vals, important);
            return true;
        },
        .place_content => {
            const vals = parsePlace(source, cvs, &align_kw, &justify_kw) orelse return true;
            try appendTwo(out, out_alloc, .{ .align_content, .justify_content }, vals, important);
            return true;
        },
        .place_self => {
            const vals = parsePlace(source, cvs, &align_self_kw, &justify_self_kw) orelse return true;
            try appendTwo(out, out_alloc, .{ .align_self, .justify_self }, vals, important);
            return true;
        },
        .background => {
            const split = try splitCommaFast(allocator, cvs);
            const layers = split.slice();
            if (layers.len == 0) return true;
            var image: PropertyValue = .none;
            var position: PropertyValue = .{ .keyword = "0%" };
            var size: PropertyValue = .auto;
            var repeat: PropertyValue = .{ .keyword = "repeat" };
            var col: PropertyValue = .{ .color = .{ .srgb = .{ .r = 0, .g = 0, .b = 0, .a = 0 } } };
            for (layers, 0..) |layer_cvs, li| {
                const layer = try parseOneBgLayer(allocator, source, layer_cvs, li + 1 == layers.len) orelse return true;
                if (li == 0) {
                    image = layer.image;
                    position = layer.position;
                    size = layer.size;
                    repeat = layer.repeat;
                }
                if (layer.color) |c| col = c;
            }
            if (layers.len > 1) image = .{ .raw = trimWs(cvs) };
            try out.ensureUnusedCapacity(out_alloc, 5);
            out.appendAssumeCapacity(.{ .id = .background_image, .value = image, .important = important });
            out.appendAssumeCapacity(.{ .id = .background_position, .value = position, .important = important });
            out.appendAssumeCapacity(.{ .id = .background_size, .value = size, .important = important });
            out.appendAssumeCapacity(.{ .id = .background_repeat, .value = repeat, .important = important });
            out.appendAssumeCapacity(.{ .id = .background_color, .value = col, .important = important });
            return true;
        },
        .transition => {
            const split = try splitCommaFast(allocator, cvs);
            const layers = split.slice();
            if (layers.len == 0) return true;
            if (layers.len == 1) {
                const t = parseOneTransition(source, layers[0]) orelse return true;
                try out.ensureUnusedCapacity(out_alloc, 4);
                out.appendAssumeCapacity(.{ .id = .transition_property, .value = t.property, .important = important });
                out.appendAssumeCapacity(.{ .id = .transition_duration, .value = t.duration, .important = important });
                out.appendAssumeCapacity(.{ .id = .transition_timing_function, .value = t.timing, .important = important });
                out.appendAssumeCapacity(.{ .id = .transition_delay, .value = t.delay, .important = important });
                return true;
            }
            for (layers) |layer| {
                if (parseOneTransition(source, layer) == null) return true;
            }
            const raw = PropertyValue{ .raw = trimWs(cvs) };
            try out.ensureUnusedCapacity(out_alloc, 4);
            out.appendAssumeCapacity(.{ .id = .transition_property, .value = raw, .important = important });
            out.appendAssumeCapacity(.{ .id = .transition_duration, .value = raw, .important = important });
            out.appendAssumeCapacity(.{ .id = .transition_timing_function, .value = raw, .important = important });
            out.appendAssumeCapacity(.{ .id = .transition_delay, .value = raw, .important = important });
            return true;
        },
        .animation => {
            const split = try splitCommaFast(allocator, cvs);
            const layers = split.slice();
            if (layers.len != 1) {
                if (layers.len == 0) return true;
                for (layers) |layer| if (parseOneAnimation(source, layer) == null) return true;
                const raw = PropertyValue{ .raw = trimWs(cvs) };
                const ids = [_]PropertyId{ .animation_name, .animation_duration, .animation_timing_function, .animation_delay, .animation_iteration_count, .animation_direction, .animation_fill_mode, .animation_play_state };
                try out.ensureUnusedCapacity(out_alloc, 8);
                for (ids) |pid| out.appendAssumeCapacity(.{ .id = pid, .value = raw, .important = important });
                return true;
            }
            const a = parseOneAnimation(source, layers[0]) orelse return true;
            try out.ensureUnusedCapacity(out_alloc, 8);
            out.appendAssumeCapacity(.{ .id = .animation_name, .value = a.name, .important = important });
            out.appendAssumeCapacity(.{ .id = .animation_duration, .value = a.duration, .important = important });
            out.appendAssumeCapacity(.{ .id = .animation_timing_function, .value = a.timing, .important = important });
            out.appendAssumeCapacity(.{ .id = .animation_delay, .value = a.delay, .important = important });
            out.appendAssumeCapacity(.{ .id = .animation_iteration_count, .value = a.iter, .important = important });
            out.appendAssumeCapacity(.{ .id = .animation_direction, .value = a.direction, .important = important });
            out.appendAssumeCapacity(.{ .id = .animation_fill_mode, .value = a.fill, .important = important });
            out.appendAssumeCapacity(.{ .id = .animation_play_state, .value = a.play, .important = important });
            return true;
        },
        .font => {
            const f = try parseFontShorthand(allocator, source, cvs) orelse return true;
            try out.ensureUnusedCapacity(out_alloc, 5);
            out.appendAssumeCapacity(.{ .id = .font_style, .value = f.style, .important = important });
            out.appendAssumeCapacity(.{ .id = .font_weight, .value = f.weight, .important = important });
            out.appendAssumeCapacity(.{ .id = .font_size, .value = f.size, .important = important });
            out.appendAssumeCapacity(.{ .id = .line_height, .value = f.line_height, .important = important });
            out.appendAssumeCapacity(.{ .id = .font_family, .value = f.family, .important = important });
            return true;
        },
        .container => {
            if (splitSlash(cvs)) |pair| {
                // Reject multiple slashes.
                for (pair.right) |cv| {
                    if (isSlash(cv)) return true;
                }
                const cname = try parseContainerName(allocator, source, pair.left) orelse return true;
                const ctype = parseContainerType(source, pair.right) orelse return true;
                try appendTwo(out, out_alloc, .{ .container_name, .container_type }, .{ cname, ctype }, important);
                return true;
            }
            const cname = try parseContainerName(allocator, source, cvs) orelse return true;
            try appendTwo(out, out_alloc, .{ .container_name, .container_type }, .{ cname, .normal }, important);
            return true;
        },
        else => return false,
    }
}
