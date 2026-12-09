//! ReleaseFast benchmark runner: tokenizer, parser, CSSOM, matching, cascade.
const std = @import("std");
const Io = std.Io;
const z_css = @import("z_css");

const usage =
    \\z-css bench — ReleaseFast throughput of tokenizer/parser/CSSOM/match/cascade
    \\
    \\Usage:
    \\  zig build bench -- [--iters N] [--file path.css] [--dump path.css]
    \\
    \\Without --file, a deterministic ~500 KB stylesheet is generated in memory.
    \\--dump writes that generated sheet to path and exits (no timing).
    \\
;

const target_bytes: usize = 500 * 1024;
const cascade_rules: usize = 500;
const dom_count: usize = 200;
const default_iters: usize = 20;
const warmup_iters: usize = 3;

const BenchNode = struct {
    tag: []const u8,
    id: []const u8 = "",
    class_name: []const u8 = "",
    attr_name: []const u8 = "",
    attr_value: []const u8 = "",
    parent: ?*BenchNode = null,
    prev: ?*BenchNode = null,
    next: ?*BenchNode = null,
    first_child: ?*BenchNode = null,
    empty: bool = true,
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const gpa = init.gpa;
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);

    var iters: usize = default_iters;
    var file_path: ?[]const u8 = null;
    var dump_path: ?[]const u8 = null;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            try writeAll(io, usage);
            return;
        } else if (std.mem.eql(u8, arg, "--iters")) {
            i += 1;
            if (i >= args.len) {
                try writeAll(io, "missing value for --iters\n");
                return;
            }
            iters = std.fmt.parseInt(usize, args[i], 10) catch {
                try writeAll(io, "invalid --iters\n");
                return;
            };
            if (iters == 0) iters = 1;
        } else if (std.mem.eql(u8, arg, "--file")) {
            i += 1;
            if (i >= args.len) {
                try writeAll(io, "missing value for --file\n");
                return;
            }
            file_path = args[i];
        } else if (std.mem.eql(u8, arg, "--dump")) {
            i += 1;
            if (i >= args.len) {
                try writeAll(io, "missing value for --dump\n");
                return;
            }
            dump_path = args[i];
        } else if (arg.len > 0 and arg[0] == '-') {
            try writeAll(io, "unknown flag; try --help\n");
            return;
        } else {
            file_path = arg;
        }
    }

    if (dump_path) |p| {
        const generated = try generateStylesheet(arena, target_bytes);
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = p, .data = generated.css });
        var dump_buf: [256]u8 = undefined;
        var dump_w: Io.File.Writer = .init(.stdout(), io, &dump_buf);
        try dump_w.interface.print("wrote {d} bytes ({d} rules) to {s}\n", .{
            generated.css.len,
            generated.rules,
            p,
        });
        try dump_w.interface.flush();
        return;
    }

    var generated_info: Generated = undefined;
    const payload: []const u8 = if (file_path) |p|
        try std.Io.Dir.cwd().readFileAlloc(io, p, arena, .limited(16 * 1024 * 1024))
    else blk: {
        generated_info = try generateStylesheet(arena, target_bytes);
        break :blk generated_info.css;
    };

    const cascade_css = try generateCascadeSheet(arena, cascade_rules);
    const dom = try buildDom(arena, dom_count);

    var stdout_buf: [4096]u8 = undefined;
    var stdout_w: Io.File.Writer = .init(.stdout(), io, &stdout_buf);
    const w = &stdout_w.interface;

    try w.print("z-css bench  (ReleaseFast)\n", .{});
    try w.print("payload: {d:.1} KB", .{@as(f64, @floatFromInt(payload.len)) / 1024.0});
    if (file_path) |p| {
        try w.print("  from {s}\n", .{p});
    } else {
        try w.print("  {d} generated rules\n", .{generated_info.rules});
    }
    try w.print("dom:     {d} elements\n", .{dom.nodes.len});
    try w.print("cascade: {d} rules, {d} bytes\n", .{ cascade_rules, cascade_css.len });
    try w.print("iters:   {d}  (warmup {d})\n\n", .{ iters, warmup_iters });

    try w.print("{s:<22} {s:>12}  {s}\n", .{ "benchmark", "ms/iter", "throughput" });
    try w.print("{s:<22} {s:>12}  {s}\n", .{ "----------------------", "------------", "---------------------------" });

    const tok = try benchTokenizer(gpa, io, payload, iters);
    try w.print("{s:<22} {d:>9.2} ms  {d:.1} MB/s  {d:.1} ns/token\n", .{
        "tokenizer",
        tok.ms_per_iter,
        tok.mb_s,
        tok.ns_per_unit,
    });

    const par = try benchParser(gpa, io, payload, iters);
    try w.print("{s:<22} {d:>9.2} ms  {d:.1} MB/s  {d:.0} rules/sheet\n", .{
        "parser (syntax 3)",
        par.ms_per_iter,
        par.mb_s,
        par.extra,
    });

    const om = try benchCssom(gpa, io, payload, iters);
    try w.print("{s:<22} {d:>9.2} ms  {d:.1} MB/s  {d:.0} rules/sheet\n", .{
        "cssom (sel+props)",
        om.ms_per_iter,
        om.mb_s,
        om.extra,
    });

    const mat = try benchMatching(gpa, io, &dom, iters);
    try w.print("{s:<22} {d:>9.2} ms  {d:.1} ns/eval  {d:.2} M eval/s\n", .{
        "selector matching",
        mat.ms_per_iter,
        mat.ns_per_unit,
        mat.mb_s,
    });

    const cas = try benchCascade(gpa, io, cascade_css, &dom, iters);
    try w.print("{s:<22} {d:>9.2} ms  (once)\n", .{
        "cascade index init",
        cas.extra,
    });
    try w.print("{s:<22} {d:>9.2} ms  {d:.1} us/el  {d:.0} el/s\n", .{
        "cascade + computed",
        cas.ms_per_iter,
        cas.ns_per_unit,
        cas.mb_s,
    });

    try stdout_w.interface.flush();
}

