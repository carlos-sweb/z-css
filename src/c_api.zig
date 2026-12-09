//! C ABI for z-css. Opaque handles, ptr+len slices, and enum(c_int) status codes.
const std = @import("std");
const z_css = @import("z_css");

const c_alloc = std.heap.c_allocator;
const version_cstr: [*:0]const u8 = "1.0.0";

export fn zcss_version() callconv(.c) [*:0]const u8 {
    return version_cstr;
}

const StylesheetHandle = struct {
    sheet: z_css.Stylesheet,
};

export fn zcss_parse_stylesheet(css: ?[*]const u8, len: usize) callconv(.c) ?*StylesheetHandle {
    const src: []const u8 = if (css) |p| p[0..len] else &.{};
    const sheet = z_css.parseStylesheet(c_alloc, src) catch return null;
    const handle = c_alloc.create(StylesheetHandle) catch {
        var tmp = sheet;
        tmp.deinit();
        return null;
    };
    handle.* = .{ .sheet = sheet };
    return handle;
}

export fn zcss_stylesheet_destroy(sheet: ?*StylesheetHandle) callconv(.c) void {
    const handle = sheet orelse return;
    handle.sheet.deinit();
    c_alloc.destroy(handle);
}

export fn zcss_stylesheet_rule_count(sheet: ?*const StylesheetHandle) callconv(.c) usize {
    const handle = sheet orelse return 0;
    return handle.sheet.rules.len;
}

export fn zcss_stylesheet_source(
    sheet: ?*const StylesheetHandle,
    ptr_out: ?*[*]const u8,
    len_out: ?*usize,
) callconv(.c) c_int {
    const handle = sheet orelse return 1; // ZCSS_ERR_NULL
    const ptr_slot = ptr_out orelse return 1;
    const len_slot = len_out orelse return 1;
    const src = handle.sheet.source;
    ptr_slot.* = if (src.len == 0) @as([*]const u8, @ptrCast("")) else src.ptr;
    len_slot.* = src.len;
    return 0;
}

const CToken = extern struct {
    kind: u32,
    start: u32,
    end: u32,
};

export fn zcss_tokenize(
    css: ?[*]const u8,
    len: usize,
    out_tokens: ?*[*]CToken,
    out_len: ?*usize,
) callconv(.c) c_int {
    const tokens_slot = out_tokens orelse return 1;
    const len_slot = out_len orelse return 1;
    const src: []const u8 = if (css) |p| p[0..len] else &.{};
    const tokens = z_css.tokenize(c_alloc, src) catch |err| switch (err) {
        error.OutOfMemory => return 2,
        error.SourceTooLong => return 4,
    };
    defer c_alloc.free(tokens);

    const buf = c_alloc.alloc(CToken, tokens.len) catch return 2;
    for (tokens, buf) |t, *c| {
        c.* = .{
            .kind = @intFromEnum(t.kind),
            .start = t.start,
            .end = t.end,
        };
    }
    tokens_slot.* = buf.ptr;
    len_slot.* = buf.len;
    return 0;
}

export fn zcss_tokens_destroy(tokens: ?[*]CToken, len: usize) callconv(.c) void {
    const p = tokens orelse return;
    c_alloc.free(p[0..len]);
}

test "c api parse and destroy" {
    const src = "h1 { color: red }";
    const handle = zcss_parse_stylesheet(src.ptr, src.len);
    try std.testing.expect(handle != null);
    defer zcss_stylesheet_destroy(handle);
    try std.testing.expectEqual(@as(usize, 1), zcss_stylesheet_rule_count(handle));
}

test "c api null destroy is safe" {
    zcss_stylesheet_destroy(null);
    zcss_tokens_destroy(null, 0);
    zcss_selector_destroy(null);
    zcss_cssom_destroy(null);
    zcss_computed_style_destroy(null);
    zcss_cascade_index_destroy(null);
}

test "c api selector parse specificity matches" {
    const src = "div.foo";
    const handle = zcss_selector_parse(src.ptr, src.len);
    try std.testing.expect(handle != null);
    defer zcss_selector_destroy(handle);
    var a: u32 = 0;
    var b: u32 = 0;
    var c: u32 = 0;
    try std.testing.expectEqual(@as(c_int, 0), zcss_selector_specificity(handle, &a, &b, &c));
    try std.testing.expectEqual(@as(u32, 0), a);
    try std.testing.expectEqual(@as(u32, 1), b);
    try std.testing.expectEqual(@as(u32, 1), c);
    try std.testing.expectEqual(@as(c_int, 0), zcss_selector_matches(handle, null, null, null));
}

