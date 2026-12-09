//! CSS Color Module Level 4/5 — parse, convert, Relative Color Syntax,
//! light-dark(), and full color-mix() interpolation.
const std = @import("std");
const Allocator = std.mem.Allocator;
const parser = @import("parser.zig");
const values = @import("values.zig");
const calc = @import("calc.zig");
const limits = @import("limits.zig");

pub const ComponentValue = parser.ComponentValue;
pub const Cursor = values.Cursor;

pub const Rgba = struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32 = 1.0,

    pub fn fromU8(r: u8, g: u8, b: u8, a: f32) Rgba {
        return .{
            .r = @as(f32, @floatFromInt(r)) / 255.0,
            .g = @as(f32, @floatFromInt(g)) / 255.0,
            .b = @as(f32, @floatFromInt(b)) / 255.0,
            .a = a,
        };
    }

    pub fn clamp01(self: Rgba) Rgba {
        return .{
            .r = clampFin01(self.r),
            .g = clampFin01(self.g),
            .b = clampFin01(self.b),
            .a = clampFin01(self.a),
        };
    }
};

fn clampFin01(v: f32) f32 {
    if (std.math.isNan(v)) return 0;
    return std.math.clamp(v, 0, 1);
}

pub const Hsla = struct { h: f32, s: f32, l: f32, a: f32 = 1.0, h_none: bool = false };
pub const Hwba = struct { h: f32, w: f32, b: f32, a: f32 = 1.0, h_none: bool = false };
pub const Laba = struct { l: f32, a: f32, b: f32, alpha: f32 = 1.0 };
pub const Lcha = struct { l: f32, c: f32, h: f32, alpha: f32 = 1.0, h_none: bool = false };
pub const Oklaba = struct { l: f32, a: f32, b: f32, alpha: f32 = 1.0 };
pub const Oklcha = struct { l: f32, c: f32, h: f32, alpha: f32 = 1.0, h_none: bool = false };

pub const MixSpace = enum {
    srgb,
    srgb_linear,
    hsl,
    hwb,
    lab,
    lch,
    oklab,
    oklch,

    pub fn isPolar(self: MixSpace) bool {
        return switch (self) {
            .hsl, .hwb, .lch, .oklch => true,
            else => false,
        };
    }

    pub fn cssName(self: MixSpace) []const u8 {
        return switch (self) {
            .srgb => "srgb",
            .srgb_linear => "srgb-linear",
            .hsl => "hsl",
            .hwb => "hwb",
            .lab => "lab",
            .lch => "lch",
            .oklab => "oklab",
            .oklch => "oklch",
        };
    }
};

pub const HueInterpolation = enum {
    shorter,
    longer,
    increasing,
    decreasing,

    pub fn cssName(self: HueInterpolation) []const u8 {
        return switch (self) {
            .shorter => "shorter",
            .longer => "longer",
            .increasing => "increasing",
            .decreasing => "decreasing",
        };
    }
};

pub const ColorMix = struct {
    space: MixSpace,
    hue_interp: HueInterpolation = .shorter,
    first: *Color,
    first_pct: ?f32,
    second: *Color,
    second_pct: ?f32,
};

pub const LightDark = struct {
    light: *const Color,
    dark: *const Color,
};

pub const RelSpace = enum {
    rgb,
    hsl,
    hwb,
    lab,
    lch,
    oklab,
    oklch,

    pub fn cssName(self: RelSpace) []const u8 {
        return switch (self) {
            .rgb => "rgb",
            .hsl => "hsl",
            .hwb => "hwb",
            .lab => "lab",
            .lch => "lch",
            .oklab => "oklab",
            .oklch => "oklch",
        };
    }

    pub fn channelSpecs(self: RelSpace) []const calc.ChannelSpec {
        return switch (self) {
            .rgb => &.{ .{ .name = "r", .index = 0 }, .{ .name = "g", .index = 1 }, .{ .name = "b", .index = 2 }, .{ .name = "alpha", .index = 3 } },
            .hsl => &.{ .{ .name = "h", .index = 0 }, .{ .name = "s", .index = 1 }, .{ .name = "l", .index = 2 }, .{ .name = "alpha", .index = 3 } },
            .hwb => &.{ .{ .name = "h", .index = 0 }, .{ .name = "w", .index = 1 }, .{ .name = "b", .index = 2 }, .{ .name = "alpha", .index = 3 } },
            .lab => &.{ .{ .name = "l", .index = 0 }, .{ .name = "a", .index = 1 }, .{ .name = "b", .index = 2 }, .{ .name = "alpha", .index = 3 } },
            .lch => &.{ .{ .name = "l", .index = 0 }, .{ .name = "c", .index = 1 }, .{ .name = "h", .index = 2 }, .{ .name = "alpha", .index = 3 } },
            .oklab => &.{ .{ .name = "l", .index = 0 }, .{ .name = "a", .index = 1 }, .{ .name = "b", .index = 2 }, .{ .name = "alpha", .index = 3 } },
            .oklch => &.{ .{ .name = "l", .index = 0 }, .{ .name = "c", .index = 1 }, .{ .name = "h", .index = 2 }, .{ .name = "alpha", .index = 3 } },
        };
    }

    pub fn channelNames(self: RelSpace) []const []const u8 {
        return switch (self) {
            .rgb => &.{ "r", "g", "b", "alpha" },
            .hsl => &.{ "h", "s", "l", "alpha" },
            .hwb => &.{ "h", "w", "b", "alpha" },
            .lab => &.{ "l", "a", "b", "alpha" },
            .lch => &.{ "l", "c", "h", "alpha" },
            .oklab => &.{ "l", "a", "b", "alpha" },
            .oklch => &.{ "l", "c", "h", "alpha" },
        };
    }
};

pub const ChannelExpr = union(enum) {
    none,
    number: f32,
    percent: f32,
    angle_deg: f32,
    keyword: u8,
    math: *const calc.MathExpr,
};

pub const RelativeColor = struct {
    space: RelSpace,
    origin: *const Color,
    c0: ChannelExpr,
    c1: ChannelExpr,
    c2: ChannelExpr,
    alpha: ?ChannelExpr = null,
};

pub const ResolveCtx = struct {
    current_color: ?Rgba = null,
    /// null when color-scheme context is not available (e.g. parse-time toRgba()).
    is_dark: ?bool = null,
};

pub const Color = union(enum) {
    current_color,
    srgb: Rgba,
    hsl: Hsla,
    hwb: Hwba,
    lab: Laba,
    lch: Lcha,
    oklab: Oklaba,
    oklch: Oklcha,
    mix: ColorMix,
    light_dark: LightDark,
    relative: *const RelativeColor,

    pub fn toRgba(self: Color) ?Rgba {
        return self.resolve(.{});
    }

    pub fn resolve(self: Color, ctx: ResolveCtx) ?Rgba {
        return resolveDepth(self, ctx, 0);
    }

    pub fn serialize(self: Color, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try serializeDepth(self, writer, 0);
    }
};

fn resolveDepth(self: Color, ctx: ResolveCtx, depth: u32) ?Rgba {
    if (depth >= limits.MAX_PARSE_DEPTH) return null;
    return switch (self) {
        .current_color => if (ctx.current_color) |cc| cc.clamp01() else null,
        .srgb => |c| c.clamp01(),
        .hsl => |c| hslToRgba(c).clamp01(),
        .hwb => |c| hwbToRgba(c).clamp01(),
        .lab => |c| labToRgba(c).clamp01(),
        .lch => |c| lchToRgba(c).clamp01(),
        .oklab => |c| oklabToRgba(c).clamp01(),
        .oklch => |c| oklchToRgba(c).clamp01(),
        .mix => |m| mixToRgba(m, ctx, depth + 1),
        .light_dark => |ld| blk: {
            const dark = ctx.is_dark orelse break :blk null;
            const chosen = if (dark) ld.dark.* else ld.light.*;
            break :blk resolveDepth(chosen, ctx, depth + 1);
        },
        .relative => |rel| evalRelative(rel.*, ctx, depth + 1),
    };
}

fn serializeDepth(self: Color, writer: *std.Io.Writer, depth: u32) std.Io.Writer.Error!void {
    if (depth >= limits.MAX_PARSE_DEPTH) return;
    switch (self) {
        .current_color => try writer.writeAll("currentcolor"),
        .srgb => |rgba| try serializeRgba(rgba, writer),
        .hsl, .hwb, .lab, .lch, .oklab, .oklch => {
            if (self.toRgba()) |rgba| {
                try serializeRgba(rgba, writer);
            } else {
                try writer.writeAll("currentcolor");
            }
        },
        .light_dark => |ld| {
            try writer.writeAll("light-dark(");
            try serializeDepth(ld.light.*, writer, depth + 1);
            try writer.writeAll(", ");
            try serializeDepth(ld.dark.*, writer, depth + 1);
            try writer.writeByte(')');
        },
        .mix => |m| {
            try writer.writeAll("color-mix(in ");
            try writer.writeAll(m.space.cssName());
            if (m.space.isPolar() and m.hue_interp != .shorter) {
                try writer.writeByte(' ');
                try writer.writeAll(m.hue_interp.cssName());
                try writer.writeAll(" hue");
            }
            try writer.writeAll(", ");
            try serializeDepth(m.first.*, writer, depth + 1);
            if (m.first_pct) |p| try writer.print(" {d}%", .{p});
            try writer.writeAll(", ");
            try serializeDepth(m.second.*, writer, depth + 1);
            if (m.second_pct) |p| try writer.print(" {d}%", .{p});
            try writer.writeByte(')');
        },
        .relative => |rel| {
            const names = rel.space.channelNames();
            try writer.writeAll(rel.space.cssName());
            try writer.writeAll("(from ");
            try serializeDepth(rel.origin.*, writer, depth + 1);
            try writer.writeByte(' ');
            try serializeChanExpr(rel.c0, names, writer);
            try writer.writeByte(' ');
            try serializeChanExpr(rel.c1, names, writer);
            try writer.writeByte(' ');
            try serializeChanExpr(rel.c2, names, writer);
            if (rel.alpha) |al| {
                try writer.writeAll(" / ");
                try serializeChanExpr(al, names, writer);
            }
            try writer.writeByte(')');
        },
    }
}

