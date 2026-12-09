//! CSS math functions (Values & Units Level 4):
//! calc(), min(), max(), clamp(), round(), mod(), rem(), abs(), sign(),
//! sin(), cos(), tan(), asin(), acos(), atan(), atan2(),
//! pow(), sqrt(), hypot(), log(), exp(), and constants pi, e, infinity, -infinity, NaN.
const std = @import("std");
const Allocator = std.mem.Allocator;
const values = @import("values.zig");
const parser = @import("parser.zig");
const limits = @import("limits.zig");

pub const ComponentValue = parser.ComponentValue;
pub const Length = values.Length;
pub const LengthUnit = values.LengthUnit;
pub const Angle = values.Angle;
pub const AngleUnit = values.AngleUnit;
pub const Time = values.Time;
pub const TimeUnit = values.TimeUnit;
pub const Frequency = values.Frequency;
pub const FrequencyUnit = values.FrequencyUnit;
pub const Resolution = values.Resolution;
pub const ResolutionUnit = values.ResolutionUnit;
pub const Cursor = values.Cursor;

pub const Binary = struct {
    left: *MathExpr,
    right: *MathExpr,
};

pub const Clamp = struct {
    min: *MathExpr,
    val: *MathExpr,
    max: *MathExpr,
};

pub const RoundStrategy = enum {
    nearest,
    up,
    down,
    to_zero,

    pub fn name(self: RoundStrategy) []const u8 {
        return switch (self) {
            .nearest => "nearest",
            .up => "up",
            .down => "down",
            .to_zero => "to-zero",
        };
    }
};

pub const Round = struct {
    strategy: RoundStrategy = .nearest,
    a: *MathExpr,
    b: ?*MathExpr = null,
};

pub const LogOp = struct {
    val: *MathExpr,
    base: ?*MathExpr = null,
};

pub const MathExpr = struct {
    kind: Kind,

    pub const Kind = union(enum) {
        number: f64,
        percentage: f64,
        length: Length,
        angle: Angle,
        time: Time,
        frequency: Frequency,
        resolution: Resolution,
        /// Channel variable index (0..3) used inside Relative Color Syntax.
        channel: u8,
        add: Binary,
        sub: Binary,
        mul: Binary,
        div: Binary,
        min: []MathExpr,
        max: []MathExpr,
        clamp: Clamp,
        round: Round,
        mod_op: Binary,
        rem_op: Binary,
        abs_op: *MathExpr,
        sign_op: *MathExpr,
        sin_op: *MathExpr,
        cos_op: *MathExpr,
        tan_op: *MathExpr,
        asin_op: *MathExpr,
        acos_op: *MathExpr,
        atan_op: *MathExpr,
        atan2_op: Binary,
        pow_op: Binary,
        sqrt_op: *MathExpr,
        hypot_op: []MathExpr,
        log_op: LogOp,
        exp_op: *MathExpr,
    };

    pub fn asNumber(self: MathExpr) ?f64 {
        return switch (self.kind) {
            .number => |n| n,
            else => null,
        };
    }

    pub fn asPercentage(self: MathExpr) ?f64 {
        return switch (self.kind) {
            .percentage => |p| p,
            else => null,
        };
    }

    pub fn asLength(self: MathExpr) ?Length {
        return switch (self.kind) {
            .length => |l| l,
            else => null,
        };
    }

    pub fn asAngle(self: MathExpr) ?Angle {
        return switch (self.kind) {
            .angle => |a| a,
            else => null,
        };
    }

    /// Evaluate expression when all channel indices map to f64 numbers (for Relative Color Syntax).
    pub fn evalNumberWithChannels(self: MathExpr, channels: []const f64, depth: u32) ?f64 {
        if (depth >= limits.MAX_CALC_DEPTH) return null;
        const k = evalKindWithChannels(self.kind, channels, depth) orelse return null;
        return switch (k) {
            .number => |n| n,
            .angle => |a| a.unit.toDegrees(a.value),
            else => null,
        };
    }

    /// Evaluate expression to an angle in degrees with channel variables.
    pub fn evalAngleDegWithChannels(self: MathExpr, channels: []const f64, depth: u32) ?f64 {
        if (depth >= limits.MAX_CALC_DEPTH) return null;
        const k = evalKindWithChannels(self.kind, channels, depth) orelse return null;
        return switch (k) {
            .number => |n| n,
            .angle => |a| a.unit.toDegrees(a.value),
            else => null,
        };
    }

    /// Evaluate expression to a percentage (0..100) or number with channel variables.
    pub fn evalKindResolved(self: MathExpr, channels: []const f64) ?MathExpr.Kind {
        return evalKindWithChannels(self.kind, channels, 0);
    }

    pub fn serialize(self: MathExpr, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        return self.serializeWithChannels(&.{}, writer);
    }

    pub fn serializeWithChannels(self: MathExpr, chan_names: []const []const u8, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self.kind) {
            .number => |n| try writeFloat(n, writer),
            .percentage => |p| {
                try writeFloat(p, writer);
                try writer.writeByte('%');
            },
            .length => |l| {
                try writeFloat(l.value, writer);
                try writer.writeAll(l.unit.name());
            },
            .angle => |a| {
                try writeFloat(a.value, writer);
                try writer.writeAll(a.unit.name());
            },
            .time => |t| {
                try writeFloat(t.value, writer);
                try writer.writeAll(t.unit.name());
            },
            .frequency => |f| {
                try writeFloat(f.value, writer);
                try writer.writeAll(f.unit.name());
            },
            .resolution => |r| {
                try writeFloat(r.value, writer);
                try writer.writeAll(r.unit.name());
            },
            .add, .sub, .mul, .div => {
                try writer.writeAll("calc(");
                try writeInner(self, chan_names, writer, 0);
                try writer.writeByte(')');
            },
            else => try writeInner(self, chan_names, writer, 0),
        }
    }
};

fn writeFloat(n: f64, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    if (std.math.isNan(n)) {
        try writer.writeAll("calc(NaN)");
    } else if (std.math.isPositiveInf(n)) {
        try writer.writeAll("calc(infinity)");
    } else if (std.math.isNegativeInf(n)) {
        try writer.writeAll("calc(-infinity)");
    } else {
        try writer.print("{d}", .{n});
    }
}

fn writeInner(e: MathExpr, chan_names: []const []const u8, writer: *std.Io.Writer, depth: u32) std.Io.Writer.Error!void {
    if (depth >= limits.MAX_CALC_DEPTH) return;
    switch (e.kind) {
        .number => |n| {
            if (std.math.isNan(n)) {
                try writer.writeAll("NaN");
            } else if (std.math.isPositiveInf(n)) {
                try writer.writeAll("infinity");
            } else if (std.math.isNegativeInf(n)) {
                try writer.writeAll("-infinity");
            } else {
                try writer.print("{d}", .{n});
            }
        },
        .percentage => |p| {
            try writer.print("{d}%", .{p});
        },
        .length => |l| try writer.print("{d}{s}", .{ l.value, l.unit.name() }),
        .angle => |a| try writer.print("{d}{s}", .{ a.value, a.unit.name() }),
        .time => |t| try writer.print("{d}{s}", .{ t.value, t.unit.name() }),
        .frequency => |f| try writer.print("{d}{s}", .{ f.value, f.unit.name() }),
        .resolution => |r| try writer.print("{d}{s}", .{ r.value, r.unit.name() }),
        .channel => |ch| {
            if (ch < chan_names.len) {
                try writer.writeAll(chan_names[ch]);
            } else {
                try writer.print("ch{d}", .{ch});
            }
        },
        .add => |bin| {
            try writeOperand(bin.left.*, chan_names, writer, depth + 1, false);
            try writer.writeAll(" + ");
            try writeOperand(bin.right.*, chan_names, writer, depth + 1, false);
        },
        .sub => |bin| {
            try writeOperand(bin.left.*, chan_names, writer, depth + 1, false);
            try writer.writeAll(" - ");
            try writeOperand(bin.right.*, chan_names, writer, depth + 1, true);
        },
        .mul => |bin| {
            try writeOperand(bin.left.*, chan_names, writer, depth + 1, true);
            try writer.writeAll(" * ");
            try writeOperand(bin.right.*, chan_names, writer, depth + 1, true);
        },
        .div => |bin| {
            try writeOperand(bin.left.*, chan_names, writer, depth + 1, true);
            try writer.writeAll(" / ");
            try writeOperand(bin.right.*, chan_names, writer, depth + 1, true);
        },
        .min => |items| try writeFnList("min", items, chan_names, writer, depth + 1),
        .max => |items| try writeFnList("max", items, chan_names, writer, depth + 1),
        .hypot_op => |items| try writeFnList("hypot", items, chan_names, writer, depth + 1),
        .clamp => |cl| {
            try writer.writeAll("clamp(");
            try writeInner(cl.min.*, chan_names, writer, depth + 1);
            try writer.writeAll(", ");
            try writeInner(cl.val.*, chan_names, writer, depth + 1);
            try writer.writeAll(", ");
            try writeInner(cl.max.*, chan_names, writer, depth + 1);
            try writer.writeByte(')');
        },
        .round => |r| {
            try writer.writeAll("round(");
            if (r.strategy != .nearest) {
                try writer.writeAll(r.strategy.name());
                try writer.writeAll(", ");
            }
            try writeInner(r.a.*, chan_names, writer, depth + 1);
            if (r.b) |b| {
                try writer.writeAll(", ");
                try writeInner(b.*, chan_names, writer, depth + 1);
            }
            try writer.writeByte(')');
        },
        .mod_op => |bin| try writeFnBin("mod", bin, chan_names, writer, depth + 1),
        .rem_op => |bin| try writeFnBin("rem", bin, chan_names, writer, depth + 1),
        .atan2_op => |bin| try writeFnBin("atan2", bin, chan_names, writer, depth + 1),
        .pow_op => |bin| try writeFnBin("pow", bin, chan_names, writer, depth + 1),
        .abs_op => |x| try writeFnUn("abs", x.*, chan_names, writer, depth + 1),
        .sign_op => |x| try writeFnUn("sign", x.*, chan_names, writer, depth + 1),
        .sin_op => |x| try writeFnUn("sin", x.*, chan_names, writer, depth + 1),
        .cos_op => |x| try writeFnUn("cos", x.*, chan_names, writer, depth + 1),
        .tan_op => |x| try writeFnUn("tan", x.*, chan_names, writer, depth + 1),
        .asin_op => |x| try writeFnUn("asin", x.*, chan_names, writer, depth + 1),
        .acos_op => |x| try writeFnUn("acos", x.*, chan_names, writer, depth + 1),
        .atan_op => |x| try writeFnUn("atan", x.*, chan_names, writer, depth + 1),
        .sqrt_op => |x| try writeFnUn("sqrt", x.*, chan_names, writer, depth + 1),
        .exp_op => |x| try writeFnUn("exp", x.*, chan_names, writer, depth + 1),
        .log_op => |lg| {
            try writer.writeAll("log(");
            try writeInner(lg.val.*, chan_names, writer, depth + 1);
            if (lg.base) |b| {
                try writer.writeAll(", ");
                try writeInner(b.*, chan_names, writer, depth + 1);
            }
            try writer.writeByte(')');
        },
    }
}