const SelectorHandle = struct {
    arena: std.heap.ArenaAllocator,
    list: z_css.SelectorList,
};

export fn zcss_selector_parse(css: ?[*]const u8, len: usize) callconv(.c) ?*SelectorHandle {
    const src: []const u8 = if (css) |p| p[0..len] else &.{};
    var arena = std.heap.ArenaAllocator.init(c_alloc);
    const maybe = z_css.parseSelectorList(arena.allocator(), src) catch {
        arena.deinit();
        return null;
    };
    const list = maybe orelse {
        arena.deinit();
        return null;
    };
    const handle = c_alloc.create(SelectorHandle) catch {
        arena.deinit();
        return null;
    };
    handle.* = .{ .arena = arena, .list = list };
    return handle;
}

export fn zcss_selector_destroy(sel: ?*SelectorHandle) callconv(.c) void {
    const handle = sel orelse return;
    handle.arena.deinit();
    c_alloc.destroy(handle);
}

export fn zcss_selector_specificity(
    sel: ?*const SelectorHandle,
    a_out: ?*u32,
    b_out: ?*u32,
    c_out: ?*u32,
) callconv(.c) c_int {
    const handle = sel orelse return 1;
    const a_slot = a_out orelse return 1;
    const b_slot = b_out orelse return 1;
    const c_slot = c_out orelse return 1;
    const spec = handle.list.specificity();
    a_slot.* = spec.a;
    b_slot.* = spec.b;
    c_slot.* = spec.c;
    return 0;
}

export fn zcss_selector_matches(
    sel: ?*const SelectorHandle,
    vtable: ?*const z_css.DomVTable,
    node: ?*const anyopaque,
    ctx: ?*anyopaque,
) callconv(.c) c_int {
    const handle = sel orelse return 0;
    const vt = vtable orelse return 0;
    const n = node orelse return 0;
    return if (z_css.matches(handle.list, vt, n, ctx, null)) 1 else 0;
}

const CssomHandle = struct {
    sheet: z_css.cssom.StyleSheet,
};

export fn zcss_cssom_parse(css: ?[*]const u8, len: usize) callconv(.c) ?*CssomHandle {
    const src: []const u8 = if (css) |p| p[0..len] else &.{};
    const sheet = z_css.cssom.parse(c_alloc, src) catch return null;
    const handle = c_alloc.create(CssomHandle) catch {
        var tmp = sheet;
        tmp.deinit();
        return null;
    };
    handle.* = .{ .sheet = sheet };
    return handle;
}

export fn zcss_cssom_destroy(om: ?*CssomHandle) callconv(.c) void {
    const handle = om orelse return;
    handle.sheet.deinit();
    c_alloc.destroy(handle);
}

export fn zcss_cssom_rule_count(om: ?*const CssomHandle) callconv(.c) usize {
    const handle = om orelse return 0;
    return handle.sheet.rules.len;
}

export fn zcss_cssom_serialize(
    om: ?*const CssomHandle,
    out_ptr: ?*[*]u8,
    out_len: ?*usize,
) callconv(.c) c_int {
    const handle = om orelse return 1;
    const ptr_slot = out_ptr orelse return 1;
    const len_slot = out_len orelse return 1;
    const text = z_css.cssom.serializeToString(c_alloc, handle.sheet) catch return 2;
    ptr_slot.* = text.ptr;
    len_slot.* = text.len;
    return 0;
}

export fn zcss_string_destroy(ptr: ?[*]u8, len: usize) callconv(.c) void {
    const p = ptr orelse return;
    c_alloc.free(p[0..len]);
}

const ComputedHandle = struct {
    style: z_css.cascade.ComputedStyle,
};

const CMediaEnv = extern struct {
    media_type: ?[*]const u8 = null,
    media_type_len: usize = 0,
    width_px: f64 = 0,
    height_px: f64 = 0,
};