fn serializeRgba(rgba: Rgba, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    if (rgba.a == 0 and rgba.r == 0 and rgba.g == 0 and rgba.b == 0) {
        try writer.writeAll("transparent");
        return;
    }
    try writer.print("rgb({d} {d} {d}", .{
        rgba.r * 255.0,
        rgba.g * 255.0,
        rgba.b * 255.0,
    });
    if (rgba.a != 1) try writer.print(" / {d}", .{rgba.a});
    try writer.writeByte(')');
}

fn serializeChanExpr(ce: ChannelExpr, names: []const []const u8, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    switch (ce) {
        .none => try writer.writeAll("none"),
        .number => |v| try writer.print("{d}", .{v}),
        .percent => |p| try writer.print("{d}%", .{p}),
        .angle_deg => |d| try writer.print("{d}deg", .{d}),
        .keyword => |k| {
            if (k < names.len) {
                try writer.writeAll(names[k]);
            } else {
                try writer.writeAll("none");
            }
        },
        .math => |m| try m.serializeWithChannels(names, writer),
    }
}

const NamedRgb = [3]u8;
const NamedMap = std.StaticStringMapWithEql(NamedRgb, std.static_string_map.eqlAsciiIgnoreCase);

const named_colors = NamedMap.initComptime(.{
    .{ "aliceblue", .{ 240, 248, 255 } },
    .{ "antiquewhite", .{ 250, 235, 215 } },
    .{ "aqua", .{ 0, 255, 255 } },
    .{ "aquamarine", .{ 127, 255, 212 } },
    .{ "azure", .{ 240, 255, 255 } },
    .{ "beige", .{ 245, 245, 220 } },
    .{ "bisque", .{ 255, 228, 196 } },
    .{ "black", .{ 0, 0, 0 } },
    .{ "blanchedalmond", .{ 255, 235, 205 } },
    .{ "blue", .{ 0, 0, 255 } },
    .{ "blueviolet", .{ 138, 43, 226 } },
    .{ "brown", .{ 165, 42, 42 } },
    .{ "burlywood", .{ 222, 184, 135 } },
    .{ "cadetblue", .{ 95, 158, 160 } },
    .{ "chartreuse", .{ 127, 255, 0 } },
    .{ "chocolate", .{ 210, 105, 30 } },
    .{ "coral", .{ 255, 127, 80 } },
    .{ "cornflowerblue", .{ 100, 149, 237 } },
    .{ "cornsilk", .{ 255, 248, 220 } },
    .{ "crimson", .{ 220, 20, 60 } },
    .{ "cyan", .{ 0, 255, 255 } },
    .{ "darkblue", .{ 0, 0, 139 } },
    .{ "darkcyan", .{ 0, 139, 139 } },
    .{ "darkgoldenrod", .{ 184, 134, 11 } },
    .{ "darkgray", .{ 169, 169, 169 } },
    .{ "darkgreen", .{ 0, 100, 0 } },
    .{ "darkgrey", .{ 169, 169, 169 } },
    .{ "darkkhaki", .{ 189, 183, 107 } },
    .{ "darkmagenta", .{ 139, 0, 139 } },
    .{ "darkolivegreen", .{ 85, 107, 47 } },
    .{ "darkorange", .{ 255, 140, 0 } },
    .{ "darkorchid", .{ 153, 50, 204 } },
    .{ "darkred", .{ 139, 0, 0 } },
    .{ "darksalmon", .{ 233, 150, 122 } },
    .{ "darkseagreen", .{ 143, 188, 143 } },
    .{ "darkslateblue", .{ 72, 61, 139 } },
    .{ "darkslategray", .{ 47, 79, 79 } },
    .{ "darkslategrey", .{ 47, 79, 79 } },
    .{ "darkturquoise", .{ 0, 206, 209 } },
    .{ "darkviolet", .{ 148, 0, 211 } },
    .{ "deeppink", .{ 255, 20, 147 } },
    .{ "deepskyblue", .{ 0, 191, 255 } },
    .{ "dimgray", .{ 105, 105, 105 } },
    .{ "dimgrey", .{ 105, 105, 105 } },
    .{ "dodgerblue", .{ 30, 144, 255 } },
    .{ "firebrick", .{ 178, 34, 34 } },
    .{ "floralwhite", .{ 255, 250, 240 } },
    .{ "forestgreen", .{ 34, 139, 34 } },
    .{ "fuchsia", .{ 255, 0, 255 } },
    .{ "gainsboro", .{ 220, 220, 220 } },
    .{ "ghostwhite", .{ 248, 248, 255 } },
    .{ "gold", .{ 255, 215, 0 } },
    .{ "goldenrod", .{ 218, 165, 32 } },
    .{ "gray", .{ 128, 128, 128 } },
    .{ "green", .{ 0, 128, 0 } },
    .{ "greenyellow", .{ 173, 255, 47 } },
    .{ "grey", .{ 128, 128, 128 } },
    .{ "honeydew", .{ 240, 255, 240 } },
    .{ "hotpink", .{ 255, 105, 180 } },
    .{ "indianred", .{ 205, 92, 92 } },
    .{ "indigo", .{ 75, 0, 130 } },
    .{ "ivory", .{ 255, 255, 240 } },
    .{ "khaki", .{ 240, 230, 140 } },
    .{ "lavender", .{ 230, 230, 250 } },
    .{ "lavenderblush", .{ 255, 240, 245 } },
    .{ "lawngreen", .{ 124, 252, 0 } },
    .{ "lemonchiffon", .{ 255, 250, 205 } },
    .{ "lightblue", .{ 173, 216, 230 } },
    .{ "lightcoral", .{ 240, 128, 128 } },
    .{ "lightcyan", .{ 224, 255, 255 } },
    .{ "lightgoldenrodyellow", .{ 250, 250, 210 } },
    .{ "lightgray", .{ 211, 211, 211 } },
    .{ "lightgreen", .{ 144, 238, 144 } },
    .{ "lightgrey", .{ 211, 211, 211 } },
    .{ "lightpink", .{ 255, 182, 193 } },
    .{ "lightsalmon", .{ 255, 160, 122 } },
    .{ "lightseagreen", .{ 32, 178, 170 } },
    .{ "lightskyblue", .{ 135, 206, 250 } },
    .{ "lightslategray", .{ 119, 136, 153 } },
    .{ "lightslategrey", .{ 119, 136, 153 } },
    .{ "lightsteelblue", .{ 176, 196, 222 } },
    .{ "lightyellow", .{ 255, 255, 224 } },
    .{ "lime", .{ 0, 255, 0 } },
    .{ "limegreen", .{ 50, 205, 50 } },
    .{ "linen", .{ 250, 240, 230 } },
    .{ "magenta", .{ 255, 0, 255 } },
    .{ "maroon", .{ 128, 0, 0 } },
    .{ "mediumaquamarine", .{ 102, 205, 170 } },
    .{ "mediumblue", .{ 0, 0, 205 } },
    .{ "mediumorchid", .{ 186, 85, 211 } },
    .{ "mediumpurple", .{ 147, 112, 219 } },
    .{ "mediumseagreen", .{ 60, 179, 113 } },
    .{ "mediumslateblue", .{ 123, 104, 238 } },
    .{ "mediumspringgreen", .{ 0, 250, 154 } },
    .{ "mediumturquoise", .{ 72, 209, 204 } },
    .{ "mediumvioletred", .{ 199, 21, 133 } },
    .{ "midnightblue", .{ 25, 25, 112 } },
    .{ "mintcream", .{ 245, 255, 250 } },
    .{ "mistyrose", .{ 255, 228, 225 } },
    .{ "moccasin", .{ 255, 228, 181 } },
    .{ "navajowhite", .{ 255, 222, 173 } },
    .{ "navy", .{ 0, 0, 128 } },
    .{ "oldlace", .{ 253, 245, 230 } },
    .{ "olive", .{ 128, 128, 0 } },
    .{ "olivedrab", .{ 107, 142, 35 } },
    .{ "orange", .{ 255, 165, 0 } },
    .{ "orangered", .{ 255, 69, 0 } },
    .{ "orchid", .{ 218, 112, 214 } },
    .{ "palegoldenrod", .{ 238, 232, 170 } },
    .{ "palegreen", .{ 152, 251, 152 } },
    .{ "paleturquoise", .{ 175, 238, 238 } },
    .{ "palevioletred", .{ 219, 112, 147 } },
    .{ "papayawhip", .{ 255, 239, 213 } },
    .{ "peachpuff", .{ 255, 218, 185 } },
    .{ "peru", .{ 205, 133, 63 } },
    .{ "pink", .{ 255, 192, 203 } },
    .{ "plum", .{ 221, 160, 221 } },
    .{ "powderblue", .{ 176, 224, 230 } },
    .{ "purple", .{ 128, 0, 128 } },
    .{ "rebeccapurple", .{ 102, 51, 153 } },
    .{ "red", .{ 255, 0, 0 } },
    .{ "rosybrown", .{ 188, 143, 143 } },
    .{ "royalblue", .{ 65, 105, 225 } },
    .{ "saddlebrown", .{ 139, 69, 19 } },
    .{ "salmon", .{ 250, 128, 114 } },
    .{ "sandybrown", .{ 244, 164, 96 } },
    .{ "seagreen", .{ 46, 139, 87 } },
    .{ "seashell", .{ 255, 245, 238 } },
    .{ "sienna", .{ 160, 82, 45 } },
    .{ "silver", .{ 192, 192, 192 } },
    .{ "skyblue", .{ 135, 206, 235 } },
    .{ "slateblue", .{ 106, 90, 205 } },
    .{ "slategray", .{ 112, 128, 144 } },
    .{ "slategrey", .{ 112, 128, 144 } },
    .{ "snow", .{ 255, 250, 250 } },
    .{ "springgreen", .{ 0, 255, 127 } },
    .{ "steelblue", .{ 70, 130, 180 } },
    .{ "tan", .{ 210, 180, 140 } },
    .{ "teal", .{ 0, 128, 128 } },
    .{ "thistle", .{ 216, 191, 216 } },
    .{ "tomato", .{ 255, 99, 71 } },
    .{ "turquoise", .{ 64, 224, 208 } },
    .{ "violet", .{ 238, 130, 238 } },
    .{ "wheat", .{ 245, 222, 179 } },
    .{ "white", .{ 255, 255, 255 } },
    .{ "whitesmoke", .{ 245, 245, 245 } },
    .{ "yellow", .{ 255, 255, 0 } },
    .{ "yellowgreen", .{ 154, 205, 50 } },
});

