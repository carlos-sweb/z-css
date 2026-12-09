//! CSS Values and Units Level 4 — typed primitives.
const std = @import("std");
const Allocator = std.mem.Allocator;
const tok = @import("tokenizer.zig");
const parser = @import("parser.zig");

pub const ComponentValue = parser.ComponentValue;
pub const Token = tok.Token;
pub const Kind = tok.Kind;
pub const ParseError = parser.ParseError;

pub const LengthUnit = enum {
    px,
    cm,
    mm,
    q,
    inch,
    pc,
    pt,
    em,
    rem,
    ex,
    ch,
    lh,
    rlh,
    vw,
    vh,
    vi,
    vb,
    vmin,
    vmax,
    svw,
    svh,
    svi,
    svb,
    svmin,
    svmax,
    lvw,
    lvh,
    lvi,
    lvb,
    lvmin,
    lvmax,
    dvw,
    dvh,
    dvi,
    dvb,
    dvmin,
    dvmax,
    cqw,
    cqh,
    cqi,
    cqb,
    cqmin,
    cqmax,

    pub fn isAbsolute(self: LengthUnit) bool {
        return switch (self) {
            .px, .cm, .mm, .q, .inch, .pc, .pt => true,
            else => false,
        };
    }

    pub fn name(self: LengthUnit) []const u8 {
        return switch (self) {
            .px => "px",
            .cm => "cm",
            .mm => "mm",
            .q => "Q",
            .inch => "in",
            .pc => "pc",
            .pt => "pt",
            .em => "em",
            .rem => "rem",
            .ex => "ex",
            .ch => "ch",
            .lh => "lh",
            .rlh => "rlh",
            .vw => "vw",
            .vh => "vh",
            .vi => "vi",
            .vb => "vb",
            .vmin => "vmin",
            .vmax => "vmax",
            .svw => "svw",
            .svh => "svh",
            .svi => "svi",
            .svb => "svb",
            .svmin => "svmin",
            .svmax => "svmax",
            .lvw => "lvw",
            .lvh => "lvh",
            .lvi => "lvi",
            .lvb => "lvb",
            .lvmin => "lvmin",
            .lvmax => "lvmax",
            .dvw => "dvw",
            .dvh => "dvh",
            .dvi => "dvi",
            .dvb => "dvb",
            .dvmin => "dvmin",
            .dvmax => "dvmax",
            .cqw => "cqw",
            .cqh => "cqh",
            .cqi => "cqi",
            .cqb => "cqb",
            .cqmin => "cqmin",
            .cqmax => "cqmax",
        };
    }
};

pub const AngleUnit = enum {
    deg,
    grad,
    rad,
    turn,

    pub fn toDegrees(self: AngleUnit, value: f64) f64 {
        return switch (self) {
            .deg => value,
            .grad => value * 0.9,
            .rad => value * 180.0 / std.math.pi,
            .turn => value * 360.0,
        };
    }

    pub fn toRadians(self: AngleUnit, value: f64) f64 {
        return switch (self) {
            .deg => value * std.math.pi / 180.0,
            .grad => value * std.math.pi / 200.0,
            .rad => value,
            .turn => value * 2.0 * std.math.pi,
        };
    }

    pub fn name(self: AngleUnit) []const u8 {
        return switch (self) {
            .deg => "deg",
            .grad => "grad",
            .rad => "rad",
            .turn => "turn",
        };
    }
};

pub const TimeUnit = enum {
    s,
    ms,

    pub fn toSeconds(self: TimeUnit, value: f64) f64 {
        return switch (self) {
            .s => value,
            .ms => value / 1000.0,
        };
    }

    pub fn name(self: TimeUnit) []const u8 {
        return switch (self) {
            .s => "s",
            .ms => "ms",
        };
    }
};

pub const FrequencyUnit = enum {
    hz,
    khz,

    pub fn toHertz(self: FrequencyUnit, value: f64) f64 {
        return switch (self) {
            .hz => value,
            .khz => value * 1000.0,
        };
    }

    pub fn name(self: FrequencyUnit) []const u8 {
        return switch (self) {
            .hz => "Hz",
            .khz => "kHz",
        };
    }
};

