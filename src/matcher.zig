//! DOM-agnostic selector matching (Selectors 3/4). Zero-allocation hot path.
const std = @import("std");
const selector = @import("selector.zig");
const limits = @import("limits.zig");

pub const SelectorList = selector.SelectorList;
pub const ComplexSelector = selector.ComplexSelector;
pub const CompoundSelector = selector.CompoundSelector;
pub const SimpleSelector = selector.SimpleSelector;
pub const Combinator = selector.Combinator;
pub const WqName = selector.WqName;
pub const Namespace = selector.Namespace;
pub const AttributeSelector = selector.AttributeSelector;
pub const AttrMatcher = selector.AttrMatcher;
pub const AttrFlag = selector.AttrFlag;
pub const PseudoClass = selector.PseudoClass;
pub const Nth = selector.Nth;
pub const RelativeSelector = selector.RelativeSelector;

pub const Node = *const anyopaque;

/// C-compatible string view. `ptr == null` means missing (for attributes).
pub const Str = extern struct {
    ptr: ?[*]const u8 = null,
    len: usize = 0,

    pub fn fromSlice(s: []const u8) Str {
        return .{ .ptr = s.ptr, .len = s.len };
    }

    pub fn missing() Str {
        return .{ .ptr = null, .len = 0 };
    }

    pub fn slice(self: Str) []const u8 {
        const p = self.ptr orelse return &.{};
        return p[0..self.len];
    }

    pub fn isMissing(self: Str) bool {
        return self.ptr == null;
    }
};

pub const TagNameFn = *const fn (ctx: ?*anyopaque, node: Node) callconv(.c) Str;
pub const HasClassFn = *const fn (ctx: ?*anyopaque, node: Node, cls: [*]const u8, len: usize) callconv(.c) c_int;
pub const GetAttrFn = *const fn (ctx: ?*anyopaque, node: Node, name: [*]const u8, name_len: usize) callconv(.c) Str;
pub const WalkFn = *const fn (ctx: ?*anyopaque, node: Node) callconv(.c) ?Node;
pub const FlagFn = *const fn (ctx: ?*anyopaque, node: Node) callconv(.c) c_int;
pub const PseudoFn = *const fn (ctx: ?*anyopaque, node: Node, name: [*]const u8, len: usize) callconv(.c) c_int;

/// C ABI vtable. Null callbacks are treated as a safe non-match / missing value.
pub const DomVTable = extern struct {
    tag_name: ?TagNameFn = null,
    namespace_uri: ?TagNameFn = null,
    id: ?TagNameFn = null,
    has_class: ?HasClassFn = null,
    get_attribute: ?GetAttrFn = null,
    parent_element: ?WalkFn = null,
    prev_element_sibling: ?WalkFn = null,
    next_element_sibling: ?WalkFn = null,
    first_element_child: ?WalkFn = null,
    is_empty: ?FlagFn = null,
    matches_pseudo_class: ?PseudoFn = null,
};

const Eval = struct {
    vtable: *const DomVTable,
    user_ctx: ?*anyopaque,
    parent_sel: ?*const SelectorList,
    scope_root: ?Node = null,
    sel_depth: u32 = 0,
};

pub fn matches(
    list: SelectorList,
    vtable: *const DomVTable,
    node: Node,
    ctx: ?*anyopaque,
    parent_sel: ?*const SelectorList,
) bool {
    return matchingSpecificityScoped(list, vtable, node, ctx, parent_sel, null) != null;
}

/// Specificity of the most specific matching complex selector, or null if none match.
pub fn matchingSpecificity(
    list: SelectorList,
    vtable: *const DomVTable,
    node: Node,
    ctx: ?*anyopaque,
    parent_sel: ?*const SelectorList,
) ?selector.Specificity {
    return matchingSpecificityScoped(list, vtable, node, ctx, parent_sel, null);
}

/// Like `matchingSpecificity`, with an explicit `scope_root` for `:scope`.
/// When `scope_root` is null, `:scope` matches the document root (no parent).
pub fn matchingSpecificityScoped(
    list: SelectorList,
    vtable: *const DomVTable,
    node: Node,
    ctx: ?*anyopaque,
    parent_sel: ?*const SelectorList,
    scope_root: ?Node,
) ?selector.Specificity {
    const eval = Eval{
        .vtable = vtable,
        .user_ctx = ctx,
        .parent_sel = parent_sel,
        .scope_root = scope_root,
    };
    var best: ?selector.Specificity = null;
    for (list.selectors) |complex| {
        if (!matchesComplex(complex, node, eval)) continue;
        const spec = complex.specificity();
        if (best == null or spec.compare(best.?) == .gt) best = spec;
    }
    return best;
}