pub fn parse(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) error{OutOfMemory}!?Color {
    var c = Cursor{ .source = source, .values = cvs };
    const color = try parseColorDepth(allocator, &c, 0) orelse return null;
    if (!c.atEnd()) return null;
    return color;
}

pub fn parseFromSource(allocator: Allocator, css: []const u8) (error{OutOfMemory} || parser.ParseError)!?Color {
    const sv = try values.parseSource(allocator, css);
    return parse(allocator, sv.source, sv.values);
}

fn parseColorDepth(allocator: Allocator, c: *Cursor, depth: u32) error{OutOfMemory}!?Color {
    if (depth >= limits.MAX_PARSE_DEPTH) return null;
    c.skipWs();
    const v = c.peek() orelse return null;
    switch (v) {
        .token => |t| {
            _ = c.next();
            if (t.kind == .hash) return parseHex(t.lexeme(c.source));
            if (t.kind == .ident) {
                const name = t.lexeme(c.source);
                if (std.ascii.eqlIgnoreCase(name, "transparent")) {
                    return .{ .srgb = .{ .r = 0, .g = 0, .b = 0, .a = 0 } };
                }
                if (std.ascii.eqlIgnoreCase(name, "currentcolor")) return .current_color;
                if (named_colors.get(name)) |rgb| {
                    return .{ .srgb = Rgba.fromU8(rgb[0], rgb[1], rgb[2], 1) };
                }
            }
            return null;
        },
        .function => |f| {
            _ = c.next();
            const name = values.functionName(c.source, f.name_token);
            return parseColorFn(allocator, c.source, name, f.value, depth + 1);
        },
        else => return null,
    }
}

fn parseHex(lexeme: []const u8) ?Color {
    if (lexeme.len < 2 or lexeme[0] != '#') return null;
    const hex = lexeme[1..];
    const nibble = struct {
        fn parse(ch: u8) ?u8 {
            return switch (ch) {
                '0'...'9' => ch - '0',
                'a'...'f' => ch - 'a' + 10,
                'A'...'F' => ch - 'A' + 10,
                else => null,
            };
        }
    };
    var bytes: [4]u8 = .{ 0, 0, 0, 255 };
    switch (hex.len) {
        3, 4 => {
            var i: usize = 0;
            while (i < hex.len) : (i += 1) {
                const n = nibble.parse(hex[i]) orelse return null;
                bytes[i] = n * 16 + n;
            }
        },
        6, 8 => {
            var i: usize = 0;
            while (i + 1 < hex.len) : (i += 2) {
                const hi = nibble.parse(hex[i]) orelse return null;
                const lo = nibble.parse(hex[i + 1]) orelse return null;
                bytes[i / 2] = hi * 16 + lo;
            }
        },
        else => return null,
    }
    const a: f32 = if (hex.len == 4 or hex.len == 8) @as(f32, @floatFromInt(bytes[3])) / 255.0 else 1;
    return .{ .srgb = Rgba.fromU8(bytes[0], bytes[1], bytes[2], a) };
}

const Chan = struct {
    value: f32,
    none: bool = false,
};

inline fn startsWithFrom(source: []const u8, args: []const ComponentValue) bool {
    for (args) |cv| {
        switch (cv) {
            .token => |t| {
                if (t.kind == .whitespace) continue;
                if (t.kind != .ident) return false;
                const s = t.lexeme(source);
                return s.len == 4 and (s[0] | 32) == 'f' and (s[1] | 32) == 'r' and (s[2] | 32) == 'o' and (s[3] | 32) == 'm';
            },
            else => return false,
        }
    }
    return false;
}

fn parseColorFn(allocator: Allocator, source: []const u8, name: []const u8, args: []const ComponentValue, depth: u32) error{OutOfMemory}!?Color {
    if (depth >= limits.MAX_PARSE_DEPTH) return null;
    switch (name.len) {
        3 => {
            if (std.ascii.eqlIgnoreCase(name, "rgb")) {
                if (startsWithFrom(source, args)) return parseRelativeColor(allocator, source, .rgb, args, depth);
                const rgba = parseRgbArgs(source, args) orelse return null;
                return .{ .srgb = rgba };
            }
            if (std.ascii.eqlIgnoreCase(name, "hsl")) {
                if (startsWithFrom(source, args)) return parseRelativeColor(allocator, source, .hsl, args, depth);
                const hsl = parseHslArgs(source, args) orelse return null;
                return .{ .hsl = hsl };
            }
            if (std.ascii.eqlIgnoreCase(name, "hwb")) {
                if (startsWithFrom(source, args)) return parseRelativeColor(allocator, source, .hwb, args, depth);
                const hwb = parseHwbArgs(source, args) orelse return null;
                return .{ .hwb = hwb };
            }
            if (std.ascii.eqlIgnoreCase(name, "lab")) {
                if (startsWithFrom(source, args)) return parseRelativeColor(allocator, source, .lab, args, depth);
                const lab = parseLabArgs(source, args) orelse return null;
                return .{ .lab = lab };
            }
            if (std.ascii.eqlIgnoreCase(name, "lch")) {
                if (startsWithFrom(source, args)) return parseRelativeColor(allocator, source, .lch, args, depth);
                const lch = parseLchArgs(source, args) orelse return null;
                return .{ .lch = lch };
            }
        },
        4 => {
            if (std.ascii.eqlIgnoreCase(name, "rgba")) {
                if (startsWithFrom(source, args)) return parseRelativeColor(allocator, source, .rgb, args, depth);
                const rgba = parseRgbArgs(source, args) orelse return null;
                return .{ .srgb = rgba };
            }
            if (std.ascii.eqlIgnoreCase(name, "hsla")) {
                if (startsWithFrom(source, args)) return parseRelativeColor(allocator, source, .hsl, args, depth);
                const hsl = parseHslArgs(source, args) orelse return null;
                return .{ .hsl = hsl };
            }
        },
        5 => {
            if (std.ascii.eqlIgnoreCase(name, "oklch")) {
                if (startsWithFrom(source, args)) return parseRelativeColor(allocator, source, .oklch, args, depth);
                const ok = parseOklchArgs(source, args) orelse return null;
                return .{ .oklch = ok };
            }
            if (std.ascii.eqlIgnoreCase(name, "oklab")) {
                if (startsWithFrom(source, args)) return parseRelativeColor(allocator, source, .oklab, args, depth);
                const ok = parseOklabArgs(source, args) orelse return null;
                return .{ .oklab = ok };
            }
        },
        9 => {
            if (std.ascii.eqlIgnoreCase(name, "color-mix")) {
                return parseColorMix(allocator, source, args, depth);
            }
        },
        10 => {
            if (std.ascii.eqlIgnoreCase(name, "light-dark")) {
                return parseLightDark(allocator, source, args, depth);
            }
        },
        else => {},
    }
    return null;
}

noinline fn parseLightDark(allocator: Allocator, source: []const u8, args: []const ComponentValue, depth: u32) error{OutOfMemory}!?Color {
    var c = Cursor{ .source = source, .values = args };
    const light = try parseColorDepth(allocator, &c, depth) orelse return null;
    if (!consumeComma(&c)) return null;
    const dark = try parseColorDepth(allocator, &c, depth) orelse return null;
    if (!c.atEnd()) return null;
    const cl = try allocator.create(Color);
    const cd = try allocator.create(Color);
    cl.* = light;
    cd.* = dark;
    return .{ .light_dark = .{ .light = cl, .dark = cd } };
}

noinline fn parseRelativeColor(
    allocator: Allocator,
    source: []const u8,
    space: RelSpace,
    args: []const ComponentValue,
    depth: u32,
) error{OutOfMemory}!?Color {
    var c = Cursor{ .source = source, .values = args };
    c.skipWs();
    const from_tok = c.peekToken() orelse return null;
    if (!identIs(source, from_tok, "from")) return null;
    _ = c.next();

    const origin = try parseColorDepth(allocator, &c, depth) orelse return null;
    const specs = space.channelSpecs();

    const is_hue = [3]bool{
        space == .hsl or space == .hwb,
        false,
        space == .lch or space == .oklch,
    };
    const c0 = try parseRelChannel(allocator, source, &c, specs, is_hue[0]) orelse return null;
    const c1 = try parseRelChannel(allocator, source, &c, specs, is_hue[1]) orelse return null;
    const c2 = try parseRelChannel(allocator, source, &c, specs, is_hue[2]) orelse return null;

    var alpha: ?ChannelExpr = null;
    c.skipWs();
    if (c.peekToken()) |t| {
        if (isSlash(t)) {
            _ = c.next();
            alpha = try parseRelChannel(allocator, source, &c, specs, false) orelse return null;
        }
    }
    if (!c.atEnd()) return null;

    const orig_ptr = try allocator.create(Color);
    orig_ptr.* = origin;
    const rel = try allocator.create(RelativeColor);
    rel.* = .{
        .space = space,
        .origin = orig_ptr,
        .c0 = c0,
        .c1 = c1,
        .c2 = c2,
        .alpha = alpha,
    };
    return .{ .relative = rel };
}

