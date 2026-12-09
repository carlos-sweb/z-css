//! Deterministic stress tests and Zig 0.17 fuzz smoke for hostile CSS.
const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const parser = @import("parser.zig");
const selector = @import("selector.zig");
const matcher = @import("matcher.zig");
const cssom = @import("cssom.zig");
const cascade = @import("cascade.zig");
const limits = @import("limits.zig");

fn feedPipeline(gpa: std.mem.Allocator, css: []const u8) !void {
    const pre = try tokenizer.preprocess(gpa, css);
    defer gpa.free(pre);
    const tokens = try tokenizer.tokenizeAll(gpa, pre);
    defer gpa.free(tokens);

    var ast = try parser.parseStylesheet(gpa, css);
    defer ast.deinit();

    var sel_arena = std.heap.ArenaAllocator.init(gpa);
    defer sel_arena.deinit();
    _ = selector.parseSelectorList(sel_arena.allocator(), css) catch {};

    var om = try cssom.parse(gpa, css);
    defer om.deinit();

    const vt = matcher.DomVTable{};
    var dummy: u8 = 0;
    var st = cascade.compute(gpa, .{
        .sheets = &.{.{ .sheet = &om, .origin = .author }},
        .vtable = &vt,
        .node = @ptrCast(&dummy),
    }) catch return;
    defer st.deinit();
}

pub fn runStress(gpa: std.mem.Allocator, iters: u32, seed: u64) !void {
    var prng = std.Random.DefaultPrng.init(seed);
    const rng = prng.random();

    const snippets = [_][]const u8{
        "div{color:red}",
        "@media screen{a{color:blue}}",
        ":is(.x,:not(y)){}",
        "x{width:calc(1px + 2em)}",
        "--a:var(--b, 1px);",
        "/* comment",
        "'open",
        "@layer a.b{div{}}",
        "&.x{color:green}",
        "@property --x{syntax:'<length>';inherits:false;initial-value:4px;}",
        "@container (width >= 100px){a{width:10cqw}}",
        "@scope (.a) to (> .b){:scope{color:light-dark(red,blue)}}",
        "@starting-style{div{opacity:0}}",
        "a{color:oklch(from #3b82f6 calc(l + 0.1) c h / 0.8)}",
        "a{color:color-mix(in oklch longer hue, red 20%, blue 20%)}",
        "a{width:hypot(round(up,11px,5px),abs(-4px))}",
    };

    var buf: [400]u8 = undefined;
    var i: u32 = 0;
    while (i < iters) : (i += 1) {
        const n = rng.intRangeAtMost(usize, 0, buf.len);
        rng.bytes(buf[0..n]);
        if (n > 8 and rng.boolean()) {
            const snip = snippets[rng.intRangeLessThan(usize, 0, snippets.len)];
            const copy_n = @min(snip.len, n);
            @memcpy(buf[0..copy_n], snip[0..copy_n]);
        }
        if (n > 0 and rng.boolean()) buf[rng.intRangeLessThan(usize, 0, n)] = 0;
        if (n > 1 and rng.boolean()) buf[rng.intRangeLessThan(usize, 0, n)] = 0xFF;
        try feedPipeline(gpa, buf[0..n]);
    }
}

pub fn runPathological(gpa: std.mem.Allocator) !void {
    const braces: [1000]u8 = @splat('{');
    try feedPipeline(gpa, &braces);
    try feedPipeline(gpa, "");
    try feedPipeline(gpa, "\x00\x00\x00");
    try feedPipeline(gpa, "\xff\xfe\x80div{color:red}");
    try runModernPathological(gpa);
}