pub const ResolutionUnit = enum {
    dpi,
    dpcm,
    dppx,
    x,

    pub fn toDppx(self: ResolutionUnit, value: f64) f64 {
        return switch (self) {
            .dppx, .x => value,
            .dpi => value / 96.0,
            .dpcm => value / (96.0 / 2.54),
        };
    }

    pub fn name(self: ResolutionUnit) []const u8 {
        return switch (self) {
            .dpi => "dpi",
            .dpcm => "dpcm",
            .dppx => "dppx",
            .x => "x",
        };
    }
};

pub const Length = struct {
    value: f64,
    unit: LengthUnit,

    pub fn toPx(self: Length) ?f64 {
        return absLengthToPx(self.value, self.unit);
    }
};

pub const Angle = struct {
    value: f64,
    unit: AngleUnit,
};

pub const Time = struct {
    value: f64,
    unit: TimeUnit,
};

pub const Frequency = struct {
    value: f64,
    unit: FrequencyUnit,
};

pub const Resolution = struct {
    value: f64,
    unit: ResolutionUnit,
};

pub const LengthPercentage = union(enum) {
    length: Length,
    percentage: f64,
};

pub const Ratio = struct {
    numerator: f64,
    denominator: f64,
};

pub const Url = struct {
    value: []const u8,
};

pub const CustomIdent = struct {
    value: []const u8,
};

pub const CssWideKeyword = enum {
    initial,
    inherit,
    unset,
    revert,
    revert_layer,

    pub fn name(self: CssWideKeyword) []const u8 {
        return switch (self) {
            .initial => "initial",
            .inherit => "inherit",
            .unset => "unset",
            .revert => "revert",
            .revert_layer => "revert-layer",
        };
    }
};

const LengthMap = std.StaticStringMapWithEql(LengthUnit, std.static_string_map.eqlAsciiIgnoreCase);
const AngleMap = std.StaticStringMapWithEql(AngleUnit, std.static_string_map.eqlAsciiIgnoreCase);
const TimeMap = std.StaticStringMapWithEql(TimeUnit, std.static_string_map.eqlAsciiIgnoreCase);
const FreqMap = std.StaticStringMapWithEql(FrequencyUnit, std.static_string_map.eqlAsciiIgnoreCase);
const ResoMap = std.StaticStringMapWithEql(ResolutionUnit, std.static_string_map.eqlAsciiIgnoreCase);

const length_units = LengthMap.initComptime(.{
    .{ "px", .px },
    .{ "cm", .cm },
    .{ "mm", .mm },
    .{ "q", .q },
    .{ "in", .inch },
    .{ "pc", .pc },
    .{ "pt", .pt },
    .{ "em", .em },
    .{ "rem", .rem },
    .{ "ex", .ex },
    .{ "ch", .ch },
    .{ "lh", .lh },
    .{ "rlh", .rlh },
    .{ "vw", .vw },
    .{ "vh", .vh },
    .{ "vi", .vi },
    .{ "vb", .vb },
    .{ "vmin", .vmin },
    .{ "vmax", .vmax },
    .{ "svw", .svw },
    .{ "svh", .svh },
    .{ "svi", .svi },
    .{ "svb", .svb },
    .{ "svmin", .svmin },
    .{ "svmax", .svmax },
    .{ "lvw", .lvw },
    .{ "lvh", .lvh },
    .{ "lvi", .lvi },
    .{ "lvb", .lvb },
    .{ "lvmin", .lvmin },
    .{ "lvmax", .lvmax },
    .{ "dvw", .dvw },
    .{ "dvh", .dvh },
    .{ "dvi", .dvi },
    .{ "dvb", .dvb },
    .{ "dvmin", .dvmin },
    .{ "dvmax", .dvmax },
    .{ "cqw", .cqw },
    .{ "cqh", .cqh },
    .{ "cqi", .cqi },
    .{ "cqb", .cqb },
    .{ "cqmin", .cqmin },
    .{ "cqmax", .cqmax },
});

