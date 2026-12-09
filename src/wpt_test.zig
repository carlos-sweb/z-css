//! WPT-inspired conformance suite (CSS Syntax 3, Selectors 4, Cascade 5, Color 4).
const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const parser = @import("parser.zig");
const selector = @import("selector.zig");
const matcher = @import("matcher.zig");
const values = @import("values.zig");
const calc = @import("calc.zig");
const color = @import("color.zig");
const cssom = @import("cssom.zig");
const cascade = @import("cascade.zig");
const properties = @import("properties.zig");

const Allocator = std.mem.Allocator;
const Kind = tokenizer.Kind;

fn unescapeIdent(gpa: Allocator, src: []const u8) ![]const u8 {
    const tokens = try tokenizer.tokenizeAll(gpa, src);
    defer gpa.free(tokens);
    try std.testing.expect(tokens.len >= 1);
    try std.testing.expectEqual(Kind.ident, tokens[0].kind);
    const raw = tokens[0].lexeme(src);
    return tokenizer.unescapeIdent(gpa, raw);
}

test "wpt syntax: hex escapes decode to code points and FFFD" {
    const gpa = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    try std.testing.expectEqualStrings("a", try unescapeIdent(a, "\\61 "));
    try std.testing.expectEqualStrings("a", try unescapeIdent(a, "\\000061"));
    try std.testing.expectEqualStrings("\u{FFFD}", try unescapeIdent(a, "\\0"));
    try std.testing.expectEqualStrings("\u{FFFD}", try unescapeIdent(a, "\\d800"));
    try std.testing.expectEqualStrings("\u{FFFD}", try unescapeIdent(a, "\\110000"));
    try std.testing.expectEqualStrings("foo\u{FFFD}", try unescapeIdent(a, "foo\\"));
}

test "wpt syntax: CDO/CDC top-level vs inside blocks" {
    const gpa = std.testing.allocator;
    var top = try parser.parseStylesheet(gpa, "<!-- a { color: red } --> b { color: blue }");
    defer top.deinit();
    try std.testing.expectEqual(@as(usize, 2), top.rules.len);

    var inner = try parser.parseStylesheet(gpa, "div { color: red; <!--; width: 1px }");
    defer inner.deinit();
    try std.testing.expectEqual(@as(usize, 1), inner.rules.len);
    const decls = inner.rules[0].qualified.declarations;
    var saw_color = false;
    var saw_width = false;
    for (decls) |d| {
        const n = d.name_token.lexeme(inner.source);
        if (std.ascii.eqlIgnoreCase(n, "color")) saw_color = true;
        if (std.ascii.eqlIgnoreCase(n, "width")) saw_width = true;
    }
    try std.testing.expect(saw_color);
    try std.testing.expect(saw_width);
}

test "wpt syntax: bad-string, escaped newline in string, bad-url, unbalanced blocks" {
    const gpa = std.testing.allocator;

    const bad_str = try tokenizer.tokenizeAll(gpa, "\"oops\nfoo");
    defer gpa.free(bad_str);
    try std.testing.expectEqual(Kind.bad_string, bad_str[0].kind);

    const escaped_nl = try tokenizer.tokenizeAll(gpa, "\"ok\\\nstill\"");
    defer gpa.free(escaped_nl);
    try std.testing.expectEqual(Kind.string, escaped_nl[0].kind);

    const bad_url = try tokenizer.tokenizeAll(gpa, "url(a\"b)");
    defer gpa.free(bad_url);
    try std.testing.expectEqual(Kind.bad_url, bad_url[0].kind);

    var sheet = try parser.parseStylesheet(gpa, "div { color: red; [); width: 1px; (]; height: 2px }");
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 1), sheet.rules.len);
    try std.testing.expectEqual(@as(usize, 3), sheet.rules[0].qualified.declarations.len);

    var nested = try parser.parseStylesheet(gpa, "div { color: red; {); margin-top: 3px } }");
    defer nested.deinit();
    try std.testing.expectEqual(@as(usize, 1), nested.rules.len);
    try std.testing.expect(nested.rules[0].qualified.declarations.len >= 1);
    try std.testing.expect(nested.rules[0].qualified.child_rules.len >= 1);
}