fn runModernPathological(gpa: std.mem.Allocator) !void {
    // 1. Corrupted @property syntax strings & descriptors
    try feedPipeline(gpa,
        \\@property --bad1 { syntax: "<length> | <color>+++###"; inherits: maybe; initial-value: 1em; }
        \\@property --bad2 { syntax: "<><><><>"; inherits: true; initial-value: var(--x); }
        \\@property not-custom { syntax: "*"; inherits: false; }
        \\@property --empty { syntax: ""; inherits: false; initial-value: ; }
        \\@property --huge { syntax: "<length> | <length> | <unknown-type-name>"; inherits: false; initial-value: round(up, 1px, 0px); }
    );

    // 2. Deeply nested @container parens & range queries (200 levels)
    {
        var css: std.ArrayList(u8) = .empty;
        defer css.deinit(gpa);
        try css.appendSlice(gpa, "@container ");
        var i: usize = 0;
        while (i < 200) : (i += 1) try css.appendSlice(gpa, "((");
        try css.appendSlice(gpa, "100px <= width <= 800px) and style((--a: 1) and not (--b: 2))");
        i = 0;
        while (i < 200) : (i += 1) try css.appendSlice(gpa, "))");
        try css.appendSlice(gpa, " { a { width: 10cqw; } }");
        try feedPipeline(gpa, css.items);
    }

    // 3. Extreme nested @scope (.a) to (.b) x 200
    {
        var css: std.ArrayList(u8) = .empty;
        defer css.deinit(gpa);
        var i: usize = 0;
        while (i < 200) : (i += 1) try css.appendSlice(gpa, "@scope (.a) to (.b) { ");
        try css.appendSlice(gpa, ":scope > p { color: red; }");
        i = 0;
        while (i < 200) : (i += 1) try css.appendSlice(gpa, " }");
        try feedPipeline(gpa, css.items);
    }

    // 4. Deeply nested relative colors: oklch(from oklch(from ...)) x 200
    {
        var css: std.ArrayList(u8) = .empty;
        defer css.deinit(gpa);
        try css.appendSlice(gpa, "a { color: ");
        var i: usize = 0;
        while (i < 200) : (i += 1) try css.appendSlice(gpa, "oklch(from ");
        try css.appendSlice(gpa, "#3b82f6");
        i = 0;
        while (i < 200) : (i += 1) try css.appendSlice(gpa, " calc(l + 0.01) c h)");
        try css.appendSlice(gpa, "; }");
        try feedPipeline(gpa, css.items);
    }

    // 5. Recursive color-mix() and light-dark() x 200
    {
        var css: std.ArrayList(u8) = .empty;
        defer css.deinit(gpa);
        try css.appendSlice(gpa, "a { color: ");
        var i: usize = 0;
        while (i < 200) : (i += 1) try css.appendSlice(gpa, "color-mix(in oklch longer hue, ");
        try css.appendSlice(gpa, "red");
        i = 0;
        while (i < 200) : (i += 1) try css.appendSlice(gpa, ", blue)");
        try css.appendSlice(gpa, "; background-color: ");
        i = 0;
        while (i < 200) : (i += 1) try css.appendSlice(gpa, "light-dark(");
        try css.appendSlice(gpa, "white");
        i = 0;
        while (i < 200) : (i += 1) try css.appendSlice(gpa, ", black)");
        try css.appendSlice(gpa, "; }");
        try feedPipeline(gpa, css.items);
    }

    // 6. Deeply nested round() / hypot() / atan2() x 500 levels
    {
        var css: std.ArrayList(u8) = .empty;
        defer css.deinit(gpa);
        try css.appendSlice(gpa, "a { width: ");
        var i: usize = 0;
        while (i < 500) : (i += 1) {
            if (i % 2 == 0) {
                try css.appendSlice(gpa, "round(up, ");
            } else {
                try css.appendSlice(gpa, "hypot(1px, ");
            }
        }
        try css.appendSlice(gpa, "2px");
        i = 0;
        while (i < 500) : (i += 1) {
            if ((499 - i) % 2 == 0) {
                try css.appendSlice(gpa, ", 5px)");
            } else {
                try css.appendSlice(gpa, ")");
            }
        }
        try css.appendSlice(gpa, "; opacity: ");
        i = 0;
        while (i < 500) : (i += 1) try css.appendSlice(gpa, "sin(atan2(");
        try css.appendSlice(gpa, "1");
        i = 0;
        while (i < 500) : (i += 1) try css.appendSlice(gpa, ", 1))");
        try css.appendSlice(gpa, "; }");
        try feedPipeline(gpa, css.items);
    }
}