export fn zcss_compute_style(
    om: ?*const CssomHandle,
    vtable: ?*const z_css.DomVTable,
    node: ?*const anyopaque,
    ctx: ?*anyopaque,
    parent: ?*const ComputedHandle,
    inline_css: ?[*]const u8,
    inline_len: usize,
    env: ?*const CMediaEnv,
) callconv(.c) ?*ComputedHandle {
    const handle = om orelse return null;
    const vt = vtable orelse return null;
    const n = node orelse return null;

    var media = z_css.MediaEnv{};
    if (env) |e| {
        if (e.media_type) |p| {
            if (e.media_type_len > 0) media.media_type = p[0..e.media_type_len];
        }
        if (e.width_px > 0) media.width_px = e.width_px;
        if (e.height_px > 0) media.height_px = e.height_px;
    }

    const inline_slice: ?[]const u8 = if (inline_css) |p| p[0..inline_len] else null;
    const parent_style: ?*const z_css.cascade.ComputedStyle = if (parent) |p| &p.style else null;

    const sheets = [_]z_css.cascade.SheetRef{.{
        .sheet = &handle.sheet,
        .origin = .author,
    }};
    const computed = z_css.cascade.compute(c_alloc, .{
        .sheets = &sheets,
        .env = media,
        .vtable = vt,
        .node = n,
        .ctx = ctx,
        .parent = parent_style,
        .inline_style = inline_slice,
    }) catch return null;

    const out = c_alloc.create(ComputedHandle) catch {
        var tmp = computed;
        tmp.deinit();
        return null;
    };
    out.* = .{ .style = computed };
    return out;
}

export fn zcss_computed_style_destroy(style: ?*ComputedHandle) callconv(.c) void {
    const handle = style orelse return;
    handle.style.deinit();
    c_alloc.destroy(handle);
}

const CascadeIndexHandle = struct {
    index: z_css.cascade.CascadeIndex,
};

fn mediaFromC(env: ?*const CMediaEnv) z_css.MediaEnv {
    var media = z_css.MediaEnv{};
    if (env) |e| {
        if (e.media_type) |p| {
            if (e.media_type_len > 0) media.media_type = p[0..e.media_type_len];
        }
        if (e.width_px > 0) media.width_px = e.width_px;
        if (e.height_px > 0) media.height_px = e.height_px;
    }
    return media;
}

export fn zcss_cascade_index_create(
    om: ?*const CssomHandle,
    env: ?*const CMediaEnv,
) callconv(.c) ?*CascadeIndexHandle {
    const handle = om orelse return null;
    const sheets = [_]z_css.cascade.SheetRef{.{
        .sheet = &handle.sheet,
        .origin = .author,
    }};
    const index = z_css.cascade.CascadeIndex.init(c_alloc, &sheets, mediaFromC(env)) catch return null;
    const out = c_alloc.create(CascadeIndexHandle) catch {
        var tmp = index;
        tmp.deinit();
        return null;
    };
    out.* = .{ .index = index };
    return out;
}

export fn zcss_cascade_index_destroy(index: ?*CascadeIndexHandle) callconv(.c) void {
    const handle = index orelse return;
    handle.index.deinit();
    c_alloc.destroy(handle);
}

export fn zcss_cascade_index_compute(
    index: ?*CascadeIndexHandle,
    vtable: ?*const z_css.DomVTable,
    node: ?*const anyopaque,
    ctx: ?*anyopaque,
    parent: ?*const ComputedHandle,
    inline_css: ?[*]const u8,
    inline_len: usize,
) callconv(.c) ?*ComputedHandle {
    const handle = index orelse return null;
    const vt = vtable orelse return null;
    const n = node orelse return null;
    const inline_slice: ?[]const u8 = if (inline_css) |p| p[0..inline_len] else null;
    const parent_style: ?*const z_css.cascade.ComputedStyle = if (parent) |p| &p.style else null;
    const computed = handle.index.computeStyle(c_alloc, .{
        .sheets = &.{},
        .env = handle.index.env,
        .vtable = vt,
        .node = n,
        .ctx = ctx,
        .parent = parent_style,
        .inline_style = inline_slice,
    }) catch return null;
    const out = c_alloc.create(ComputedHandle) catch {
        var tmp = computed;
        tmp.deinit();
        return null;
    };
    out.* = .{ .style = computed };
    return out;
}

const CContainerAncestor = extern struct {
    name: ?[*]const u8 = null,
    name_len: usize = 0,
    container_type: u32 = 0,
    width_px: f64 = -1.0,
    height_px: f64 = -1.0,
    style: ?*const ComputedHandle = null,
};

const CComputeOpts = extern struct {
    struct_size: usize = 0,
    parent: ?*const ComputedHandle = null,
    inline_css: ?[*]const u8 = null,
    inline_len: usize = 0,
    root_font_size_px: f64 = 0,
    starting_style: c_int = 0,
    prefers_color_scheme: u32 = 0,
    implicit_scope_root: ?*const anyopaque = null,
    containers: ?[*]const CContainerAncestor = null,
    containers_len: usize = 0,
};