const angle_units = AngleMap.initComptime(.{
    .{ "deg", .deg },
    .{ "grad", .grad },
    .{ "rad", .rad },
    .{ "turn", .turn },
});

const time_units = TimeMap.initComptime(.{
    .{ "s", .s },
    .{ "ms", .ms },
});

const freq_units = FreqMap.initComptime(.{
    .{ "hz", .hz },
    .{ "khz", .khz },
});

const reso_units = ResoMap.initComptime(.{
    .{ "dpi", .dpi },
    .{ "dpcm", .dpcm },
    .{ "dppx", .dppx },
    .{ "x", .x },
});

pub fn parseLengthUnit(name: []const u8) ?LengthUnit {
    if (name.len == 2) {
        const a = name[0] | 32;
        const b = name[1] | 32;
        if (a == 'p' and b == 'x') return .px;
        if (a == 'e' and b == 'm') return .em;
        if (a == 'v' and b == 'w') return .vw;
        if (a == 'v' and b == 'h') return .vh;
        if (a == 'c' and b == 'h') return .ch;
        if (a == 'p' and b == 't') return .pt;
        if (a == 'c' and b == 'm') return .cm;
        if (a == 'm' and b == 'm') return .mm;
        if (a == 'i' and b == 'n') return .inch;
        if (a == 'p' and b == 'c') return .pc;
        if (a == 'e' and b == 'x') return .ex;
        if (a == 'l' and b == 'h') return .lh;
        if (a == 'v' and b == 'i') return .vi;
        if (a == 'v' and b == 'b') return .vb;
        return null;
    }
    if (name.len == 3) {
        if ((name[0] | 32) == 'r' and (name[1] | 32) == 'e' and (name[2] | 32) == 'm') return .rem;
    }
    return length_units.get(name);
}

pub fn parseAngleUnit(name: []const u8) ?AngleUnit {
    return angle_units.get(name);
}

pub fn parseTimeUnit(name: []const u8) ?TimeUnit {
    return time_units.get(name);
}

pub fn parseFrequencyUnit(name: []const u8) ?FrequencyUnit {
    return freq_units.get(name);
}

pub fn parseResolutionUnit(name: []const u8) ?ResolutionUnit {
    return reso_units.get(name);
}

/// Absolute CSS px reference: 1in = 96px.
pub fn absLengthToPx(value: f64, unit: LengthUnit) ?f64 {
    return switch (unit) {
        .px => value,
        .inch => value * 96.0,
        .cm => value * 96.0 / 2.54,
        .mm => value * 96.0 / 25.4,
        .q => value * 96.0 / 101.6,
        .pt => value * 96.0 / 72.0,
        .pc => value * 16.0,
        else => null,
    };
}

pub const NumericSplit = struct {
    value: f64,
    unit: []const u8,
};

const pow10_table = [_]f64{
    1e0,  1e1,  1e2,  1e3,  1e4,  1e5,  1e6,  1e7,
    1e8,  1e9,  1e10, 1e11, 1e12, 1e13, 1e14, 1e15,
};