fn parseRelChannel(
    allocator: Allocator,
    source: []const u8,
    c: *Cursor,
    specs: []const calc.ChannelSpec,
    allow_angle: bool,
) error{OutOfMemory}!?ChannelExpr {
    c.skipWs();
    const v = c.peek() orelse return null;
    switch (v) {
        .token => |t| {
            if (t.kind == .number) {
                const n = values.tokenNumber(source, t) orelse return null;
                _ = c.next();
                return .{ .number = @floatCast(n) };
            }
            if (t.kind == .percentage) {
                if (allow_angle) return null;
                const n = values.tokenNumber(source, t) orelse return null;
                _ = c.next();
                return .{ .percent = @floatCast(n) };
            }
            if (t.kind == .dimension and allow_angle) {
                var tmp = [_]ComponentValue{.{ .token = t }};
                const ang = values.parseAngle(source, &tmp) orelse return null;
                _ = c.next();
                return .{ .angle_deg = @floatCast(ang.unit.toDegrees(ang.value)) };
            }
            if (t.kind == .ident) {
                const w = t.lexeme(source);
                if (std.ascii.eqlIgnoreCase(w, "none")) {
                    _ = c.next();
                    return .none;
                }
                for (specs) |sp| {
                    if (std.ascii.eqlIgnoreCase(w, sp.name)) {
                        _ = c.next();
                        return .{ .keyword = sp.index };
                    }
                }
                return null;
            }
            return null;
        },
        .function => |f| {
            const fname = values.functionName(source, f.name_token);
            if (!calc.isMathFunctionName(fname)) return null;
            var single = [_]ComponentValue{v};
            const expr = try calc.parseWithChannels(allocator, source, &single, specs) orelse return null;
            _ = c.next();
            const ptr = try allocator.create(calc.MathExpr);
            ptr.* = expr;
            return .{ .math = ptr };
        },
        else => return null,
    }
}

fn isComma(t: parser.Token) bool {
    return t.kind == .comma;
}

fn isSlash(t: parser.Token) bool {
    return t.kind == .delim and t.delim == '/';
}

fn identIs(source: []const u8, t: parser.Token, name: []const u8) bool {
    return t.kind == .ident and std.ascii.eqlIgnoreCase(t.lexeme(source), name);
}

fn parseNoneOrNumber(source: []const u8, c: *Cursor, pct_scale: f32, rgb8: bool) ?Chan {
    c.skipWs();
    const t = c.peekToken() orelse return null;
    if (t.kind == .number) {
        const n = values.tokenNumber(source, t) orelse return null;
        _ = c.next();
        const v: f32 = if (rgb8) @floatCast(n / 255.0) else @floatCast(n);
        return .{ .value = v };
    }
    if (t.kind == .percentage) {
        const n = values.tokenNumber(source, t) orelse return null;
        _ = c.next();
        const v: f32 = @floatCast(n / 100.0 * pct_scale);
        return .{ .value = v };
    }
    if (identIs(source, t, "none")) {
        _ = c.next();
        return .{ .value = 0, .none = true };
    }
    return null;
}

fn parseHue(source: []const u8, c: *Cursor) ?Chan {
    c.skipWs();
    const t = c.peekToken() orelse return null;
    if (t.kind == .number) {
        const n = values.tokenNumber(source, t) orelse return null;
        _ = c.next();
        return .{ .value = @floatCast(n) };
    }
    if (t.kind == .dimension) {
        const ang = blk: {
            var tmp = [_]ComponentValue{.{ .token = t }};
            break :blk values.parseAngle(source, &tmp);
        } orelse return null;
        _ = c.next();
        return .{ .value = @floatCast(ang.unit.toDegrees(ang.value)) };
    }
    if (identIs(source, t, "none")) {
        _ = c.next();
        return .{ .value = 0, .none = true };
    }
    return null;
}

fn parseAlpha(source: []const u8, c: *Cursor) ?f32 {
    c.skipWs();
    const t = c.peekToken() orelse return 1;
    if (!isSlash(t) and t.kind != .comma) return 1;
    _ = c.next();
    c.skipWs();
    const at = c.peekToken() orelse return null;
    if (identIs(source, at, "none")) {
        _ = c.next();
        return 0;
    }
    if (at.kind == .number) {
        const n = values.tokenNumber(source, at) orelse return null;
        _ = c.next();
        return @floatCast(n);
    }
    if (at.kind == .percentage) {
        const n = values.tokenNumber(source, at) orelse return null;
        _ = c.next();
        return @floatCast(n / 100.0);
    }
    return null;
}

fn peekComma(c: *Cursor) bool {
    c.skipWs();
    const t = c.peekToken() orelse return false;
    return isComma(t);
}

fn consumeComma(c: *Cursor) bool {
    if (!peekComma(c)) return false;
    _ = c.next();
    return true;
}

fn parseRgbArgs(source: []const u8, args: []const ComponentValue) ?Rgba {
    var c = Cursor{ .source = source, .values = args };
    const r = parseNoneOrNumber(source, &c, 1.0, true) orelse return null;
    const legacy = peekComma(&c);
    if (legacy) _ = c.next();
    const g = parseNoneOrNumber(source, &c, 1.0, true) orelse return null;
    if (legacy) {
        if (!consumeComma(&c)) return null;
    }
    const b = parseNoneOrNumber(source, &c, 1.0, true) orelse return null;
    const a = parseAlpha(source, &c) orelse return null;
    c.skipWs();
    if (c.peek() != null) return null;
    return .{ .r = r.value, .g = g.value, .b = b.value, .a = a };
}

fn parseHslArgs(source: []const u8, args: []const ComponentValue) ?Hsla {
    var c = Cursor{ .source = source, .values = args };
    const h = parseHue(source, &c) orelse return null;
    const legacy = peekComma(&c);
    if (legacy) _ = c.next();
    const s = parseNoneOrNumber(source, &c, 1.0, false) orelse return null;
    if (legacy) {
        if (!consumeComma(&c)) return null;
    }
    const l = parseNoneOrNumber(source, &c, 1.0, false) orelse return null;
    const a = parseAlpha(source, &c) orelse return null;
    if (!c.atEnd()) return null;
    return .{ .h = h.value, .s = s.value, .l = l.value, .a = a, .h_none = h.none };
}

fn parseHwbArgs(source: []const u8, args: []const ComponentValue) ?Hwba {
    var c = Cursor{ .source = source, .values = args };
    const h = parseHue(source, &c) orelse return null;
    const w = parseNoneOrNumber(source, &c, 1.0, false) orelse return null;
    const b = parseNoneOrNumber(source, &c, 1.0, false) orelse return null;
    const a = parseAlpha(source, &c) orelse return null;
    if (!c.atEnd()) return null;
    return .{ .h = h.value, .w = w.value, .b = b.value, .a = a, .h_none = h.none };
}

fn parseLabArgs(source: []const u8, args: []const ComponentValue) ?Laba {
    var c = Cursor{ .source = source, .values = args };
    const l = parseLabL(source, &c) orelse return null;
    const a = parseNoneOrNumber(source, &c, 125.0, false) orelse return null;
    const b = parseNoneOrNumber(source, &c, 125.0, false) orelse return null;
    const alpha = parseAlpha(source, &c) orelse return null;
    if (!c.atEnd()) return null;
    return .{ .l = l, .a = a.value, .b = b.value, .alpha = alpha };
}

fn parseLabL(source: []const u8, c: *Cursor) ?f32 {
    c.skipWs();
    const t = c.peekToken() orelse return null;
    if (identIs(source, t, "none")) {
        _ = c.next();
        return 0;
    }
    if (t.kind == .number or t.kind == .percentage) {
        const n = values.tokenNumber(source, t) orelse return null;
        _ = c.next();
        return @floatCast(n);
    }
    return null;
}

fn parseLchArgs(source: []const u8, args: []const ComponentValue) ?Lcha {
    var c = Cursor{ .source = source, .values = args };
    const l = parseLabL(source, &c) orelse return null;
    const ch = parseNoneOrNumber(source, &c, 150.0, false) orelse return null;
    const h = parseHue(source, &c) orelse return null;
    const alpha = parseAlpha(source, &c) orelse return null;
    if (!c.atEnd()) return null;
    return .{ .l = l, .c = ch.value, .h = h.value, .alpha = alpha, .h_none = h.none };
}

fn parseOklabArgs(source: []const u8, args: []const ComponentValue) ?Oklaba {
    var c = Cursor{ .source = source, .values = args };
    const l = parseOkL(source, &c) orelse return null;
    const a = parseNoneOrNumber(source, &c, 0.4, false) orelse return null;
    const b = parseNoneOrNumber(source, &c, 0.4, false) orelse return null;
    const alpha = parseAlpha(source, &c) orelse return null;
    if (!c.atEnd()) return null;
    return .{ .l = l, .a = a.value, .b = b.value, .alpha = alpha };
}

fn parseOkL(source: []const u8, c: *Cursor) ?f32 {
    c.skipWs();
    const t = c.peekToken() orelse return null;
    if (t.kind == .number) {
        const n = values.tokenNumber(source, t) orelse return null;
        _ = c.next();
        return @floatCast(n);
    }
    if (t.kind == .percentage) {
        const n = values.tokenNumber(source, t) orelse return null;
        _ = c.next();
        return @floatCast(n / 100.0);
    }
    if (identIs(source, t, "none")) {
        _ = c.next();
        return 0;
    }
    return null;
}