fn writeOperand(e: MathExpr, chan_names: []const []const u8, writer: *std.Io.Writer, depth: u32, wrap_sum: bool) std.Io.Writer.Error!void {
    const needs_paren = wrap_sum and (e.kind == .add or e.kind == .sub or e.kind == .mul or e.kind == .div);
    if (needs_paren) try writer.writeByte('(');
    try writeInner(e, chan_names, writer, depth);
    if (needs_paren) try writer.writeByte(')');
}

fn writeFnUn(fn_name: []const u8, x: MathExpr, chan_names: []const []const u8, writer: *std.Io.Writer, depth: u32) std.Io.Writer.Error!void {
    try writer.writeAll(fn_name);
    try writer.writeByte('(');
    try writeInner(x, chan_names, writer, depth);
    try writer.writeByte(')');
}

fn writeFnBin(fn_name: []const u8, bin: Binary, chan_names: []const []const u8, writer: *std.Io.Writer, depth: u32) std.Io.Writer.Error!void {
    try writer.writeAll(fn_name);
    try writer.writeByte('(');
    try writeInner(bin.left.*, chan_names, writer, depth);
    try writer.writeAll(", ");
    try writeInner(bin.right.*, chan_names, writer, depth);
    try writer.writeByte(')');
}

fn writeFnList(fn_name: []const u8, items: []const MathExpr, chan_names: []const []const u8, writer: *std.Io.Writer, depth: u32) std.Io.Writer.Error!void {
    try writer.writeAll(fn_name);
    try writer.writeByte('(');
    for (items, 0..) |it, i| {
        if (i > 0) try writer.writeAll(", ");
        try writeInner(it, chan_names, writer, depth);
    }
    try writer.writeByte(')');
}

const MathFn = enum {
    calc,
    min,
    max,
    clamp,
    round,
    mod,
    rem,
    abs,
    sign,
    sin,
    cos,
    tan,
    asin,
    acos,
    atan,
    atan2,
    pow,
    sqrt,
    hypot,
    log,
    exp,
};

const math_fn_map = std.StaticStringMapWithEql(MathFn, std.static_string_map.eqlAsciiIgnoreCase).initComptime(.{
    .{ "calc", .calc },
    .{ "min", .min },
    .{ "max", .max },
    .{ "clamp", .clamp },
    .{ "round", .round },
    .{ "mod", .mod },
    .{ "rem", .rem },
    .{ "abs", .abs },
    .{ "sign", .sign },
    .{ "sin", .sin },
    .{ "cos", .cos },
    .{ "tan", .tan },
    .{ "asin", .asin },
    .{ "acos", .acos },
    .{ "atan", .atan },
    .{ "atan2", .atan2 },
    .{ "pow", .pow },
    .{ "sqrt", .sqrt },
    .{ "hypot", .hypot },
    .{ "log", .log },
    .{ "exp", .exp },
});

pub fn isMathFunctionName(name: []const u8) bool {
    if (name.len < 3 or name.len > 5) return false;
    return math_fn_map.get(name) != null;
}

pub const ChannelSpec = struct {
    name: []const u8,
    index: u8,
};

const ParseCalcError = error{OutOfMemory};