pub fn splitNumeric(lexeme: []const u8) ?NumericSplit {
    if (lexeme.len == 0) return null;
    var i: usize = 0;
    var neg = false;
    if (lexeme[0] == '-') {
        neg = true;
        i = 1;
    } else if (lexeme[0] == '+') {
        i = 1;
    }
    const start = i;
    var mantissa: u64 = 0;
    var sig_digits: u8 = 0;
    var frac_digits: u8 = 0;
    var saw_digit = false;
    var exact = true;

    while (i < lexeme.len) {
        const c = lexeme[i];
        if (c < '0' or c > '9') break;
        saw_digit = true;
        const d: u64 = c - '0';
        if (sig_digits < 15) {
            mantissa = mantissa * 10 + d;
            if (mantissa != 0) sig_digits += 1;
        } else {
            exact = false;
        }
        i += 1;
    }
    if (i < lexeme.len and lexeme[i] == '.') {
        i += 1;
        while (i < lexeme.len) {
            const c = lexeme[i];
            if (c < '0' or c > '9') break;
            saw_digit = true;
            const d: u64 = c - '0';
            if (sig_digits < 15 and frac_digits < 15) {
                mantissa = mantissa * 10 + d;
                if (mantissa != 0) sig_digits += 1;
                frac_digits += 1;
            } else {
                exact = false;
            }
            i += 1;
        }
    }
    if (i < lexeme.len and (lexeme[i] == 'e' or lexeme[i] == 'E')) {
        var j = i + 1;
        if (j < lexeme.len and (lexeme[j] == '+' or lexeme[j] == '-')) j += 1;
        if (j < lexeme.len and lexeme[j] >= '0' and lexeme[j] <= '9') {
            exact = false;
            i = j;
            while (i < lexeme.len and lexeme[i] >= '0' and lexeme[i] <= '9') i += 1;
        }
    }
    if (!saw_digit or i == start) return null;
    if (exact) {
        var v: f64 = @floatFromInt(mantissa);
        if (frac_digits > 0) v /= pow10_table[frac_digits];
        if (neg) v = -v;
        return .{ .value = v, .unit = lexeme[i..] };
    }
    const value = std.fmt.parseFloat(f64, lexeme[0..i]) catch return null;
    return .{ .value = value, .unit = lexeme[i..] };
}

pub fn tokenNumber(source: []const u8, t: Token) ?f64 {
    return switch (t.kind) {
        .number, .percentage, .dimension => {
            const split = splitNumeric(t.lexeme(source)) orelse return null;
            return split.value;
        },
        else => null,
    };
}

pub const SourceValues = struct {
    source: []const u8,
    values: []ComponentValue,
};

pub fn parseSource(allocator: Allocator, css: []const u8) ParseError!SourceValues {
    if (css.len > std.math.maxInt(u32)) return error.SourceTooLong;
    const pre = try tok.preprocess(allocator, css);
    const tokens = try tok.tokenizeAll(allocator, pre);
    const values = try parser.parseComponentValueList(allocator, pre, tokens);
    return .{ .source = pre, .values = values };
}

pub const Cursor = struct {
    source: []const u8,
    values: []const ComponentValue,
    i: usize = 0,

    pub fn peek(self: Cursor) ?ComponentValue {
        if (self.i >= self.values.len) return null;
        return self.values[self.i];
    }

    pub fn next(self: *Cursor) ?ComponentValue {
        const v = self.peek() orelse return null;
        self.i += 1;
        return v;
    }

    pub fn consumeWs(self: *Cursor) bool {
        var any = false;
        while (self.peek()) |v| {
            switch (v) {
                .token => |t| if (t.kind == .whitespace) {
                    self.i += 1;
                    any = true;
                    continue;
                },
                else => {},
            }
            break;
        }
        return any;
    }

    pub fn skipWs(self: *Cursor) void {
        _ = self.consumeWs();
    }

    pub fn atEnd(self: *Cursor) bool {
        self.skipWs();
        return self.peek() == null;
    }

    pub fn peekToken(self: Cursor) ?Token {
        return switch (self.peek() orelse return null) {
            .token => |t| t,
            else => null,
        };
    }
};

pub fn functionName(source: []const u8, name_token: Token) []const u8 {
    const s = name_token.lexeme(source);
    if (s.len > 0 and s[s.len - 1] == '(') return s[0 .. s.len - 1];
    return s;
}

pub fn unwrapString(raw: []const u8) []const u8 {
    if (raw.len >= 2 and (raw[0] == '"' or raw[0] == '\'') and raw[raw.len - 1] == raw[0]) {
        return raw[1 .. raw.len - 1];
    }
    return raw;
}