test "wpt selectors: tailwind-style ident escapes" {
    const gpa = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    const half = (try selector.parseSelectorList(a, ".w-1\\/2")).?;
    try std.testing.expectEqualStrings("w-1/2", half.selectors[0].compounds[0].simples[0].class);

    const hover = (try selector.parseSelectorList(a, ".hover\\:bg-red-500:hover")).?;
    try std.testing.expectEqualStrings("hover:bg-red-500", hover.selectors[0].compounds[0].simples[0].class);
    try std.testing.expect(hover.selectors[0].compounds[0].simples[1] == .pseudo_class);

    const nested = (try selector.parseSelectorList(a, ".\\[\\&\\>p\\]\\:mt-4")).?;
    try std.testing.expectEqualStrings("[&>p]:mt-4", nested.selectors[0].compounds[0].simples[0].class);

    const id = (try selector.parseSelectorList(a, "#id\\:1")).?;
    try std.testing.expectEqualStrings("id:1", id.selectors[0].compounds[0].simples[0].id);
}

test "wpt selectors: specificity of nth-of, :where, :is, :not, :has" {
    const gpa = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    const nth = (try selector.parseSelectorList(a, ":nth-child(2n+1 of .a, #b)")).?;
    try std.testing.expect(nth.selectors[0].specificity().eql(.{ .a = 1, .b = 1 }));

    const where_s = (try selector.parseSelectorList(a, ":where(#id, .foo, div)")).?;
    try std.testing.expect(where_s.selectors[0].specificity().eql(.{}));

    const is_s = (try selector.parseSelectorList(a, ":is(div, #id, .c)")).?;
    try std.testing.expect(is_s.selectors[0].specificity().eql(.{ .a = 1 }));

    const not_s = (try selector.parseSelectorList(a, "div:not(#id, .x)")).?;
    try std.testing.expect(not_s.selectors[0].specificity().eql(.{ .a = 1, .c = 1 }));

    const has_s = (try selector.parseSelectorList(a, ":has(> .foo, #x)")).?;
    try std.testing.expect(has_s.selectors[0].specificity().eql(.{ .a = 1 }));
}

test "wpt selectors: nesting ampersand in non-initial positions" {
    const gpa = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    const section_and = (try selector.parseSelectorList(a, "section &")).?;
    try std.testing.expectEqual(@as(usize, 2), section_and.selectors[0].compounds.len);
    try std.testing.expect(section_and.selectors[0].compounds[1].simples[0] == .nesting);

    const plus = (try selector.parseSelectorList(a, "& + &")).?;
    try std.testing.expectEqual(@as(usize, 2), plus.selectors[0].compounds.len);
    try std.testing.expectEqual(selector.Combinator.next_sibling, plus.selectors[0].combinators[0]);

    const is_nest = (try selector.parseSelectorList(a, "&:is(.a, .b)")).?;
    try std.testing.expect(is_nest.selectors[0].compounds[0].simples[0] == .nesting);
    try std.testing.expect(is_nest.selectors[0].compounds[0].simples[1] == .pseudo_class);
}

const MockNode = struct {
    tag: []const u8,
    class_name: []const u8 = "",
    id: []const u8 = "",
    parent: ?*MockNode = null,
};

fn mockPtr(n: *const MockNode) matcher.Node {
    return @ptrCast(n);
}
fn asMock(node: matcher.Node) *const MockNode {
    return @ptrCast(@alignCast(node));
}
fn cTag(_: ?*anyopaque, node: matcher.Node) callconv(.c) matcher.Str {
    return matcher.Str.fromSlice(asMock(node).tag);
}
fn cNs(_: ?*anyopaque, _: matcher.Node) callconv(.c) matcher.Str {
    return matcher.Str.fromSlice("");
}
fn cId(_: ?*anyopaque, node: matcher.Node) callconv(.c) matcher.Str {
    return matcher.Str.fromSlice(asMock(node).id);
}
fn cClass(_: ?*anyopaque, node: matcher.Node, cls: [*]const u8, len: usize) callconv(.c) c_int {
    const want = cls[0..len];
    var it = std.mem.tokenizeAny(u8, asMock(node).class_name, " ");
    while (it.next()) |w| {
        if (std.mem.eql(u8, w, want)) return 1;
    }
    return 0;
}
fn cAttr(_: ?*anyopaque, node: matcher.Node, name: [*]const u8, nlen: usize) callconv(.c) matcher.Str {
    if (std.ascii.eqlIgnoreCase(name[0..nlen], "class")) {
        return matcher.Str.fromSlice(asMock(node).class_name);
    }
    return matcher.Str.missing();
}
fn cWalk(_: ?*anyopaque, _: matcher.Node) callconv(.c) ?matcher.Node {
    return null;
}
fn cParent(_: ?*anyopaque, node: matcher.Node) callconv(.c) ?matcher.Node {
    return if (asMock(node).parent) |p| mockPtr(p) else null;
}
fn cFlag(_: ?*anyopaque, _: matcher.Node) callconv(.c) c_int {
    return 1;
}
fn cPseudo(_: ?*anyopaque, _: matcher.Node, _: [*]const u8, _: usize) callconv(.c) c_int {
    return 0;
}