fn parseOklchArgs(source: []const u8, args: []const ComponentValue) ?Oklcha {
    var c = Cursor{ .source = source, .values = args };
    const l = parseOkL(source, &c) orelse return null;
    const ch = parseNoneOrNumber(source, &c, 0.4, false) orelse return null;
    const h = parseHue(source, &c) orelse return null;
    const alpha = parseAlpha(source, &c) orelse return null;
    if (!c.atEnd()) return null;
    return .{ .l = l, .c = ch.value, .h = h.value, .alpha = alpha, .h_none = h.none };
}

noinline fn parseColorMix(allocator: Allocator, source: []const u8, args: []const ComponentValue, depth: u32) error{OutOfMemory}!?Color {
    var c = Cursor{ .source = source, .values = args };
    c.skipWs();
    const in_tok = c.peekToken() orelse return null;
    if (!identIs(source, in_tok, "in")) return null;
    _ = c.next();
    c.skipWs();
    const space_tok = c.peekToken() orelse return null;
    if (space_tok.kind != .ident) return null;
    const space = parseMixSpace(space_tok.lexeme(source)) orelse return null;
    _ = c.next();

    var hue_interp: HueInterpolation = .shorter;
    c.skipWs();
    if (c.peekToken()) |ht| {
        if (ht.kind == .ident) {
            if (!space.isPolar()) return null;
            hue_interp = parseHueInterp(ht.lexeme(source)) orelse return null;
            _ = c.next();
            c.skipWs();
            const hue_kw = c.peekToken() orelse return null;
            if (!identIs(source, hue_kw, "hue")) return null;
            _ = c.next();
        }
    }

    if (!consumeComma(&c)) return null;
    const first = try parseMixColorStop(allocator, &c, depth) orelse return null;
    if (!consumeComma(&c)) return null;
    const second = try parseMixColorStop(allocator, &c, depth) orelse return null;
    if (!c.atEnd()) return null;

    // Validate percentages per CSS Color 5 §3.1-3.2 (reject <0, >100, or sum == 0)
    if (first.pct) |p| {
        if (std.math.isNan(p) or p < 0 or p > 100) return null;
    }
    if (second.pct) |p| {
        if (std.math.isNan(p) or p < 0 or p > 100) return null;
    }
    if (first.pct != null and second.pct != null and (first.pct.? + second.pct.?) == 0) {
        return null;
    }

    const ca = try allocator.create(Color);
    const cb = try allocator.create(Color);
    ca.* = first.color;
    cb.* = second.color;
    return .{ .mix = .{
        .space = space,
        .hue_interp = hue_interp,
        .first = ca,
        .first_pct = first.pct,
        .second = cb,
        .second_pct = second.pct,
    } };
}

fn parseHueInterp(name: []const u8) ?HueInterpolation {
    if (std.ascii.eqlIgnoreCase(name, "shorter")) return .shorter;
    if (std.ascii.eqlIgnoreCase(name, "longer")) return .longer;
    if (std.ascii.eqlIgnoreCase(name, "increasing")) return .increasing;
    if (std.ascii.eqlIgnoreCase(name, "decreasing")) return .decreasing;
    return null;
}

const MixStop = struct { color: Color, pct: ?f32 };

fn parseMixColorStop(allocator: Allocator, c: *Cursor, depth: u32) error{OutOfMemory}!?MixStop {
    c.skipWs();
    var pct: ?f32 = null;
    // Allow percentage before color (`50% red`) or after color (`red 50%`)
    if (c.peekToken()) |t| {
        if (t.kind == .percentage) {
            const n = values.tokenNumber(c.source, t) orelse return null;
            _ = c.next();
            pct = @floatCast(n);
        }
    }
    const color = try parseColorDepth(allocator, c, depth) orelse return null;
    c.skipWs();
    if (pct == null) {
        if (c.peekToken()) |t| {
            if (t.kind == .percentage) {
                const n = values.tokenNumber(c.source, t) orelse return null;
                _ = c.next();
                pct = @floatCast(n);
            }
        }
    }
    return .{ .color = color, .pct = pct };
}

fn parseMixSpace(name: []const u8) ?MixSpace {
    if (std.ascii.eqlIgnoreCase(name, "srgb")) return .srgb;
    if (std.ascii.eqlIgnoreCase(name, "srgb-linear")) return .srgb_linear;
    if (std.ascii.eqlIgnoreCase(name, "hsl")) return .hsl;
    if (std.ascii.eqlIgnoreCase(name, "hwb")) return .hwb;
    if (std.ascii.eqlIgnoreCase(name, "lab")) return .lab;
    if (std.ascii.eqlIgnoreCase(name, "lch")) return .lch;
    if (std.ascii.eqlIgnoreCase(name, "oklab")) return .oklab;
    if (std.ascii.eqlIgnoreCase(name, "oklch")) return .oklch;
    return null;
}

// -----------------------------------------------------------------------------
// Color space conversions (CSS Color 4 exact matrices & Bradford D50 <-> D65)
// -----------------------------------------------------------------------------

fn mod360(h: f64) f64 {
    if (!std.math.isFinite(h)) return 0.0;
    const r = h - 360.0 * @floor(h / 360.0);
    return if (r >= 360.0 or r < 0.0) 0.0 else r;
}

fn linearToSrgb64(u: f64) f64 {
    const sign: f64 = if (u < 0) -1.0 else 1.0;
    const a = @abs(u);
    if (a <= 0.0031308) return sign * 12.92 * a;
    return sign * (1.055 * std.math.pow(f64, a, 1.0 / 2.4) - 0.055);
}

fn srgbToLinear64(u: f64) f64 {
    const sign: f64 = if (u < 0) -1.0 else 1.0;
    const a = @abs(u);
    if (a <= 0.04045) return sign * a / 12.92;
    return sign * std.math.pow(f64, (a + 0.055) / 1.055, 2.4);
}

fn hslToRgba(c: Hsla) Rgba {
    const h: f32 = @floatCast(mod360(c.h));
    const s = std.math.clamp(c.s, 0, 1);
    const l = std.math.clamp(c.l, 0, 1);
    if (s == 0) return .{ .r = l, .g = l, .b = l, .a = c.a };
    const q: f32 = if (l < 0.5) l * (1 + s) else l + s - l * s;
    const p: f32 = 2 * l - q;
    const hk = h / 360.0;
    return .{
        .r = hueToRgb(p, q, hk + 1.0 / 3.0),
        .g = hueToRgb(p, q, hk),
        .b = hueToRgb(p, q, hk - 1.0 / 3.0),
        .a = c.a,
    };
}

fn hueToRgb(p: f32, q: f32, t_in: f32) f32 {
    var t = t_in;
    if (t < 0) t += 1;
    if (t > 1) t -= 1;
    if (t < 1.0 / 6.0) return p + (q - p) * 6 * t;
    if (t < 0.5) return q;
    if (t < 2.0 / 3.0) return p + (q - p) * (2.0 / 3.0 - t) * 6;
    return p;
}

fn rgbaToHsl(c: Rgba) Hsla {
    const r: f64 = c.r;
    const g: f64 = c.g;
    const b: f64 = c.b;
    const mx = @max(r, @max(g, b));
    const mn = @min(r, @min(g, b));
    const d = mx - mn;
    const l = (mx + mn) * 0.5;
    if (d < 1e-7) {
        return .{ .h = 0, .s = 0, .l = @floatCast(l), .a = c.a, .h_none = true };
    }
    const s = if (l == 0 or l == 1) 0.0 else (mx - l) / @min(l, 1.0 - l);
    var h: f64 = 0;
    if (mx == r) {
        h = (g - b) / d + (if (g < b) @as(f64, 6.0) else @as(f64, 0.0));
    } else if (mx == g) {
        h = (b - r) / d + 2.0;
    } else {
        h = (r - g) / d + 4.0;
    }
    h = mod360(h * 60.0);
    return .{
        .h = @floatCast(h),
        .s = @floatCast(s),
        .l = @floatCast(l),
        .a = c.a,
        .h_none = s < 1e-7,
    };
}

fn hwbToRgba(c: Hwba) Rgba {
    const w = @max(c.w, 0);
    const b = @max(c.b, 0);
    if (w + b >= 1) {
        const g = w / (w + b);
        return .{ .r = g, .g = g, .b = g, .a = c.a };
    }
    var rgb = hslToRgba(.{ .h = c.h, .s = 1, .l = 0.5, .a = c.a });
    rgb.r = rgb.r * (1 - w - b) + w;
    rgb.g = rgb.g * (1 - w - b) + w;
    rgb.b = rgb.b * (1 - w - b) + w;
    rgb.a = c.a;
    return rgb;
}

fn rgbaToHwb(c: Rgba) Hwba {
    const mx = @max(c.r, @max(c.g, c.b));
    const mn = @min(c.r, @min(c.g, c.b));
    const hsl = rgbaToHsl(c);
    const w = mn;
    const b = 1.0 - mx;
    return .{
        .h = hsl.h,
        .w = w,
        .b = b,
        .a = c.a,
        .h_none = (mx - mn) < 1e-7,
    };
}

const D50_X: f64 = 0.3457 / 0.3585;
const D50_Y: f64 = 1.0;
const D50_Z: f64 = (1.0 - 0.3457 - 0.3585) / 0.3585;
const LAB_EPS: f64 = 216.0 / 24389.0;
const LAB_KAPPA: f64 = 24389.0 / 27.0;

fn labF(t: f64) f64 {
    if (t > LAB_EPS) return std.math.cbrt(t);
    return (LAB_KAPPA * t + 16.0) / 116.0;
}

fn labFInv(f: f64) f64 {
    const f3 = f * f * f;
    if (f3 > LAB_EPS) return f3;
    return (116.0 * f - 16.0) / LAB_KAPPA;
}