const Row = struct {
    ms_per_iter: f64,
    mb_s: f64,
    ns_per_unit: f64,
    extra: f64 = 0,
};

fn nowNs(io: Io) i96 {
    return Io.Clock.awake.now(io).nanoseconds;
}

fn elapsed(start: i96, end: i96) u64 {
    const d = end - start;
    if (d <= 0) return 1;
    return @intCast(d);
}

fn benchTokenizer(gpa: std.mem.Allocator, io: Io, css: []const u8, iters: usize) !Row {
    var token_count: usize = 0;
    var w: usize = 0;
    while (w < warmup_iters) : (w += 1) {
        const tokens = try z_css.tokenize(gpa, css);
        token_count = tokens.len;
        std.mem.doNotOptimizeAway(tokens.len);
        gpa.free(tokens);
    }
    const t0 = nowNs(io);
    var n: usize = 0;
    while (n < iters) : (n += 1) {
        const tokens = try z_css.tokenize(gpa, css);
        std.mem.doNotOptimizeAway(tokens[0].kind);
        std.mem.doNotOptimizeAway(tokens.len);
        token_count = tokens.len;
        gpa.free(tokens);
    }
    const ns = elapsed(t0, nowNs(io));
    const secs = @as(f64, @floatFromInt(ns)) / @as(f64, std.time.ns_per_s);
    const bytes = @as(f64, @floatFromInt(css.len * iters));
    const toks = @as(f64, @floatFromInt(token_count * iters));
    return .{
        .ms_per_iter = (@as(f64, @floatFromInt(ns)) / @as(f64, @floatFromInt(iters))) / 1e6,
        .mb_s = (bytes / secs) / 1e6,
        .ns_per_unit = @as(f64, @floatFromInt(ns)) / toks,
        .extra = @floatFromInt(token_count),
    };
}

fn benchParser(gpa: std.mem.Allocator, io: Io, css: []const u8, iters: usize) !Row {
    var rules: usize = 0;
    var w: usize = 0;
    while (w < warmup_iters) : (w += 1) {
        var sheet = try z_css.parseStylesheet(gpa, css);
        rules = sheet.rules.len;
        std.mem.doNotOptimizeAway(sheet.rules.len);
        sheet.deinit();
    }
    const t0 = nowNs(io);
    var n: usize = 0;
    while (n < iters) : (n += 1) {
        var sheet = try z_css.parseStylesheet(gpa, css);
        std.mem.doNotOptimizeAway(sheet.rules.len);
        rules = sheet.rules.len;
        sheet.deinit();
    }
    const ns = elapsed(t0, nowNs(io));
    const secs = @as(f64, @floatFromInt(ns)) / @as(f64, std.time.ns_per_s);
    const bytes = @as(f64, @floatFromInt(css.len * iters));
    return .{
        .ms_per_iter = (@as(f64, @floatFromInt(ns)) / @as(f64, @floatFromInt(iters))) / 1e6,
        .mb_s = (bytes / secs) / 1e6,
        .ns_per_unit = 0,
        .extra = @floatFromInt(rules),
    };
}