/// Walks parent links (bounded by `limits.MAX_DOM_WALK`) to locate the document root.
pub fn documentRoot(vtable: *const DomVTable, node: Node, ctx: ?*anyopaque) Node {
    const eval = Eval{
        .vtable = vtable,
        .user_ctx = ctx,
        .parent_sel = null,
    };
    var cur = node;
    var hops: u32 = 0;
    while (hops < limits.MAX_DOM_WALK) : (hops += 1) {
        const p = parentOf(eval, cur) orelse return cur;
        cur = p;
    }
    return cur;
}

/// Matches a forgiving list of relative selectors (such as `@scope ... to (...)`)
/// against `node` relative to `scope_root`.
pub fn matchesRelativeList(
    rels: []const RelativeSelector,
    node: Node,
    scope_root: Node,
    vtable: *const DomVTable,
    ctx: ?*anyopaque,
) bool {
    const eval = Eval{
        .vtable = vtable,
        .user_ctx = ctx,
        .parent_sel = null,
        .scope_root = scope_root,
    };
    for (rels) |rel| {
        if (matchesRelativeAnchored(rel, node, scope_root, eval)) return true;
    }
    return false;
}

fn complexHasScope(complex: ComplexSelector) bool {
    for (complex.compounds) |comp| {
        for (comp.simples) |s| {
            switch (s) {
                .pseudo_class => |pc| switch (pc) {
                    .ident => |name| if (eqlAscii(name, "scope")) return true,
                    .is, .where, .not => |list| {
                        for (list.selectors) |cx| {
                            if (complexHasScope(cx)) return true;
                        }
                    },
                    else => {},
                },
                else => {},
            }
        }
    }
    return false;
}

fn matchesRelativeAnchored(rel: RelativeSelector, node: Node, scope_root: Node, eval: Eval) bool {
    const complex = rel.complex;
    if (complex.compounds.len == 0) return false;
    if (complex.combinators.len + 1 != complex.compounds.len) return false;
    if (rel.leading == null and complexHasScope(complex)) {
        return matchesComplex(complex, node, eval);
    }
    const leading: Combinator = rel.leading orelse .descendant;
    return matchComplexBack(complex, complex.compounds.len - 1, node, leading, scope_root, eval);
}

fn matchComplexBack(
    complex: ComplexSelector,
    idx: usize,
    cur: Node,
    leading: Combinator,
    scope_root: Node,
    eval: Eval,
) bool {
    if (!matchesCompound(complex.compounds[idx], cur, eval)) return false;
    if (idx == 0) {
        return switch (leading) {
            .child => parentOf(eval, cur) == scope_root,
            .descendant => isStrictDescendant(eval, cur, scope_root),
            .next_sibling => prevSibling(eval, cur) == scope_root,
            .subsequent_sibling => isFollowingSibling(eval, cur, scope_root),
        };
    }
    const prev_idx = idx - 1;
    return switch (complex.combinators[prev_idx]) {
        .child => blk: {
            const p = parentOf(eval, cur) orelse break :blk false;
            break :blk matchComplexBack(complex, prev_idx, p, leading, scope_root, eval);
        },
        .descendant => blk: {
            var p = parentOf(eval, cur);
            var hops: u32 = 0;
            while (p) |par| {
                hops += 1;
                if (hops > limits.MAX_DOM_WALK) break :blk false;
                if (matchComplexBack(complex, prev_idx, par, leading, scope_root, eval)) break :blk true;
                p = parentOf(eval, par);
            }
            break :blk false;
        },
        .next_sibling => blk: {
            const prev = prevSibling(eval, cur) orelse break :blk false;
            break :blk matchComplexBack(complex, prev_idx, prev, leading, scope_root, eval);
        },
        .subsequent_sibling => blk: {
            var p = prevSibling(eval, cur);
            var hops: u32 = 0;
            while (p) |par| {
                hops += 1;
                if (hops > limits.MAX_DOM_WALK) break :blk false;
                if (matchComplexBack(complex, prev_idx, par, leading, scope_root, eval)) break :blk true;
                p = prevSibling(eval, par);
            }
            break :blk false;
        },
    };
}

fn isStrictDescendant(eval: Eval, node: Node, ancestor: Node) bool {
    var p = parentOf(eval, node);
    var hops: u32 = 0;
    while (p) |par| {
        hops += 1;
        if (hops > limits.MAX_DOM_WALK) return false;
        if (par == ancestor) return true;
        p = parentOf(eval, par);
    }
    return false;
}

fn isFollowingSibling(eval: Eval, node: Node, earlier: Node) bool {
    var p = prevSibling(eval, node);
    var hops: u32 = 0;
    while (p) |sib| {
        hops += 1;
        if (hops > limits.MAX_DOM_WALK) return false;
        if (sib == earlier) return true;
        p = prevSibling(eval, sib);
    }
    return false;
}

fn matchesList(list: SelectorList, node: Node, eval: Eval) bool {
    if (eval.sel_depth >= limits.MAX_SELECTOR_DEPTH) return false;
    for (list.selectors) |complex| {
        if (matchesComplex(complex, node, eval)) return true;
    }
    return false;
}