fn labToRgba(c: Laba) Rgba {
    const fy = (@as(f64, c.l) + 16.0) / 116.0;
    const fx = @as(f64, c.a) / 500.0 + fy;
    const fz = fy - @as(f64, c.b) / 200.0;
    // XYZ D50
    const x50 = labFInv(fx) * D50_X;
    const y50 = labFInv(fy) * D50_Y;
    const z50 = labFInv(fz) * D50_Z;
    // Bradford D50 -> D65
    const x65 = 0.9554734527042182 * x50 - 0.0230985368742614 * y50 + 0.0632593086610217 * z50;
    const y65 = -0.0283697069632081 * x50 + 1.0099954580058226 * y50 + 0.0210413989669430 * z50;
    const z65 = 0.0123140016883199 * x50 - 0.0205076964334779 * y50 + 1.3303659366080753 * z50;
    // XYZ D65 -> linear sRGB
    const r_lin = 3.2409699419045213 * x65 - 1.5373831775700935 * y65 - 0.4986107602930033 * z65;
    const g_lin = -0.9692436362808798 * x65 + 1.8759675015077206 * y65 + 0.0415550574071756 * z65;
    const b_lin = 0.0556300796969936 * x65 - 0.2039769588889766 * y65 + 1.0569715142428786 * z65;
    return .{
        .r = @floatCast(linearToSrgb64(r_lin)),
        .g = @floatCast(linearToSrgb64(g_lin)),
        .b = @floatCast(linearToSrgb64(b_lin)),
        .a = c.alpha,
    };
}

fn rgbaToLab(c: Rgba) Laba {
    const r = srgbToLinear64(c.r);
    const g = srgbToLinear64(c.g);
    const b = srgbToLinear64(c.b);
    // linear sRGB -> XYZ D65
    const x65 = 0.4123907992659595 * r + 0.3575843393838780 * g + 0.1804807884018343 * b;
    const y65 = 0.2126390058715104 * r + 0.7151686787677560 * g + 0.0721923153607337 * b;
    const z65 = 0.0193308187155918 * r + 0.1191947797946260 * g + 0.9505321522496607 * b;
    // Bradford D65 -> D50
    const x50 = 1.0479298208405488 * x65 + 0.0229467933410191 * y65 - 0.0501922295431356 * z65;
    const y50 = 0.0296278156881593 * x65 + 0.9904344845732490 * y65 - 0.0170738250293851 * z65;
    const z50 = -0.0092430581525912 * x65 + 0.0150551448965779 * y65 + 0.7518742899580008 * z65;

    const fx = labF(x50 / D50_X);
    const fy = labF(y50 / D50_Y);
    const fz = labF(z50 / D50_Z);
    return .{
        .l = @floatCast(116.0 * fy - 16.0),
        .a = @floatCast(500.0 * (fx - fy)),
        .b = @floatCast(200.0 * (fy - fz)),
        .alpha = c.a,
    };
}

fn lchToRgba(c: Lcha) Rgba {
    const h = @as(f64, c.h) * std.math.pi / 180.0;
    return labToRgba(.{
        .l = c.l,
        .a = @floatCast(@as(f64, c.c) * @cos(h)),
        .b = @floatCast(@as(f64, c.c) * @sin(h)),
        .alpha = c.alpha,
    });
}

fn rgbaToLch(c: Rgba) Lcha {
    const lab = rgbaToLab(c);
    const a: f64 = lab.a;
    const b: f64 = lab.b;
    const ch = @sqrt(a * a + b * b);
    const powerless = ch < 1e-4;
    const h = if (powerless) 0.0 else mod360(std.math.atan2(b, a) * 180.0 / std.math.pi);
    return .{
        .l = lab.l,
        .c = @floatCast(ch),
        .h = @floatCast(h),
        .alpha = lab.alpha,
        .h_none = powerless,
    };
}

fn oklabToRgba(c: Oklaba) Rgba {
    const cl: f64 = c.l;
    const ca: f64 = c.a;
    const cb: f64 = c.b;
    const l_ = cl + 0.3963377774 * ca + 0.2158037573 * cb;
    const m_ = cl - 0.1055613458 * ca - 0.0638541728 * cb;
    const s_ = cl - 0.0894841775 * ca - 1.2914855480 * cb;
    const l = l_ * l_ * l_;
    const m = m_ * m_ * m_;
    const s = s_ * s_ * s_;
    const r_lin = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
    const g_lin = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
    const b_lin = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
    return .{
        .r = @floatCast(linearToSrgb64(r_lin)),
        .g = @floatCast(linearToSrgb64(g_lin)),
        .b = @floatCast(linearToSrgb64(b_lin)),
        .a = c.alpha,
    };
}

fn oklchToRgba(c: Oklcha) Rgba {
    const h = @as(f64, c.h) * std.math.pi / 180.0;
    return oklabToRgba(.{
        .l = c.l,
        .a = @floatCast(@as(f64, c.c) * @cos(h)),
        .b = @floatCast(@as(f64, c.c) * @sin(h)),
        .alpha = c.alpha,
    });
}

fn rgbaToOklab(c: Rgba) Oklaba {
    const r = srgbToLinear64(c.r);
    const g = srgbToLinear64(c.g);
    const b = srgbToLinear64(c.b);
    const l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b;
    const m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b;
    const s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b;
    const l_ = std.math.cbrt(l);
    const m_ = std.math.cbrt(m);
    const s_ = std.math.cbrt(s);
    return .{
        .l = @floatCast(0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_),
        .a = @floatCast(1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_),
        .b = @floatCast(0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_),
        .alpha = c.a,
    };
}

fn rgbaToOklch(c: Rgba) Oklcha {
    const ok = rgbaToOklab(c);
    const a: f64 = ok.a;
    const b: f64 = ok.b;
    const ch = @sqrt(a * a + b * b);
    const powerless = ch < 1e-5;
    const h = if (powerless) 0.0 else mod360(std.math.atan2(b, a) * 180.0 / std.math.pi);
    return .{
        .l = ok.l,
        .c = @floatCast(ch),
        .h = @floatCast(h),
        .alpha = ok.alpha,
        .h_none = powerless,
    };
}

// -----------------------------------------------------------------------------
// Relative Color Syntax evaluation (CSS Color 5)
// -----------------------------------------------------------------------------

fn evalChannelNum(ce: ChannelExpr, ch: [4]f64, pct_scale: f64, is_hue: bool) ?struct { v: f64, none: bool } {
    switch (ce) {
        .none => return .{ .v = 0.0, .none = true },
        .number => |v| return .{ .v = v, .none = false },
        .percent => |p| return .{ .v = @as(f64, p) / 100.0 * pct_scale, .none = false },
        .angle_deg => |d| return .{ .v = d, .none = false },
        .keyword => |k| {
            if (k >= 4) return null;
            return .{ .v = ch[k], .none = false };
        },
        .math => |m| {
            const k = m.evalKindResolved(&ch) orelse return null;
            const v: f64 = switch (k) {
                .number => |n| n,
                .percentage => |p| if (is_hue) return null else p / 100.0 * pct_scale,
                .angle => |a| if (is_hue) a.unit.toDegrees(a.value) else return null,
                else => return null,
            };
            return .{ .v = if (std.math.isNan(v)) 0.0 else v, .none = false };
        },
    }
}

noinline fn evalRelative(rel: RelativeColor, ctx: ResolveCtx, depth: u32) ?Rgba {
    const orig = resolveDepth(rel.origin.*, ctx, depth) orelse return null;
    switch (rel.space) {
        .rgb => {
            const ch = [4]f64{ orig.r * 255.0, orig.g * 255.0, orig.b * 255.0, orig.a };
            const r = evalChannelNum(rel.c0, ch, 255.0, false) orelse return null;
            const g = evalChannelNum(rel.c1, ch, 255.0, false) orelse return null;
            const b = evalChannelNum(rel.c2, ch, 255.0, false) orelse return null;
            const a = if (rel.alpha) |al| (evalChannelNum(al, ch, 1.0, false) orelse return null).v else ch[3];
            return (Rgba{
                .r = @floatCast(r.v / 255.0),
                .g = @floatCast(g.v / 255.0),
                .b = @floatCast(b.v / 255.0),
                .a = @floatCast(a),
            }).clamp01();
        },
        .hsl => {
            const src = rgbaToHsl(orig);
            const ch = [4]f64{ src.h, src.s * 100.0, src.l * 100.0, src.a };
            const h = evalChannelNum(rel.c0, ch, 360.0, true) orelse return null;
            const s = evalChannelNum(rel.c1, ch, 100.0, false) orelse return null;
            const l = evalChannelNum(rel.c2, ch, 100.0, false) orelse return null;
            const a = if (rel.alpha) |al| (evalChannelNum(al, ch, 1.0, false) orelse return null).v else ch[3];
            return hslToRgba(.{
                .h = @floatCast(h.v),
                .s = @floatCast(s.v / 100.0),
                .l = @floatCast(l.v / 100.0),
                .a = @floatCast(a),
                .h_none = h.none,
            }).clamp01();
        },
        .hwb => {
            const src = rgbaToHwb(orig);
            const ch = [4]f64{ src.h, src.w * 100.0, src.b * 100.0, src.a };
            const h = evalChannelNum(rel.c0, ch, 360.0, true) orelse return null;
            const w = evalChannelNum(rel.c1, ch, 100.0, false) orelse return null;
            const b = evalChannelNum(rel.c2, ch, 100.0, false) orelse return null;
            const a = if (rel.alpha) |al| (evalChannelNum(al, ch, 1.0, false) orelse return null).v else ch[3];
            return hwbToRgba(.{
                .h = @floatCast(h.v),
                .w = @floatCast(w.v / 100.0),
                .b = @floatCast(b.v / 100.0),
                .a = @floatCast(a),
                .h_none = h.none,
            }).clamp01();
        },
        .lab => {
            const src = rgbaToLab(orig);
            const ch = [4]f64{ src.l, src.a, src.b, src.alpha };
            const l = evalChannelNum(rel.c0, ch, 100.0, false) orelse return null;
            const a = evalChannelNum(rel.c1, ch, 125.0, false) orelse return null;
            const b = evalChannelNum(rel.c2, ch, 125.0, false) orelse return null;
            const al = if (rel.alpha) |ax| (evalChannelNum(ax, ch, 1.0, false) orelse return null).v else ch[3];
            return labToRgba(.{
                .l = @floatCast(l.v),
                .a = @floatCast(a.v),
                .b = @floatCast(b.v),
                .alpha = @floatCast(al),
            }).clamp01();
        },
        .lch => {
            const src = rgbaToLch(orig);
            const ch = [4]f64{ src.l, src.c, src.h, src.alpha };
            const l = evalChannelNum(rel.c0, ch, 100.0, false) orelse return null;
            const c = evalChannelNum(rel.c1, ch, 150.0, false) orelse return null;
            const h = evalChannelNum(rel.c2, ch, 360.0, true) orelse return null;
            const al = if (rel.alpha) |ax| (evalChannelNum(ax, ch, 1.0, false) orelse return null).v else ch[3];
            return lchToRgba(.{
                .l = @floatCast(l.v),
                .c = @floatCast(@max(0.0, c.v)),
                .h = @floatCast(h.v),
                .alpha = @floatCast(al),
                .h_none = h.none,
            }).clamp01();
        },
        .oklab => {
            const src = rgbaToOklab(orig);
            const ch = [4]f64{ src.l, src.a, src.b, src.alpha };
            const l = evalChannelNum(rel.c0, ch, 1.0, false) orelse return null;
            const a = evalChannelNum(rel.c1, ch, 0.4, false) orelse return null;
            const b = evalChannelNum(rel.c2, ch, 0.4, false) orelse return null;
            const al = if (rel.alpha) |ax| (evalChannelNum(ax, ch, 1.0, false) orelse return null).v else ch[3];
            return oklabToRgba(.{
                .l = @floatCast(l.v),
                .a = @floatCast(a.v),
                .b = @floatCast(b.v),
                .alpha = @floatCast(al),
            }).clamp01();
        },
        .oklch => {
            const src = rgbaToOklch(orig);
            const ch = [4]f64{ src.l, src.c, src.h, src.alpha };
            const l = evalChannelNum(rel.c0, ch, 1.0, false) orelse return null;
            const c = evalChannelNum(rel.c1, ch, 0.4, false) orelse return null;
            const h = evalChannelNum(rel.c2, ch, 360.0, true) orelse return null;
            const al = if (rel.alpha) |ax| (evalChannelNum(ax, ch, 1.0, false) orelse return null).v else ch[3];
            return oklchToRgba(.{
                .l = @floatCast(l.v),
                .c = @floatCast(@max(0.0, c.v)),
                .h = @floatCast(h.v),
                .alpha = @floatCast(al),
                .h_none = h.none,
            }).clamp01();
        },
    }
}