const CalcParser = struct {
    allocator: Allocator,
    cur: Cursor,
    failed: bool = false,
    depth: u32 = 0,
    channels: []const ChannelSpec = &.{},

    fn fail(self: *CalcParser) void {
        self.failed = true;
    }

    fn alloc(self: *CalcParser, kind: MathExpr.Kind) ParseCalcError!*MathExpr {
        const n = try self.allocator.create(MathExpr);
        n.* = .{ .kind = kind };
        return n;
    }

    fn parseSum(self: *CalcParser) ParseCalcError!?*MathExpr {
        const left = try self.parseProduct() orelse return null;
        var acc = left;
        while (true) {
            const saved = self.cur.i;
            const had_ws = self.cur.consumeWs();
            const t = self.cur.peekToken() orelse {
                self.cur.i = saved;
                break;
            };
            const is_plus = t.kind == .delim and t.delim == '+';
            const is_minus = t.kind == .delim and t.delim == '-';
            if (!is_plus and !is_minus) {
                self.cur.i = saved;
                break;
            }
            if (!had_ws) {
                self.fail();
                return null;
            }
            _ = self.cur.next();
            const t2 = self.cur.peekToken() orelse {
                self.fail();
                return null;
            };
            if (t2.kind != .whitespace) {
                self.fail();
                return null;
            }
            self.cur.skipWs();
            const right = try self.parseProduct() orelse {
                self.fail();
                return null;
            };
            const node = try self.alloc(if (is_plus) .{ .add = .{ .left = acc, .right = right } } else .{ .sub = .{ .left = acc, .right = right } });
            acc = node;
        }
        return acc;
    }

    fn parseProduct(self: *CalcParser) ParseCalcError!?*MathExpr {
        const left = try self.parseFactor() orelse return null;
        var acc = left;
        while (true) {
            const saved = self.cur.i;
            _ = self.cur.consumeWs();
            const t = self.cur.peekToken() orelse {
                self.cur.i = saved;
                break;
            };
            const is_mul = t.kind == .delim and t.delim == '*';
            const is_div = t.kind == .delim and t.delim == '/';
            if (!is_mul and !is_div) {
                self.cur.i = saved;
                break;
            }
            _ = self.cur.next();
            self.cur.skipWs();
            const right = try self.parseFactor() orelse {
                self.fail();
                return null;
            };
            const node = try self.alloc(if (is_mul) .{ .mul = .{ .left = acc, .right = right } } else .{ .div = .{ .left = acc, .right = right } });
            acc = node;
        }
        return acc;
    }

    fn parseFactor(self: *CalcParser) ParseCalcError!?*MathExpr {
        if (self.depth >= limits.MAX_CALC_DEPTH) {
            self.fail();
            return null;
        }
        self.cur.skipWs();
        const v = self.cur.peek() orelse return null;
        switch (v) {
            .token => |t| {
                _ = self.cur.next();
                return self.leafFromToken(t);
            },
            .simple_block => |b| {
                if (b.associated.kind != .left_paren) return null;
                _ = self.cur.next();
                var inner = CalcParser{
                    .allocator = self.allocator,
                    .cur = .{ .source = self.cur.source, .values = b.value },
                    .depth = self.depth + 1,
                    .channels = self.channels,
                };
                const expr = try inner.parseSum() orelse {
                    self.failed = self.failed or inner.failed;
                    return null;
                };
                if (inner.failed or !inner.cur.atEnd()) {
                    self.fail();
                    return null;
                }
                return expr;
            },
            .function => |f| {
                _ = self.cur.next();
                const name = values.functionName(self.cur.source, f.name_token);
                return self.parseCall(name, f.value);
            },
        }
    }

    fn parseSingleSumArg(self: *CalcParser, args: []const ComponentValue) ParseCalcError!?*MathExpr {
        var inner = CalcParser{
            .allocator = self.allocator,
            .cur = .{ .source = self.cur.source, .values = args },
            .depth = self.depth + 1,
            .channels = self.channels,
        };
        const expr = try inner.parseSum() orelse {
            self.failed = self.failed or inner.failed;
            return null;
        };
        if (inner.failed or !inner.cur.atEnd()) {
            self.fail();
            return null;
        }
        return expr;
    }

    fn splitCommaSlices(self: *CalcParser, args: []const ComponentValue) ParseCalcError![]const []const ComponentValue {
        var parts: std.ArrayList([]const ComponentValue) = .empty;
        var start: usize = 0;
        var i: usize = 0;
        while (i <= args.len) : (i += 1) {
            const at_comma = if (i < args.len) switch (args[i]) {
                .token => |t| t.kind == .comma,
                else => false,
            } else true;
            if (!at_comma) continue;
            try parts.append(self.allocator, args[start..i]);
            start = i + 1;
        }
        return parts.toOwnedSlice(self.allocator);
    }

    fn parseCall(self: *CalcParser, name: []const u8, args: []const ComponentValue) ParseCalcError!?*MathExpr {
        if (self.depth >= limits.MAX_CALC_DEPTH) {
            self.fail();
            return null;
        }
        const mfn = math_fn_map.get(name) orelse {
            self.fail();
            return null;
        };
        switch (mfn) {
            .calc => return self.parseSingleSumArg(args),
            .min, .max => {
                const items = try self.parseCommaList(args) orelse return null;
                if (items.len == 0) {
                    self.fail();
                    return null;
                }
                return try self.alloc(if (mfn == .min) .{ .min = items } else .{ .max = items });
            },
            .clamp => {
                const items = try self.parseCommaList(args) orelse return null;
                if (items.len != 3) {
                    self.fail();
                    return null;
                }
                const mn = try self.alloc(items[0].kind);
                const val = try self.alloc(items[1].kind);
                const mx = try self.alloc(items[2].kind);
                return try self.alloc(.{ .clamp = .{ .min = mn, .val = val, .max = mx } });
            },
            .round => return self.parseRoundCall(args),
            .mod, .rem, .atan2, .pow => {
                const items = try self.parseCommaList(args) orelse return null;
                if (items.len != 2) {
                    self.fail();
                    return null;
                }
                const l = try self.alloc(items[0].kind);
                const r = try self.alloc(items[1].kind);
                return try self.alloc(switch (mfn) {
                    .mod => .{ .mod_op = .{ .left = l, .right = r } },
                    .rem => .{ .rem_op = .{ .left = l, .right = r } },
                    .atan2 => .{ .atan2_op = .{ .left = l, .right = r } },
                    .pow => .{ .pow_op = .{ .left = l, .right = r } },
                    else => .{ .pow_op = .{ .left = l, .right = r } },
                });
            },
            .abs, .sign, .sin, .cos, .tan, .asin, .acos, .atan, .sqrt, .exp => {
                const x = try self.parseSingleSumArg(args) orelse return null;
                return try self.alloc(switch (mfn) {
                    .abs => .{ .abs_op = x },
                    .sign => .{ .sign_op = x },
                    .sin => .{ .sin_op = x },
                    .cos => .{ .cos_op = x },
                    .tan => .{ .tan_op = x },
                    .asin => .{ .asin_op = x },
                    .acos => .{ .acos_op = x },
                    .atan => .{ .atan_op = x },
                    .sqrt => .{ .sqrt_op = x },
                    .exp => .{ .exp_op = x },
                    else => .{ .exp_op = x },
                });
            },
            .hypot => {
                const items = try self.parseCommaList(args) orelse return null;
                if (items.len == 0) {
                    self.fail();
                    return null;
                }
                return try self.alloc(.{ .hypot_op = items });
            },
            .log => {
                const items = try self.parseCommaList(args) orelse return null;
                if (items.len != 1 and items.len != 2) {
                    self.fail();
                    return null;
                }
                const val = try self.alloc(items[0].kind);
                const base = if (items.len == 2) try self.alloc(items[1].kind) else null;
                return try self.alloc(.{ .log_op = .{ .val = val, .base = base } });
            },
        }
    }

    noinline fn parseRoundCall(self: *CalcParser, args: []const ComponentValue) ParseCalcError!?*MathExpr {
        const parts = try self.splitCommaSlices(args);
        if (parts.len == 0 or parts.len > 3) {
            self.fail();
            return null;
        }
        var strategy: RoundStrategy = .nearest;
        var idx: usize = 0;
        if (parseRoundStrategy(self.cur.source, parts[0])) |st| {
            strategy = st;
            idx = 1;
        }
        const rem_parts = parts[idx..];
        if (rem_parts.len != 1 and rem_parts.len != 2) {
            self.fail();
            return null;
        }
        const a_expr = try self.parseSingleSumArg(rem_parts[0]) orelse return null;
        const b_expr = if (rem_parts.len == 2) (try self.parseSingleSumArg(rem_parts[1]) orelse return null) else null;
        return try self.alloc(.{ .round = .{ .strategy = strategy, .a = a_expr, .b = b_expr } });
    }

    fn parseCommaList(self: *CalcParser, args: []const ComponentValue) ParseCalcError!?[]MathExpr {
        var items: std.ArrayList(MathExpr) = .empty;
        var start: usize = 0;
        var i: usize = 0;
        while (i <= args.len) : (i += 1) {
            const at_comma = if (i < args.len) switch (args[i]) {
                .token => |t| t.kind == .comma,
                else => false,
            } else true;
            if (!at_comma) continue;
            const slice = args[start..i];
            const expr = try self.parseSingleSumArg(slice) orelse return null;
            try items.append(self.allocator, expr.*);
            start = i + 1;
        }
        return try items.toOwnedSlice(self.allocator);
    }

    fn leafFromToken(self: *CalcParser, t: parser.Token) ParseCalcError!?*MathExpr {
        const source = self.cur.source;
        switch (t.kind) {
            .number => {
                const n = values.tokenNumber(source, t) orelse {
                    self.fail();
                    return null;
                };
                return try self.alloc(.{ .number = n });
            },
            .percentage => {
                const n = values.tokenNumber(source, t) orelse {
                    self.fail();
                    return null;
                };
                return try self.alloc(.{ .percentage = n });
            },
            .dimension => {
                const split = values.splitNumeric(t.lexeme(source)) orelse {
                    self.fail();
                    return null;
                };
                if (values.parseLengthUnit(split.unit)) |u| {
                    return try self.alloc(.{ .length = .{ .value = split.value, .unit = u } });
                }
                if (values.parseAngleUnit(split.unit)) |u| {
                    return try self.alloc(.{ .angle = .{ .value = split.value, .unit = u } });
                }
                if (values.parseTimeUnit(split.unit)) |u| {
                    return try self.alloc(.{ .time = .{ .value = split.value, .unit = u } });
                }
                if (values.parseFrequencyUnit(split.unit)) |u| {
                    return try self.alloc(.{ .frequency = .{ .value = split.value, .unit = u } });
                }
                if (values.parseResolutionUnit(split.unit)) |u| {
                    return try self.alloc(.{ .resolution = .{ .value = split.value, .unit = u } });
                }
                self.fail();
                return null;
            },
            .ident => {
                const word = t.lexeme(source);
                if (parseCalcConstant(word)) |c| {
                    return try self.alloc(.{ .number = c });
                }
                for (self.channels) |ch| {
                    if (std.ascii.eqlIgnoreCase(word, ch.name)) {
                        return try self.alloc(.{ .channel = ch.index });
                    }
                }
                self.fail();
                return null;
            },
            else => {
                self.fail();
                return null;
            },
        }
    }
};

fn parseCalcConstant(word: []const u8) ?f64 {
    if (std.ascii.eqlIgnoreCase(word, "pi")) return std.math.pi;
    if (std.ascii.eqlIgnoreCase(word, "e")) return std.math.e;
    if (std.ascii.eqlIgnoreCase(word, "infinity")) return std.math.inf(f64);
    if (std.ascii.eqlIgnoreCase(word, "-infinity")) return -std.math.inf(f64);
    if (std.ascii.eqlIgnoreCase(word, "nan")) return std.math.nan(f64);
    return null;
}

fn parseRoundStrategy(source: []const u8, slice: []const ComponentValue) ?RoundStrategy {
    var c = Cursor{ .source = source, .values = slice };
    c.skipWs();
    const t = c.peekToken() orelse return null;
    if (t.kind != .ident) return null;
    _ = c.next();
    if (!c.atEnd()) return null;
    const word = t.lexeme(source);
    if (std.ascii.eqlIgnoreCase(word, "nearest")) return .nearest;
    if (std.ascii.eqlIgnoreCase(word, "up")) return .up;
    if (std.ascii.eqlIgnoreCase(word, "down")) return .down;
    if (std.ascii.eqlIgnoreCase(word, "to-zero")) return .to_zero;
    return null;
}

// -----------------------------------------------------------------------------
// Dimension checking (CSS Values 4)
// -----------------------------------------------------------------------------

const DimType = enum {
    number,
    percentage,
    length,
    length_percentage,
    angle,
    time,
    frequency,
    resolution,
    invalid,
};

fn combineAddDim(a: DimType, b: DimType) DimType {
    if (a == .invalid or b == .invalid) return .invalid;
    if (a == b) return a;
    if ((a == .length and b == .percentage) or (a == .percentage and b == .length)) return .length_percentage;
    if ((a == .length_percentage and (b == .length or b == .percentage)) or
        (b == .length_percentage and (a == .length or a == .percentage)))
        return .length_percentage;
    return .invalid;
}