fn matchesComplex(complex: ComplexSelector, node: Node, eval: Eval) bool {
    if (complex.compounds.len == 0) return false;
    if (complex.combinators.len + 1 != complex.compounds.len) return false;

    var current = node;
    var i = complex.compounds.len - 1;
    if (!matchesCompound(complex.compounds[i], current, eval)) return false;

    while (i > 0) {
        i -= 1;
        current = switch (complex.combinators[i]) {
            .child => blk: {
                const p = parentOf(eval, current) orelse return false;
                if (!matchesCompound(complex.compounds[i], p, eval)) return false;
                break :blk p;
            },
            .descendant => blk: {
                var p = parentOf(eval, current);
                var hops: u32 = 0;
                while (p) |par| {
                    hops += 1;
                    if (hops > limits.MAX_DOM_WALK) return false;
                    if (matchesCompound(complex.compounds[i], par, eval)) break :blk par;
                    p = parentOf(eval, par);
                }
                return false;
            },
            .next_sibling => blk: {
                const prev = prevSibling(eval, current) orelse return false;
                if (!matchesCompound(complex.compounds[i], prev, eval)) return false;
                break :blk prev;
            },
            .subsequent_sibling => blk: {
                var p = prevSibling(eval, current);
                var hops: u32 = 0;
                while (p) |par| {
                    hops += 1;
                    if (hops > limits.MAX_DOM_WALK) return false;
                    if (matchesCompound(complex.compounds[i], par, eval)) break :blk par;
                    p = prevSibling(eval, par);
                }
                return false;
            },
        };
    }
    return true;
}

fn matchesCompound(compound: CompoundSelector, node: Node, eval: Eval) bool {
    if (compound.simples.len == 0) return false;
    for (compound.simples) |simple| {
        if (!matchesSimple(simple, node, eval)) return false;
    }
    return true;
}

fn matchesSimple(simple: SimpleSelector, node: Node, eval: Eval) bool {
    return switch (simple) {
        .type => |wq| matchesType(wq, node, eval),
        .id => |id| eqlBytes(callStr(eval.vtable.id, eval, node), id, false),
        .class => |cls| hasClass(eval, node, cls),
        .attribute => |attr| matchesAttribute(attr, node, eval),
        .pseudo_class => |pc| matchesPseudoClass(pc, node, eval),
        .pseudo_element => false,
        .nesting => blk: {
            const parent = eval.parent_sel orelse break :blk false;
            var inner = eval;
            inner.sel_depth += 1;
            break :blk matchesList(parent.*, node, inner);
        },
    };
}

fn matchesType(wq: WqName, node: Node, eval: Eval) bool {
    if (!matchesNs(wq.namespace, node, eval)) return false;
    if (wq.universal) return true;
    return eqlBytes(callStr(eval.vtable.tag_name, eval, node), wq.name, true);
}

fn matchesNs(ns: Namespace, node: Node, eval: Eval) bool {
    const uri = callStr(eval.vtable.namespace_uri, eval, node);
    return switch (ns) {
        .none, .star => true,
        .empty => uri.len == 0,
        .named => |name| eqlBytes(uri, name, false),
    };
}

fn matchesAttribute(attr: AttributeSelector, node: Node, eval: Eval) bool {
    const raw = getAttr(eval, node, attr.name.name) orelse return false;
    if (attr.matcher == .exists) return true;
    const expected = unwrapAttrValue(attr.value orelse return false);
    const insensitive = attr.flag == .i;
    // `s` and default: case-sensitive
    return switch (attr.matcher) {
        .exists => true,
        .exact => eqlBytes(raw, expected, insensitive),
        .includes => wordContains(raw, expected, insensitive),
        .dash => dashMatch(raw, expected, insensitive),
        .prefix => prefixMatch(raw, expected, insensitive),
        .suffix => suffixMatch(raw, expected, insensitive),
        .substring => substringMatch(raw, expected, insensitive),
    };
}

fn unwrapAttrValue(raw: []const u8) []const u8 {
    if (raw.len >= 2 and (raw[0] == '"' or raw[0] == '\'') and raw[raw.len - 1] == raw[0]) {
        return raw[1 .. raw.len - 1];
    }
    return raw;
}

fn matchesPseudoClass(pc: PseudoClass, node: Node, eval: Eval) bool {
    return switch (pc) {
        .ident => |name| matchesIdentPseudo(name, node, eval),
        .not => |list| blk: {
            var inner = eval;
            inner.sel_depth += 1;
            break :blk !matchesList(list, node, inner);
        },
        .is, .where => |list| blk: {
            var inner = eval;
            inner.sel_depth += 1;
            break :blk matchesList(list, node, inner);
        },
        .has => |rels| blk: {
            var inner = eval;
            inner.sel_depth += 1;
            inner.scope_root = node;
            break :blk matchesHas(rels, node, inner);
        },
        .nth_child => |nth| matchesNth(nth, node, eval, .forward, .all),
        .nth_last_child => |nth| matchesNth(nth, node, eval, .backward, .all),
        .nth_of_type => |nth| matchesNth(nth, node, eval, .forward, .of_type),
        .nth_last_of_type => |nth| matchesNth(nth, node, eval, .backward, .of_type),
        .lang => |lang| matchesLang(unwrapAttrValue(lang), node, eval),
        .dir => |dir| callPseudo(eval, node, "dir") or matchesDirAttr(unwrapAttrValue(dir), node, eval),
        .function => false,
    };
}