fn benchCssom(gpa: std.mem.Allocator, io: Io, css: []const u8, iters: usize) !Row {
    var rules: usize = 0;
    var w: usize = 0;
    while (w < warmup_iters) : (w += 1) {
        var sheet = try z_css.parseCssom(gpa, css);
        rules = sheet.rules.len;
        std.mem.doNotOptimizeAway(sheet.rules.len);
        sheet.deinit();
    }
    const t0 = nowNs(io);
    var n: usize = 0;
    while (n < iters) : (n += 1) {
        var sheet = try z_css.parseCssom(gpa, css);
        std.mem.doNotOptimizeAway(sheet.rules.len);
        rules = sheet.rules.len;
        sheet.deinit();
    }
    const ns = elapsed(t0, nowNs(io));
    const secs = @as(f64, @floatFromInt(ns)) / @as(f64, std.time.ns_per_s);
    const bytes = @as(f64, @floatFromInt(css.len * iters));
    return .{
        .ms_per_iter = (@as(f64, @floatFromInt(ns)) / @as(f64, @floatFromInt(iters))) / 1e6,
        .mb_s = (bytes / secs) / 1e6,
        .ns_per_unit = 0,
        .extra = @floatFromInt(rules),
    };
}

const match_selectors = [_][]const u8{
    "section > .card:nth-child(2n+1)",
    ".card.primary",
    "#hero",
    "article.item",
    "div.card",
    "a.link",
};

fn benchMatching(gpa: std.mem.Allocator, io: Io, dom: *const Dom, iters: usize) !Row {
    var lists: [match_selectors.len]z_css.SelectorList = undefined;
    var arenas: [match_selectors.len]std.heap.ArenaAllocator = undefined;
    for (match_selectors, 0..) |src, i| {
        arenas[i] = std.heap.ArenaAllocator.init(gpa);
        lists[i] = (try z_css.parseSelectorList(arenas[i].allocator(), src)) orelse {
            return error.InvalidSelector;
        };
    }
    defer for (&arenas) |*a| a.deinit();

    const evals_per_iter = match_selectors.len * dom.nodes.len;
    var hits: usize = 0;

    var w: usize = 0;
    while (w < warmup_iters) : (w += 1) {
        hits = runMatches(&lists, dom);
        std.mem.doNotOptimizeAway(hits);
    }
    const t0 = nowNs(io);
    var n: usize = 0;
    while (n < iters) : (n += 1) {
        hits = runMatches(&lists, dom);
        std.mem.doNotOptimizeAway(hits);
    }
    const ns = elapsed(t0, nowNs(io));
    const secs = @as(f64, @floatFromInt(ns)) / @as(f64, std.time.ns_per_s);
    const evals = @as(f64, @floatFromInt(evals_per_iter * iters));
    return .{
        .ms_per_iter = (@as(f64, @floatFromInt(ns)) / @as(f64, @floatFromInt(iters))) / 1e6,
        .mb_s = (evals / secs) / 1e6,
        .ns_per_unit = @as(f64, @floatFromInt(ns)) / evals,
    };
}

fn runMatches(lists: []const z_css.SelectorList, dom: *const Dom) usize {
    var hits: usize = 0;
    for (lists) |list| {
        for (dom.nodes) |*node| {
            if (z_css.matches(list, &dom.vtable, @ptrCast(node), null, null)) hits += 1;
        }
    }
    return hits;
}