fn checkDim(e: MathExpr, depth: u32) DimType {
    if (depth >= limits.MAX_CALC_DEPTH) return .invalid;
    return switch (e.kind) {
        .number, .channel => .number,
        .percentage => .percentage,
        .length => .length,
        .angle => .angle,
        .time => .time,
        .frequency => .frequency,
        .resolution => .resolution,
        .add, .sub => |bin| combineAddDim(checkDim(bin.left.*, depth + 1), checkDim(bin.right.*, depth + 1)),
        .mul => |bin| blk: {
            const l = checkDim(bin.left.*, depth + 1);
            const r = checkDim(bin.right.*, depth + 1);
            if (l == .invalid or r == .invalid) break :blk .invalid;
            if (l == .number) break :blk r;
            if (r == .number) break :blk l;
            break :blk .invalid;
        },
        .div => |bin| blk: {
            const l = checkDim(bin.left.*, depth + 1);
            const r = checkDim(bin.right.*, depth + 1);
            if (l == .invalid or r == .invalid) break :blk .invalid;
            if (r == .number) break :blk l;
            if (l == r and l != .length_percentage) break :blk .number;
            break :blk .invalid;
        },
        .min, .max, .hypot_op => |items| blk: {
            if (items.len == 0) break :blk .invalid;
            var acc = checkDim(items[0], depth + 1);
            for (items[1..]) |it| {
                acc = combineAddDim(acc, checkDim(it, depth + 1));
            }
            break :blk acc;
        },
        .clamp => |cl| combineAddDim(
            combineAddDim(checkDim(cl.min.*, depth + 1), checkDim(cl.val.*, depth + 1)),
            checkDim(cl.max.*, depth + 1),
        ),
        .round => |r| blk: {
            const da = checkDim(r.a.*, depth + 1);
            if (da == .invalid) break :blk .invalid;
            if (r.b) |b| {
                break :blk combineAddDim(da, checkDim(b.*, depth + 1));
            }
            // Optional B defaults to 1 (valid only for <number>).
            break :blk if (da == .number) .number else .invalid;
        },
        .mod_op, .rem_op => |bin| combineAddDim(checkDim(bin.left.*, depth + 1), checkDim(bin.right.*, depth + 1)),
        .abs_op => |x| checkDim(x.*, depth + 1),
        .sign_op => |x| if (checkDim(x.*, depth + 1) == .invalid) .invalid else .number,
        .sin_op, .cos_op, .tan_op => |x| blk: {
            const d = checkDim(x.*, depth + 1);
            break :blk if (d == .number or d == .angle) .number else .invalid;
        },
        .asin_op, .acos_op, .atan_op => |x| if (checkDim(x.*, depth + 1) == .number) .angle else .invalid,
        .atan2_op => |bin| blk: {
            const c = combineAddDim(checkDim(bin.left.*, depth + 1), checkDim(bin.right.*, depth + 1));
            break :blk if (c == .invalid) .invalid else .angle;
        },
        .pow_op => |bin| if (checkDim(bin.left.*, depth + 1) == .number and checkDim(bin.right.*, depth + 1) == .number) .number else .invalid,
        .sqrt_op, .exp_op => |x| if (checkDim(x.*, depth + 1) == .number) .number else .invalid,
        .log_op => |lg| blk: {
            if (checkDim(lg.val.*, depth + 1) != .number) break :blk .invalid;
            if (lg.base) |b| {
                if (checkDim(b.*, depth + 1) != .number) break :blk .invalid;
            }
            break :blk .number;
        },
    };
}

// -----------------------------------------------------------------------------
// Evaluation & Simplification (safe IEEE 754 floats, zero traps)
// -----------------------------------------------------------------------------

fn safeDiv(a: f64, b: f64) f64 {
    if (std.math.isNan(a) or std.math.isNan(b)) return std.math.nan(f64);
    if (std.math.isInf(a) and std.math.isInf(b)) return std.math.nan(f64);
    if (b == 0.0) {
        if (a == 0.0) return std.math.nan(f64);
        const neg = std.math.signbit(a) != std.math.signbit(b);
        return if (neg) -std.math.inf(f64) else std.math.inf(f64);
    }
    return a / b;
}

fn evalRoundFloat(strategy: RoundStrategy, a: f64, b: f64) f64 {
    const nan = std.math.nan(f64);
    const inf = std.math.inf(f64);
    if (std.math.isNan(a) or std.math.isNan(b)) return nan;
    if (b == 0.0) return nan;
    if (std.math.isInf(a) and std.math.isInf(b)) return nan;
    if (std.math.isInf(a)) return a;
    if (std.math.isInf(b)) {
        return switch (strategy) {
            .nearest, .to_zero => if (std.math.signbit(a)) -0.0 else 0.0,
            .up => if (a > 0) inf else if (a == 0) a else -0.0,
            .down => if (a < 0) -inf else if (a == 0) a else 0.0,
        };
    }
    const step = @abs(b);
    const q = a / step;
    const res = switch (strategy) {
        .down => @floor(q) * step,
        .up => @ceil(q) * step,
        .to_zero => @trunc(q) * step,
        .nearest => blk: {
            const lo = @floor(q) * step;
            const hi = lo + step;
            // CSS Values 4: ties round towards +infinity.
            const d_lo = a - lo;
            const d_hi = hi - a;
            break :blk if (d_lo < d_hi) lo else hi;
        },
    };
    return res;
}

fn evalModFloat(a: f64, b: f64) f64 {
    const nan = std.math.nan(f64);
    if (std.math.isNan(a) or std.math.isNan(b)) return nan;
    if (b == 0.0 or std.math.isInf(a)) return nan;
    if (std.math.isInf(b)) {
        if (std.math.signbit(a) == std.math.signbit(b)) return a;
        return nan;
    }
    return a - b * @floor(a / b);
}

fn evalRemFloat(a: f64, b: f64) f64 {
    const nan = std.math.nan(f64);
    if (std.math.isNan(a) or std.math.isNan(b)) return nan;
    if (b == 0.0 or std.math.isInf(a)) return nan;
    if (std.math.isInf(b)) return a;
    return a - b * @trunc(a / b);
}

fn evalSignFloat(x: f64) f64 {
    if (std.math.isNan(x)) return std.math.nan(f64);
    if (x == 0.0) return x;
    return if (x > 0.0) 1.0 else -1.0;
}

const TrigOp = enum { sin, cos, tan };

fn evalTrigRad(rad: f64, op: TrigOp) f64 {
    if (!std.math.isFinite(rad)) return std.math.nan(f64);
    return switch (op) {
        .sin => @sin(rad),
        .cos => @cos(rad),
        .tan => @tan(rad),
    };
}

fn evalSqrtFloat(x: f64) f64 {
    if (std.math.isNan(x) or x < 0.0) return std.math.nan(f64);
    return @sqrt(x);
}

fn evalLogFloat(x: f64, base_opt: ?f64) f64 {
    const nan = std.math.nan(f64);
    if (std.math.isNan(x) or x < 0.0) return nan;
    const lx = if (x == 0.0) -std.math.inf(f64) else if (std.math.isPositiveInf(x)) std.math.inf(f64) else @log(x);
    const b = base_opt orelse return lx;
    if (std.math.isNan(b) or b < 0.0) return nan;
    const lb = if (b == 0.0) -std.math.inf(f64) else if (std.math.isPositiveInf(b)) std.math.inf(f64) else @log(b);
    return safeDiv(lx, lb);
}

fn evalExpFloat(x: f64) f64 {
    if (std.math.isNan(x)) return std.math.nan(f64);
    if (std.math.isNegativeInf(x)) return 0.0;
    if (std.math.isPositiveInf(x)) return std.math.inf(f64);
    return @exp(x);
}

fn evalPowFloat(a: f64, b: f64) f64 {
    if (std.math.isNan(a) or std.math.isNan(b)) return std.math.nan(f64);
    return std.math.pow(f64, a, b);
}

fn evalHypotSlice(vals: []const f64) f64 {
    var has_nan = false;
    var max_abs: f64 = 0.0;
    for (vals) |v| {
        if (std.math.isInf(v)) return std.math.inf(f64);
        if (std.math.isNan(v)) {
            has_nan = true;
            continue;
        }
        const av = @abs(v);
        if (av > max_abs) max_abs = av;
    }
    if (has_nan) return std.math.nan(f64);
    if (max_abs == 0.0) return 0.0;
    var sum_sq: f64 = 0.0;
    for (vals) |v| {
        const s = v / max_abs;
        sum_sq += s * s;
    }
    return max_abs * @sqrt(sum_sq);
}