fn onlyValue(source: []const u8, values: []const ComponentValue) ?Token {
    _ = source;
    var a: usize = 0;
    var b = values.len;
    while (a < b and values[a] == .token and values[a].token.kind == .whitespace) a += 1;
    while (b > a and values[b - 1] == .token and values[b - 1].token.kind == .whitespace) b -= 1;
    if (b - a != 1) return null;
    return switch (values[a]) {
        .token => |t| t,
        else => null,
    };
}

pub fn parseNumber(source: []const u8, values: []const ComponentValue) ?f64 {
    const t = onlyValue(source, values) orelse return null;
    if (t.kind != .number) return null;
    return tokenNumber(source, t);
}

pub fn parsePercentage(source: []const u8, values: []const ComponentValue) ?f64 {
    const t = onlyValue(source, values) orelse return null;
    if (t.kind != .percentage) return null;
    return tokenNumber(source, t);
}

pub fn parseLength(source: []const u8, values: []const ComponentValue) ?Length {
    const t = onlyValue(source, values) orelse return null;
    if (t.kind == .number) {
        const n = tokenNumber(source, t) orelse return null;
        if (n == 0) return .{ .value = 0, .unit = .px };
        return null;
    }
    if (t.kind != .dimension) return null;
    const split = splitNumeric(t.lexeme(source)) orelse return null;
    const unit = parseLengthUnit(split.unit) orelse return null;
    return .{ .value = split.value, .unit = unit };
}

pub fn parseAngle(source: []const u8, values: []const ComponentValue) ?Angle {
    const t = onlyValue(source, values) orelse return null;
    if (t.kind == .number) {
        const n = tokenNumber(source, t) orelse return null;
        if (n == 0) return .{ .value = 0, .unit = .deg };
        return null;
    }
    if (t.kind != .dimension) return null;
    const split = splitNumeric(t.lexeme(source)) orelse return null;
    const unit = parseAngleUnit(split.unit) orelse return null;
    return .{ .value = split.value, .unit = unit };
}

pub fn parseTime(source: []const u8, values: []const ComponentValue) ?Time {
    const t = onlyValue(source, values) orelse return null;
    if (t.kind != .dimension) return null;
    const split = splitNumeric(t.lexeme(source)) orelse return null;
    const unit = parseTimeUnit(split.unit) orelse return null;
    return .{ .value = split.value, .unit = unit };
}

pub fn parseFrequency(source: []const u8, values: []const ComponentValue) ?Frequency {
    const t = onlyValue(source, values) orelse return null;
    if (t.kind != .dimension) return null;
    const split = splitNumeric(t.lexeme(source)) orelse return null;
    const unit = parseFrequencyUnit(split.unit) orelse return null;
    return .{ .value = split.value, .unit = unit };
}

pub fn parseResolution(source: []const u8, values: []const ComponentValue) ?Resolution {
    const t = onlyValue(source, values) orelse return null;
    if (t.kind != .dimension) return null;
    const split = splitNumeric(t.lexeme(source)) orelse return null;
    const unit = parseResolutionUnit(split.unit) orelse return null;
    return .{ .value = split.value, .unit = unit };
}

pub fn parseLengthPercentage(source: []const u8, values: []const ComponentValue) ?LengthPercentage {
    const t = onlyValue(source, values) orelse return null;
    return switch (t.kind) {
        .dimension => {
            const split = splitNumeric(t.lexeme(source)) orelse return null;
            const unit = parseLengthUnit(split.unit) orelse return null;
            return .{ .length = .{ .value = split.value, .unit = unit } };
        },
        .percentage => {
            const p = tokenNumber(source, t) orelse return null;
            return .{ .percentage = p };
        },
        .number => {
            const n = tokenNumber(source, t) orelse return null;
            if (n == 0) return .{ .length = .{ .value = 0, .unit = .px } };
            return null;
        },
        else => null,
    };
}