test "deterministic random css stress 1000 inputs" {
    try runStress(std.testing.allocator, 1000, 0x5A17_F00D);
}

test "pathological 1000 unclosed braces" {
    const gpa = std.testing.allocator;
    const braces: [1000]u8 = @splat('{');
    try feedPipeline(gpa, &braces);
}

test "pathological 1000 nested calc parens" {
    const gpa = std.testing.allocator;
    var css: std.ArrayList(u8) = .empty;
    defer css.deinit(gpa);
    try css.appendSlice(gpa, "a{width:calc(");
    var i: usize = 0;
    while (i < 1000) : (i += 1) try css.append(gpa, '(');
    try css.appendSlice(gpa, "1px");
    i = 0;
    while (i < 1000) : (i += 1) try css.append(gpa, ')');
    try css.appendSlice(gpa, ");}");
    try feedPipeline(gpa, css.items);
}

test "pathological 500 nested :is(" {
    const gpa = std.testing.allocator;
    var css: std.ArrayList(u8) = .empty;
    defer css.deinit(gpa);
    var i: usize = 0;
    while (i < 500) : (i += 1) try css.appendSlice(gpa, ":is(");
    try css.append(gpa, '*');
    i = 0;
    while (i < 500) : (i += 1) try css.append(gpa, ')');
    try css.appendSlice(gpa, "{color:red}");
    try feedPipeline(gpa, css.items);
}

test "pathological nul 0xff and empty" {
    const gpa = std.testing.allocator;
    try feedPipeline(gpa, "");
    try feedPipeline(gpa, "\x00\x00\x00");
    try feedPipeline(gpa, "\xff\xfe\x80div{color:red}");
}

test "pathological 500 chained var()" {
    const gpa = std.testing.allocator;
    var css: std.ArrayList(u8) = .empty;
    defer css.deinit(gpa);
    try css.appendSlice(gpa, "div{--v0:1px;");
    var i: usize = 1;
    while (i < 500) : (i += 1) {
        var tmp: [48]u8 = undefined;
        const piece = std.fmt.bufPrint(&tmp, "--v{d}:var(--v{d});", .{ i, i - 1 }) catch continue;
        try css.appendSlice(gpa, piece);
    }
    try css.appendSlice(gpa, "width:var(--v499);}");
    try feedPipeline(gpa, css.items);
}

test "pathological modern @property @container @scope color-5 and values-4" {
    try runModernPathological(std.testing.allocator);
}

fn fuzzOne(_: void, smith: *std.testing.Smith) !void {
    var buf: [256]u8 = undefined;
    const n = smith.slice(&buf);
    try feedPipeline(std.testing.allocator, buf[0..n]);
}

test "std.testing.fuzz css pipeline smoke" {
    try std.testing.fuzz({}, fuzzOne, .{
        .corpus = &.{
            "a{color:red}",
            "@media all{div{}}",
            ":is(:where(*)){}",
            "x{width:var(--n,1px)}",
            "@property --x{syntax:'<color>';inherits:false;initial-value:red;}",
            "@container (width >= 200px){a{width:50cqw}}",
            "@scope (.card) to (> .stop){.t{color:light-dark(black,white)}}",
            "@starting-style{.t{opacity:0}}",
            "a{color:oklch(from currentcolor calc(l + 0.1) c h / 0.5);width:round(up,hypot(3px,4px),2px)}",
            "\x00\xff{",
        },
    });
}

test "limits are the documented caps" {
    try std.testing.expectEqual(@as(u32, 128), limits.MAX_PARSE_DEPTH);
    try std.testing.expectEqual(@as(u32, 64), limits.MAX_SELECTOR_DEPTH);
    try std.testing.expectEqual(@as(u32, 64), limits.MAX_CALC_DEPTH);
    try std.testing.expectEqual(@as(u32, 64), limits.MAX_VAR_DEPTH);
}