fn evalKindWithChannels(k: MathExpr.Kind, channels: []const f64, depth: u32) ?MathExpr.Kind {
    if (depth >= limits.MAX_CALC_DEPTH) return null;
    switch (k) {
        .number, .percentage, .length, .angle, .time, .frequency, .resolution => return k,
        .channel => |idx| {
            if (idx >= channels.len) return null;
            return .{ .number = channels[idx] };
        },
        .add => |bin| {
            const l = evalKindWithChannels(bin.left.kind, channels, depth + 1) orelse return null;
            const r = evalKindWithChannels(bin.right.kind, channels, depth + 1) orelse return null;
            return combineAddSub(l, r, .add);
        },
        .sub => |bin| {
            const l = evalKindWithChannels(bin.left.kind, channels, depth + 1) orelse return null;
            const r = evalKindWithChannels(bin.right.kind, channels, depth + 1) orelse return null;
            return combineAddSub(l, r, .sub);
        },
        .mul => |bin| {
            const l = evalKindWithChannels(bin.left.kind, channels, depth + 1) orelse return null;
            const r = evalKindWithChannels(bin.right.kind, channels, depth + 1) orelse return null;
            return combineMul(l, r);
        },
        .div => |bin| {
            const l = evalKindWithChannels(bin.left.kind, channels, depth + 1) orelse return null;
            const r = evalKindWithChannels(bin.right.kind, channels, depth + 1) orelse return null;
            return combineDiv(l, r);
        },
        .min => |items| return reduceMinMaxEval(items, .min, channels, depth + 1),
        .max => |items| return reduceMinMaxEval(items, .max, channels, depth + 1),
        .clamp => |cl| {
            const lo = evalKindWithChannels(cl.min.kind, channels, depth + 1) orelse return null;
            const v = evalKindWithChannels(cl.val.kind, channels, depth + 1) orelse return null;
            const hi = evalKindWithChannels(cl.max.kind, channels, depth + 1) orelse return null;
            return combineClamp(lo, v, hi);
        },
        .round => |r| {
            const a = evalKindWithChannels(r.a.kind, channels, depth + 1) orelse return null;
            const b: MathExpr.Kind = if (r.b) |be| (evalKindWithChannels(be.kind, channels, depth + 1) orelse return null) else .{ .number = 1.0 };
            return combineRound(r.strategy, a, b);
        },
        .mod_op => |bin| {
            const l = evalKindWithChannels(bin.left.kind, channels, depth + 1) orelse return null;
            const r = evalKindWithChannels(bin.right.kind, channels, depth + 1) orelse return null;
            return combineModRem(l, r, false);
        },
        .rem_op => |bin| {
            const l = evalKindWithChannels(bin.left.kind, channels, depth + 1) orelse return null;
            const r = evalKindWithChannels(bin.right.kind, channels, depth + 1) orelse return null;
            return combineModRem(l, r, true);
        },
        .abs_op => |x| return combineAbs(evalKindWithChannels(x.kind, channels, depth + 1) orelse return null),
        .sign_op => |x| return combineSign(evalKindWithChannels(x.kind, channels, depth + 1) orelse return null),
        .sin_op => |x| return combineTrig(evalKindWithChannels(x.kind, channels, depth + 1) orelse return null, .sin),
        .cos_op => |x| return combineTrig(evalKindWithChannels(x.kind, channels, depth + 1) orelse return null, .cos),
        .tan_op => |x| return combineTrig(evalKindWithChannels(x.kind, channels, depth + 1) orelse return null, .tan),
        .asin_op => |x| return combineInvTrig(evalKindWithChannels(x.kind, channels, depth + 1) orelse return null, .asin),
        .acos_op => |x| return combineInvTrig(evalKindWithChannels(x.kind, channels, depth + 1) orelse return null, .acos),
        .atan_op => |x| return combineInvTrig(evalKindWithChannels(x.kind, channels, depth + 1) orelse return null, .atan),
        .atan2_op => |bin| {
            const y = evalKindWithChannels(bin.left.kind, channels, depth + 1) orelse return null;
            const x = evalKindWithChannels(bin.right.kind, channels, depth + 1) orelse return null;
            return combineAtan2(y, x);
        },
        .pow_op => |bin| {
            const a = evalKindWithChannels(bin.left.kind, channels, depth + 1) orelse return null;
            const b = evalKindWithChannels(bin.right.kind, channels, depth + 1) orelse return null;
            if (a != .number or b != .number) return null;
            return .{ .number = evalPowFloat(a.number, b.number) };
        },
        .sqrt_op => |x| {
            const a = evalKindWithChannels(x.kind, channels, depth + 1) orelse return null;
            if (a != .number) return null;
            return .{ .number = evalSqrtFloat(a.number) };
        },
        .hypot_op => |items| return reduceHypotEval(items, channels, depth + 1),
        .log_op => |lg| {
            const a = evalKindWithChannels(lg.val.kind, channels, depth + 1) orelse return null;
            if (a != .number) return null;
            const b: ?f64 = if (lg.base) |be| blk: {
                const bk = evalKindWithChannels(be.kind, channels, depth + 1) orelse return null;
                if (bk != .number) return null;
                break :blk bk.number;
            } else null;
            return .{ .number = evalLogFloat(a.number, b) };
        },
        .exp_op => |x| {
            const a = evalKindWithChannels(x.kind, channels, depth + 1) orelse return null;
            if (a != .number) return null;
            return .{ .number = evalExpFloat(a.number) };
        },
    }
}

fn reduceMinMaxEval(items: []const MathExpr, op: MinMax, channels: []const f64, depth: u32) ?MathExpr.Kind {
    if (items.len == 0) return null;
    var acc = evalKindWithChannels(items[0].kind, channels, depth) orelse return null;
    for (items[1..]) |it| {
        const rhs = evalKindWithChannels(it.kind, channels, depth) orelse return null;
        acc = minMaxKind(acc, rhs, op) orelse return null;
    }
    return acc;
}

fn reduceHypotEval(items: []const MathExpr, channels: []const f64, depth: u32) ?MathExpr.Kind {
    if (items.len == 0) return null;
    var vals_buf: [16]f64 = undefined;
    const first = evalKindWithChannels(items[0].kind, channels, depth) orelse return null;
    const first_canon = canonicalValue(first) orelse return null;
    if (items.len <= vals_buf.len) {
        vals_buf[0] = first_canon.value;
        var unit_kind = first_canon.template;
        for (items[1..], 1..) |it, idx| {
            const cur = evalKindWithChannels(it.kind, channels, depth) orelse return null;
            const pair = sameCategoryPair(unit_kind, cur) orelse return null;
            vals_buf[0] = if (idx == 1) pair.a else vals_buf[0];
            // If first was non-px absolute and second caused conversion to px, normalize all prior
            if (idx == 1 and unit_kind == .length and pair.result_template == .length and
                unit_kind.length.unit != pair.result_template.length.unit)
            {
                vals_buf[0] = pair.a;
            }
            unit_kind = pair.result_template;
            vals_buf[idx] = pair.b;
        }
        return wrapTemplate(unit_kind, evalHypotSlice(vals_buf[0..items.len]));
    }
    // Fallback for >16 arguments (rare)
    var sum_sq: f64 = 0.0;
    var unit_kind = first_canon.template;
    var has_nan = std.math.isNan(first_canon.value);
    if (std.math.isInf(first_canon.value)) return wrapTemplate(unit_kind, std.math.inf(f64));
    sum_sq += first_canon.value * first_canon.value;
    for (items[1..]) |it| {
        const cur = evalKindWithChannels(it.kind, channels, depth) orelse return null;
        const pair = sameCategoryPair(unit_kind, cur) orelse return null;
        unit_kind = pair.result_template;
        if (std.math.isInf(pair.b)) return wrapTemplate(unit_kind, std.math.inf(f64));
        if (std.math.isNan(pair.b)) {
            has_nan = true;
            continue;
        }
        sum_sq += pair.b * pair.b;
    }
    return wrapTemplate(unit_kind, if (has_nan) std.math.nan(f64) else @sqrt(sum_sq));
}

fn simplify(expr: *MathExpr) void {
    switch (expr.kind) {
        .number, .percentage, .length, .angle, .time, .frequency, .resolution, .channel => {},
        .add => |bin| {
            simplify(bin.left);
            simplify(bin.right);
            if (combineAddSub(bin.left.kind, bin.right.kind, .add)) |k| expr.kind = k;
        },
        .sub => |bin| {
            simplify(bin.left);
            simplify(bin.right);
            if (combineAddSub(bin.left.kind, bin.right.kind, .sub)) |k| expr.kind = k;
        },
        .mul => |bin| {
            simplify(bin.left);
            simplify(bin.right);
            if (combineMul(bin.left.kind, bin.right.kind)) |k| expr.kind = k;
        },
        .div => |bin| {
            simplify(bin.left);
            simplify(bin.right);
            if (combineDiv(bin.left.kind, bin.right.kind)) |k| expr.kind = k;
        },
        .min => |items| {
            for (items) |*it| simplify(it);
            if (reduceMinMax(items, .min)) |k| expr.kind = k;
        },
        .max => |items| {
            for (items) |*it| simplify(it);
            if (reduceMinMax(items, .max)) |k| expr.kind = k;
        },
        .clamp => |cl| {
            simplify(cl.min);
            simplify(cl.val);
            simplify(cl.max);
            if (combineClamp(cl.min.kind, cl.val.kind, cl.max.kind)) |k| expr.kind = k;
        },
        .round => |r| {
            simplify(r.a);
            if (r.b) |b| simplify(b);
            const b_kind: MathExpr.Kind = if (r.b) |b| b.kind else .{ .number = 1.0 };
            if (combineRound(r.strategy, r.a.kind, b_kind)) |k| expr.kind = k;
        },
        .mod_op => |bin| {
            simplify(bin.left);
            simplify(bin.right);
            if (combineModRem(bin.left.kind, bin.right.kind, false)) |k| expr.kind = k;
        },
        .rem_op => |bin| {
            simplify(bin.left);
            simplify(bin.right);
            if (combineModRem(bin.left.kind, bin.right.kind, true)) |k| expr.kind = k;
        },
        .abs_op => |x| {
            simplify(x);
            if (combineAbs(x.kind)) |k| expr.kind = k;
        },
        .sign_op => |x| {
            simplify(x);
            if (combineSign(x.kind)) |k| expr.kind = k;
        },
        .sin_op => |x| {
            simplify(x);
            if (combineTrig(x.kind, .sin)) |k| expr.kind = k;
        },
        .cos_op => |x| {
            simplify(x);
            if (combineTrig(x.kind, .cos)) |k| expr.kind = k;
        },
        .tan_op => |x| {
            simplify(x);
            if (combineTrig(x.kind, .tan)) |k| expr.kind = k;
        },
        .asin_op => |x| {
            simplify(x);
            if (combineInvTrig(x.kind, .asin)) |k| expr.kind = k;
        },
        .acos_op => |x| {
            simplify(x);
            if (combineInvTrig(x.kind, .acos)) |k| expr.kind = k;
        },
        .atan_op => |x| {
            simplify(x);
            if (combineInvTrig(x.kind, .atan)) |k| expr.kind = k;
        },
        .atan2_op => |bin| {
            simplify(bin.left);
            simplify(bin.right);
            if (combineAtan2(bin.left.kind, bin.right.kind)) |k| expr.kind = k;
        },
        .pow_op => |bin| {
            simplify(bin.left);
            simplify(bin.right);
            if (bin.left.kind == .number and bin.right.kind == .number) {
                expr.kind = .{ .number = evalPowFloat(bin.left.kind.number, bin.right.kind.number) };
            }
        },
        .sqrt_op => |x| {
            simplify(x);
            if (x.kind == .number) expr.kind = .{ .number = evalSqrtFloat(x.kind.number) };
        },
        .hypot_op => |items| {
            for (items) |*it| simplify(it);
            if (reduceHypot(items)) |k| expr.kind = k;
        },
        .log_op => |lg| {
            simplify(lg.val);
            if (lg.base) |b| simplify(b);
            if (lg.val.kind == .number) {
                if (lg.base) |b| {
                    if (b.kind == .number) {
                        expr.kind = .{ .number = evalLogFloat(lg.val.kind.number, b.kind.number) };
                    }
                } else {
                    expr.kind = .{ .number = evalLogFloat(lg.val.kind.number, null) };
                }
            }
        },
        .exp_op => |x| {
            simplify(x);
            if (x.kind == .number) expr.kind = .{ .number = evalExpFloat(x.kind.number) };
        },
    }
}