const test_vt = matcher.DomVTable{
    .tag_name = &cTag,
    .namespace_uri = &cNs,
    .id = &cId,
    .has_class = &cClass,
    .get_attribute = &cAttr,
    .parent_element = &cParent,
    .prev_element_sibling = &cWalk,
    .next_element_sibling = &cWalk,
    .first_element_child = &cWalk,
    .is_empty = &cFlag,
    .matches_pseudo_class = &cPseudo,
};

fn computeOn(gpa: Allocator, sheet: *const cssom.StyleSheet, node: *const MockNode, parent: ?*const cascade.ComputedStyle) !cascade.ComputedStyle {
    return cascade.compute(gpa, .{
        .sheets = &.{.{ .sheet = sheet, .origin = .author }},
        .vtable = &test_vt,
        .node = mockPtr(node),
        .parent = parent,
    });
}

test "wpt cascade: IACVT does not fall back to a previous declaration" {
    const gpa = std.testing.allocator;
    var sheet = try cssom.parse(gpa, "div { color: red; color: var(--missing); }");
    defer sheet.deinit();
    var node = MockNode{ .tag = "div" };
    var st = try computeOn(gpa, &sheet, &node, null);
    defer st.deinit();
    const rgba = st.get(.color).?.color.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 0), rgba.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0), rgba.g, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0), rgba.b, 0.02);
}

test "wpt cascade: var empty fallback and whitespace custom property" {
    const gpa = std.testing.allocator;
    var sheet = try cssom.parse(gpa,
        \\div {
        \\  --empty: ;
        \\  color: var(--nope,);
        \\  width: var(--empty, 8px);
        \\  height: var(--missing, 9px);
        \\}
    );
    defer sheet.deinit();
    var node = MockNode{ .tag = "div" };
    var st = try computeOn(gpa, &sheet, &node, null);
    defer st.deinit();
    const rgba = st.get(.color).?.color.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 0), rgba.r, 0.02);
    try std.testing.expect(st.get(.width).? == .auto);
    try std.testing.expectEqual(@as(f64, 9), st.get(.height).?.length_percentage.length.value);
}

test "wpt cascade: @layer first-seen order, sub-layers, revert vs revert-layer" {
    const gpa = std.testing.allocator;
    var node = MockNode{ .tag = "div" };

    var order_sheet = try cssom.parse(gpa,
        \\@layer b, a;
        \\@layer a, b;
        \\@layer a { div { color: red; } }
        \\@layer b { div { color: blue; } }
    );
    defer order_sheet.deinit();
    var order = try computeOn(gpa, &order_sheet, &node, null);
    defer order.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), order.get(.color).?.color.toRgba().?.r, 0.02);

    var sub_sheet = try cssom.parse(gpa,
        \\@layer a.b { div { width: 3px; } }
        \\@layer a { div { width: 4px; color: navy; } }
    );
    defer sub_sheet.deinit();
    var sub = try computeOn(gpa, &sub_sheet, &node, null);
    defer sub.deinit();
    try std.testing.expectEqual(@as(f64, 4), sub.get(.width).?.length_percentage.length.value);

    var parent_n = MockNode{ .tag = "section" };
    var child = MockNode{ .tag = "div", .parent = &parent_n };
    var parent_sheet = try cssom.parse(gpa, "section { color: green; }");
    defer parent_sheet.deinit();
    var pst = try computeOn(gpa, &parent_sheet, &parent_n, null);
    defer pst.deinit();

    var rev_sheet = try cssom.parse(gpa,
        \\div { color: red; }
        \\div { color: revert; }
    );
    defer rev_sheet.deinit();
    var rev = try computeOn(gpa, &rev_sheet, &child, &pst);
    defer rev.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 0), rev.get(.color).?.color.toRgba().?.r, 0.05);
    try std.testing.expect(rev.get(.color).?.color.toRgba().?.g > 0.4);

    var layer_sheet = try cssom.parse(gpa,
        \\@layer a, b;
        \\@layer a { div { color: red; } }
        \\@layer b { div { color: revert-layer; } }
    );
    defer layer_sheet.deinit();
    var layer = try computeOn(gpa, &layer_sheet, &child, &pst);
    defer layer.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), layer.get(.color).?.color.toRgba().?.r, 0.02);
}