fn containerTypeFromC(raw: u32) z_css.ContainerType {
    return switch (raw) {
        1 => .inline_size,
        2 => .size,
        else => .normal,
    };
}

fn optDimFromC(v: f64) ?f64 {
    if (std.math.isNan(v) or std.math.isInf(v) or v < 0.0) return null;
    return v;
}

export fn zcss_cascade_index_compute_ex(
    index: ?*CascadeIndexHandle,
    vtable: ?*const z_css.DomVTable,
    node: ?*const anyopaque,
    ctx: ?*anyopaque,
    opts_in: ?*const CComputeOpts,
) callconv(.c) ?*ComputedHandle {
    const handle = index orelse return null;
    const vt = vtable orelse return null;
    const n = node orelse return null;

    var opts = CComputeOpts{};
    if (opts_in) |p| {
        if (p.struct_size < @sizeOf(usize)) return null;
        const copy_len = @min(p.struct_size, @sizeOf(CComputeOpts));
        const dst: [*]u8 = @ptrCast(&opts);
        const src: [*]const u8 = @ptrCast(p);
        @memcpy(dst[0..copy_len], src[0..copy_len]);
    }

    if (opts.containers_len > 0 and opts.containers == null) return null;

    var media = handle.index.env;
    switch (opts.prefers_color_scheme) {
        1 => media.prefers_color_scheme = "light",
        2 => media.prefers_color_scheme = "dark",
        else => {},
    }

    const inline_slice: ?[]const u8 = if (opts.inline_css) |p| p[0..opts.inline_len] else null;
    const parent_style: ?*const z_css.cascade.ComputedStyle = if (opts.parent) |p| &p.style else null;
    const root_font: f64 = if (opts.root_font_size_px > 0 and std.math.isFinite(opts.root_font_size_px))
        opts.root_font_size_px
    else
        16.0;

    var stack_anc: [16]z_css.ContainerAncestor = undefined;
    var heap_anc: ?[]z_css.ContainerAncestor = null;
    defer if (heap_anc) |buf| c_alloc.free(buf);

    const cap = @min(opts.containers_len, z_css.limits.MAX_DOM_WALK);
    const containers_slice: []const z_css.ContainerAncestor = if (cap == 0)
        &.{}
    else blk: {
        const c_ancs = opts.containers.?[0..cap];
        const dst: []z_css.ContainerAncestor = if (cap <= stack_anc.len)
            stack_anc[0..cap]
        else b2: {
            const buf = c_alloc.alloc(z_css.ContainerAncestor, cap) catch return null;
            heap_anc = buf;
            break :b2 buf;
        };
        for (c_ancs, dst) |ca, *d| {
            d.* = .{
                .names = if (ca.name) |np| np[0..ca.name_len] else "",
                .container_type = containerTypeFromC(ca.container_type),
                .width_px = optDimFromC(ca.width_px),
                .height_px = optDimFromC(ca.height_px),
                .style = if (ca.style) |s| &s.style else null,
            };
        }
        break :blk dst;
    };

    const computed = handle.index.computeStyle(c_alloc, .{
        .sheets = &.{},
        .env = media,
        .vtable = vt,
        .node = n,
        .ctx = ctx,
        .parent = parent_style,
        .inline_style = inline_slice,
        .root_font_size_px = root_font,
        .containers = containers_slice,
        .starting_style = opts.starting_style != 0,
        .implicit_scope_root = opts.implicit_scope_root,
    }) catch return null;

    const out = c_alloc.create(ComputedHandle) catch {
        var tmp = computed;
        tmp.deinit();
        return null;
    };
    out.* = .{ .style = computed };
    return out;
}

fn computedLookup(style: *const z_css.cascade.ComputedStyle, name: []const u8) ?z_css.properties.PropertyValue {
    const id = z_css.properties.lookup(name) orelse return null;
    if (id == .custom) return null;
    return style.get(id);
}

export fn zcss_computed_get_color(
    style: ?*const ComputedHandle,
    name: ?[*]const u8,
    name_len: usize,
    r_out: ?*f32,
    g_out: ?*f32,
    b_out: ?*f32,
    a_out: ?*f32,
) callconv(.c) c_int {
    const handle = style orelse return 1;
    const r_slot = r_out orelse return 1;
    const g_slot = g_out orelse return 1;
    const b_slot = b_out orelse return 1;
    const a_slot = a_out orelse return 1;
    const nm: []const u8 = if (name) |p| p[0..name_len] else return 1;
    const val = computedLookup(&handle.style, nm) orelse return 3;
    const col = switch (val) {
        .color => |c| c,
        else => return 3,
    };
    const rgba = col.toRgba() orelse return 3;
    r_slot.* = rgba.r;
    g_slot.* = rgba.g;
    b_slot.* = rgba.b;
    a_slot.* = rgba.a;
    return 0;
}