const AddOp = enum { add, sub };

fn combineAddSub(a: MathExpr.Kind, b: MathExpr.Kind, op: AddOp) ?MathExpr.Kind {
    const sign: f64 = if (op == .add) 1 else -1;
    switch (a) {
        .number => |x| switch (b) {
            .number => |y| return .{ .number = x + sign * y },
            else => {},
        },
        .percentage => |x| switch (b) {
            .percentage => |y| return .{ .percentage = x + sign * y },
            else => {},
        },
        .length => |x| switch (b) {
            .length => |y| return addLength(x, y, sign),
            else => {},
        },
        .angle => |x| switch (b) {
            .angle => |y| return .{ .angle = .{ .value = x.unit.toDegrees(x.value) + sign * y.unit.toDegrees(y.value), .unit = .deg } },
            else => {},
        },
        .time => |x| switch (b) {
            .time => |y| return .{ .time = .{ .value = x.unit.toSeconds(x.value) + sign * y.unit.toSeconds(y.value), .unit = .s } },
            else => {},
        },
        .frequency => |x| switch (b) {
            .frequency => |y| return .{ .frequency = .{ .value = x.unit.toHertz(x.value) + sign * y.unit.toHertz(y.value), .unit = .hz } },
            else => {},
        },
        .resolution => |x| switch (b) {
            .resolution => |y| return .{ .resolution = .{ .value = x.unit.toDppx(x.value) + sign * y.unit.toDppx(y.value), .unit = .dppx } },
            else => {},
        },
        else => {},
    }
    return null;
}

fn addLength(x: Length, y: Length, sign: f64) ?MathExpr.Kind {
    if (x.unit == y.unit) {
        return .{ .length = .{ .value = x.value + sign * y.value, .unit = x.unit } };
    }
    const px = (x.toPx() orelse return null) + sign * (y.toPx() orelse return null);
    return .{ .length = .{ .value = px, .unit = .px } };
}

fn combineMul(a: MathExpr.Kind, b: MathExpr.Kind) ?MathExpr.Kind {
    const n_a = switch (a) {
        .number => |x| x,
        else => null,
    };
    const n_b = switch (b) {
        .number => |x| x,
        else => null,
    };
    if (n_a != null and n_b != null) return .{ .number = n_a.? * n_b.? };
    if (n_a) |n| return scaleKind(b, n);
    if (n_b) |n| return scaleKind(a, n);
    return null;
}

fn combineDiv(a: MathExpr.Kind, b: MathExpr.Kind) ?MathExpr.Kind {
    switch (b) {
        .number => |n| {
            return divKindByNumber(a, n);
        },
        else => {},
    }
    if (sameCategoryPair(a, b)) |pair| {
        return .{ .number = safeDiv(pair.a, pair.b) };
    }
    return null;
}

fn divKindByNumber(k: MathExpr.Kind, n: f64) ?MathExpr.Kind {
    return switch (k) {
        .number => |x| .{ .number = safeDiv(x, n) },
        .percentage => |x| .{ .percentage = safeDiv(x, n) },
        .length => |x| .{ .length = .{ .value = safeDiv(x.value, n), .unit = x.unit } },
        .angle => |x| .{ .angle = .{ .value = safeDiv(x.value, n), .unit = x.unit } },
        .time => |x| .{ .time = .{ .value = safeDiv(x.value, n), .unit = x.unit } },
        .frequency => |x| .{ .frequency = .{ .value = safeDiv(x.value, n), .unit = x.unit } },
        .resolution => |x| .{ .resolution = .{ .value = safeDiv(x.value, n), .unit = x.unit } },
        else => null,
    };
}

fn scaleKind(k: MathExpr.Kind, n: f64) ?MathExpr.Kind {
    return switch (k) {
        .number => |x| .{ .number = x * n },
        .percentage => |x| .{ .percentage = x * n },
        .length => |x| .{ .length = .{ .value = x.value * n, .unit = x.unit } },
        .angle => |x| .{ .angle = .{ .value = x.value * n, .unit = x.unit } },
        .time => |x| .{ .time = .{ .value = x.value * n, .unit = x.unit } },
        .frequency => |x| .{ .frequency = .{ .value = x.value * n, .unit = x.unit } },
        .resolution => |x| .{ .resolution = .{ .value = x.value * n, .unit = x.unit } },
        else => null,
    };
}

const CanonVal = struct {
    value: f64,
    template: MathExpr.Kind,
};

fn canonicalValue(k: MathExpr.Kind) ?CanonVal {
    return switch (k) {
        .number => |v| .{ .value = v, .template = k },
        .percentage => |v| .{ .value = v, .template = k },
        .length => |l| if (l.toPx()) |px|
            .{ .value = px, .template = .{ .length = .{ .value = 0, .unit = .px } } }
        else
            .{ .value = l.value, .template = .{ .length = .{ .value = 0, .unit = l.unit } } },
        .angle => |a| .{ .value = a.unit.toDegrees(a.value), .template = .{ .angle = .{ .value = 0, .unit = .deg } } },
        .time => |t| .{ .value = t.unit.toSeconds(t.value), .template = .{ .time = .{ .value = 0, .unit = .s } } },
        .frequency => |f| .{ .value = f.unit.toHertz(f.value), .template = .{ .frequency = .{ .value = 0, .unit = .hz } } },
        .resolution => |r| .{ .value = r.unit.toDppx(r.value), .template = .{ .resolution = .{ .value = 0, .unit = .dppx } } },
        else => null,
    };
}

fn wrapTemplate(template: MathExpr.Kind, v: f64) MathExpr.Kind {
    return switch (template) {
        .number => .{ .number = v },
        .percentage => .{ .percentage = v },
        .length => |l| .{ .length = .{ .value = v, .unit = l.unit } },
        .angle => |a| .{ .angle = .{ .value = v, .unit = a.unit } },
        .time => |t| .{ .time = .{ .value = v, .unit = t.unit } },
        .frequency => |f| .{ .frequency = .{ .value = v, .unit = f.unit } },
        .resolution => |r| .{ .resolution = .{ .value = v, .unit = r.unit } },
        else => .{ .number = v },
    };
}

const CategoryPair = struct {
    a: f64,
    b: f64,
    result_template: MathExpr.Kind,
};

fn sameCategoryPair(a: MathExpr.Kind, b: MathExpr.Kind) ?CategoryPair {
    switch (a) {
        .number => |x| switch (b) {
            .number => |y| return .{ .a = x, .b = y, .result_template = .{ .number = 0 } },
            else => {},
        },
        .percentage => |x| switch (b) {
            .percentage => |y| return .{ .a = x, .b = y, .result_template = .{ .percentage = 0 } },
            else => {},
        },
        .length => |x| switch (b) {
            .length => |y| {
                if (x.unit == y.unit) {
                    return .{ .a = x.value, .b = y.value, .result_template = .{ .length = .{ .value = 0, .unit = x.unit } } };
                }
                const px = x.toPx() orelse return null;
                const py = y.toPx() orelse return null;
                return .{ .a = px, .b = py, .result_template = .{ .length = .{ .value = 0, .unit = .px } } };
            },
            else => {},
        },
        .angle => |x| switch (b) {
            .angle => |y| return .{
                .a = x.unit.toDegrees(x.value),
                .b = y.unit.toDegrees(y.value),
                .result_template = .{ .angle = .{ .value = 0, .unit = .deg } },
            },
            else => {},
        },
        .time => |x| switch (b) {
            .time => |y| return .{
                .a = x.unit.toSeconds(x.value),
                .b = y.unit.toSeconds(y.value),
                .result_template = .{ .time = .{ .value = 0, .unit = .s } },
            },
            else => {},
        },
        .frequency => |x| switch (b) {
            .frequency => |y| return .{
                .a = x.unit.toHertz(x.value),
                .b = y.unit.toHertz(y.value),
                .result_template = .{ .frequency = .{ .value = 0, .unit = .hz } },
            },
            else => {},
        },
        .resolution => |x| switch (b) {
            .resolution => |y| return .{
                .a = x.unit.toDppx(x.value),
                .b = y.unit.toDppx(y.value),
                .result_template = .{ .resolution = .{ .value = 0, .unit = .dppx } },
            },
            else => {},
        },
        else => {},
    }
    return null;
}

const MinMax = enum { min, max };

fn reduceMinMax(items: []const MathExpr, op: MinMax) ?MathExpr.Kind {
    if (items.len == 0) return null;
    var acc = items[0].kind;
    for (items[1..]) |it| {
        acc = minMaxKind(acc, it.kind, op) orelse return null;
    }
    return acc;
}

fn minMaxKind(a: MathExpr.Kind, b: MathExpr.Kind, op: MinMax) ?MathExpr.Kind {
    const pair = sameCategoryPair(a, b) orelse return null;
    const v = if (std.math.isNan(pair.a) or std.math.isNan(pair.b))
        std.math.nan(f64)
    else if (op == .min)
        @min(pair.a, pair.b)
    else
        @max(pair.a, pair.b);
    return wrapTemplate(pair.result_template, v);
}

fn combineClamp(lo: MathExpr.Kind, val: MathExpr.Kind, hi: MathExpr.Kind) ?MathExpr.Kind {
    const p1 = sameCategoryPair(lo, val) orelse return null;
    const p2 = sameCategoryPair(val, hi) orelse return null;
    const p3 = sameCategoryPair(lo, hi) orelse return null;
    _ = p1;
    _ = p2;
    const v_min = p3.a;
    const v_max = p3.b;
    const p_val = sameCategoryPair(p3.result_template, val) orelse return null;
    const v_val = p_val.b;
    const clamped = if (std.math.isNan(v_min) or std.math.isNan(v_val) or std.math.isNan(v_max))
        std.math.nan(f64)
    else
        @max(v_min, @min(v_val, v_max));
    return wrapTemplate(p3.result_template, clamped);
}