test "wpt color/values: none components, hue angles, calc signs and clamp" {
    const gpa = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    const rgb = (try color.parseFromSource(a, "rgb(none 128 0 / 50%)")).?;
    const rgba = rgb.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 0), rgba.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 128.0 / 255.0), rgba.g, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), rgba.a, 0.02);

    const ok = (try color.parseFromSource(a, "oklch(0.7 none 40)")).?;
    try std.testing.expect(ok == .oklch);
    try std.testing.expect(ok.oklch.h_none == false);
    try std.testing.expectApproxEqAbs(@as(f32, 0), ok.oklch.c, 0.001);

    const hsl_turn = (try color.parseFromSource(a, "hsl(0.5turn 100% 50%)")).?;
    const hsl_rgba = hsl_turn.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 0), hsl_rgba.r, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 1), hsl_rgba.g, 0.05);

    const oklch_grad = (try color.parseFromSource(a, "oklch(0.7 0.1 200grad)")).?;
    try std.testing.expectApproxEqAbs(@as(f32, 180), oklch_grad.oklch.h, 0.5);

    const sum = (try calc.parseFromSource(a, "calc(10px + 2px)")).?;
    try std.testing.expectEqual(@as(f64, 12), sum.asLength().?.value);

    const div = (try calc.parseFromSource(a, "calc(10px / 2)")).?;
    try std.testing.expectEqual(@as(f64, 5), div.asLength().?.value);

    const mixed = (try calc.parseFromSource(a, "calc(1px + 2em)")).?;
    try std.testing.expect(mixed.kind == .add);

    const cl = (try calc.parseFromSource(a, "clamp(1px, 4px, 8px)")).?;
    try std.testing.expectEqual(@as(f64, 4), cl.asLength().?.value);
}

test "wpt realworld: minified tailwind/bootstrap fixture roundtrip and cascade" {
    const realworld_css = @embedFile("wpt_realworld_css");
    const gpa = std.testing.allocator;
    var sheet = try cssom.parse(gpa, realworld_css);
    defer sheet.deinit();
    try std.testing.expect(sheet.rules.len >= 4);

    const serialized = try cssom.serializeToString(gpa, sheet);
    defer gpa.free(serialized);
    try std.testing.expect(serialized.len > 0);

    var again = try cssom.parse(gpa, serialized);
    defer again.deinit();
    try std.testing.expect(again.rules.len >= 1);

    var ast = try parser.parseStylesheet(gpa, realworld_css);
    defer ast.deinit();

    var node = MockNode{ .tag = "div", .class_name = "w-1/2 card btn", .id = "id:1" };
    var index = try cascade.CascadeIndex.init(gpa, &.{.{ .sheet = &sheet, .origin = .author }}, .{});
    defer index.deinit();
    var st = try index.computeStyle(gpa, .{
        .sheets = &.{},
        .vtable = &test_vt,
        .node = mockPtr(&node),
    });
    defer st.deinit();
    try std.testing.expect(st.get(.display) != null);
    try std.testing.expectEqual(@as(f64, 50), st.get(.width).?.length_percentage.percentage);

    var form = MockNode{ .tag = "input", .class_name = "form-control" };
    var st2 = try index.computeStyle(gpa, .{
        .sheets = &.{},
        .vtable = &test_vt,
        .node = mockPtr(&form),
    });
    defer st2.deinit();
    try std.testing.expectEqualStrings("block", st2.get(.display).?.keyword);
}

test "wpt selectors: escaped classes match DOM names" {
    const gpa = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const list = (try selector.parseSelectorList(arena.allocator(), ".w-1\\/2")).?;
    var node = MockNode{ .tag = "div", .class_name = "w-1/2" };
    try std.testing.expect(matcher.matches(list, &test_vt, mockPtr(&node), null, null));
}