fn matchesIdentPseudo(name: []const u8, node: Node, eval: Eval) bool {
    if (eqlAscii(name, "root")) return parentOf(eval, node) == null;
    if (eqlAscii(name, "empty")) return isEmpty(eval, node);
    if (eqlAscii(name, "first-child")) return prevSibling(eval, node) == null;
    if (eqlAscii(name, "last-child")) return nextSibling(eval, node) == null;
    if (eqlAscii(name, "only-child")) return prevSibling(eval, node) == null and nextSibling(eval, node) == null;
    if (eqlAscii(name, "first-of-type")) return !hasTypedSibling(eval, node, .prev);
    if (eqlAscii(name, "last-of-type")) return !hasTypedSibling(eval, node, .next);
    if (eqlAscii(name, "only-of-type")) {
        return !hasTypedSibling(eval, node, .prev) and !hasTypedSibling(eval, node, .next);
    }
    if (eqlAscii(name, "scope")) {
        if (eval.scope_root) |sr| return node == sr;
        return parentOf(eval, node) == null;
    }
    return callPseudo(eval, node, name);
}

fn matchesHas(rels: []const RelativeSelector, node: Node, eval: Eval) bool {
    for (rels) |rel| {
        const comb = rel.leading orelse Combinator.descendant;
        if (existsRelative(node, comb, rel.complex, eval)) return true;
    }
    return false;
}

fn existsRelative(anchor: Node, comb: Combinator, complex: ComplexSelector, eval: Eval) bool {
    switch (comb) {
        .child => {
            var n = firstChild(eval, anchor);
            var hops: u32 = 0;
            while (n) |cur| {
                hops += 1;
                if (hops > limits.MAX_DOM_WALK) return false;
                if (matchesComplex(complex, cur, eval)) return true;
                n = nextSibling(eval, cur);
            }
            return false;
        },
        .descendant => {
            var n = firstChild(eval, anchor);
            var hops: u32 = 0;
            while (n) |cur| {
                hops += 1;
                if (hops > limits.MAX_DOM_WALK) return false;
                if (matchesComplex(complex, cur, eval)) return true;
                n = nextDescendant(eval, cur, anchor);
            }
            return false;
        },
        .next_sibling => {
            const n = nextSibling(eval, anchor) orelse return false;
            return matchesComplex(complex, n, eval);
        },
        .subsequent_sibling => {
            var n = nextSibling(eval, anchor);
            var hops: u32 = 0;
            while (n) |cur| {
                hops += 1;
                if (hops > limits.MAX_DOM_WALK) return false;
                if (matchesComplex(complex, cur, eval)) return true;
                n = nextSibling(eval, cur);
            }
            return false;
        },
    }
}

fn nextDescendant(eval: Eval, cur: Node, root: Node) ?Node {
    if (firstChild(eval, cur)) |ch| return ch;
    var n: Node = cur;
    var hops: u32 = 0;
    while (true) {
        hops += 1;
        if (hops > limits.MAX_DOM_WALK) return null;
        if (nextSibling(eval, n)) |sib| return sib;
        const p = parentOf(eval, n) orelse return null;
        if (p == root) return null;
        n = p;
    }
}

const NthDir = enum { forward, backward };
const NthFilter = enum { all, of_type };

fn matchesNth(nth: Nth, node: Node, eval: Eval, dir: NthDir, filter: NthFilter) bool {
    if (nth.of) |of_list| {
        if (!matchesList(of_list, node, eval)) return false;
    }
    const index = siblingIndex(node, eval, dir, filter, nth.of) orelse return false;
    return anbMatch(nth.a, nth.b, index);
}

fn siblingIndex(
    node: Node,
    eval: Eval,
    dir: NthDir,
    filter: NthFilter,
    of_list: ?SelectorList,
) ?i32 {
    const tag = callStr(eval.vtable.tag_name, eval, node);
    var idx: i32 = 0;

    if (dir == .forward) {
        var n: ?Node = firstAmongSiblings(eval, node);
        var hops: u32 = 0;
        while (n) |cur| {
            hops += 1;
            if (hops > limits.MAX_DOM_WALK) return null;
            if (countsForNth(cur, eval, filter, of_list, tag)) {
                idx += 1;
                if (cur == node) return idx;
            }
            n = nextSibling(eval, cur);
        }
        return null;
    }

    var n: ?Node = node;
    var hops: u32 = 0;
    while (n) |cur| {
        hops += 1;
        if (hops > limits.MAX_DOM_WALK) return null;
        if (nextSibling(eval, cur)) |nx| {
            n = nx;
            continue;
        }
        break;
    }
    var cur = n;
    hops = 0;
    while (cur) |c| {
        hops += 1;
        if (hops > limits.MAX_DOM_WALK) return null;
        if (countsForNth(c, eval, filter, of_list, tag)) {
            idx += 1;
            if (c == node) return idx;
        }
        cur = prevSibling(eval, c);
    }
    return null;
}