fn combineRound(strategy: RoundStrategy, a: MathExpr.Kind, b: MathExpr.Kind) ?MathExpr.Kind {
    const pair = sameCategoryPair(a, b) orelse return null;
    return wrapTemplate(pair.result_template, evalRoundFloat(strategy, pair.a, pair.b));
}

fn combineModRem(a: MathExpr.Kind, b: MathExpr.Kind, is_rem: bool) ?MathExpr.Kind {
    const pair = sameCategoryPair(a, b) orelse return null;
    const v = if (is_rem) evalRemFloat(pair.a, pair.b) else evalModFloat(pair.a, pair.b);
    return wrapTemplate(pair.result_template, v);
}

fn combineAbs(a: MathExpr.Kind) ?MathExpr.Kind {
    return switch (a) {
        .number => |v| .{ .number = @abs(v) },
        .percentage => |v| .{ .percentage = @abs(v) },
        .length => |l| .{ .length = .{ .value = @abs(l.value), .unit = l.unit } },
        .angle => |x| .{ .angle = .{ .value = @abs(x.value), .unit = x.unit } },
        .time => |t| .{ .time = .{ .value = @abs(t.value), .unit = t.unit } },
        .frequency => |f| .{ .frequency = .{ .value = @abs(f.value), .unit = f.unit } },
        .resolution => |r| .{ .resolution = .{ .value = @abs(r.value), .unit = r.unit } },
        else => null,
    };
}

fn combineSign(a: MathExpr.Kind) ?MathExpr.Kind {
    const v: f64 = switch (a) {
        .number => |x| x,
        .percentage => |x| x,
        .length => |l| l.value,
        .angle => |x| x.value,
        .time => |t| t.value,
        .frequency => |f| f.value,
        .resolution => |r| r.value,
        else => return null,
    };
    return .{ .number = evalSignFloat(v) };
}

fn combineTrig(a: MathExpr.Kind, op: TrigOp) ?MathExpr.Kind {
    const rad: f64 = switch (a) {
        .number => |x| x,
        .angle => |ang| ang.unit.toRadians(ang.value),
        else => return null,
    };
    return .{ .number = evalTrigRad(rad, op) };
}

fn combineInvTrig(a: MathExpr.Kind, op: enum { asin, acos, atan }) ?MathExpr.Kind {
    if (a != .number) return null;
    const x = a.number;
    const rad: f64 = switch (op) {
        .asin => if (std.math.isNan(x) or x < -1.0 or x > 1.0) std.math.nan(f64) else std.math.asin(x),
        .acos => if (std.math.isNan(x) or x < -1.0 or x > 1.0) std.math.nan(f64) else std.math.acos(x),
        .atan => if (std.math.isNan(x)) std.math.nan(f64) else std.math.atan(x),
    };
    return .{ .angle = .{ .value = rad * 180.0 / std.math.pi, .unit = .deg } };
}

fn combineAtan2(y: MathExpr.Kind, x: MathExpr.Kind) ?MathExpr.Kind {
    const pair = sameCategoryPair(y, x) orelse return null;
    if (std.math.isNan(pair.a) or std.math.isNan(pair.b)) {
        return .{ .angle = .{ .value = std.math.nan(f64), .unit = .deg } };
    }
    const rad = std.math.atan2(pair.a, pair.b);
    return .{ .angle = .{ .value = rad * 180.0 / std.math.pi, .unit = .deg } };
}

fn reduceHypot(items: []const MathExpr) ?MathExpr.Kind {
    if (items.len == 0) return null;
    const first_c = canonicalValue(items[0].kind) orelse return null;
    var vals_buf: [16]f64 = undefined;
    if (items.len <= vals_buf.len) {
        var tmpl = first_c.template;
        vals_buf[0] = first_c.value;
        for (items[1..], 1..) |it, idx| {
            const pair = sameCategoryPair(tmpl, it.kind) orelse return null;
            if (idx == 1 and tmpl == .length and pair.result_template == .length and
                tmpl.length.unit != pair.result_template.length.unit)
            {
                vals_buf[0] = pair.a;
            }
            tmpl = pair.result_template;
            vals_buf[idx] = pair.b;
        }
        return wrapTemplate(tmpl, evalHypotSlice(vals_buf[0..items.len]));
    }
    return null;
}

/// Evaluate a MathExpr to pixels given a length-to-px callback (for cascade/property resolution).
pub fn evalToPx(
    expr: MathExpr,
    ctx: anytype,
    comptime lengthToPxFn: fn (@TypeOf(ctx), Length) ?f64,
    depth: u32,
) ?f64 {
    if (depth >= limits.MAX_CALC_DEPTH) return null;
    const k = evalKindWithLengths(expr.kind, ctx, lengthToPxFn, depth) orelse return null;
    return switch (k) {
        .length => |l| if (l.unit == .px) l.value else lengthToPxFn(ctx, l),
        else => null,
    };
}