pub fn parseRatio(source: []const u8, values: []const ComponentValue) ?Ratio {
    var c = Cursor{ .source = source, .values = values };
    c.skipWs();
    const n1 = c.peekToken() orelse return null;
    if (n1.kind != .number) return null;
    const a = tokenNumber(source, n1) orelse return null;
    _ = c.next();
    c.skipWs();
    const slash = c.peekToken() orelse return null;
    if (!(slash.kind == .delim and slash.delim == '/')) return null;
    _ = c.next();
    c.skipWs();
    const n2 = c.peekToken() orelse return null;
    if (n2.kind != .number) return null;
    const b = tokenNumber(source, n2) orelse return null;
    if (b == 0) return null;
    _ = c.next();
    if (!c.atEnd()) return null;
    return .{ .numerator = a, .denominator = b };
}

pub fn parseUrl(source: []const u8, values: []const ComponentValue) ?Url {
    var c = Cursor{ .source = source, .values = values };
    c.skipWs();
    const v = c.next() orelse return null;
    const inner: []const u8 = switch (v) {
        .token => |t| blk: {
            if (t.kind != .url) return null;
            const lex = t.lexeme(source);
            if (lex.len < 5) return null;
            const rest = lex[4 .. lex.len - 1]; // strip url( )
            break :blk std.mem.trim(u8, rest, " \t\n");
        },
        .function => |f| blk: {
            if (!std.ascii.eqlIgnoreCase(functionName(source, f.name_token), "url") and
                !std.ascii.eqlIgnoreCase(functionName(source, f.name_token), "src"))
                return null;
            var inner_c = Cursor{ .source = source, .values = f.value };
            inner_c.skipWs();
            const t = inner_c.peekToken() orelse return null;
            if (t.kind != .string and t.kind != .ident) return null;
            _ = inner_c.next();
            if (!inner_c.atEnd()) return null;
            break :blk unwrapString(t.lexeme(source));
        },
        else => return null,
    };
    if (!c.atEnd()) return null;
    return .{ .value = unwrapString(inner) };
}

pub fn parseCustomIdent(source: []const u8, values: []const ComponentValue) ?CustomIdent {
    const t = onlyValue(source, values) orelse return null;
    if (t.kind != .ident) return null;
    const name = t.lexeme(source);
    if (parseCssWideKeywordFromIdent(name) != null) return null;
    return .{ .value = name };
}

pub fn parseCssWideKeyword(source: []const u8, values: []const ComponentValue) ?CssWideKeyword {
    const t = onlyValue(source, values) orelse return null;
    if (t.kind != .ident) return null;
    return parseCssWideKeywordFromIdent(t.lexeme(source));
}

pub fn parseCssWideKeywordFromIdent(name: []const u8) ?CssWideKeyword {
    if (std.ascii.eqlIgnoreCase(name, "initial")) return .initial;
    if (std.ascii.eqlIgnoreCase(name, "inherit")) return .inherit;
    if (std.ascii.eqlIgnoreCase(name, "unset")) return .unset;
    if (std.ascii.eqlIgnoreCase(name, "revert")) return .revert;
    if (std.ascii.eqlIgnoreCase(name, "revert-layer")) return .revert_layer;
    return null;
}

fn parseSrc(allocator: Allocator, css: []const u8) !SourceValues {
    return parseSource(allocator, css);
}