fn benchCascade(gpa: std.mem.Allocator, io: Io, css: []const u8, dom: *const Dom, iters: usize) !Row {
    var sheet = try z_css.parseCssom(gpa, css);
    defer sheet.deinit();
    const sheets = [_]z_css.SheetRef{.{ .sheet = &sheet, .origin = .author }};

    const t_idx0 = nowNs(io);
    var index = try z_css.CascadeIndex.init(gpa, &sheets, .{});
    const index_ms = @as(f64, @floatFromInt(elapsed(t_idx0, nowNs(io)))) / 1e6;
    defer index.deinit();

    var w: usize = 0;
    while (w < warmup_iters) : (w += 1) {
        try runCascadeIndexed(gpa, &index, dom);
    }
    const t0 = nowNs(io);
    var n: usize = 0;
    while (n < iters) : (n += 1) {
        try runCascadeIndexed(gpa, &index, dom);
    }
    const ns = elapsed(t0, nowNs(io));
    const secs = @as(f64, @floatFromInt(ns)) / @as(f64, std.time.ns_per_s);
    const els = @as(f64, @floatFromInt(dom.nodes.len * iters));
    const us_per_el = (@as(f64, @floatFromInt(ns)) / els) / 1e3;
    return .{
        .ms_per_iter = (@as(f64, @floatFromInt(ns)) / @as(f64, @floatFromInt(iters))) / 1e6,
        .mb_s = els / secs,
        .ns_per_unit = us_per_el,
        .extra = index_ms,
    };
}

fn runCascadeIndexed(gpa: std.mem.Allocator, index: *z_css.CascadeIndex, dom: *const Dom) !void {
    var styles = try gpa.alloc(?z_css.ComputedStyle, dom.nodes.len);
    defer {
        for (styles) |*slot| {
            if (slot.*) |*st| st.deinit();
        }
        gpa.free(styles);
    }
    @memset(styles, null);

    for (dom.nodes, 0..) |*node, i| {
        const parent_style: ?*const z_css.ComputedStyle = if (node.parent) |p| blk: {
            const pi = nodeIndex(dom, p);
            break :blk if (styles[pi]) |*st| st else null;
        } else null;
        const st = try index.computeStyle(gpa, .{
            .sheets = &.{},
            .vtable = &dom.vtable,
            .node = @ptrCast(node),
            .parent = parent_style,
        });
        std.mem.doNotOptimizeAway(st.font_size_px);
        std.mem.doNotOptimizeAway(st.color_rgba.r);
        styles[i] = st;
    }
}

fn nodeIndex(dom: *const Dom, node: *BenchNode) usize {
    const base: usize = @intFromPtr(&dom.nodes[0]);
    const p: usize = @intFromPtr(node);
    return (p - base) / @sizeOf(BenchNode);
}

const Generated = struct { css: []u8, rules: usize };

fn generateStylesheet(allocator: std.mem.Allocator, min_bytes: usize) !Generated {
    var aw: std.Io.Writer.Allocating = .init(allocator);
    errdefer aw.deinit();
    const w = &aw.writer;
    try w.writeAll(
        \\@layer base, theme, components;
        \\:root {
        \\  --accent: oklch(0.72 0.14 40);
        \\  --space: 8px;
        \\  --ink: oklch(0.2 0.02 250);
        \\}
        \\@layer base {
        \\  html, body { margin: 0; padding: 0; font: 16px/1.4 system-ui, sans-serif; color: var(--ink); }
        \\}
        \\
    );
    var rules: usize = 3;
    var i: usize = 0;
    while (aw.written().len < min_bytes) : (i += 1) {
        const hue = @as(u32, @intCast(i % 360));
        const px = @as(u32, @intCast(4 + (i % 24)));
        switch (i % 5) {
            0 => {
                try w.print(
                    \\section.wrap-{d} > .card:nth-child(2n+1) {{
                    \\  margin: {d}px {d}px;
                    \\  padding: calc(var(--space) + 1px);
                    \\  color: oklch(0.55 0.12 {d});
                    \\  background: linear-gradient(oklch(0.9 0.05 {d}), oklch(0.8 0.08 {d}));
                    \\  border: 1px solid var(--accent);
                    \\  font: italic 14px/1.3 Georgia, serif;
                    \\}}
                    \\
                , .{ i, px, px + 2, hue, hue, hue });
                rules += 1;
            },
            1 => {
                try w.print(
                    \\@media (min-width: {d}px) {{
                    \\  .item-{d} {{ width: {d}px; min-height: {d}px; }}
                    \\}}
                    \\
                , .{ 400 + (i % 800), i, 40 + (i % 360), px * 4 });
                rules += 1;
            },
            2 => {
                try w.print(
                    \\@layer components {{
                    \\  .btn-{d} {{
                    \\    display: flex;
                    \\    &.primary {{ color: var(--accent); transform: translate(1px, 2px); }}
                    \\  }}
                    \\}}
                    \\
                , .{i});
                rules += 2;
            },
            3 => {
                try w.print(
                    \\article#c{d}.card {{
                    \\  letter-spacing: 0.02em;
                    \\  cursor: pointer;
                    \\  box-shadow: 0 1px {d}px oklch(0.2 0.02 250 / 0.2);
                    \\  transition: color 0.2s cubic-bezier(0.4, 0, 0.2, 1);
                    \\}}
                    \\
                , .{ i, px });
                rules += 1;
            },
            else => {
                try w.print(
                    \\.grid-{d} {{
                    \\  display: grid;
                    \\  grid-template-columns: 1fr 2fr;
                    \\  place-items: center start;
                    \\  gap: {d}px;
                    \\  aspect-ratio: 16 / 9;
                    \\}}
                    \\
                , .{ i, px });
                rules += 1;
            },
        }
    }
    return .{ .css = try aw.toOwnedSlice(), .rules = rules };
}