fn countsForNth(
    cur: Node,
    eval: Eval,
    filter: NthFilter,
    of_list: ?SelectorList,
    tag: []const u8,
) bool {
    if (of_list) |list| return matchesList(list, cur, eval);
    return switch (filter) {
        .all => true,
        .of_type => eqlBytes(callStr(eval.vtable.tag_name, eval, cur), tag, true),
    };
}

fn firstAmongSiblings(eval: Eval, node: Node) Node {
    var n = node;
    while (prevSibling(eval, n)) |p| n = p;
    return n;
}

fn anbMatch(a: i32, b: i32, index: i32) bool {
    if (index < 1) return false;
    if (a == 0) return index == b;
    if (a > 0) {
        return index >= b and @rem(index - b, a) == 0;
    }
    return index <= b and @rem(b - index, -a) == 0;
}

fn hasTypedSibling(eval: Eval, node: Node, which: enum { prev, next }) bool {
    const tag = callStr(eval.vtable.tag_name, eval, node);
    var n = switch (which) {
        .prev => prevSibling(eval, node),
        .next => nextSibling(eval, node),
    };
    while (n) |cur| {
        if (eqlBytes(callStr(eval.vtable.tag_name, eval, cur), tag, true)) return true;
        n = switch (which) {
            .prev => prevSibling(eval, cur),
            .next => nextSibling(eval, cur),
        };
    }
    return false;
}

fn matchesLang(wanted: []const u8, node: Node, eval: Eval) bool {
    var n: ?Node = node;
    while (n) |cur| {
        if (getAttr(eval, cur, "lang")) |lang| {
            return langPrefixMatch(lang, wanted);
        }
        n = parentOf(eval, cur);
    }
    return callPseudo(eval, node, "lang");
}

fn matchesDirAttr(wanted: []const u8, node: Node, eval: Eval) bool {
    const dir = getAttr(eval, node, "dir") orelse return false;
    return eqlBytes(dir, wanted, true);
}

fn langPrefixMatch(actual: []const u8, wanted: []const u8) bool {
    if (wanted.len == 0) return false;
    if (actual.len < wanted.len) return false;
    if (!eqlBytes(actual[0..wanted.len], wanted, true)) return false;
    if (actual.len == wanted.len) return true;
    return actual[wanted.len] == '-';
}

fn callStr(fn_ptr: ?TagNameFn, eval: Eval, node: Node) []const u8 {
    const f = fn_ptr orelse return &.{};
    return f(eval.user_ctx, node).slice();
}

fn getAttr(eval: Eval, node: Node, name: []const u8) ?[]const u8 {
    const f = eval.vtable.get_attribute orelse return null;
    const s = f(eval.user_ctx, node, name.ptr, name.len);
    if (s.isMissing()) return null;
    return s.slice();
}

fn hasClass(eval: Eval, node: Node, cls: []const u8) bool {
    const f = eval.vtable.has_class orelse return false;
    return f(eval.user_ctx, node, cls.ptr, cls.len) != 0;
}

fn parentOf(eval: Eval, node: Node) ?Node {
    const f = eval.vtable.parent_element orelse return null;
    return f(eval.user_ctx, node);
}

fn prevSibling(eval: Eval, node: Node) ?Node {
    const f = eval.vtable.prev_element_sibling orelse return null;
    return f(eval.user_ctx, node);
}

fn nextSibling(eval: Eval, node: Node) ?Node {
    const f = eval.vtable.next_element_sibling orelse return null;
    return f(eval.user_ctx, node);
}

fn firstChild(eval: Eval, node: Node) ?Node {
    const f = eval.vtable.first_element_child orelse return null;
    return f(eval.user_ctx, node);
}

fn isEmpty(eval: Eval, node: Node) bool {
    const f = eval.vtable.is_empty orelse return false;
    return f(eval.user_ctx, node) != 0;
}

fn callPseudo(eval: Eval, node: Node, name: []const u8) bool {
    const f = eval.vtable.matches_pseudo_class orelse return false;
    return f(eval.user_ctx, node, name.ptr, name.len) != 0;
}