fn evalKindWithLengths(
    k: MathExpr.Kind,
    ctx: anytype,
    comptime lengthToPxFn: fn (@TypeOf(ctx), Length) ?f64,
    depth: u32,
) ?MathExpr.Kind {
    if (depth >= limits.MAX_CALC_DEPTH) return null;
    switch (k) {
        .number, .angle, .time, .frequency, .resolution => return k,
        .percentage, .channel => return null,
        .length => |l| {
            const px = lengthToPxFn(ctx, l) orelse return null;
            return .{ .length = .{ .value = px, .unit = .px } };
        },
        .add => |bin| {
            const l = evalKindWithLengths(bin.left.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const r = evalKindWithLengths(bin.right.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            return combineAddSub(l, r, .add);
        },
        .sub => |bin| {
            const l = evalKindWithLengths(bin.left.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const r = evalKindWithLengths(bin.right.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            return combineAddSub(l, r, .sub);
        },
        .mul => |bin| {
            const l = evalKindWithLengths(bin.left.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const r = evalKindWithLengths(bin.right.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            return combineMul(l, r);
        },
        .div => |bin| {
            const l = evalKindWithLengths(bin.left.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const r = evalKindWithLengths(bin.right.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            return combineDiv(l, r);
        },
        .min, .max => |items| {
            if (items.len == 0) return null;
            const op: MinMax = if (k == .min) .min else .max;
            var acc = evalKindWithLengths(items[0].kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            for (items[1..]) |it| {
                const rhs = evalKindWithLengths(it.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
                acc = minMaxKind(acc, rhs, op) orelse return null;
            }
            return acc;
        },
        .clamp => |cl| {
            const lo = evalKindWithLengths(cl.min.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const v = evalKindWithLengths(cl.val.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const hi = evalKindWithLengths(cl.max.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            return combineClamp(lo, v, hi);
        },
        .round => |r| {
            const a = evalKindWithLengths(r.a.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const b: MathExpr.Kind = if (r.b) |be| (evalKindWithLengths(be.kind, ctx, lengthToPxFn, depth + 1) orelse return null) else .{ .number = 1.0 };
            return combineRound(r.strategy, a, b);
        },
        .mod_op => |bin| {
            const l = evalKindWithLengths(bin.left.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const r = evalKindWithLengths(bin.right.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            return combineModRem(l, r, false);
        },
        .rem_op => |bin| {
            const l = evalKindWithLengths(bin.left.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const r = evalKindWithLengths(bin.right.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            return combineModRem(l, r, true);
        },
        .abs_op => |x| return combineAbs(evalKindWithLengths(x.kind, ctx, lengthToPxFn, depth + 1) orelse return null),
        .sign_op => |x| return combineSign(evalKindWithLengths(x.kind, ctx, lengthToPxFn, depth + 1) orelse return null),
        .sin_op => |x| return combineTrig(evalKindWithLengths(x.kind, ctx, lengthToPxFn, depth + 1) orelse return null, .sin),
        .cos_op => |x| return combineTrig(evalKindWithLengths(x.kind, ctx, lengthToPxFn, depth + 1) orelse return null, .cos),
        .tan_op => |x| return combineTrig(evalKindWithLengths(x.kind, ctx, lengthToPxFn, depth + 1) orelse return null, .tan),
        .asin_op => |x| return combineInvTrig(evalKindWithLengths(x.kind, ctx, lengthToPxFn, depth + 1) orelse return null, .asin),
        .acos_op => |x| return combineInvTrig(evalKindWithLengths(x.kind, ctx, lengthToPxFn, depth + 1) orelse return null, .acos),
        .atan_op => |x| return combineInvTrig(evalKindWithLengths(x.kind, ctx, lengthToPxFn, depth + 1) orelse return null, .atan),
        .atan2_op => |bin| {
            const y = evalKindWithLengths(bin.left.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const x = evalKindWithLengths(bin.right.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            return combineAtan2(y, x);
        },
        .pow_op => |bin| {
            const a = evalKindWithLengths(bin.left.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const b = evalKindWithLengths(bin.right.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            if (a != .number or b != .number) return null;
            return .{ .number = evalPowFloat(a.number, b.number) };
        },
        .sqrt_op => |x| {
            const a = evalKindWithLengths(x.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            if (a != .number) return null;
            return .{ .number = evalSqrtFloat(a.number) };
        },
        .hypot_op => |items| {
            if (items.len == 0 or items.len > 16) return null;
            var vals_buf: [16]f64 = undefined;
            const first = evalKindWithLengths(items[0].kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            const fc = canonicalValue(first) orelse return null;
            var tmpl = fc.template;
            vals_buf[0] = fc.value;
            for (items[1..], 1..) |it, idx| {
                const cur = evalKindWithLengths(it.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
                const pair = sameCategoryPair(tmpl, cur) orelse return null;
                tmpl = pair.result_template;
                vals_buf[idx] = pair.b;
            }
            return wrapTemplate(tmpl, evalHypotSlice(vals_buf[0..items.len]));
        },
        .log_op => |lg| {
            const a = evalKindWithLengths(lg.val.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            if (a != .number) return null;
            const b: ?f64 = if (lg.base) |be| blk: {
                const bk = evalKindWithLengths(be.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
                if (bk != .number) return null;
                break :blk bk.number;
            } else null;
            return .{ .number = evalLogFloat(a.number, b) };
        },
        .exp_op => |x| {
            const a = evalKindWithLengths(x.kind, ctx, lengthToPxFn, depth + 1) orelse return null;
            if (a != .number) return null;
            return .{ .number = evalExpFloat(a.number) };
        },
    }
}

pub fn parse(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseCalcError!?MathExpr {
    return parseWithChannels(allocator, source, cvs, &.{});
}

pub fn parseWithChannels(
    allocator: Allocator,
    source: []const u8,
    cvs: []const ComponentValue,
    channels: []const ChannelSpec,
) ParseCalcError!?MathExpr {
    var c = Cursor{ .source = source, .values = cvs };
    c.skipWs();
    const v = c.peek() orelse return null;
    var p = CalcParser{ .allocator = allocator, .cur = c, .channels = channels };
    const root = switch (v) {
        .function => |f| blk: {
            _ = p.cur.next();
            const name = values.functionName(source, f.name_token);
            break :blk try p.parseCall(name, f.value);
        },
        else => try p.parseSum(),
    } orelse return null;
    if (p.failed) return null;
    p.cur.skipWs();
    if (p.cur.peek() != null) return null;
    if (checkDim(root.*, 0) == .invalid) return null;
    simplify(root);
    return root.*;
}

pub fn parseFromSource(allocator: Allocator, css: []const u8) (ParseCalcError || parser.ParseError)!?MathExpr {
    const sv = try values.parseSource(allocator, css);
    return parse(allocator, sv.source, sv.values);
}

test "calc simplification compatible units" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const e1 = (try parseFromSource(a, "calc(10px + 20px)")).?;
    try std.testing.expectEqual(@as(f64, 30), e1.asLength().?.value);
    try std.testing.expectEqual(LengthUnit.px, e1.asLength().?.unit);

    const e2 = (try parseFromSource(a, "calc(1in + 4px)")).?;
    try std.testing.expectApproxEqAbs(@as(f64, 100), e2.asLength().?.value, 1e-9);

    const e3 = (try parseFromSource(a, "calc(10px * 2)")).?;
    try std.testing.expectEqual(@as(f64, 20), e3.asLength().?.value);

    const e4 = (try parseFromSource(a, "calc((5px + 5px) * 3)")).?;
    try std.testing.expectEqual(@as(f64, 30), e4.asLength().?.value);
}

test "calc nested and min max clamp" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const e1 = (try parseFromSource(a, "calc(calc(10px) + 5px)")).?;
    try std.testing.expectEqual(@as(f64, 15), e1.asLength().?.value);

    const e2 = (try parseFromSource(a, "min(10px, 20px, 5px)")).?;
    try std.testing.expectEqual(@as(f64, 5), e2.asLength().?.value);

    const e3 = (try parseFromSource(a, "max(10px, 2px)")).?;
    try std.testing.expectEqual(@as(f64, 10), e3.asLength().?.value);

    const e4 = (try parseFromSource(a, "clamp(10px, 50px, 20px)")).?;
    try std.testing.expectEqual(@as(f64, 20), e4.asLength().?.value);
}

test "calc mixed units preserved" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const e = (try parseFromSource(a, "calc(100% - 20px)")).?;
    try std.testing.expect(e.kind == .sub);
    try std.testing.expect(e.asLength() == null);
}

test "calc requires spaces around plus and minus" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expect(try parseFromSource(a, "calc(10px+20px)") == null);
    try std.testing.expect(try parseFromSource(a, "calc(10px-20px)") == null);
    try std.testing.expect(try parseFromSource(a, "calc(10px -20px)") == null);
    try std.testing.expect((try parseFromSource(a, "calc(10px - 20px)")).?.asLength().?.value == -10);
}

test "malformed calc" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expect(try parseFromSource(a, "calc()") == null);
    try std.testing.expect(try parseFromSource(a, "calc(10px + )") == null);
    try std.testing.expect(try parseFromSource(a, "calc(10px 20px)") == null);
}

test "values 4 round mod rem abs sign" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // round() 4 strategies (ties to +infinity for nearest)
    try std.testing.expectEqual(@as(f64, 3), (try parseFromSource(a, "round(2.5)")).?.asNumber().?);
    try std.testing.expectEqual(@as(f64, -2), (try parseFromSource(a, "round(nearest, -2.5, 1)")).?.asNumber().?);
    try std.testing.expectEqual(@as(f64, 15), (try parseFromSource(a, "round(up, 11px, 5px)")).?.asLength().?.value);
    try std.testing.expectEqual(@as(f64, 10), (try parseFromSource(a, "round(down, 14px, 5px)")).?.asLength().?.value);
    try std.testing.expectEqual(@as(f64, -10), (try parseFromSource(a, "round(to-zero, -14px, 5px)")).?.asLength().?.value);
    try std.testing.expectEqual(@as(f64, -15), (try parseFromSource(a, "round(down, -14px, 5px)")).?.asLength().?.value);
    // round with dimension and missing B is invalid
    try std.testing.expect(try parseFromSource(a, "round(14px)") == null);

    // mod() takes sign of divisor B; rem() takes sign of dividend A
    try std.testing.expectApproxEqAbs(@as(f64, 3), (try parseFromSource(a, "mod(18, 5)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 2), (try parseFromSource(a, "mod(-18, 5)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, -2), (try parseFromSource(a, "mod(18, -5)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, -3), (try parseFromSource(a, "mod(-18, -5)")).?.asNumber().?, 1e-9);

    try std.testing.expectApproxEqAbs(@as(f64, 3), (try parseFromSource(a, "rem(18, 5)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, -3), (try parseFromSource(a, "rem(-18, 5)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 3), (try parseFromSource(a, "rem(18, -5)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, -3), (try parseFromSource(a, "rem(-18, -5)")).?.asNumber().?, 1e-9);

    // abs() and sign()
    try std.testing.expectEqual(@as(f64, 12), (try parseFromSource(a, "abs(-12px)")).?.asLength().?.value);
    try std.testing.expectEqual(@as(f64, -1), (try parseFromSource(a, "sign(-10px)")).?.asNumber().?);
    try std.testing.expectEqual(@as(f64, 0), (try parseFromSource(a, "sign(0)")).?.asNumber().?);
    try std.testing.expectEqual(@as(f64, 1), (try parseFromSource(a, "sign(42)")).?.asNumber().?);
}

test "values 4 trig exp constants and nan infinity safety" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Trig + constants
    try std.testing.expectApproxEqAbs(@as(f64, 1), (try parseFromSource(a, "sin(90deg)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, -1), (try parseFromSource(a, "cos(pi)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 1), (try parseFromSource(a, "tan(45deg)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 90), (try parseFromSource(a, "asin(1)")).?.asAngle().?.value, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0), (try parseFromSource(a, "acos(1)")).?.asAngle().?.value, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 45), (try parseFromSource(a, "atan(1)")).?.asAngle().?.value, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 45), (try parseFromSource(a, "atan2(10px, 10px)")).?.asAngle().?.value, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 45), (try parseFromSource(a, "atan2(1in, 96px)")).?.asAngle().?.value, 1e-9);
    // Incompatible dimensions rejected cleanly
    try std.testing.expect(try parseFromSource(a, "atan2(10px, 5)") == null);
    try std.testing.expect(try parseFromSource(a, "hypot(3px, 4deg)") == null);
    try std.testing.expect(try parseFromSource(a, "calc(10px + 45deg)") == null);

    // Exponential
    try std.testing.expectApproxEqAbs(@as(f64, 8), (try parseFromSource(a, "pow(2, 3)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 4), (try parseFromSource(a, "sqrt(16)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 5), (try parseFromSource(a, "hypot(3px, 4px)")).?.asLength().?.value, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 3), (try parseFromSource(a, "log(8, 2)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 1), (try parseFromSource(a, "log(e)")).?.asNumber().?, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, std.math.e), (try parseFromSource(a, "exp(1)")).?.asNumber().?, 1e-9);

    // NaN / infinity / div-by-zero safety (no panics/UB)
    try std.testing.expect(std.math.isNan((try parseFromSource(a, "calc(NaN + 1)")).?.asNumber().?));
    try std.testing.expect(std.math.isPositiveInf((try parseFromSource(a, "calc(infinity)")).?.asNumber().?));
    try std.testing.expect(std.math.isNegativeInf((try parseFromSource(a, "calc(-INFINITY)")).?.asNumber().?));
    try std.testing.expect(std.math.isPositiveInf((try parseFromSource(a, "calc(1 / 0)")).?.asNumber().?));
    try std.testing.expect(std.math.isNan((try parseFromSource(a, "calc(0 / 0)")).?.asNumber().?));
    try std.testing.expect(std.math.isNan((try parseFromSource(a, "mod(10, 0)")).?.asNumber().?));
    try std.testing.expect(std.math.isNan((try parseFromSource(a, "rem(10, 0)")).?.asNumber().?));
    try std.testing.expect(std.math.isNan((try parseFromSource(a, "sqrt(-1)")).?.asNumber().?));
    try std.testing.expect(std.math.isNan((try parseFromSource(a, "asin(2)")).?.asAngle().?.value));
}