fn generateCascadeSheet(allocator: std.mem.Allocator, n_rules: usize) ![]u8 {
    var aw: std.Io.Writer.Allocating = .init(allocator);
    errdefer aw.deinit();
    const w = &aw.writer;
    try w.writeAll(":root { --accent: oklch(0.7 0.1 40); color: navy; }\n");
    var i: usize = 0;
    while (i < n_rules) : (i += 1) {
        try w.print(
            \\.card.item-{d}, article#c{d} {{
            \\  margin: {d}px;
            \\  color: var(--accent);
            \\  font-size: 14px;
            \\}}
            \\
        , .{ i % 40, i % 180, 1 + (i % 8) });
    }
    try w.writeAll("section > .card { padding: 4px 8px; }\ndiv, span, a { cursor: pointer; }\n");
    return aw.toOwnedSlice();
}

const Dom = struct {
    nodes: []BenchNode,
    vtable: z_css.DomVTable,
};

fn buildDom(allocator: std.mem.Allocator, count: usize) !Dom {
    const nodes = try allocator.alloc(BenchNode, count);
    const tags = [_][]const u8{ "html", "body", "section", "article", "div", "span", "a", "nav" };
    const classes = [_][]const u8{ "card item", "card primary", "wrap", "item", "btn primary", "link" };

    for (nodes, 0..) |*n, i| {
        n.* = .{
            .tag = tags[i % tags.len],
            .id = "",
            .class_name = classes[i % classes.len],
            .attr_name = "data-i",
            .attr_value = "",
            .empty = true,
        };
    }
    nodes[0].tag = "html";
    nodes[0].id = "";
    nodes[1].tag = "body";
    nodes[2].tag = "header";
    nodes[2].id = "hero";
    nodes[2].class_name = "banner";

    for (nodes[3..], 3..) |*n, i| {
        n.tag = if (i % 7 == 0) "section" else if (i % 3 == 0) "article" else "div";
        if (i % 5 == 0) n.class_name = "card primary";
        if (i % 4 == 0) n.class_name = "card item";
    }

    const id_store = try allocator.alloc([8]u8, count);
    const val_store = try allocator.alloc([8]u8, count);
    for (nodes, 0..) |*n, i| {
        const id_s = std.fmt.bufPrint(&id_store[i], "c{d}", .{i}) catch "c";
        n.id = try allocator.dupe(u8, id_s);
        const v_s = std.fmt.bufPrint(&val_store[i], "{d}", .{i}) catch "0";
        n.attr_value = try allocator.dupe(u8, v_s);
    }
    nodes[2].id = "hero";

    nodes[1].parent = &nodes[0];
    nodes[0].first_child = &nodes[1];
    nodes[0].empty = false;
    nodes[1].first_child = &nodes[2];
    nodes[1].empty = false;
    nodes[2].parent = &nodes[1];

    var parent_idx: usize = 1;
    var prev_in_parent: ?*BenchNode = &nodes[2];
    var i: usize = 3;
    while (i < count) : (i += 1) {
        if (i % 16 == 3 and i + 1 < count) {
            parent_idx = 1;
            prev_in_parent = nodes[1].first_child;
            while (prev_in_parent.?.next) |nx| prev_in_parent = nx;
        } else if (nodes[i].tag.len == 7 and std.mem.eql(u8, nodes[i].tag, "section")) {
            parent_idx = 1;
            prev_in_parent = null;
        }
        const p = &nodes[parent_idx];
        var child = &nodes[i];
        child.parent = p;
        p.empty = false;
        if (p.first_child == null) p.first_child = child;
        if (prev_in_parent) |prev| {
            prev.next = child;
            child.prev = prev;
        } else if (p.first_child != child) {
            var last = p.first_child;
            while (last.?.next) |nx| last = nx;
            last.?.next = child;
            child.prev = last;
        }
        prev_in_parent = child;
        if (std.mem.eql(u8, child.tag, "section")) parent_idx = i;
    }

    return .{
        .nodes = nodes,
        .vtable = .{
            .tag_name = &cTag,
            .namespace_uri = &cNs,
            .id = &cId,
            .has_class = &cClass,
            .get_attribute = &cAttr,
            .parent_element = &cParent,
            .prev_element_sibling = &cPrev,
            .next_element_sibling = &cNext,
            .first_element_child = &cFirst,
            .is_empty = &cEmpty,
            .matches_pseudo_class = &cPseudo,
        },
    };
}

