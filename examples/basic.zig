//! Minimal Zig consumer: parse CSS, build a CascadeIndex, print computed color/width.
const std = @import("std");
const Io = std.Io;
const z_css = @import("z_css");

const Node = struct {
    tag: []const u8,
    id: []const u8 = "",
    class_name: []const u8 = "",
};

fn asNode(node: z_css.matcher.Node) *const Node {
    return @ptrCast(@alignCast(node));
}

fn cTag(_: ?*anyopaque, node: z_css.matcher.Node) callconv(.c) z_css.DomStr {
    return z_css.DomStr.fromSlice(asNode(node).tag);
}
fn cNs(_: ?*anyopaque, _: z_css.matcher.Node) callconv(.c) z_css.DomStr {
    return z_css.DomStr.fromSlice("");
}
fn cId(_: ?*anyopaque, node: z_css.matcher.Node) callconv(.c) z_css.DomStr {
    return z_css.DomStr.fromSlice(asNode(node).id);
}
fn cClass(_: ?*anyopaque, node: z_css.matcher.Node, cls: [*]const u8, len: usize) callconv(.c) c_int {
    const want = cls[0..len];
    var it = std.mem.tokenizeAny(u8, asNode(node).class_name, " ");
    while (it.next()) |w| {
        if (std.mem.eql(u8, w, want)) return 1;
    }
    return 0;
}
fn cAttr(_: ?*anyopaque, node: z_css.matcher.Node, name: [*]const u8, nlen: usize) callconv(.c) z_css.DomStr {
    if (std.ascii.eqlIgnoreCase(name[0..nlen], "class")) {
        return z_css.DomStr.fromSlice(asNode(node).class_name);
    }
    return z_css.DomStr.missing();
}
fn cWalk(_: ?*anyopaque, _: z_css.matcher.Node) callconv(.c) ?z_css.matcher.Node {
    return null;
}
fn cFlag(_: ?*anyopaque, _: z_css.matcher.Node) callconv(.c) c_int {
    return 1;
}
fn cPseudo(_: ?*anyopaque, _: z_css.matcher.Node, _: [*]const u8, _: usize) callconv(.c) c_int {
    return 0;
}

const vtable = z_css.DomVTable{
    .tag_name = &cTag,
    .namespace_uri = &cNs,
    .id = &cId,
    .has_class = &cClass,
    .get_attribute = &cAttr,
    .parent_element = &cWalk,
    .prev_element_sibling = &cWalk,
    .next_element_sibling = &cWalk,
    .first_element_child = &cWalk,
    .is_empty = &cFlag,
    .matches_pseudo_class = &cPseudo,
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;

    const css = "div.card { color: tomato; width: 24px; }";
    var sheet = try z_css.parseCssom(gpa, css);
    defer sheet.deinit();

    var index = try z_css.CascadeIndex.init(gpa, &.{.{ .sheet = &sheet, .origin = .author }}, .{});
    defer index.deinit();

    var node = Node{ .tag = "div", .class_name = "card" };
    var style = try index.computeStyle(gpa, .{
        .sheets = &.{},
        .vtable = &vtable,
        .node = @ptrCast(&node),
    });
    defer style.deinit();

    var stdout_buf: [256]u8 = undefined;
    var stdout_w: Io.File.Writer = .init(.stdout(), io, &stdout_buf);
    const w = &stdout_w.interface;

    if (style.get(.color)) |val| {
        if (val == .color) {
            if (val.color.toRgba()) |c| {
                try w.print("color: rgb({d:.0} {d:.0} {d:.0} / {d:.2})\n", .{
                    c.r * 255.0, c.g * 255.0, c.b * 255.0, c.a,
                });
            }
        }
    }
    if (style.get(.width)) |val| {
        if (val == .length_percentage) {
            if (val.length_percentage == .length) {
                try w.print("width: {d}px\n", .{val.length_percentage.length.value});
            }
        }
    }
    try w.flush();
}