test "wpt modern 2026: integrated @layer @property @container @scope @starting-style light-dark oklch-from round" {
    const modern_2026_css = @embedFile("wpt_modern_2026_css");
    const gpa = std.testing.allocator;
    var sheet = try cssom.parse(gpa, modern_2026_css);
    defer sheet.deinit();

    // Roundtrip serialize -> re-parse
    const serialized = try cssom.serializeToString(gpa, sheet);
    defer gpa.free(serialized);
    try std.testing.expect(std.mem.indexOf(u8, serialized, "@property --brand") != null);
    try std.testing.expect(std.mem.indexOf(u8, serialized, "@scope (.card) to (> .island)") != null);
    try std.testing.expect(std.mem.indexOf(u8, serialized, "@container panel") != null);
    try std.testing.expect(std.mem.indexOf(u8, serialized, "@starting-style") != null);
    try std.testing.expect(std.mem.indexOf(u8, serialized, "light-dark(") != null);
    var reparsed = try cssom.parse(gpa, serialized);
    defer reparsed.deinit();
    try std.testing.expectEqual(sheet.rules.len, reparsed.rules.len);

    // DOM: .card > .title (in scope), .card > .island > .title (out of donut scope)
    var card = MockNode{ .tag = "section", .class_name = "card" };
    var title = MockNode{ .tag = "h2", .class_name = "title", .parent = &card };
    var island = MockNode{ .tag = "div", .class_name = "island", .parent = &card };
    var island_title = MockNode{ .tag = "h2", .class_name = "title", .parent = &island };

    const env_dark = cascade.MediaEnv{ .prefers_color_scheme = "dark" };
    const sheets = [_]cascade.SheetRef{.{ .sheet = &sheet, .origin = .author }};
    var index = try cascade.CascadeIndex.init(gpa, &sheets, env_dark);
    defer index.deinit();

    var card_st = try index.computeStyle(gpa, .{
        .sheets = &sheets,
        .env = env_dark,
        .vtable = &test_vt,
        .node = mockPtr(&card),
    });
    defer card_st.deinit();

    const containers = [_]cascade.ContainerAncestor{.{
        .names = "panel",
        .container_type = .inline_size,
        .width_px = 500,
        .style = &card_st,
    }};

    // In-scope title with starting_style=true, dark mode, 500px container
    const title_in = cascade.ComputeInput{
        .sheets = &sheets,
        .env = env_dark,
        .vtable = &test_vt,
        .node = mockPtr(&title),
        .parent = &card_st,
        .containers = &containers,
        .starting_style = true,
    };
    var title_st = try index.computeStyle(gpa, title_in);
    defer title_st.deinit();

    // light-dark() dark branch: rgb(241 245 249)
    try std.testing.expectApproxEqAbs(@as(f32, 241.0 / 255.0), title_st.color_rgba.r, 0.01);
    // color-mix(in oklch longer hue, --surface, oklch(from --brand ...)) resolves to valid sRGB
    const bg = title_st.get(.background_color).?.color.toRgba().?;
    try std.testing.expect(bg.a > 0.9);
    // round(up, 13px, var(--step=8px)) -> 16px
    try std.testing.expectApproxEqAbs(@as(f64, 16.0), title_st.get(.padding_left).?.length_percentage.length.value, 1e-6);
    // hypot(30px, 40px) -> 50px
    try std.testing.expectApproxEqAbs(@as(f64, 50.0), title_st.get(.width).?.length_percentage.length.value, 1e-6);
    // @container panel (width >= 400px) -> 10cqw of 500px = 50px
    try std.testing.expectApproxEqAbs(@as(f64, 50.0), title_st.get(.margin_left).?.length_percentage.length.value, 1e-6);
    // @starting-style -> opacity: 0
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), title_st.get(.opacity).?.number, 1e-6);

    // Out-of-scope title inside > .island does NOT get @scope rules (width stays auto, opacity stays 1),
    // but still gets @container margin-left: 50px
    var island_title_st = try index.computeStyle(gpa, .{
        .sheets = &sheets,
        .env = env_dark,
        .vtable = &test_vt,
        .node = mockPtr(&island_title),
        .parent = &card_st,
        .containers = &containers,
        .starting_style = true,
    });
    defer island_title_st.deinit();
    try std.testing.expect(island_title_st.get(.width).? == .auto);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), island_title_st.get(.opacity).?.number, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f64, 50.0), island_title_st.get(.margin_left).?.length_percentage.length.value, 1e-6);

    // Parity: CascadeIndex vs computeUnindexed
    var lin = try cascade.computeUnindexed(gpa, title_in);
    defer lin.deinit();
    try std.testing.expectApproxEqAbs(title_st.color_rgba.r, lin.color_rgba.r, 1e-4);
    try std.testing.expectApproxEqAbs(
        title_st.get(.padding_left).?.length_percentage.length.value,
        lin.get(.padding_left).?.length_percentage.length.value,
        1e-6,
    );
    try std.testing.expectApproxEqAbs(
        title_st.get(.margin_left).?.length_percentage.length.value,
        lin.get(.margin_left).?.length_percentage.length.value,
        1e-6,
    );
    try std.testing.expectApproxEqAbs(title_st.get(.opacity).?.number, lin.get(.opacity).?.number, 1e-6);
}