// -----------------------------------------------------------------------------
// color-mix() interpolation across all 8 spaces (CSS Color 4 §12 & Color 5 §3)
// -----------------------------------------------------------------------------

const InterpVec = struct {
    c: [3]f64,
    a: f64,
    none: [3]bool = .{ false, false, false },
};

fn toInterpSpace(rgba: Rgba, space: MixSpace) InterpVec {
    return switch (space) {
        .srgb => .{ .c = .{ rgba.r, rgba.g, rgba.b }, .a = rgba.a },
        .srgb_linear => .{
            .c = .{ srgbToLinear64(rgba.r), srgbToLinear64(rgba.g), srgbToLinear64(rgba.b) },
            .a = rgba.a,
        },
        .hsl => blk: {
            const v = rgbaToHsl(rgba);
            break :blk .{ .c = .{ v.h, v.s, v.l }, .a = v.a, .none = .{ v.h_none, false, false } };
        },
        .hwb => blk: {
            const v = rgbaToHwb(rgba);
            break :blk .{ .c = .{ v.h, v.w, v.b }, .a = v.a, .none = .{ v.h_none, false, false } };
        },
        .lab => blk: {
            const v = rgbaToLab(rgba);
            break :blk .{ .c = .{ v.l, v.a, v.b }, .a = v.alpha };
        },
        .lch => blk: {
            const v = rgbaToLch(rgba);
            break :blk .{ .c = .{ v.l, v.c, v.h }, .a = v.alpha, .none = .{ false, false, v.h_none } };
        },
        .oklab => blk: {
            const v = rgbaToOklab(rgba);
            break :blk .{ .c = .{ v.l, v.a, v.b }, .a = v.alpha };
        },
        .oklch => blk: {
            const v = rgbaToOklch(rgba);
            break :blk .{ .c = .{ v.l, v.c, v.h }, .a = v.alpha, .none = .{ false, false, v.h_none } };
        },
    };
}

fn fromInterpSpace(v: InterpVec, space: MixSpace) Rgba {
    return (switch (space) {
        .srgb => Rgba{
            .r = @floatCast(v.c[0]),
            .g = @floatCast(v.c[1]),
            .b = @floatCast(v.c[2]),
            .a = @floatCast(v.a),
        },
        .srgb_linear => Rgba{
            .r = @floatCast(linearToSrgb64(v.c[0])),
            .g = @floatCast(linearToSrgb64(v.c[1])),
            .b = @floatCast(linearToSrgb64(v.c[2])),
            .a = @floatCast(v.a),
        },
        .hsl => hslToRgba(.{
            .h = @floatCast(v.c[0]),
            .s = @floatCast(v.c[1]),
            .l = @floatCast(v.c[2]),
            .a = @floatCast(v.a),
            .h_none = v.none[0],
        }),
        .hwb => hwbToRgba(.{
            .h = @floatCast(v.c[0]),
            .w = @floatCast(v.c[1]),
            .b = @floatCast(v.c[2]),
            .a = @floatCast(v.a),
            .h_none = v.none[0],
        }),
        .lab => labToRgba(.{
            .l = @floatCast(v.c[0]),
            .a = @floatCast(v.c[1]),
            .b = @floatCast(v.c[2]),
            .alpha = @floatCast(v.a),
        }),
        .lch => lchToRgba(.{
            .l = @floatCast(v.c[0]),
            .c = @floatCast(@max(0.0, v.c[1])),
            .h = @floatCast(v.c[2]),
            .alpha = @floatCast(v.a),
            .h_none = v.none[2],
        }),
        .oklab => oklabToRgba(.{
            .l = @floatCast(v.c[0]),
            .a = @floatCast(v.c[1]),
            .b = @floatCast(v.c[2]),
            .alpha = @floatCast(v.a),
        }),
        .oklch => oklchToRgba(.{
            .l = @floatCast(v.c[0]),
            .c = @floatCast(@max(0.0, v.c[1])),
            .h = @floatCast(v.c[2]),
            .alpha = @floatCast(v.a),
            .h_none = v.none[2],
        }),
    }).clamp01();
}

fn interpHue(h1_in: f64, h2_in: f64, t: f64, method: HueInterpolation) f64 {
    var h1 = mod360(h1_in);
    var h2 = mod360(h2_in);
    switch (method) {
        .shorter => {
            const d = h2 - h1;
            if (d > 180.0) {
                h1 += 360.0;
            } else if (d < -180.0) {
                h2 += 360.0;
            }
        },
        .longer => {
            const d = h2 - h1;
            if (d > 0.0 and d < 180.0) {
                h1 += 360.0;
            } else if (d > -180.0 and d <= 0.0) {
                h2 += 360.0;
            }
        },
        .increasing => {
            if (h2 < h1) h2 += 360.0;
        },
        .decreasing => {
            if (h1 < h2) h1 += 360.0;
        },
    }
    return mod360(h1 + (h2 - h1) * t);
}

noinline fn mixToRgba(m: ColorMix, ctx: ResolveCtx, depth: u32) ?Rgba {
    const a = resolveDepth(m.first.*, ctx, depth) orelse return null;
    const b = resolveDepth(m.second.*, ctx, depth) orelse return null;

    var p1: f64 = if (m.first_pct) |p| p else -1.0;
    var p2: f64 = if (m.second_pct) |p| p else -1.0;
    if (p1 < 0 and p2 < 0) {
        p1 = 50.0;
        p2 = 50.0;
    } else if (p1 < 0) {
        p1 = 100.0 - p2;
    } else if (p2 < 0) {
        p2 = 100.0 - p1;
    }
    const sum = p1 + p2;
    if (sum <= 0.0) return null;
    const alpha_mult: f64 = if (sum < 100.0) sum / 100.0 else 1.0;
    const t: f64 = p2 / sum;
    const w1: f64 = 1.0 - t;
    const w2: f64 = t;

    var va = toInterpSpace(a, m.space);
    var vb = toInterpSpace(b, m.space);

    // Carry forward missing / powerless components
    for (0..3) |i| {
        if (va.none[i] and !vb.none[i]) {
            va.c[i] = vb.c[i];
            va.none[i] = false;
        } else if (vb.none[i] and !va.none[i]) {
            vb.c[i] = va.c[i];
            vb.none[i] = false;
        }
    }

    const hue_idx: ?usize = switch (m.space) {
        .hsl, .hwb => 0,
        .lch, .oklch => 2,
        else => null,
    };

    const a_interp = va.a * w1 + vb.a * w2;
    var out = InterpVec{
        .c = .{ 0, 0, 0 },
        .a = a_interp * alpha_mult,
    };
    for (0..3) |i| {
        if (va.none[i] and vb.none[i]) {
            out.c[i] = 0;
            out.none[i] = true;
            continue;
        }
        if (hue_idx != null and hue_idx.? == i) {
            out.c[i] = interpHue(va.c[i], vb.c[i], t, m.hue_interp);
        } else {
            // Premultiplied alpha interpolation
            if (a_interp > 1e-7) {
                const premul = (va.c[i] * va.a) * w1 + (vb.c[i] * vb.a) * w2;
                out.c[i] = premul / a_interp;
            } else {
                out.c[i] = va.c[i] * w1 + vb.c[i] * w2;
            }
        }
    }
    return fromInterpSpace(out, m.space);
}