fn eqlAscii(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

fn eqlBytes(a: []const u8, b: []const u8, insensitive: bool) bool {
    if (insensitive) return std.ascii.eqlIgnoreCase(a, b);
    return std.mem.eql(u8, a, b);
}

fn wordContains(hay: []const u8, needle: []const u8, insensitive: bool) bool {
    if (needle.len == 0) return false;
    if (std.mem.indexOfAny(u8, needle, " \t\n\r\x0c") != null) return false;
    var it = std.mem.tokenizeAny(u8, hay, " \t\n\r\x0c");
    while (it.next()) |word| {
        if (eqlBytes(word, needle, insensitive)) return true;
    }
    return false;
}

fn dashMatch(hay: []const u8, needle: []const u8, insensitive: bool) bool {
    if (needle.len == 0) return hay.len == 0;
    if (hay.len < needle.len) return false;
    if (!eqlBytes(hay[0..needle.len], needle, insensitive)) return false;
    return hay.len == needle.len or hay[needle.len] == '-';
}

fn prefixMatch(hay: []const u8, needle: []const u8, insensitive: bool) bool {
    if (needle.len == 0) return false;
    if (hay.len < needle.len) return false;
    return eqlBytes(hay[0..needle.len], needle, insensitive);
}

fn suffixMatch(hay: []const u8, needle: []const u8, insensitive: bool) bool {
    if (needle.len == 0) return false;
    if (hay.len < needle.len) return false;
    return eqlBytes(hay[hay.len - needle.len ..], needle, insensitive);
}

fn substringMatch(hay: []const u8, needle: []const u8, insensitive: bool) bool {
    if (needle.len == 0) return false;
    if (!insensitive) return std.mem.indexOf(u8, hay, needle) != null;
    if (needle.len > hay.len) return false;
    var i: usize = 0;
    while (i + needle.len <= hay.len) : (i += 1) {
        if (eqlBytes(hay[i..][0..needle.len], needle, true)) return true;
    }
    return false;
}

// --- mock DOM (tests only) -------------------------------------------------

const MockNode = struct {
    tag: []const u8,
    ns: []const u8 = "",
    id: []const u8 = "",
    class_name: []const u8 = "",
    attrs: []const Attr = &.{},
    parent: ?*MockNode = null,
    prev: ?*MockNode = null,
    next: ?*MockNode = null,
    first_child: ?*MockNode = null,
    last_child: ?*MockNode = null,
    empty: bool = true,
    hover: bool = false,
    focus: bool = false,
    checked: bool = false,
    disabled: bool = false,
    link: bool = false,
};

const Attr = struct { name: []const u8, value: []const u8 };

fn mockPtr(n: *const MockNode) Node {
    return @ptrCast(n);
}

fn asMock(node: Node) *const MockNode {
    return @ptrCast(@alignCast(node));
}

fn cTagName(ctx: ?*anyopaque, node: Node) callconv(.c) Str {
    _ = ctx;
    return Str.fromSlice(asMock(node).tag);
}

fn cNs(ctx: ?*anyopaque, node: Node) callconv(.c) Str {
    _ = ctx;
    return Str.fromSlice(asMock(node).ns);
}

fn cId(ctx: ?*anyopaque, node: Node) callconv(.c) Str {
    _ = ctx;
    return Str.fromSlice(asMock(node).id);
}

fn cHasClass(ctx: ?*anyopaque, node: Node, cls: [*]const u8, len: usize) callconv(.c) c_int {
    _ = ctx;
    const want = cls[0..len];
    var it = std.mem.tokenizeAny(u8, asMock(node).class_name, " \t");
    while (it.next()) |word| {
        if (std.mem.eql(u8, word, want)) return 1;
    }
    return 0;
}

fn cGetAttr(ctx: ?*anyopaque, node: Node, name: [*]const u8, name_len: usize) callconv(.c) Str {
    _ = ctx;
    const key = name[0..name_len];
    for (asMock(node).attrs) |attr| {
        if (std.ascii.eqlIgnoreCase(attr.name, key)) return Str.fromSlice(attr.value);
    }
    return Str.missing();
}

fn cParent(ctx: ?*anyopaque, node: Node) callconv(.c) ?Node {
    _ = ctx;
    return if (asMock(node).parent) |p| mockPtr(p) else null;
}

fn cPrev(ctx: ?*anyopaque, node: Node) callconv(.c) ?Node {
    _ = ctx;
    return if (asMock(node).prev) |p| mockPtr(p) else null;
}

fn cNext(ctx: ?*anyopaque, node: Node) callconv(.c) ?Node {
    _ = ctx;
    return if (asMock(node).next) |p| mockPtr(p) else null;
}

fn cFirst(ctx: ?*anyopaque, node: Node) callconv(.c) ?Node {
    _ = ctx;
    return if (asMock(node).first_child) |p| mockPtr(p) else null;
}

fn cEmpty(ctx: ?*anyopaque, node: Node) callconv(.c) c_int {
    _ = ctx;
    return if (asMock(node).empty) 1 else 0;
}

fn cPseudo(ctx: ?*anyopaque, node: Node, name: [*]const u8, len: usize) callconv(.c) c_int {
    _ = ctx;
    const n = asMock(node);
    const p = name[0..len];
    if (eqlAscii(p, "hover")) return if (n.hover) 1 else 0;
    if (eqlAscii(p, "focus")) return if (n.focus) 1 else 0;
    if (eqlAscii(p, "checked")) return if (n.checked) 1 else 0;
    if (eqlAscii(p, "disabled")) return if (n.disabled) 1 else 0;
    if (eqlAscii(p, "enabled")) return if (!n.disabled) 1 else 0;
    if (eqlAscii(p, "link")) return if (n.link) 1 else 0;
    return 0;
}

const mock_vtable = DomVTable{
    .tag_name = &cTagName,
    .namespace_uri = &cNs,
    .id = &cId,
    .has_class = &cHasClass,
    .get_attribute = &cGetAttr,
    .parent_element = &cParent,
    .prev_element_sibling = &cPrev,
    .next_element_sibling = &cNext,
    .first_element_child = &cFirst,
    .is_empty = &cEmpty,
    .matches_pseudo_class = &cPseudo,
};

fn appendChild(parent: *MockNode, child: *MockNode) void {
    child.parent = parent;
    parent.empty = false;
    if (parent.first_child == null) {
        parent.first_child = child;
        parent.last_child = child;
        return;
    }
    const last = parent.last_child.?;
    last.next = child;
    child.prev = last;
    parent.last_child = child;
}

const Parsed = struct {
    arena: std.heap.ArenaAllocator,
    list: SelectorList,

    fn deinit(self: *Parsed) void {
        self.arena.deinit();
    }
};

fn parseSel(src: []const u8) !Parsed {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    errdefer arena.deinit();
    const list = (try selector.parseSelectorList(arena.allocator(), src)) orelse return error.InvalidSelector;
    return .{ .arena = arena, .list = list };
}

fn doesMatch(list: SelectorList, node: *const MockNode, parent_sel: ?*const SelectorList) bool {
    return matches(list, &mock_vtable, mockPtr(node), null, parent_sel);
}

fn expectSel(src: []const u8, node: *const MockNode, want: bool) !void {
    var parsed = try parseSel(src);
    defer parsed.deinit();
    try std.testing.expectEqual(want, doesMatch(parsed.list, node, null));
}

test "combinators child descendant sibling" {
    var html = MockNode{ .tag = "html" };
    var body = MockNode{ .tag = "body" };
    var div = MockNode{ .tag = "div", .id = "box", .class_name = "wrap" };
    var p1 = MockNode{ .tag = "p", .class_name = "item" };
    var p2 = MockNode{ .tag = "p", .class_name = "item active" };
    var span = MockNode{ .tag = "span", .class_name = "note" };
    var other = MockNode{ .tag = "div", .class_name = "other" };
    appendChild(&html, &body);
    appendChild(&body, &div);
    appendChild(&body, &other);
    appendChild(&div, &p1);
    appendChild(&div, &p2);
    appendChild(&div, &span);

    try expectSel("html", &html, true);
    try expectSel("div > p", &p1, true);
    try expectSel("div > p", &span, false);
    try expectSel("body p", &p2, true);
    try expectSel("body p", &other, false);
    try expectSel("p + span", &span, true);
    try expectSel("p + span", &p2, false);
    try expectSel("p ~ span", &span, true);
    try expectSel("p.item + p.item", &p2, true);
    try expectSel("div.other", &other, true);
    try expectSel("#box", &div, true);
    try expectSel(":root", &html, true);
    try expectSel(":root", &body, false);
}

test "attribute matchers i/s flags" {
    const attrs = [_]Attr{
        .{ .name = "title", .value = "Hello World" },
        .{ .name = "lang", .value = "en-US" },
        .{ .name = "class", .value = "foo bar" },
    };
    var el = MockNode{ .tag = "div", .attrs = &attrs };

    try expectSel("[title]", &el, true);
    try expectSel("[missing]", &el, false);
    try expectSel("[title=\"Hello World\"]", &el, true);
    try expectSel("[title=hello i]", &el, false); // whole string, not first word
    try expectSel("[title=\"hello world\" i]", &el, true);
    try expectSel("[title=\"hello world\" s]", &el, false);
    try expectSel("[class~=bar]", &el, true);
    try expectSel("[class~=BAR i]", &el, true);
    try expectSel("[lang|=en]", &el, true);
    try expectSel("[lang|=EN i]", &el, true);
    try expectSel("[title^=Hello]", &el, true);
    try expectSel("[title$=World]", &el, true);
    try expectSel("[title*=\"lo Wo\"]", &el, true);
    try expectSel("[title*=\"LO WO\" i]", &el, true);
    try expectSel("[title*=\"LO WO\" s]", &el, false);
}

test "nth-child 2n+1 of .item" {
    var wrap = MockNode{ .tag = "div" };
    var a = MockNode{ .tag = "p", .class_name = "item" };
    var skip = MockNode{ .tag = "span", .class_name = "skip" };
    var b = MockNode{ .tag = "p", .class_name = "item" };
    var c = MockNode{ .tag = "p", .class_name = "item" };
    appendChild(&wrap, &a);
    appendChild(&wrap, &skip);
    appendChild(&wrap, &b);
    appendChild(&wrap, &c);

    try expectSel(":nth-child(2n+1 of .item)", &a, true); // 1
    try expectSel(":nth-child(2n+1 of .item)", &skip, false);
    try expectSel(":nth-child(2n+1 of .item)", &b, false); // 2
    try expectSel(":nth-child(2n+1 of .item)", &c, true); // 3
    try expectSel(":nth-child(odd)", &a, true);
    try expectSel(":first-child", &a, true);
    try expectSel(":last-child", &c, true);
    try expectSel("p:nth-of-type(2)", &b, true);
}

test "is where not has" {
    var wrap = MockNode{ .tag = "div", .class_name = "wrap" };
    var item = MockNode{ .tag = "p", .class_name = "item" };
    var note = MockNode{ .tag = "span", .class_name = "note" };
    appendChild(&wrap, &item);
    appendChild(&wrap, &note);

    try expectSel(":is(span, p.item)", &item, true);
    try expectSel(":is(span, p.item)", &note, true);
    try expectSel(":is(span, p.item)", &wrap, false);
    try expectSel(":where(#missing, .wrap)", &wrap, true);
    try expectSel(":not(.item)", &note, true);
    try expectSel(":not(.item)", &item, false);
    try expectSel(":has(> .item)", &wrap, true);
    try expectSel(":has(> .item)", &item, false);
    try expectSel(":has(.note)", &wrap, true);
    try expectSel("div:has(span.note)", &wrap, true);
}

test "nesting parent context and pseudo states" {
    var wrap = MockNode{ .tag = "div", .class_name = "wrap", .hover = true };
    var inner = MockNode{ .tag = "div", .class_name = "wrap inner", .checked = true };
    var link = MockNode{ .tag = "a", .link = true, .focus = true, .disabled = false };
    appendChild(&wrap, &inner);

    var parent_parsed = try parseSel(".wrap");
    defer parent_parsed.deinit();
    var nested = try parseSel("&.inner");
    defer nested.deinit();
    try std.testing.expect(doesMatch(nested.list, &inner, &parent_parsed.list));
    try std.testing.expect(!doesMatch(nested.list, &wrap, &parent_parsed.list));
    try std.testing.expect(!doesMatch(nested.list, &inner, null));

    try expectSel(":hover", &wrap, true);
    try expectSel(":hover", &inner, false);
    try expectSel(":checked", &inner, true);
    try expectSel(":link:focus", &link, true);
    try expectSel(":disabled", &link, false);
    try expectSel(":enabled", &link, true);
}

test "null callbacks are safe non-matches" {
    const empty_vt = DomVTable{};
    var parsed = try parseSel("div");
    defer parsed.deinit();
    var node = MockNode{ .tag = "div" };
    try std.testing.expect(!matches(parsed.list, &empty_vt, mockPtr(&node), null, null));
}

test "universal and namespace" {
    var svg = MockNode{ .tag = "a", .ns = "svg" };
    var html_a = MockNode{ .tag = "a", .ns = "" };
    try expectSel("*", &svg, true);
    try expectSel("svg|a", &svg, true);
    try expectSel("svg|a", &html_a, false);
    try expectSel("|a", &html_a, true);
    try expectSel("*|a", &svg, true);
}

test ":scope matches document root when unscoped and scope_root when scoped" {
    var root = MockNode{ .tag = "html" };
    var card = MockNode{ .tag = "div", .class_name = "card" };
    var p = MockNode{ .tag = "p" };
    appendChild(&root, &card);
    appendChild(&card, &p);

    var sel_scope = try parseSel(":scope");
    defer sel_scope.deinit();
    try std.testing.expectEqual(selector.Specificity{ .a = 0, .b = 1, .c = 0 }, sel_scope.list.specificity());

    // Without scope_root, :scope matches document root (no parent) only.
    try std.testing.expect(doesMatch(sel_scope.list, &root, null));
    try std.testing.expect(!doesMatch(sel_scope.list, &card, null));
    try std.testing.expect(!doesMatch(sel_scope.list, &p, null));

    // With explicit scope_root = &card, :scope matches card only.
    try std.testing.expect(matchingSpecificityScoped(sel_scope.list, &mock_vtable, mockPtr(&card), null, null, mockPtr(&card)) != null);
    try std.testing.expect(matchingSpecificityScoped(sel_scope.list, &mock_vtable, mockPtr(&root), null, null, mockPtr(&card)) == null);
    try std.testing.expect(matchingSpecificityScoped(sel_scope.list, &mock_vtable, mockPtr(&p), null, null, mockPtr(&card)) == null);
}