test "absolute and relative length units" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_]struct { src: []const u8, unit: LengthUnit, value: f64 }{
        .{ .src = "10px", .unit = .px, .value = 10 },
        .{ .src = "2.54cm", .unit = .cm, .value = 2.54 },
        .{ .src = "10mm", .unit = .mm, .value = 10 },
        .{ .src = "40Q", .unit = .q, .value = 40 },
        .{ .src = "1in", .unit = .inch, .value = 1 },
        .{ .src = "6pc", .unit = .pc, .value = 6 },
        .{ .src = "12pt", .unit = .pt, .value = 12 },
        .{ .src = "1.5em", .unit = .em, .value = 1.5 },
        .{ .src = "2rem", .unit = .rem, .value = 2 },
        .{ .src = "1ex", .unit = .ex, .value = 1 },
        .{ .src = "1ch", .unit = .ch, .value = 1 },
        .{ .src = "1lh", .unit = .lh, .value = 1 },
        .{ .src = "1rlh", .unit = .rlh, .value = 1 },
        .{ .src = "50vw", .unit = .vw, .value = 50 },
        .{ .src = "10svh", .unit = .svh, .value = 10 },
        .{ .src = "10lvh", .unit = .lvh, .value = 10 },
        .{ .src = "10dvh", .unit = .dvh, .value = 10 },
        .{ .src = "50cqw", .unit = .cqw, .value = 50 },
        .{ .src = "1cqi", .unit = .cqi, .value = 1 },
    };
    for (cases) |case| {
        const sv = try parseSrc(a, case.src);
        const len = parseLength(sv.source, sv.values) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqual(case.unit, len.unit);
        try std.testing.expectApproxEqAbs(case.value, len.value, 1e-9);
    }
    try std.testing.expectEqual(@as(f64, 96), (Length{ .value = 1, .unit = .inch }).toPx().?);
    try std.testing.expectEqual(@as(f64, 16), (Length{ .value = 1, .unit = .pc }).toPx().?);
}

test "angle time frequency resolution number percentage ratio" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const ang = try parseSrc(a, "90deg");
    try std.testing.expectEqual(AngleUnit.deg, parseAngle(ang.source, ang.values).?.unit);

    const turn = try parseSrc(a, "0.5turn");
    try std.testing.expectApproxEqAbs(@as(f64, 180), parseAngle(turn.source, turn.values).?.unit.toDegrees(0.5), 1e-9);

    const t = try parseSrc(a, "250ms");
    try std.testing.expectEqual(TimeUnit.ms, parseTime(t.source, t.values).?.unit);

    const hz = try parseSrc(a, "440Hz");
    try std.testing.expectEqual(FrequencyUnit.hz, parseFrequency(hz.source, hz.values).?.unit);

    const dpi = try parseSrc(a, "96dpi");
    try std.testing.expectEqual(ResolutionUnit.dpi, parseResolution(dpi.source, dpi.values).?.unit);

    const n = try parseSrc(a, "-2.5");
    try std.testing.expectEqual(@as(f64, -2.5), parseNumber(n.source, n.values).?);

    const p = try parseSrc(a, "50%");
    try std.testing.expectEqual(@as(f64, 50), parsePercentage(p.source, p.values).?);

    const r = try parseSrc(a, "16 / 9");
    const ratio = parseRatio(r.source, r.values).?;
    try std.testing.expectEqual(@as(f64, 16), ratio.numerator);
    try std.testing.expectEqual(@as(f64, 9), ratio.denominator);
}

test "url custom-ident css-wide keywords" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const url_bare = try parseSrc(a, "url(img.png)");
    try std.testing.expectEqualStrings("img.png", parseUrl(url_bare.source, url_bare.values).?.value);

    const url_quoted = try parseSrc(a, "url(\"a b\")");
    try std.testing.expectEqualStrings("a b", parseUrl(url_quoted.source, url_quoted.values).?.value);

    const id = try parseSrc(a, "foo-bar");
    try std.testing.expectEqualStrings("foo-bar", parseCustomIdent(id.source, id.values).?.value);

    const kw = try parseSrc(a, "revert-layer");
    try std.testing.expectEqual(CssWideKeyword.revert_layer, parseCssWideKeyword(kw.source, kw.values).?);
    try std.testing.expect(parseCustomIdent(kw.source, kw.values) == null);
}

test "malformed values" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const bad_len = try parseSrc(a, "10deg");
    try std.testing.expect(parseLength(bad_len.source, bad_len.values) == null);
    const bad_ratio = try parseSrc(a, "16 / 0");
    try std.testing.expect(parseRatio(bad_ratio.source, bad_ratio.values) == null);
    const extra = try parseSrc(a, "10px 20px");
    try std.testing.expect(parseLength(extra.source, extra.values) == null);
}