fn asNode(node: z_css.matcher.Node) *const BenchNode {
    return @ptrCast(@alignCast(node));
}

fn cTag(ctx: ?*anyopaque, node: z_css.matcher.Node) callconv(.c) z_css.DomStr {
    _ = ctx;
    return z_css.DomStr.fromSlice(asNode(node).tag);
}
fn cNs(ctx: ?*anyopaque, node: z_css.matcher.Node) callconv(.c) z_css.DomStr {
    _ = ctx;
    _ = node;
    return z_css.DomStr.fromSlice("");
}
fn cId(ctx: ?*anyopaque, node: z_css.matcher.Node) callconv(.c) z_css.DomStr {
    _ = ctx;
    return z_css.DomStr.fromSlice(asNode(node).id);
}
fn cClass(ctx: ?*anyopaque, node: z_css.matcher.Node, cls: [*]const u8, len: usize) callconv(.c) c_int {
    _ = ctx;
    const want = cls[0..len];
    var it = std.mem.tokenizeAny(u8, asNode(node).class_name, " \t");
    while (it.next()) |word| {
        if (std.mem.eql(u8, word, want)) return 1;
    }
    return 0;
}
fn cAttr(ctx: ?*anyopaque, node: z_css.matcher.Node, name: [*]const u8, nlen: usize) callconv(.c) z_css.DomStr {
    _ = ctx;
    const key = name[0..nlen];
    const n = asNode(node);
    if (std.ascii.eqlIgnoreCase(key, "class")) return z_css.DomStr.fromSlice(n.class_name);
    if (std.ascii.eqlIgnoreCase(n.attr_name, key)) return z_css.DomStr.fromSlice(n.attr_value);
    return z_css.DomStr.missing();
}
fn cParent(ctx: ?*anyopaque, node: z_css.matcher.Node) callconv(.c) ?z_css.matcher.Node {
    _ = ctx;
    return if (asNode(node).parent) |p| @ptrCast(p) else null;
}
fn cPrev(ctx: ?*anyopaque, node: z_css.matcher.Node) callconv(.c) ?z_css.matcher.Node {
    _ = ctx;
    return if (asNode(node).prev) |p| @ptrCast(p) else null;
}
fn cNext(ctx: ?*anyopaque, node: z_css.matcher.Node) callconv(.c) ?z_css.matcher.Node {
    _ = ctx;
    return if (asNode(node).next) |p| @ptrCast(p) else null;
}
fn cFirst(ctx: ?*anyopaque, node: z_css.matcher.Node) callconv(.c) ?z_css.matcher.Node {
    _ = ctx;
    return if (asNode(node).first_child) |p| @ptrCast(p) else null;
}
fn cEmpty(ctx: ?*anyopaque, node: z_css.matcher.Node) callconv(.c) c_int {
    _ = ctx;
    return if (asNode(node).empty) 1 else 0;
}
fn cPseudo(ctx: ?*anyopaque, node: z_css.matcher.Node, name: [*]const u8, len: usize) callconv(.c) c_int {
    _ = ctx;
    _ = node;
    _ = name;
    _ = len;
    return 0;
}

fn writeAll(io: Io, msg: []const u8) !void {
    try std.Io.File.stdout().writeStreamingAll(io, msg);
}