fn expectRgb(c: Color, r: f32, g: f32, b: f32, a: f32) !void {
    const rgba = c.toRgba() orelse return error.TestUnexpectedResult;
    try std.testing.expectApproxEqAbs(r, rgba.r, 0.02);
    try std.testing.expectApproxEqAbs(g, rgba.g, 0.02);
    try std.testing.expectApproxEqAbs(b, rgba.b, 0.02);
    try std.testing.expectApproxEqAbs(a, rgba.a, 0.02);
}

test "named hex rgb hsl oklch color-mix" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const red = (try parseFromSource(a, "red")).?;
    try expectRgb(red, 1, 0, 0, 1);

    const trans = (try parseFromSource(a, "transparent")).?;
    try expectRgb(trans, 0, 0, 0, 0);

    try std.testing.expect((try parseFromSource(a, "currentcolor")).? == .current_color);

    const hex = (try parseFromSource(a, "#0f08")).?;
    try expectRgb(hex, 0, 1, 0, @as(f32, 0x88) / 255.0);

    const hex8 = (try parseFromSource(a, "#ff000080")).?;
    try expectRgb(hex8, 1, 0, 0, @as(f32, 0x80) / 255.0);

    const rgb = (try parseFromSource(a, "rgb(255 0 0 / 50%)")).?;
    try expectRgb(rgb, 1, 0, 0, 0.5);

    const rgba_legacy = (try parseFromSource(a, "rgba(0, 128, 0, 1)")).?;
    try expectRgb(rgba_legacy, 0, 128.0 / 255.0, 0, 1);

    const hsl = (try parseFromSource(a, "hsl(120deg 100% 50%)")).?;
    try expectRgb(hsl, 0, 1, 0, 1);
    try std.testing.expect(hsl == .hsl);

    const oklch = (try parseFromSource(a, "oklch(0.628 0.225 29)")).?;
    try std.testing.expect(oklch == .oklch);
    const oklch_rgb = oklch.toRgba().?;
    try std.testing.expect(oklch_rgb.r > 0.8);
    try std.testing.expect(oklch_rgb.g < 0.35);

    const mix = (try parseFromSource(a, "color-mix(in srgb, red 50%, blue)")).?;
    try std.testing.expect(mix == .mix);
    const mixed = mix.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), mixed.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), mixed.b, 0.02);

    const none_rgb = (try parseFromSource(a, "rgb(none 0 255)")).?;
    try expectRgb(none_rgb, 0, 0, 1, 1);
}

test "malformed colors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expect(try parseFromSource(a, "#gg0000") == null);
    try std.testing.expect(try parseFromSource(a, "rgb(1, 2)") == null);
    try std.testing.expect(try parseFromSource(a, "not-a-color") == null);
    try std.testing.expect(try parseFromSource(a, "color-mix(red, blue)") == null);
    try std.testing.expect(try parseFromSource(a, "color-mix(in srgb, red 0%, blue 0%)") == null);
    try std.testing.expect(try parseFromSource(a, "color-mix(in srgb, red -10%, blue 50%)") == null);
    try std.testing.expect(try parseFromSource(a, "color-mix(in srgb longer hue, red, blue)") == null);
    try std.testing.expect(try parseFromSource(a, "oklch(from red r g b)") == null);
    try std.testing.expect(try parseFromSource(a, "light-dark(red)") == null);
}

test "color 5 relative color syntax across all spaces" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // rgb relative with calc on alpha
    const c_rgb = (try parseFromSource(a, "rgb(from rebeccapurple r g b / calc(alpha * 0.5))")).?;
    try expectRgb(c_rgb, 102.0 / 255.0, 51.0 / 255.0, 153.0 / 255.0, 0.5);

    // rgb preserves origin alpha when / alpha omitted
    const c_rgb_keep = (try parseFromSource(a, "rgb(from rgb(255 0 0 / 0.4) r 128 b)")).?;
    try expectRgb(c_rgb_keep, 1.0, 128.0 / 255.0, 0.0, 0.4);

    // hsl rotate hue +120deg: red (0) -> lime (120)
    const c_hsl = (try parseFromSource(a, "hsl(from red calc(h + 120) s l)")).?;
    try expectRgb(c_hsl, 0, 1, 0, 1);

    // hwb identity roundtrip
    const c_hwb = (try parseFromSource(a, "hwb(from #3b82f6 h w b)")).?;
    try expectRgb(c_hwb, 59.0 / 255.0, 130.0 / 255.0, 246.0 / 255.0, 1.0);

    // lab identity roundtrip (tests D65 <-> D50 Bradford accuracy)
    const c_lab = (try parseFromSource(a, "lab(from #3b82f6 l a b)")).?;
    try expectRgb(c_lab, 59.0 / 255.0, 130.0 / 255.0, 246.0 / 255.0, 1.0);

    // lch identity roundtrip
    const c_lch = (try parseFromSource(a, "lch(from #3b82f6 l c h)")).?;
    try expectRgb(c_lch, 59.0 / 255.0, 130.0 / 255.0, 246.0 / 255.0, 1.0);

    // oklab identity roundtrip
    const c_oklab = (try parseFromSource(a, "oklab(from #3b82f6 l a b)")).?;
    try expectRgb(c_oklab, 59.0 / 255.0, 130.0 / 255.0, 246.0 / 255.0, 1.0);

    // oklch with calc(l + 0.1) and alpha override
    const orig_blue = (try parseFromSource(a, "#3b82f6")).?.toRgba().?;
    const c_oklch = (try parseFromSource(a, "oklch(from #3b82f6 calc(l + 0.1) c h / 0.8)")).?;
    const r_ok = c_oklch.toRgba().?;
    try std.testing.expect(r_ok.r > orig_blue.r);
    try std.testing.expect(r_ok.g > orig_blue.g);
    try std.testing.expectApproxEqAbs(@as(f32, 0.8), r_ok.a, 1e-4);

    // none channel in relative color
    const c_none = (try parseFromSource(a, "rgb(from red none g b)")).?;
    try expectRgb(c_none, 0, 0, 0, 1);

    // from currentcolor defers until ResolveCtx provides current_color
    const c_cc = (try parseFromSource(a, "oklch(from currentcolor l c h / 0.5)")).?;
    try std.testing.expect(c_cc.toRgba() == null);
    const resolved = c_cc.resolve(.{ .current_color = .{ .r = 1, .g = 0, .b = 0, .a = 1 } }).?;
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), resolved.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), resolved.g, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), resolved.a, 0.01);
}

test "color 5 color-mix spaces hue interpolation and alpha multiplier" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // p1 + p2 < 100%: alpha multiplier = 0.4
    const sub100 = (try parseFromSource(a, "color-mix(in srgb, red 20%, blue 20%)")).?;
    try expectRgb(sub100, 0.5, 0, 0.5, 0.4);

    // HSL hue interpolation methods between red (0deg) and blue (240deg):
    // shorter -> 300deg (magenta: 1, 0, 1)
    const hsl_short = (try parseFromSource(a, "color-mix(in hsl shorter hue, red, blue)")).?;
    try expectRgb(hsl_short, 1, 0, 1, 1);

    // longer -> 120deg (lime: 0, 1, 0)
    const hsl_long = (try parseFromSource(a, "color-mix(in hsl longer hue, red, blue)")).?;
    try expectRgb(hsl_long, 0, 1, 0, 1);

    // increasing -> 120deg (lime: 0, 1, 0)
    const hsl_inc = (try parseFromSource(a, "color-mix(in hsl increasing hue, red, blue)")).?;
    try expectRgb(hsl_inc, 0, 1, 0, 1);

    // decreasing -> 300deg (magenta: 1, 0, 1)
    const hsl_dec = (try parseFromSource(a, "color-mix(in hsl decreasing hue, red, blue)")).?;
    try expectRgb(hsl_dec, 1, 0, 1, 1);

    // oklch shorter vs longer differ significantly (green vs magenta region)
    const ok_short = (try parseFromSource(a, "color-mix(in oklch shorter hue, red, blue)")).?.toRgba().?;
    const ok_long = (try parseFromSource(a, "color-mix(in oklch longer hue, red, blue)")).?.toRgba().?;
    try std.testing.expect(ok_long.g > ok_short.g + 0.3);

    // Premultiplied alpha: transparent + red 50% -> rgb(255 0 0 / 0.5), NOT rgb(128 0 0 / 0.5)
    const premul = (try parseFromSource(a, "color-mix(in srgb, red, transparent)")).?;
    try expectRgb(premul, 1, 0, 0, 0.5);

    // srgb-linear, hwb, lab, lch, oklab all produce valid results
    for ([_][]const u8{
        "color-mix(in srgb-linear, red, blue)",
        "color-mix(in hwb, red, blue)",
        "color-mix(in lab, red, blue)",
        "color-mix(in lch, red, blue)",
        "color-mix(in oklab, red, blue)",
    }) |expr| {
        const c = (try parseFromSource(a, expr)).?;
        try std.testing.expect(c.toRgba() != null);
    }
}

test "color 5 light-dark resolution and nesting" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const ld = (try parseFromSource(a, "light-dark(white, black)")).?;
    try std.testing.expect(ld.toRgba() == null);
    const l_rgb = ld.resolve(.{ .is_dark = false }).?;
    const d_rgb = ld.resolve(.{ .is_dark = true }).?;
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), l_rgb.r, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), d_rgb.r, 1e-4);

    // Nested inside color-mix()
    const nested = (try parseFromSource(a, "color-mix(in srgb, light-dark(red, blue), white)")).?;
    const nl = nested.resolve(.{ .is_dark = false }).?;
    const nd = nested.resolve(.{ .is_dark = true }).?;
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), nl.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), nl.b, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), nd.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), nd.b, 0.02);
}