export fn zcss_computed_get_length_px(
    style: ?*const ComputedHandle,
    name: ?[*]const u8,
    name_len: usize,
    px_out: ?*f64,
) callconv(.c) c_int {
    const handle = style orelse return 1;
    const slot = px_out orelse return 1;
    const nm: []const u8 = if (name) |p| p[0..name_len] else return 1;
    const val = computedLookup(&handle.style, nm) orelse return 3;
    switch (val) {
        .length_percentage => |lp| switch (lp) {
            .length => |l| {
                slot.* = l.value;
                return 0;
            },
            else => return 3,
        },
        else => return 3,
    }
}

export fn zcss_computed_get_raw(
    style: ?*const ComputedHandle,
    name: ?[*]const u8,
    name_len: usize,
    out_ptr: ?*[*]u8,
    out_len: ?*usize,
) callconv(.c) c_int {
    const handle = style orelse return 1;
    const ptr_slot = out_ptr orelse return 1;
    const len_slot = out_len orelse return 1;
    const nm: []const u8 = if (name) |p| p[0..name_len] else return 1;
    const text = handle.style.serializeNamed(c_alloc, nm) catch return 2;
    const owned = text orelse return 3;
    ptr_slot.* = owned.ptr;
    len_slot.* = owned.len;
    return 0;
}

test "c api compute style" {
    const css = "div { color: red; width: 10px; }";
    const om = zcss_cssom_parse(css.ptr, css.len);
    try std.testing.expect(om != null);
    defer zcss_cssom_destroy(om);

    const vt = z_css.DomVTable{};
    // A dummy node pointer is enough: empty vtable yields no matches, but we still
    // exercise the export. Matching is covered by c_check.c with a real vtable.
    var dummy: u8 = 0;
    const st = zcss_compute_style(om, &vt, &dummy, null, null, null, 0, null);
    try std.testing.expect(st != null);
    defer zcss_computed_style_destroy(st);
}

test "c api tokenize" {
    const src = "a { color: red }";
    var ptr: [*]CToken = undefined;
    var n: usize = 0;
    const st = zcss_tokenize(src.ptr, src.len, &ptr, &n);
    try std.testing.expectEqual(@as(c_int, 0), st);
    defer zcss_tokens_destroy(ptr, n);
    try std.testing.expect(n > 1);
    try std.testing.expectEqual(@as(u32, 0), ptr[0].kind); // ident
}

test "c api null and empty inputs" {
    const empty = zcss_parse_stylesheet(null, 0);
    try std.testing.expect(empty != null);
    defer zcss_stylesheet_destroy(empty);
    try std.testing.expectEqual(@as(usize, 0), zcss_stylesheet_rule_count(empty));
    var sptr: [*]const u8 = undefined;
    var slen: usize = 99;
    try std.testing.expectEqual(@as(c_int, 0), zcss_stylesheet_source(empty, &sptr, &slen));
    try std.testing.expectEqual(@as(usize, 0), slen);

    try std.testing.expectEqual(@as(c_int, 1), zcss_stylesheet_source(null, &sptr, &slen));
    try std.testing.expectEqual(@as(c_int, 1), zcss_tokenize(null, 0, null, null));
    try std.testing.expect(zcss_selector_parse(null, 0) == null);
    try std.testing.expectEqual(@as(c_int, 0), zcss_selector_matches(null, null, null, null));
    try std.testing.expect(zcss_compute_style(null, null, null, null, null, null, 0, null) == null);
    zcss_cascade_index_destroy(null);
    try std.testing.expect(zcss_cascade_index_create(null, null) == null);
    try std.testing.expect(zcss_cascade_index_compute(null, null, null, null, null, null, 0) == null);
    try std.testing.expect(zcss_cascade_index_compute_ex(null, null, null, null, null) == null);
    try std.testing.expectEqualStrings("1.0.0", std.mem.span(zcss_version()));
    try std.testing.expectEqual(@as(c_int, 1), zcss_computed_get_color(null, null, 0, null, null, null, null));
    try std.testing.expectEqual(@as(c_int, 1), zcss_computed_get_length_px(null, null, 0, null));
    try std.testing.expectEqual(@as(c_int, 1), zcss_computed_get_raw(null, null, 0, null, null));
    zcss_string_destroy(null, 0);
}
