//! CSS Cascade 5: origins, layers, inheritance, var(), computed styles.
const std = @import("std");
const Allocator = std.mem.Allocator;
const parser = @import("parser.zig");
const selector = @import("selector.zig");
const matcher = @import("matcher.zig");
const properties = @import("properties.zig");
const cssom = @import("cssom.zig");
const at_rules = @import("at_rules.zig");
const values = @import("values.zig");
const color_mod = @import("color.zig");
const calc = @import("calc.zig");
const property_syntax = @import("property_syntax.zig");
const limits = @import("limits.zig");

pub const Origin = enum { user_agent, user, author };
pub const PropertyId = properties.PropertyId;
pub const PropertyValue = properties.PropertyValue;
pub const MediaEnv = at_rules.MediaEnv;
pub const Node = matcher.Node;
pub const DomVTable = matcher.DomVTable;
pub const ParseError = parser.ParseError;

pub const SheetRef = struct {
    sheet: *const cssom.StyleSheet,
    origin: Origin = .author,
};

pub const ContainerType = enum {
    normal,
    inline_size,
    size,
};

/// Layout-decoupled ancestor container descriptor (nearest ancestor first).
pub const ContainerAncestor = struct {
    /// Space-separated container names, or empty to read from `style` (if present).
    names: []const u8 = "",
    /// Container type, or `.normal` to read from `style` (if present).
    container_type: ContainerType = .normal,
    width_px: ?f64 = null,
    height_px: ?f64 = null,
    style: ?*const ComputedStyle = null,
};

pub const ComputeInput = struct {
    sheets: []const SheetRef,
    env: MediaEnv = .{},
    vtable: *const DomVTable,
    node: Node,
    ctx: ?*anyopaque = null,
    parent: ?*const ComputedStyle = null,
    inline_style: ?[]const u8 = null,
    root_font_size_px: f64 = 16,
    /// Optional ancestor containers ordered nearest-first (index 0 = parent).
    containers: []const ContainerAncestor = &.{},
    /// When true, rules inside `@starting-style` participate in the cascade.
    starting_style: bool = false,
    /// Optional root node for implicit `@scope` rules (defaults to document root).
    implicit_scope_root: ?*const anyopaque = null,
};

const CustomEntry = struct {
    source: []const u8,
    cvs: []const parser.ComponentValue,
};

const RegisteredProp = struct {
    rule: at_rules.PropertyRule,
    source: []const u8,
};

const RegisteredMap = std.StringArrayHashMapUnmanaged(RegisteredProp);

const prop_count = std.meta.tags(PropertyId).len;

pub const ComputedStyle = struct {
    arena: ?std.heap.ArenaAllocator = null,
    slots: [prop_count]PropertyValue = undefined,
    slot_set: [prop_count]u8 = @splat(0),
    customs: std.StringArrayHashMapUnmanaged(CustomEntry) = .empty,
    font_size_px: f64 = 16,
    color_rgba: color_mod.Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 1 },

    pub fn deinit(self: *ComputedStyle) void {
        if (self.arena) |*ar| ar.deinit();
        self.* = undefined;
    }

    pub fn get(self: *const ComputedStyle, id: PropertyId) ?PropertyValue {
        if (!properties.isLonghand(id)) return null;
        const i = @intFromEnum(id);
        if (i >= self.slots.len or self.slot_set[i] == 0) return null;
        return self.slots[i];
    }

    pub fn getCustom(self: *const ComputedStyle, name: []const u8) ?[]const parser.ComponentValue {
        const e = self.customs.get(name) orelse return null;
        return e.cvs;
    }

    pub fn serializeNamed(self: *const ComputedStyle, allocator: Allocator, name: []const u8) !?[]u8 {
        var aw: std.Io.Writer.Allocating = .init(allocator);
        errdefer aw.deinit();
        if (properties.isCustomName(name)) {
            const e = self.customs.get(name) orelse return null;
            try properties.serializeCvs(e.source, e.cvs, &aw.writer);
            return try aw.toOwnedSlice();
        }
        const id = properties.lookup(name) orelse return null;
        const val = self.get(id) orelse return null;
        try properties.serializeValue("", val, &aw.writer);
        return try aw.toOwnedSlice();
    }
};

const Candidate = struct {
    id: PropertyId,
    custom_name: []const u8 = "",
    value: PropertyValue,
    important: bool,
    origin: Origin,
    layer_index: i32 = -1,
    inline_style: bool = false,
    spec: selector.Specificity = .{},
    scope_proximity: u32 = std.math.maxInt(u32),
    order: u32 = 0,
    source: []const u8 = "",
};

const LayerReg = struct {
    allocator: Allocator,
    order: std.ArrayList([]const u8) = .empty,
    index: std.StringArrayHashMapUnmanaged(i32) = .empty,
    anon: u32 = 0,

    fn register(self: *LayerReg, name: []const u8) !void {
        if (self.index.get(name) != null) return;
        const owned = try self.allocator.dupe(u8, name);
        const idx: i32 = @intCast(self.order.items.len);
        try self.order.append(self.allocator, owned);
        try self.index.put(self.allocator, owned, idx);
    }

    fn nextAnon(self: *LayerReg, prefix: []const u8) ![]u8 {
        const tmp = try std.fmt.allocPrint(self.allocator, "{s}#anon{d}", .{ prefix, self.anon });
        self.anon += 1;
        return tmp;
    }

    fn registerDotted(self: *LayerReg, dotted: []const u8) !void {
        var start: usize = 0;
        while (start < dotted.len) {
            const rel = std.mem.indexOfScalar(u8, dotted[start..], '.') orelse {
                try self.register(dotted);
                return;
            };
            const cut = start + rel;
            try self.register(dotted[0..cut]);
            start = cut + 1;
        }
    }

    /// Cascade 5: sublayers of A come before unlayered styles in A.
    fn finalize(self: *LayerReg) !void {
        const first = try self.allocator.dupe([]const u8, self.order.items);
        var out: std.ArrayList([]const u8) = .empty;
        try emitLayerChildren(first, "", &out, self.allocator);
        self.order = out;
        self.index = .empty;
        for (out.items, 0..) |name, i| {
            try self.index.put(self.allocator, name, @intCast(i));
        }
    }
};

fn isDirectLayerChild(parent: []const u8, name: []const u8) bool {
    if (parent.len == 0) return std.mem.indexOfScalar(u8, name, '.') == null;
    if (name.len <= parent.len) return false;
    if (!std.mem.startsWith(u8, name, parent)) return false;
    if (name[parent.len] != '.') return false;
    return std.mem.indexOfScalar(u8, name[parent.len + 1 ..], '.') == null;
}

fn emitLayerChildren(first: []const []const u8, parent: []const u8, out: *std.ArrayList([]const u8), allocator: Allocator) !void {
    for (first) |name| {
        if (!isDirectLayerChild(parent, name)) continue;
        try emitLayerChildren(first, name, out, allocator);
        try out.append(allocator, name);
    }
}

fn joinLayer(allocator: Allocator, prefix: []const u8, segs: []const []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    if (prefix.len > 0) try out.appendSlice(allocator, prefix);
    for (segs) |s| {
        if (out.items.len > 0) try out.append(allocator, '.');
        try out.appendSlice(allocator, s);
    }
    return out.toOwnedSlice(allocator);
}

fn originRank(c: Candidate) u8 {
    return switch (c.origin) {
        .user_agent => if (c.important) 5 else 0,
        .user => if (c.important) 4 else 1,
        .author => if (c.important) 3 else 2,
    };
}

fn layerRank(c: Candidate) i32 {
    if (c.important) {
        if (c.layer_index < 0) return -1;
        return 1_000_000 - c.layer_index;
    }
    if (c.layer_index < 0) return 1_000_000;
    return c.layer_index;
}

fn candidateGreater(a: Candidate, b: Candidate) bool {
    const ra = originRank(a);
    const rb = originRank(b);
    if (ra != rb) return ra > rb;
    const la = layerRank(a);
    const lb = layerRank(b);
    if (la != lb) return la > lb;
    if (a.inline_style != b.inline_style) return a.inline_style;
    const cmp = a.spec.compare(b.spec);
    if (cmp != .eq) return cmp == .gt;
    // Cascade 6: smaller scope proximity wins (unscoped = maxInt(u32)).
    if (a.scope_proximity != b.scope_proximity) return a.scope_proximity < b.scope_proximity;
    return a.order > b.order;
}

fn candidateLessThan(_: void, a: Candidate, b: Candidate) bool {
    // Winner first (descending cascade priority).
    return candidateGreater(a, b);
}

const Collect = struct {
    allocator: Allocator,
    source: []const u8,
    origin: Origin,
    env: MediaEnv,
    vtable: *const DomVTable,
    node: Node,
    ctx: ?*anyopaque,
    layers: *LayerReg,
    checker_holder: *cssom.CheckerAlloc,
    checker: at_rules.SupportsChecker,
    order: *u32,
    all: *std.ArrayList(Candidate),
    registered_props: *RegisteredMap,
    input: ComputeInput,
};

fn registerRules(reg: *LayerReg, rules: []const cssom.Rule, prefix: []const u8, depth: u32) parser.ParseError!void {
    if (depth >= limits.MAX_PARSE_DEPTH) return;
    for (rules) |rule| {
        switch (rule) {
            .style => |s| try registerRules(reg, s.child_rules, prefix, depth + 1),
            .at => |a| switch (a) {
                .layer => |l| switch (l.rule) {
                    .statement => |names| {
                        for (names) |n| {
                            const dotted = try joinLayer(reg.allocator, prefix, n);
                            try reg.registerDotted(dotted);
                        }
                    },
                    .block => |b| {
                        const dotted = if (b.name) |n|
                            try joinLayer(reg.allocator, prefix, n)
                        else
                            try reg.nextAnon(prefix);
                        try reg.registerDotted(dotted);
                        try registerRules(reg, l.rules, dotted, depth + 1);
                    },
                },
                .media => |m| try registerRules(reg, m.rules, prefix, depth + 1),
                .supports => |s| try registerRules(reg, s.rules, prefix, depth + 1),
                .container => |c| try registerRules(reg, c.rules, prefix, depth + 1),
                .scope => |sc| try registerRules(reg, sc.rules, prefix, depth + 1),
                .starting_style => |ss| try registerRules(reg, ss.rules, prefix, depth + 1),
                else => {},
            },
        }
    }
}

fn collectRules(
    c: *Collect,
    rules: []const cssom.Rule,
    layer: []const u8,
    parent_sel: ?*const selector.SelectorList,
    active: bool,
    scope_chain: ?*const ScopeChain,
    depth: u32,
) parser.ParseError!void {
    if (depth >= limits.MAX_PARSE_DEPTH) return;
    for (rules) |*rule| {
        switch (rule.*) {
            .style => |*s| {
                if (active) {
                    try collectStyle(c, s.*, layer, parent_sel, scope_chain, depth);
                } else {
                    try collectRules(c, s.child_rules, layer, parent_sel, false, scope_chain, depth + 1);
                }
            },
            .at => |*a| switch (a.*) {
                .media => |*m| {
                    const ok = active and m.queries.evaluate(c.env);
                    try collectRules(c, m.rules, layer, parent_sel, ok, scope_chain, depth + 1);
                },
                .supports => |*s| {
                    const ok = active and c.checker.eval(c.allocator, c.source, s.condition);
                    try collectRules(c, s.rules, layer, parent_sel, ok, scope_chain, depth + 1);
                },
                .layer => |*l| switch (l.rule) {
                    .statement => {},
                    .block => |b| {
                        const dotted = if (b.name) |n|
                            try joinLayer(c.allocator, layer, n)
                        else
                            try c.layers.nextAnon(layer);
                        try collectRules(c, l.rules, dotted, parent_sel, active, scope_chain, depth + 1);
                    },
                },
                .property => |prop| {
                    if (active) {
                        try c.registered_props.put(c.allocator, prop.name, .{ .rule = prop, .source = c.source });
                    }
                },
                .container => |*cnt| {
                    const reg_ptr: ?*const RegisteredMap = if (c.registered_props.count() > 0) c.registered_props else null;
                    const ok = active and evalContainerRule(cnt.rule, c.source, c.input, reg_ptr);
                    try collectRules(c, cnt.rules, layer, parent_sel, ok, scope_chain, depth + 1);
                },
                .scope => |*sc| {
                    const node = try c.allocator.create(ScopeChain);
                    node.* = .{ .rule = &sc.rule, .parent = scope_chain };
                    if (active and sc.declarations.len > 0) {
                        const scope_sel = try selector.makeScopeSelectorList(c.allocator);
                        try collectDeclarationsWithSel(c, scope_sel, null, sc.declarations, layer, node);
                    }
                    try collectRules(c, sc.rules, layer, parent_sel, active, node, depth + 1);
                },
                .starting_style => |*ss| {
                    const ok = active and c.input.starting_style;
                    if (ok and ss.declarations.len > 0) {
                        if (parent_sel) |ps| {
                            try collectDeclarationsWithSel(c, ps.*, null, ss.declarations, layer, scope_chain);
                        } else if (scope_chain != null) {
                            const scope_sel = try selector.makeScopeSelectorList(c.allocator);
                            try collectDeclarationsWithSel(c, scope_sel, null, ss.declarations, layer, scope_chain);
                        }
                    }
                    try collectRules(c, ss.rules, layer, parent_sel, ok, scope_chain, depth + 1);
                },
                else => {},
            },
        }
    }
}

fn collectDeclarationsWithSel(
    c: *Collect,
    sels: selector.SelectorList,
    parent_sel: ?*const selector.SelectorList,
    declarations: []const properties.TypedDeclaration,
    layer: []const u8,
    scope_chain: ?*const ScopeChain,
) parser.ParseError!void {
    var proximity: u32 = std.math.maxInt(u32);
    const spec = if (scope_chain) |sc| blk: {
        const m = evalScopeMatch(sc, sels, parent_sel, c.input) orelse return;
        proximity = m.proximity;
        break :blk m.spec;
    } else matcher.matchingSpecificity(sels, c.vtable, c.node, c.ctx, parent_sel) orelse return;
    const layer_index: i32 = if (layer.len == 0) -1 else c.layers.index.get(layer) orelse -1;
    for (declarations) |d| {
        const cand = Candidate{
            .id = d.id,
            .custom_name = d.custom_name orelse "",
            .value = d.value,
            .important = d.important,
            .origin = c.origin,
            .layer_index = layer_index,
            .inline_style = false,
            .spec = spec,
            .scope_proximity = proximity,
            .order = c.order.*,
            .source = c.source,
        };
        c.order.* += 1;
        try c.all.append(c.allocator, cand);
    }
}

fn collectStyle(
    c: *Collect,
    s: cssom.StyleRule,
    layer: []const u8,
    parent_sel: ?*const selector.SelectorList,
    scope_chain: ?*const ScopeChain,
    depth: u32,
) parser.ParseError!void {
    var proximity: u32 = std.math.maxInt(u32);
    const matched_spec: ?selector.Specificity = if (scope_chain) |sc| blk: {
        const m = evalScopeMatch(sc, s.selectors, parent_sel, c.input) orelse break :blk null;
        proximity = m.proximity;
        break :blk m.spec;
    } else matcher.matchingSpecificity(s.selectors, c.vtable, c.node, c.ctx, parent_sel);

    if (matched_spec) |spec| {
        const layer_index: i32 = if (layer.len == 0) -1 else c.layers.index.get(layer) orelse -1;
        for (s.declarations) |d| {
            const cand = Candidate{
                .id = d.id,
                .custom_name = d.custom_name orelse "",
                .value = d.value,
                .important = d.important,
                .origin = c.origin,
                .layer_index = layer_index,
                .inline_style = false,
                .spec = spec,
                .scope_proximity = proximity,
                .order = c.order.*,
                .source = c.source,
            };
            c.order.* += 1;
            try c.all.append(c.allocator, cand);
        }
        try collectRules(c, s.child_rules, layer, &s.selectors, true, scope_chain, depth + 1);
    } else {
        try collectRules(c, s.child_rules, layer, &s.selectors, true, scope_chain, depth + 1);
    }
}

fn pickFrom(sorted: []Candidate, start_origin: ?Origin, skip_layer: ?i32) ?Candidate {
    for (sorted) |cand| {
        if (skip_layer) |sl| {
            if (cand.layer_index == sl) continue;
        }
        if (start_origin) |org| {
            if (cand.origin == org) continue;
        }
        return cand;
    }
    return null;
}

fn sortGroup(allocator: Allocator, all: []const Candidate, id: PropertyId, custom_name: []const u8) ![]Candidate {
    var buf: std.ArrayList(Candidate) = .empty;
    for (all) |c| {
        if (c.id != id) continue;
        if (id == .custom and !std.mem.eql(u8, c.custom_name, custom_name)) continue;
        try buf.append(allocator, c);
    }
    const slice = try buf.toOwnedSlice(allocator);
    std.mem.sort(Candidate, slice, {}, candidateLessThan);
    return slice;
}

fn cssWideOf(v: PropertyValue) ?values.CssWideKeyword {
    return switch (v) {
        .css_wide => |k| k,
        else => null,
    };
}

fn cssWideCustom(source: []const u8, v: PropertyValue) ?values.CssWideKeyword {
    return switch (v) {
        .css_wide => |k| k,
        .custom => |cvs| property_syntax.isCssWideCvs(source, cvs),
        else => null,
    };
}

const ResolveState = enum { visiting, done_valid, done_invalid };

const CustomResolver = struct {
    allocator: Allocator,
    specified: *const std.StringArrayHashMapUnmanaged(CustomEntry),
    reg_props: *const RegisteredMap,
    parent: ?*const ComputedStyle,
    states: std.StringArrayHashMapUnmanaged(ResolveState) = .empty,
    resolved: std.StringArrayHashMapUnmanaged(CustomEntry) = .empty,

    fn fallbackRegistered(self: *CustomResolver, name: []const u8, reg: RegisteredProp) ?CustomEntry {
        if (reg.rule.inherits) {
            if (self.parent) |p| {
                if (p.customs.get(name)) |pv| return pv;
            }
        }
        if (reg.rule.initial_value) |iv| {
            return .{ .source = reg.source, .cvs = iv };
        }
        return null;
    }

    fn resolve(self: *CustomResolver, name: []const u8, depth: u32) ParseError!?CustomEntry {
        if (self.states.get(name)) |st| {
            return switch (st) {
                .visiting => null,
                .done_valid => self.resolved.get(name),
                .done_invalid => null,
            };
        }
        const entry = self.specified.get(name) orelse return null;
        if (depth >= limits.MAX_VAR_DEPTH) {
            if (self.reg_props.get(name)) |reg| {
                if (self.fallbackRegistered(name, reg)) |fb| {
                    try self.resolved.put(self.allocator, name, fb);
                    try self.states.put(self.allocator, name, .done_valid);
                    return fb;
                }
            }
            try self.states.put(self.allocator, name, .done_invalid);
            return null;
        }

        try self.states.put(self.allocator, name, .visiting);

        var out: std.ArrayList(u8) = .empty;
        const ok = try self.substituteWrite(&out, entry.source, entry.cvs, depth);
        var final_entry: ?CustomEntry = null;
        if (ok) {
            const text = try out.toOwnedSlice(self.allocator);
            if (values.parseSource(self.allocator, text)) |sv| {
                if (self.reg_props.get(name)) |reg| {
                    if (try property_syntax.validate(self.allocator, sv.source, reg.rule.syntax, sv.values, false)) {
                        final_entry = .{ .source = sv.source, .cvs = sv.values };
                    }
                } else {
                    final_entry = .{ .source = sv.source, .cvs = sv.values };
                }
            } else |_| {}
        }

        if (final_entry == null) {
            if (self.reg_props.get(name)) |reg| {
                final_entry = self.fallbackRegistered(name, reg);
            }
        }

        if (final_entry) |fe| {
            try self.resolved.put(self.allocator, name, fe);
            try self.states.put(self.allocator, name, .done_valid);
            return fe;
        }
        try self.states.put(self.allocator, name, .done_invalid);
        return null;
    }

    fn substituteWrite(
        self: *CustomResolver,
        out: *std.ArrayList(u8),
        source: []const u8,
        cvs: []const parser.ComponentValue,
        depth: u32,
    ) ParseError!bool {
        if (depth >= limits.MAX_VAR_DEPTH) return false;
        for (cvs) |cv| {
            switch (cv) {
                .function => |f| {
                    if (std.ascii.eqlIgnoreCase(values.functionName(source, f.name_token), "var")) {
                        const parsed = parseVarArgs(source, f.value) orelse return false;
                        if (try self.resolve(parsed.name, depth + 1)) |entry| {
                            try appendCvsRaw(self.allocator, out, entry.source, entry.cvs, 0);
                            continue;
                        }
                        if (parsed.fallback) |fb| {
                            if (!try self.substituteWrite(out, source, fb, depth + 1)) return false;
                            continue;
                        }
                        return false;
                    } else {
                        try out.appendSlice(self.allocator, f.name_token.lexeme(source));
                        if (!try self.substituteWrite(out, source, f.value, depth + 1)) return false;
                        try out.append(self.allocator, ')');
                    }
                },
                .simple_block => |b| {
                    try out.appendSlice(self.allocator, b.associated.lexeme(source));
                    if (!try self.substituteWrite(out, source, b.value, depth + 1)) return false;
                    const close: u8 = switch (b.associated.kind) {
                        .left_curly => '}',
                        .left_square => ']',
                        else => ')',
                    };
                    try out.append(self.allocator, close);
                },
                .token => |t| try out.appendSlice(self.allocator, t.lexeme(source)),
            }
        }
        return true;
    }
};

fn appendCvsRaw(
    allocator: Allocator,
    out: *std.ArrayList(u8),
    source: []const u8,
    cvs: []const parser.ComponentValue,
    depth: u32,
) !void {
    if (depth >= limits.MAX_PARSE_DEPTH) return;
    for (cvs) |cv| {
        switch (cv) {
            .token => |t| try out.appendSlice(allocator, t.lexeme(source)),
            .function => |f| {
                try out.appendSlice(allocator, f.name_token.lexeme(source));
                try appendCvsRaw(allocator, out, source, f.value, depth + 1);
                try out.append(allocator, ')');
            },
            .simple_block => |b| {
                try out.appendSlice(allocator, b.associated.lexeme(source));
                try appendCvsRaw(allocator, out, source, b.value, depth + 1);
                const close: u8 = switch (b.associated.kind) {
                    .left_curly => '}',
                    .left_square => ']',
                    else => ')',
                };
                try out.append(allocator, close);
            },
        }
    }
}

fn applyCustomInitial(
    alloc: Allocator,
    map: *std.StringArrayHashMapUnmanaged(CustomEntry),
    name: []const u8,
    reg_opt: ?RegisteredProp,
) !void {
    if (reg_opt) |reg| {
        if (reg.rule.initial_value) |iv| {
            try map.put(alloc, try alloc.dupe(u8, name), .{ .source = reg.source, .cvs = iv });
            return;
        }
    }
    _ = map.swapRemove(name);
}

fn applyCustomInherit(
    alloc: Allocator,
    map: *std.StringArrayHashMapUnmanaged(CustomEntry),
    name: []const u8,
    reg_opt: ?RegisteredProp,
    parent: ?*const ComputedStyle,
) !void {
    if (parent) |p| {
        if (p.customs.get(name)) |cv| {
            try map.put(alloc, try alloc.dupe(u8, name), cv);
            return;
        }
    }
    try applyCustomInitial(alloc, map, name, reg_opt);
}

fn applyCustomUnset(
    alloc: Allocator,
    map: *std.StringArrayHashMapUnmanaged(CustomEntry),
    name: []const u8,
    reg_opt: ?RegisteredProp,
    parent: ?*const ComputedStyle,
) !void {
    if (reg_opt) |reg| {
        if (!reg.rule.inherits) {
            try applyCustomInitial(alloc, map, name, reg_opt);
            return;
        }
    }
    try applyCustomInherit(alloc, map, name, reg_opt, parent);
}

fn substituteVarWrite(
    allocator: Allocator,
    out: *std.ArrayList(u8),
    source: []const u8,
    cvs: []const parser.ComponentValue,
    customs: *const std.StringArrayHashMapUnmanaged(CustomEntry),
    stack: *std.ArrayList([]const u8),
    nest: u32,
) !bool {
    if (nest >= limits.MAX_VAR_DEPTH) return false;
    for (cvs) |cv| {
        switch (cv) {
            .function => |f| {
                if (std.ascii.eqlIgnoreCase(values.functionName(source, f.name_token), "var")) {
                    const parsed = parseVarArgs(source, f.value) orelse return false;
                    var cycling = false;
                    for (stack.items) |s| {
                        if (std.mem.eql(u8, s, parsed.name)) {
                            cycling = true;
                            break;
                        }
                    }
                    if (cycling or stack.items.len >= limits.MAX_VAR_DEPTH) {
                        if (parsed.fallback) |fb| {
                            if (!try substituteVarWrite(allocator, out, source, fb, customs, stack, nest + 1)) return false;
                        } else return false;
                        continue;
                    }
                    if (customs.get(parsed.name)) |entry| {
                        try stack.append(allocator, parsed.name);
                        const ok = try substituteVarWrite(allocator, out, entry.source, entry.cvs, customs, stack, nest + 1);
                        _ = stack.pop();
                        if (ok) continue;
                        if (parsed.fallback) |fb| {
                            if (!try substituteVarWrite(allocator, out, source, fb, customs, stack, nest + 1)) return false;
                        } else return false;
                    } else if (parsed.fallback) |fb| {
                        if (!try substituteVarWrite(allocator, out, source, fb, customs, stack, nest + 1)) return false;
                    } else return false;
                } else {
                    try out.appendSlice(allocator, f.name_token.lexeme(source));
                    if (!try substituteVarWrite(allocator, out, source, f.value, customs, stack, nest + 1)) return false;
                    try out.append(allocator, ')');
                }
            },
            .simple_block => |b| {
                try out.appendSlice(allocator, b.associated.lexeme(source));
                if (!try substituteVarWrite(allocator, out, source, b.value, customs, stack, nest + 1)) return false;
                const close: u8 = switch (b.associated.kind) {
                    .left_curly => '}',
                    .left_square => ']',
                    else => ')',
                };
                try out.append(allocator, close);
            },
            .token => |t| try out.appendSlice(allocator, t.lexeme(source)),
        }
    }
    return true;
}

fn substituteVar(
    allocator: Allocator,
    source: []const u8,
    cvs: []const parser.ComponentValue,
    customs: *const std.StringArrayHashMapUnmanaged(CustomEntry),
    stack: *std.ArrayList([]const u8),
) !?[]u8 {
    var out: std.ArrayList(u8) = .empty;
    if (!try substituteVarWrite(allocator, &out, source, cvs, customs, stack, 0)) return null;
    return try out.toOwnedSlice(allocator);
}

fn parseVarArgs(source: []const u8, args: []const parser.ComponentValue) ?struct { name: []const u8, fallback: ?[]const parser.ComponentValue } {
    var c = values.Cursor{ .source = source, .values = args };
    c.skipWs();
    const t = c.peekToken() orelse return null;
    if (t.kind != .ident) return null;
    const name = t.lexeme(source);
    if (name.len < 2 or name[0] != '-' or name[1] != '-') return null;
    _ = c.next();
    c.skipWs();
    if (c.peekToken()) |comma| {
        if (comma.kind == .comma) {
            _ = c.next();
            return .{ .name = name, .fallback = args[c.i..] };
        }
    }
    if (c.peek() != null) return null;
    return .{ .name = name, .fallback = null };
}

fn initialValue(allocator: Allocator, id: PropertyId) !PropertyValue {
    if (id == .color) {
        return .{ .color = .{ .srgb = .{ .r = 0, .g = 0, .b = 0, .a = 1 } } };
    }
    const s = properties.meta(id).initial_value;
    if (s.len == 0) return .auto;
    const sv = values.parseSource(allocator, s) catch return .auto;
    const parsed = properties.parseNamedDeclaration(allocator, sv.source, properties.cssName(id), sv.values, false) catch return .auto;
    if (parsed.len >= 1) return parsed[0].value;
    return .auto;
}

fn inheritValue(parent: ?*const ComputedStyle, id: PropertyId) ?PropertyValue {
    const p = parent orelse return null;
    return p.get(id);
}

fn fallbackSpecified(allocator: Allocator, id: PropertyId, parent: ?*const ComputedStyle) !PropertyValue {
    if (properties.meta(id).inherited) {
        return inheritValue(parent, id) orelse try initialValue(allocator, id);
    }
    return try initialValue(allocator, id);
}

fn applyWideStatic(
    id: PropertyId,
    kw: values.CssWideKeyword,
    parent: ?*const ComputedStyle,
    origin: Origin,
    remaining: []Candidate,
    skip_layer: i32,
) PropertyValue {
    return switch (kw) {
        .initial => properties.staticInitial(id),
        .inherit => inheritValue(parent, id) orelse properties.staticInitial(id),
        .unset => if (properties.meta(id).inherited)
            inheritValue(parent, id) orelse properties.staticInitial(id)
        else
            properties.staticInitial(id),
        .revert => blk: {
            if (pickFrom(remaining, origin, null)) |c| break :blk c.value;
            break :blk inheritValue(parent, id) orelse properties.staticInitial(id);
        },
        .revert_layer => blk: {
            if (pickFrom(remaining, null, skip_layer)) |c| break :blk c.value;
            break :blk if (properties.meta(id).inherited)
                inheritValue(parent, id) orelse properties.staticInitial(id)
            else
                properties.staticInitial(id);
        },
    };
}

fn applyWide(
    allocator: Allocator,
    id: PropertyId,
    kw: values.CssWideKeyword,
    parent: ?*const ComputedStyle,
    origin: Origin,
    remaining: []Candidate,
    skip_layer: i32,
) !PropertyValue {
    return switch (kw) {
        .initial => try initialValue(allocator, id),
        .inherit => inheritValue(parent, id) orelse try initialValue(allocator, id),
        .unset => try fallbackSpecified(allocator, id, parent),
        .revert => blk: {
            if (pickFrom(remaining, origin, null)) |c| break :blk c.value;
            break :blk try fallbackSpecified(allocator, id, parent);
        },
        .revert_layer => blk: {
            if (pickFrom(remaining, null, skip_layer)) |c| break :blk c.value;
            break :blk try fallbackSpecified(allocator, id, parent);
        },
    };
}

const CqViewport = struct {
    w: f64,
    h: f64,
};

fn effectiveContainerType(anc: ContainerAncestor) ContainerType {
    if (anc.container_type != .normal) return anc.container_type;
    if (anc.style) |st| {
        if (st.get(.container_type)) |v| {
            if (v == .keyword) {
                if (std.ascii.eqlIgnoreCase(v.keyword, "size")) return .size;
                if (std.ascii.eqlIgnoreCase(v.keyword, "inline-size")) return .inline_size;
            }
        }
    }
    return .normal;
}

fn ancestorMatchesName(anc: ContainerAncestor, want: []const u8) bool {
    const names: []const u8 = if (anc.names.len > 0) anc.names else blk: {
        const st = anc.style orelse return false;
        const v = st.get(.container_name) orelse return false;
        break :blk switch (v) {
            .keyword => |k| k,
            else => return false,
        };
    };
    var it = std.mem.tokenizeAny(u8, names, " \t\n\r\x0c");
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, want)) return true;
    }
    return false;
}

fn resolveCqViewport(input: ComputeInput) CqViewport {
    if (input.containers.len == 0) {
        return .{ .w = input.env.width_px, .h = input.env.height_px };
    }
    var found_w: ?f64 = null;
    var found_h: ?f64 = null;
    const cap = @min(input.containers.len, limits.MAX_DOM_WALK);
    for (input.containers[0..cap]) |anc| {
        const ct = effectiveContainerType(anc);
        if (found_w == null and (ct == .size or ct == .inline_size)) {
            if (anc.width_px) |w| found_w = w;
        }
        if (found_h == null and ct == .size) {
            if (anc.height_px) |h| found_h = h;
        }
        if (found_w != null and found_h != null) break;
    }
    return .{
        .w = found_w orelse input.env.width_px,
        .h = found_h orelse input.env.height_px,
    };
}

fn resolveToPx(len: values.Length, font_px: f64, root_px: f64, env: MediaEnv, cq: CqViewport) ?f64 {
    if (len.toPx()) |px| return px;
    return switch (len.unit) {
        .em => len.value * font_px,
        .rem => len.value * root_px,
        .vw => len.value / 100.0 * env.width_px,
        .vh => len.value / 100.0 * env.height_px,
        .vmin => len.value / 100.0 * @min(env.width_px, env.height_px),
        .vmax => len.value / 100.0 * @max(env.width_px, env.height_px),
        .cqw, .cqi => len.value / 100.0 * cq.w,
        .cqh, .cqb => len.value / 100.0 * cq.h,
        .cqmin => len.value / 100.0 * @min(cq.w, cq.h),
        .cqmax => len.value / 100.0 * @max(cq.w, cq.h),
        else => null,
    };
}

fn fontSizeKeywordPx(name: []const u8) ?f64 {
    if (std.ascii.eqlIgnoreCase(name, "medium")) return 16;
    if (std.ascii.eqlIgnoreCase(name, "small")) return 13;
    if (std.ascii.eqlIgnoreCase(name, "large")) return 18;
    if (std.ascii.eqlIgnoreCase(name, "x-small")) return 10;
    if (std.ascii.eqlIgnoreCase(name, "xx-small")) return 9;
    if (std.ascii.eqlIgnoreCase(name, "x-large")) return 24;
    if (std.ascii.eqlIgnoreCase(name, "xx-large")) return 32;
    return null;
}

const LenResolveCtx = struct {
    font_px: f64,
    root_px: f64,
    env: MediaEnv,
    cq: CqViewport,

    fn toPx(self: LenResolveCtx, len: values.Length) ?f64 {
        return resolveToPx(len, self.font_px, self.root_px, self.env, self.cq);
    }
};

fn resolveMath(expr: calc.MathExpr, font_px: f64, root_px: f64, env: MediaEnv, cq: CqViewport) calc.MathExpr {
    if (expr.asLength()) |len| {
        if (resolveToPx(len, font_px, root_px, env, cq)) |px| {
            return .{ .kind = .{ .length = .{ .value = px, .unit = .px } } };
        }
    }
    const lctx = LenResolveCtx{ .font_px = font_px, .root_px = root_px, .env = env, .cq = cq };
    if (calc.evalToPx(expr, lctx, LenResolveCtx.toPx, 0)) |px| {
        return .{ .kind = .{ .length = .{ .value = px, .unit = .px } } };
    }
    return expr;
}

fn resolveIsDark(result: *const ComputedStyle, env: MediaEnv) bool {
    const cs_i = @intFromEnum(PropertyId.color_scheme);
    if (result.slot_set[cs_i] == 0) return false;
    return switch (result.slots[cs_i]) {
        .keyword => |kw| evalColorSchemeDark(kw, env),
        else => false,
    };
}

noinline fn evalColorSchemeDark(kw: []const u8, env: MediaEnv) bool {
    var has_light = false;
    var has_dark = false;
    var it = std.mem.tokenizeAny(u8, kw, " \t\n\r\x0c");
    while (it.next()) |tok| {
        if (std.ascii.eqlIgnoreCase(tok, "light")) {
            has_light = true;
        } else if (std.ascii.eqlIgnoreCase(tok, "dark")) {
            has_dark = true;
        }
    }
    if (has_dark and !has_light) return true;
    if (has_light and !has_dark) return false;
    if (has_light and has_dark) {
        return std.ascii.eqlIgnoreCase(env.prefersColorScheme(), "dark");
    }
    return false;
}

noinline fn resolveBoxedColor(c: *const color_mod.Color, computed_color: color_mod.Rgba, is_dark: bool) PropertyValue {
    if (c.resolve(.{ .current_color = computed_color, .is_dark = is_dark })) |rgba| {
        return .{ .color = .{ .srgb = rgba } };
    }
    return .{ .color = .{ .boxed = c } };
}

fn resolveValue(val: PropertyValue, font_px: f64, root_px: f64, env: MediaEnv, cq: CqViewport, computed_color: color_mod.Rgba, is_dark: bool) PropertyValue {
    switch (val) {
        .length_percentage => |lp| switch (lp) {
            .length => |len| {
                if (resolveToPx(len, font_px, root_px, env, cq)) |px| {
                    return .{ .length_percentage = .{ .length = .{ .value = px, .unit = .px } } };
                }
            },
            .percentage => {},
        },
        .calc => |e| {
            const r = resolveMath(e.*, font_px, root_px, env, cq);
            if (r.asLength()) |len| {
                return .{ .length_percentage = .{ .length = len } };
            }
            return .{ .calc = e };
        },
        .color => |c| switch (c) {
            .current_color => return .{ .color = .{ .srgb = computed_color } },
            .boxed => |p| return resolveBoxedColor(p, computed_color, is_dark),
            .srgb => |rgba| return .{ .color = .{ .srgb = rgba.clamp01() } },
        },
        .keyword => |k| {
            if (fontSizeKeywordPx(k)) |px| {
                return .{ .length_percentage = .{ .length = .{ .value = px, .unit = .px } } };
            }
        },
        else => {},
    }
    return val;
}

const ContainerChain = struct {
    rule: *const at_rules.ContainerRule,
    source: []const u8,
    parent: ?*const ContainerChain = null,
};

noinline fn evalContainerChain(
    chain: *const ContainerChain,
    input: ComputeInput,
    reg_props: ?*const RegisteredMap,
) bool {
    var cur: ?*const ContainerChain = chain;
    var hops: u32 = 0;
    while (cur) |node| : (hops += 1) {
        if (hops >= limits.MAX_PARSE_DEPTH) return false;
        if (!evalContainerRule(node.rule.*, node.source, input, reg_props)) return false;
        cur = node.parent;
    }
    return true;
}

noinline fn evalContainerRule(
    rule: at_rules.ContainerRule,
    source: []const u8,
    input: ComputeInput,
    reg_props: ?*const RegisteredMap,
) bool {
    const cond = rule.condition orelse return false;
    return evalContainerCondKleene(cond, rule.name, source, input, reg_props, 0).isTrue();
}

fn evalContainerCondKleene(
    cond: at_rules.ContainerCondition,
    want_name: ?[]const u8,
    source: []const u8,
    input: ComputeInput,
    reg_props: ?*const RegisteredMap,
    depth: u32,
) at_rules.Kleene {
    if (depth >= limits.MAX_PARSE_DEPTH) return .unknown;
    return switch (cond) {
        .unknown => .unknown,
        .not => |p| evalContainerCondKleene(p.*, want_name, source, input, reg_props, depth + 1).not(),
        .and_list => |items| blk: {
            var acc: at_rules.Kleene = .true_;
            for (items) |it| {
                acc = acc.andOp(evalContainerCondKleene(it, want_name, source, input, reg_props, depth + 1));
                if (acc == .false_) break :blk .false_;
            }
            break :blk acc;
        },
        .or_list => |items| blk: {
            var acc: at_rules.Kleene = .false_;
            for (items) |it| {
                acc = acc.orOp(evalContainerCondKleene(it, want_name, source, input, reg_props, depth + 1));
                if (acc == .true_) break :blk .true_;
            }
            break :blk acc;
        },
        .size => |feat| evalContainerSizeLeaf(feat, want_name, input),
        .style => |sq| evalContainerStyleLeaf(sq, want_name, source, input, reg_props),
    };
}

fn evalContainerSizeLeaf(
    feat: at_rules.MediaFeature,
    want_name: ?[]const u8,
    input: ComputeInput,
) at_rules.Kleene {
    const axis = at_rules.sizeFeatureAxis(feat);
    if (axis == .unknown) return .unknown;
    const cap = @min(input.containers.len, limits.MAX_DOM_WALK);
    for (input.containers[0..cap]) |anc| {
        if (want_name) |wn| {
            if (!ancestorMatchesName(anc, wn)) continue;
        }
        const ct = effectiveContainerType(anc);
        switch (axis) {
            .inline_only => {
                if (ct != .size and ct != .inline_size) continue;
                const w = anc.width_px orelse continue;
                const font_px = if (anc.style) |st| st.font_size_px else input.root_font_size_px;
                return at_rules.evalContainerSizeFeature(feat, w, anc.height_px, font_px, input.root_font_size_px, input.env);
            },
            .block_or_both => {
                if (ct != .size) continue;
                const w = anc.width_px orelse continue;
                const h = anc.height_px orelse continue;
                const font_px = if (anc.style) |st| st.font_size_px else input.root_font_size_px;
                return at_rules.evalContainerSizeFeature(feat, w, h, font_px, input.root_font_size_px, input.env);
            },
            .unknown => return .unknown,
        }
    }
    return .unknown;
}

fn evalContainerStyleLeaf(
    sq: at_rules.StyleQuery,
    want_name: ?[]const u8,
    source: []const u8,
    input: ComputeInput,
    reg_props: ?*const RegisteredMap,
) at_rules.Kleene {
    var matched_style: ?*const ComputedStyle = null;
    if (input.containers.len > 0) {
        const cap = @min(input.containers.len, limits.MAX_DOM_WALK);
        for (input.containers[0..cap]) |anc| {
            if (want_name) |wn| {
                if (!ancestorMatchesName(anc, wn)) continue;
            }
            matched_style = anc.style;
            break;
        }
    } else if (input.parent) |p| {
        const syn = ContainerAncestor{ .style = p };
        if (want_name == null or ancestorMatchesName(syn, want_name.?)) {
            matched_style = p;
        }
    }
    const st = matched_style orelse return .unknown;
    return evalStyleQueryKleene(sq, source, st, reg_props, 0);
}

fn evalStyleQueryKleene(
    sq: at_rules.StyleQuery,
    source: []const u8,
    anc_style: *const ComputedStyle,
    reg_props: ?*const RegisteredMap,
    depth: u32,
) at_rules.Kleene {
    if (depth >= limits.MAX_PARSE_DEPTH) return .unknown;
    return switch (sq) {
        .unknown => .unknown,
        .not => |p| evalStyleQueryKleene(p.*, source, anc_style, reg_props, depth + 1).not(),
        .and_list => |items| blk: {
            var acc: at_rules.Kleene = .true_;
            for (items) |it| {
                acc = acc.andOp(evalStyleQueryKleene(it, source, anc_style, reg_props, depth + 1));
                if (acc == .false_) break :blk .false_;
            }
            break :blk acc;
        },
        .or_list => |items| blk: {
            var acc: at_rules.Kleene = .false_;
            for (items) |it| {
                acc = acc.orOp(evalStyleQueryKleene(it, source, anc_style, reg_props, depth + 1));
                if (acc == .true_) break :blk .true_;
            }
            break :blk acc;
        },
        .boolean => |name| blk: {
            const entry = anc_style.customs.get(name) orelse break :blk .false_;
            if (trimCvsSlice(entry.cvs).len == 0) break :blk .false_;
            if (reg_props) |rp| {
                if (rp.get(name)) |reg| {
                    if (reg.rule.initial_value) |iv| {
                        if (styleCvsEqual(entry.source, entry.cvs, reg.source, iv)) break :blk .false_;
                    }
                }
            }
            break :blk .true_;
        },
        .decl => |d| blk: {
            const entry = anc_style.customs.get(d.name) orelse break :blk .false_;
            break :blk if (styleCvsEqual(entry.source, entry.cvs, source, d.value)) .true_ else .false_;
        },
    };
}

fn trimCvsSlice(cvs: []const parser.ComponentValue) []const parser.ComponentValue {
    var a: usize = 0;
    var b = cvs.len;
    while (a < b and cvs[a] == .token and cvs[a].token.kind == .whitespace) a += 1;
    while (b > a and cvs[b - 1] == .token and cvs[b - 1].token.kind == .whitespace) b -= 1;
    return cvs[a..b];
}

fn styleCvsEqual(
    src_a: []const u8,
    cvs_a: []const parser.ComponentValue,
    src_b: []const u8,
    cvs_b: []const parser.ComponentValue,
) bool {
    if (cvsTokensEqual(src_a, cvs_a, src_b, cvs_b, 0)) return true;
    // Also compare computed colors or absolute lengths if both parse as such.
    var fba_buf: [512]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&fba_buf);
    if (color_mod.parse(fba.allocator(), src_a, cvs_a) catch null) |ca| {
        if (color_mod.parse(fba.allocator(), src_b, cvs_b) catch null) |cb| {
            if (ca.toRgba()) |ra| {
                if (cb.toRgba()) |rb| {
                    return @abs(ra.r - rb.r) < 0.004 and
                        @abs(ra.g - rb.g) < 0.004 and
                        @abs(ra.b - rb.b) < 0.004 and
                        @abs(ra.a - rb.a) < 0.004;
                }
            }
        }
    }
    if (values.parseLength(src_a, cvs_a)) |la| {
        if (values.parseLength(src_b, cvs_b)) |lb| {
            if (la.toPx()) |pa| {
                if (lb.toPx()) |pb| return @abs(pa - pb) < 1e-6;
            }
        }
    }
    return false;
}

fn cvsTokensEqual(
    src_a: []const u8,
    raw_a: []const parser.ComponentValue,
    src_b: []const u8,
    raw_b: []const parser.ComponentValue,
    depth: u32,
) bool {
    if (depth >= limits.MAX_PARSE_DEPTH) return false;
    const a = trimCvsSlice(raw_a);
    const b = trimCvsSlice(raw_b);
    var ia: usize = 0;
    var ib: usize = 0;
    while (true) {
        var ws_a = false;
        while (ia < a.len and a[ia] == .token and a[ia].token.kind == .whitespace) {
            ws_a = true;
            ia += 1;
        }
        var ws_b = false;
        while (ib < b.len and b[ib] == .token and b[ib].token.kind == .whitespace) {
            ws_b = true;
            ib += 1;
        }
        if (ia >= a.len and ib >= b.len) return true;
        if (ia >= a.len or ib >= b.len) return false;
        if (ws_a != ws_b) return false;
        const ca = a[ia];
        const cb = b[ib];
        ia += 1;
        ib += 1;
        switch (ca) {
            .token => |ta| {
                if (cb != .token) return false;
                if (ta.kind != cb.token.kind) return false;
                if (!std.mem.eql(u8, ta.lexeme(src_a), cb.token.lexeme(src_b))) return false;
            },
            .function => |fa| {
                if (cb != .function) return false;
                if (!std.ascii.eqlIgnoreCase(fa.name_token.lexeme(src_a), cb.function.name_token.lexeme(src_b))) return false;
                if (!cvsTokensEqual(src_a, fa.value, src_b, cb.function.value, depth + 1)) return false;
            },
            .simple_block => |ba| {
                if (cb != .simple_block) return false;
                if (ba.associated.kind != cb.simple_block.associated.kind) return false;
                if (!cvsTokensEqual(src_a, ba.value, src_b, cb.simple_block.value, depth + 1)) return false;
            },
        }
    }
}

const ScopeChain = struct {
    rule: *const at_rules.ScopeRule,
    parent: ?*const ScopeChain = null,
};

const ScopeMatch = struct {
    spec: selector.Specificity,
    proximity: u32,
};

noinline fn evalScopeMatch(
    chain: *const ScopeChain,
    selectors: selector.SelectorList,
    parent_sel: ?*const selector.SelectorList,
    input: ComputeInput,
) ?ScopeMatch {
    // Unwind chain outermost -> innermost.
    var rev: [limits.MAX_PARSE_DEPTH]*const at_rules.ScopeRule = undefined;
    var depth: usize = 0;
    var cur: ?*const ScopeChain = chain;
    while (cur) |node| {
        if (depth >= limits.MAX_PARSE_DEPTH) return null;
        rev[depth] = node.rule;
        depth += 1;
        cur = node.parent;
    }
    var scopes: [limits.MAX_PARSE_DEPTH]*const at_rules.ScopeRule = undefined;
    for (0..depth) |i| scopes[i] = rev[depth - 1 - i];

    // Capture ancestor path: path[0] = input.node, path[1] = parent, ...
    var path_buf: [512]matcher.Node = undefined;
    var path_len: usize = 0;
    var walk: ?matcher.Node = input.node;
    var hops: u32 = 0;
    while (walk) |n| {
        if (path_len >= path_buf.len or hops >= limits.MAX_DOM_WALK) break;
        path_buf[path_len] = n;
        path_len += 1;
        hops += 1;
        walk = if (input.vtable.parent_element) |pf| pf(input.ctx, n) else null;
    }
    if (path_len == 0) return null;
    return evalScopeLevels(scopes[0..depth], 0, path_len - 1, path_buf[0..path_len], selectors, parent_sel, input);
}

fn evalScopeLevels(
    scopes: []const *const at_rules.ScopeRule,
    level: usize,
    outer_root_idx: usize,
    path: []const matcher.Node,
    selectors: selector.SelectorList,
    parent_sel: ?*const selector.SelectorList,
    input: ComputeInput,
) ?ScopeMatch {
    if (level >= scopes.len) {
        const scope_root = path[outer_root_idx];
        const spec = matcher.matchingSpecificityScoped(
            selectors,
            input.vtable,
            input.node,
            input.ctx,
            parent_sel,
            scope_root,
        ) orelse return null;
        return .{ .spec = spec, .proximity = @intCast(outer_root_idx) };
    }

    const s = scopes[level];
    const max_idx: usize = if (level == 0) path.len - 1 else outer_root_idx;
    const outer_root: ?matcher.Node = if (level == 0) null else path[outer_root_idx];

    var best: ?ScopeMatch = null;
    var r_idx: usize = 0;
    while (r_idx <= max_idx) : (r_idx += 1) {
        const candidate_root = path[r_idx];
        const is_start = if (s.start) |start_list|
            matcher.matchingSpecificityScoped(start_list, input.vtable, candidate_root, input.ctx, null, outer_root) != null
        else if (level > 0)
            r_idx == outer_root_idx
        else if (input.implicit_scope_root) |ir|
            candidate_root == ir
        else
            r_idx == path.len - 1;
        if (!is_start) continue;

        if (s.end) |end_rels| {
            var excluded = false;
            var k: usize = 0;
            while (k < r_idx) : (k += 1) {
                if (matcher.matchesRelativeList(end_rels, path[k], candidate_root, input.vtable, input.ctx)) {
                    excluded = true;
                    break;
                }
            }
            if (excluded) continue;
        }

        if (evalScopeLevels(scopes, level + 1, r_idx, path, selectors, parent_sel, input)) |m| {
            if (best == null or
                m.proximity < best.?.proximity or
                (m.proximity == best.?.proximity and m.spec.compare(best.?.spec) == .gt))
            {
                best = m;
            }
        }
    }
    return best;
}

const FlatRule = struct {
    selectors: selector.SelectorList,
    parent_sel: ?*const selector.SelectorList,
    declarations: []const properties.TypedDeclaration,
    origin: Origin,
    layer_index: i32,
    order_start: u32,
    source: []const u8,
    container_cond: ?*const ContainerChain = null,
    scope_chain: ?*const ScopeChain = null,
    is_starting_style: bool = false,
    has_cond: bool = false,
};

const BucketMap = std.StringArrayHashMapUnmanaged(std.ArrayListUnmanaged(u32));

const VarKey = struct {
    id: u16,
    ptr: usize,
    len: u32,
    cust: usize,
};

const VarCache = std.AutoArrayHashMapUnmanaged(VarKey, PropertyValue);

pub const CascadeIndex = struct {
    arena: std.heap.ArenaAllocator,
    flats: []FlatRule = &.{},
    by_id: BucketMap = .empty,
    by_class: BucketMap = .empty,
    by_tag: BucketMap = .empty,
    universal: []u32 = &.{},
    default_slots: [prop_count]PropertyValue = undefined,
    inherited: [prop_count]u8 = @splat(0),
    scratch_seen: []u32 = &.{},
    scratch_stamp: u32 = 1,
    env: MediaEnv = .{},
    var_cache: VarCache = .empty,
    registered_props: RegisteredMap = .empty,

    pub fn init(gpa: Allocator, sheets: []const SheetRef, env: MediaEnv) !CascadeIndex {
        var idx = CascadeIndex{ .arena = std.heap.ArenaAllocator.init(gpa) };
        errdefer idx.deinit();
        const a = idx.arena.allocator();

        var layers = LayerReg{ .allocator = a };
        for (sheets) |ref| try registerRules(&layers, ref.sheet.rules, "", 0);
        try layers.finalize();
        layers.anon = 0;

        var holder = cssom.CheckerAlloc{ .allocator = a };
        const checker = cssom.supportsChecker(&holder);

        var b = IndexBuilder{
            .allocator = a,
            .env = env,
            .layers = &layers,
            .checker = checker,
            .flats = .empty,
            .by_id = .empty,
            .by_class = .empty,
            .by_tag = .empty,
            .universal = .empty,
            .order = 0,
        };
        for (sheets) |ref| {
            b.source = ref.sheet.source;
            b.origin = ref.origin;
            try flattenRules(&b, ref.sheet.rules, "", null, true, null, null, false, 0);
        }

        idx.flats = try b.flats.toOwnedSlice(a);
        idx.by_id = b.by_id;
        idx.by_class = b.by_class;
        idx.by_tag = b.by_tag;
        idx.universal = try b.universal.toOwnedSlice(a);
        idx.registered_props = b.registered_props;
        idx.scratch_seen = try a.alloc(u32, idx.flats.len);
        @memset(idx.scratch_seen, 0);
        idx.env = env;

        for (std.meta.tags(PropertyId)) |id| {
            const i = @intFromEnum(id);
            idx.default_slots[i] = properties.staticInitial(id);
            idx.inherited[i] = if (properties.isLonghand(id) and properties.meta(id).inherited) 1 else 0;
        }
        return idx;
    }

    pub fn deinit(self: *CascadeIndex) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn computeStyle(self: *CascadeIndex, gpa: Allocator, input: ComputeInput) !ComputedStyle {
        var result: ComputedStyle = .{};
        errdefer result.deinit();
        result.slots = self.default_slots;
        @memset(&result.slot_set, 0);
        for (std.meta.tags(PropertyId)) |id| {
            if (properties.isLonghand(id)) result.slot_set[@intFromEnum(id)] = 1;
        }
        if (input.parent) |p| {
            result.font_size_px = p.font_size_px;
            result.color_rgba = p.color_rgba;
            for (0..prop_count) |i| {
                if (self.inherited[i] != 0 and p.slot_set[i] != 0) {
                    result.slots[i] = p.slots[i];
                }
            }
        }

        const snap = NodeSnap.capture(input);
        var cand_buf: [192]Candidate = undefined;
        var heap: std.ArrayList(Candidate) = .empty;
        defer heap.deinit(gpa);
        var acc = CandAcc{ .stack = &cand_buf, .heap = &heap, .gpa = gpa };
        try self.collectCandidates(&snap, input, &acc);

        if (input.inline_style != null) {
            result.arena = std.heap.ArenaAllocator.init(gpa);
            if (heap.items.len == 0) try heap.appendSlice(gpa, cand_buf[0..acc.len]);
            try appendInline(result.arena.?.allocator(), gpa, input, &heap);
        }
        const all: []Candidate = if (heap.items.len > 0) heap.items else cand_buf[0..acc.len];

        const has_reg_props = self.registered_props.count() > 0;
        var needs_own = result.arena != null or has_reg_props;
        if (!needs_own) {
            for (all) |c| {
                if (c.id == .custom) {
                    needs_own = true;
                    break;
                }
            }
        }
        if (needs_own and result.arena == null) {
            result.arena = std.heap.ArenaAllocator.init(gpa);
        }

        var has_var = false;
        if (result.arena == null) {
            for (all) |c| {
                if (c.value == .unparsed_var) {
                    has_var = true;
                    break;
                }
            }
        }

        var scratch: ?std.heap.ArenaAllocator = null;
        var scratch_owned = false;
        errdefer if (scratch) |*ar| {
            if (!scratch_owned) ar.deinit();
        };
        const work_a: Allocator = if (result.arena) |*ar|
            ar.allocator()
        else if (has_var) blk: {
            scratch = std.heap.ArenaAllocator.init(gpa);
            break :blk scratch.?.allocator();
        } else gpa;
        var keep_scratch = false;
        const reg_ptr: ?*const RegisteredMap = if (has_reg_props) &self.registered_props else null;
        try finishComputed(&result, work_a, input, all, self, reg_ptr, true, &keep_scratch);
        if (scratch) |*ar| {
            if (keep_scratch and result.arena == null) {
                result.arena = ar.*;
                scratch_owned = true;
            } else {
                ar.deinit();
                scratch_owned = true;
            }
        }
        return result;
    }

    fn collectCandidates(
        self: *CascadeIndex,
        snap: *const NodeSnap,
        input: ComputeInput,
        acc: *CandAcc,
    ) !void {
        self.scratch_stamp +%= 1;
        if (self.scratch_stamp == 0) {
            @memset(self.scratch_seen, 0);
            self.scratch_stamp = 1;
        }
        const stamp = self.scratch_stamp;
        try self.markList(self.universal, stamp, &input, acc);
        if (snap.tag_len > 0) {
            if (self.by_tag.get(snap.tag[0..snap.tag_len])) |list| {
                try self.markList(list.items, stamp, &input, acc);
            }
        }
        if (snap.id.len > 0) {
            if (self.by_id.get(snap.id)) |list| try self.markList(list.items, stamp, &input, acc);
        }
        var it = std.mem.tokenizeAny(u8, snap.class, " \t\n\r\x0c");
        while (it.next()) |cls| {
            if (self.by_class.get(cls)) |list| try self.markList(list.items, stamp, &input, acc);
        }
    }

    fn markList(
        self: *CascadeIndex,
        list: []const u32,
        stamp: u32,
        input: *const ComputeInput,
        acc: *CandAcc,
    ) !void {
        const reg_ptr: ?*const RegisteredMap = if (self.registered_props.count() > 0) &self.registered_props else null;
        for (list) |fi| {
            if (fi >= self.scratch_seen.len) continue;
            if (self.scratch_seen[fi] == stamp) continue;
            self.scratch_seen[fi] = stamp;
            try emitIfMatch(input, acc, &self.flats[fi], reg_ptr);
        }
    }
};

const CandAcc = struct {
    stack: []Candidate,
    len: usize = 0,
    heap: *std.ArrayList(Candidate),
    gpa: Allocator,

    fn append(self: *CandAcc, c: Candidate) !void {
        if (self.heap.items.len != 0) {
            try self.heap.append(self.gpa, c);
            return;
        }
        if (self.len < self.stack.len) {
            self.stack[self.len] = c;
            self.len += 1;
            return;
        }
        try self.heap.appendSlice(self.gpa, self.stack[0..self.len]);
        try self.heap.append(self.gpa, c);
    }
};

const NodeSnap = struct {
    tag: [64]u8 = undefined,
    tag_len: usize = 0,
    id: []const u8 = "",
    class: []const u8 = "",

    fn capture(input: ComputeInput) NodeSnap {
        var s: NodeSnap = .{};
        const tag = asciiLowerBuf(domSlice(input.vtable.tag_name, input.ctx, input.node), &s.tag);
        s.tag_len = tag.len;
        s.id = domSlice(input.vtable.id, input.ctx, input.node);
        s.class = classHaystack(input);
        return s;
    }
};

const IndexBuilder = struct {
    allocator: Allocator,
    source: []const u8 = "",
    origin: Origin = .author,
    env: MediaEnv,
    layers: *LayerReg,
    checker: at_rules.SupportsChecker,
    flats: std.ArrayList(FlatRule) = .empty,
    by_id: BucketMap = .empty,
    by_class: BucketMap = .empty,
    by_tag: BucketMap = .empty,
    universal: std.ArrayList(u32) = .empty,
    registered_props: RegisteredMap = .empty,
    order: u32 = 0,
};

fn flattenRules(
    b: *IndexBuilder,
    rules: []const cssom.Rule,
    layer: []const u8,
    parent_sel: ?*const selector.SelectorList,
    active: bool,
    container_cond: ?*const ContainerChain,
    scope_chain: ?*const ScopeChain,
    is_starting: bool,
    depth: u32,
) parser.ParseError!void {
    if (depth >= limits.MAX_PARSE_DEPTH) return;
    for (rules) |*rule| {
        switch (rule.*) {
            .style => |*s| {
                if (active) {
                    try flattenStyle(b, s, layer, parent_sel, container_cond, scope_chain, is_starting, depth);
                } else {
                    try flattenRules(b, s.child_rules, layer, parent_sel, false, container_cond, scope_chain, is_starting, depth + 1);
                }
            },
            .at => |*at| switch (at.*) {
                .media => |*m| {
                    const ok = active and m.queries.evaluate(b.env);
                    try flattenRules(b, m.rules, layer, parent_sel, ok, container_cond, scope_chain, is_starting, depth + 1);
                },
                .supports => |*s| {
                    const ok = active and b.checker.eval(b.allocator, b.source, s.condition);
                    try flattenRules(b, s.rules, layer, parent_sel, ok, container_cond, scope_chain, is_starting, depth + 1);
                },
                .layer => |*l| switch (l.rule) {
                    .statement => {},
                    .block => |blk| {
                        const dotted = if (blk.name) |n|
                            try joinLayer(b.allocator, layer, n)
                        else
                            try b.layers.nextAnon(layer);
                        try flattenRules(b, l.rules, dotted, parent_sel, active, container_cond, scope_chain, is_starting, depth + 1);
                    },
                },
                .container => |*cnt| {
                    if (!active) continue;
                    const node = try b.allocator.create(ContainerChain);
                    node.* = .{ .rule = &cnt.rule, .source = b.source, .parent = container_cond };
                    try flattenRules(b, cnt.rules, layer, parent_sel, true, node, scope_chain, is_starting, depth + 1);
                },
                .scope => |*sc| {
                    if (!active) continue;
                    const node = try b.allocator.create(ScopeChain);
                    node.* = .{ .rule = &sc.rule, .parent = scope_chain };
                    if (sc.declarations.len > 0) {
                        const scope_sel = try selector.makeScopeSelectorList(b.allocator);
                        try appendFlatRule(b, scope_sel, null, sc.declarations, layer, container_cond, node, is_starting);
                    }
                    try flattenRules(b, sc.rules, layer, parent_sel, true, container_cond, node, is_starting, depth + 1);
                },
                .starting_style => |*ss| {
                    if (!active) continue;
                    if (ss.declarations.len > 0) {
                        if (parent_sel) |ps| {
                            try appendFlatRule(b, ps.*, null, ss.declarations, layer, container_cond, scope_chain, true);
                        } else if (scope_chain != null) {
                            const scope_sel = try selector.makeScopeSelectorList(b.allocator);
                            try appendFlatRule(b, scope_sel, null, ss.declarations, layer, container_cond, scope_chain, true);
                        }
                    }
                    try flattenRules(b, ss.rules, layer, parent_sel, true, container_cond, scope_chain, true, depth + 1);
                },
                .property => |*prop| {
                    if (active) {
                        try b.registered_props.put(b.allocator, prop.name, .{ .rule = prop.*, .source = b.source });
                    }
                },
                else => {},
            },
        }
    }
}

fn appendFlatRule(
    b: *IndexBuilder,
    sels: selector.SelectorList,
    parent_sel: ?*const selector.SelectorList,
    declarations: []const properties.TypedDeclaration,
    layer: []const u8,
    container_cond: ?*const ContainerChain,
    scope_chain: ?*const ScopeChain,
    is_starting: bool,
) parser.ParseError!void {
    const layer_index: i32 = if (layer.len == 0) -1 else b.layers.index.get(layer) orelse -1;
    const idx: u32 = @intCast(b.flats.items.len);
    try b.flats.append(b.allocator, .{
        .selectors = sels,
        .parent_sel = parent_sel,
        .declarations = declarations,
        .origin = b.origin,
        .layer_index = layer_index,
        .order_start = b.order,
        .source = b.source,
        .container_cond = container_cond,
        .scope_chain = scope_chain,
        .is_starting_style = is_starting,
        .has_cond = container_cond != null or scope_chain != null or is_starting,
    });
    b.order += @intCast(declarations.len);
    if (sels.selectors.len == 0) {
        try b.universal.append(b.allocator, idx);
    } else {
        for (sels.selectors) |cx| {
            try bucketComplex(b, cx, idx);
        }
    }
}

fn flattenStyle(
    b: *IndexBuilder,
    s: *const cssom.StyleRule,
    layer: []const u8,
    parent_sel: ?*const selector.SelectorList,
    container_cond: ?*const ContainerChain,
    scope_chain: ?*const ScopeChain,
    is_starting: bool,
    depth: u32,
) parser.ParseError!void {
    try appendFlatRule(b, s.selectors, parent_sel, s.declarations, layer, container_cond, scope_chain, is_starting);
    try flattenRules(b, s.child_rules, layer, &s.selectors, true, container_cond, scope_chain, is_starting, depth + 1);
}

fn bucketComplex(b: *IndexBuilder, cx: selector.ComplexSelector, idx: u32) !void {
    if (cx.compounds.len == 0) {
        try b.universal.append(b.allocator, idx);
        return;
    }
    const right = cx.compounds[cx.compounds.len - 1];
    var id: ?[]const u8 = null;
    var class: ?[]const u8 = null;
    var tag: ?[]const u8 = null;
    for (right.simples) |simple| {
        switch (simple) {
            .id => |v| id = v,
            .class => |v| class = v,
            .type => |wq| if (!wq.universal) {
                tag = wq.name;
            },
            else => {},
        }
    }
    if (id) |k| {
        try bucketAppend(&b.by_id, b.allocator, k, idx);
    } else if (class) |k| {
        try bucketAppend(&b.by_class, b.allocator, k, idx);
    } else if (tag) |k| {
        var buf: [128]u8 = undefined;
        const low = asciiLowerBuf(k, &buf);
        const owned = try b.allocator.dupe(u8, low);
        try bucketAppend(&b.by_tag, b.allocator, owned, idx);
    } else {
        try b.universal.append(b.allocator, idx);
    }
}

fn bucketAppend(map: *BucketMap, allocator: Allocator, key: []const u8, idx: u32) !void {
    const gop = try map.getOrPut(allocator, key);
    if (!gop.found_existing) {
        gop.key_ptr.* = key;
        gop.value_ptr.* = .empty;
    }
    try gop.value_ptr.append(allocator, idx);
}

fn asciiLowerBuf(src: []const u8, buf: []u8) []const u8 {
    const n = @min(src.len, buf.len);
    for (src[0..n], buf[0..n]) |c, *d| {
        d.* = std.ascii.toLower(c);
    }
    return buf[0..n];
}

fn domSlice(cb: ?matcher.TagNameFn, ctx: ?*anyopaque, node: Node) []const u8 {
    const f = cb orelse return "";
    return f(ctx, node).slice();
}

fn classHaystack(input: ComputeInput) []const u8 {
    const f = input.vtable.get_attribute orelse return "";
    const attr = f(input.ctx, input.node, "class", 5);
    if (attr.isMissing()) return "";
    return attr.slice();
}

noinline fn matchConditionalRule(
    input: *const ComputeInput,
    flat: *const FlatRule,
    reg_props: ?*const RegisteredMap,
) ?ScopeMatch {
    if (flat.is_starting_style and !input.starting_style) return null;
    if (flat.container_cond) |chain| {
        if (!evalContainerChain(chain, input.*, reg_props)) return null;
    }
    if (flat.scope_chain) |sc| {
        return evalScopeMatch(sc, flat.selectors, flat.parent_sel, input.*);
    }
    const spec = matcher.matchingSpecificity(flat.selectors, input.vtable, input.node, input.ctx, flat.parent_sel) orelse return null;
    return .{ .spec = spec, .proximity = std.math.maxInt(u32) };
}

fn emitIfMatch(input: *const ComputeInput, acc: *CandAcc, flat: *const FlatRule, reg_props: ?*const RegisteredMap) !void {
    var proximity: u32 = std.math.maxInt(u32);
    const spec = if (flat.has_cond) blk: {
        const m = matchConditionalRule(input, flat, reg_props) orelse return;
        proximity = m.proximity;
        break :blk m.spec;
    } else matcher.matchingSpecificity(flat.selectors, input.vtable, input.node, input.ctx, flat.parent_sel) orelse return;
    for (flat.declarations, 0..) |d, i| {
        try acc.append(.{
            .id = d.id,
            .custom_name = d.custom_name orelse "",
            .value = d.value,
            .important = d.important,
            .origin = flat.origin,
            .layer_index = flat.layer_index,
            .inline_style = false,
            .spec = spec,
            .scope_proximity = proximity,
            .order = flat.order_start + @as(u32, @intCast(i)),
            .source = flat.source,
        });
    }
}

fn appendInline(parse_a: Allocator, list_a: Allocator, input: ComputeInput, all: *std.ArrayList(Candidate)) !void {
    const inline_css = input.inline_style orelse return;
    const dummy = try parser.parseDeclarationList(parse_a, inline_css);
    const decls = try properties.parseDeclarationList(parse_a, dummy.source, dummy.rules[0].qualified.declarations);
    var order: u32 = 0;
    for (all.items) |c| {
        if (c.order >= order) order = c.order + 1;
    }
    for (decls) |d| {
        try all.append(list_a, .{
            .id = d.id,
            .custom_name = d.custom_name orelse "",
            .value = d.value,
            .important = d.important,
            .origin = .author,
            .layer_index = -1,
            .inline_style = true,
            .spec = .{},
            .order = order,
            .source = dummy.source,
        });
        order += 1;
    }
}

fn reparseAfterVar(
    allocator: Allocator,
    source: []const u8,
    id: PropertyId,
    name: []const u8,
    cvs: []const parser.ComponentValue,
    customs: *const std.StringArrayHashMapUnmanaged(CustomEntry),
) !?PropertyValue {
    var stack: std.ArrayList([]const u8) = .empty;
    const text = try substituteVar(allocator, source, cvs, customs, &stack) orelse return null;
    const sv = values.parseSource(allocator, text) catch return null;
    const parsed = try properties.parseNamedDeclaration(allocator, sv.source, name, sv.values, false);
    if (parsed.len == 0) return null;
    if (id == .custom) return .{ .custom = sv.values };
    return parsed[0].value;
}

pub fn compute(gpa: Allocator, input: ComputeInput) !ComputedStyle {
    var index = try CascadeIndex.init(gpa, input.sheets, input.env);
    defer index.deinit();
    return index.computeStyle(gpa, input);
}

pub fn computeUnindexed(gpa: Allocator, input: ComputeInput) !ComputedStyle {
    var result: ComputedStyle = .{};
    result.arena = std.heap.ArenaAllocator.init(gpa);
    errdefer result.deinit();
    const a = result.arena.?.allocator();
    fillDefaults(&result);

    var layers = LayerReg{ .allocator = a };
    for (input.sheets) |ref| try registerRules(&layers, ref.sheet.rules, "", 0);
    try layers.finalize();
    layers.anon = 0;

    var holder = cssom.CheckerAlloc{ .allocator = a };
    const checker = cssom.supportsChecker(&holder);

    var all: std.ArrayList(Candidate) = .empty;
    var reg_props: RegisteredMap = .empty;
    var order: u32 = 0;
    layers.anon = 0;

    for (input.sheets) |ref| {
        var col = Collect{
            .allocator = a,
            .source = ref.sheet.source,
            .origin = ref.origin,
            .env = input.env,
            .vtable = input.vtable,
            .node = input.node,
            .ctx = input.ctx,
            .layers = &layers,
            .checker_holder = &holder,
            .checker = checker,
            .order = &order,
            .all = &all,
            .registered_props = &reg_props,
            .input = input,
        };
        try collectRules(&col, ref.sheet.rules, "", null, true, null, 0);
    }

    try appendInline(a, a, input, &all);
    var keep_scratch = false;
    const reg_ptr: ?*const RegisteredMap = if (reg_props.count() > 0) &reg_props else null;
    try finishComputed(&result, a, input, all.items, null, reg_ptr, false, &keep_scratch);
    return result;
}

fn fillDefaults(result: *ComputedStyle) void {
    for (std.meta.tags(PropertyId)) |id| {
        if (!properties.isLonghand(id)) continue;
        const i = @intFromEnum(id);
        result.slots[i] = properties.staticInitial(id);
        result.slot_set[i] = 1;
    }
}

fn isInlineValue(v: PropertyValue) bool {
    return switch (v) {
        .auto, .none, .normal, .length_percentage, .number, .integer, .time => true,
        .color => |c| c != .boxed,
        else => false,
    };
}

fn isContextDependent(val: PropertyValue) bool {
    return switch (val) {
        .color => |c| c.toRgba() == null,
        .length_percentage => |lp| switch (lp) {
            .length => |l| !l.unit.isAbsolute(),
            .percentage => false,
        },
        .calc => true,
        else => false,
    };
}

fn needsCompute(id: PropertyId, val: PropertyValue) bool {
    return switch (val) {
        .length_percentage => |lp| switch (lp) {
            .length => |l| l.unit != .px,
            .percentage => false,
        },
        .calc => true,
        .color => |c| c != .srgb,
        .keyword => id == .font_size,
        else => false,
    };
}

noinline fn resolveRegisteredCustoms(
    alloc: Allocator,
    input: ComputeInput,
    all: []Candidate,
    rp: *const RegisteredMap,
) !std.StringArrayHashMapUnmanaged(CustomEntry) {
    var custom_specified: std.StringArrayHashMapUnmanaged(CustomEntry) = .empty;
    if (input.parent) |p| {
        var it = p.customs.iterator();
        while (it.next()) |e| {
            if (rp.get(e.key_ptr.*)) |reg| {
                if (!reg.rule.inherits) continue;
            }
            try custom_specified.put(alloc, try alloc.dupe(u8, e.key_ptr.*), e.value_ptr.*);
        }
    }
    var rit = rp.iterator();
    while (rit.next()) |e| {
        if (custom_specified.get(e.key_ptr.*) == null) {
            if (e.value_ptr.rule.initial_value) |iv| {
                try custom_specified.put(alloc, try alloc.dupe(u8, e.key_ptr.*), .{
                    .source = e.value_ptr.source,
                    .cvs = iv,
                });
            }
        }
    }
    var seen_custom: std.StringArrayHashMapUnmanaged(void) = .empty;
    var group_buf: [32]Candidate = undefined;
    for (all) |cand| {
        if (cand.id != .custom) continue;
        if (seen_custom.get(cand.custom_name) != null) continue;
        try seen_custom.put(alloc, cand.custom_name, {});
        const group = try collectGroup(all, .custom, cand.custom_name, &group_buf, alloc);
        if (group.len == 0) continue;
        const reg_opt: ?RegisteredProp = rp.get(cand.custom_name);
        var chosen: ?Candidate = null;
        var i: usize = 0;
        while (i < group.len) : (i += 1) {
            const c0 = group[i];
            if (cssWideCustom(c0.source, c0.value)) |kw| {
                switch (kw) {
                    .revert_layer => {
                        if (pickFrom(group[i + 1 ..], null, c0.layer_index)) |next_c| {
                            chosen = next_c;
                        } else {
                            try applyCustomUnset(alloc, &custom_specified, cand.custom_name, reg_opt, input.parent);
                        }
                        break;
                    },
                    .revert => {
                        if (pickFrom(group[i + 1 ..], c0.origin, null)) |next_c| {
                            chosen = next_c;
                        } else {
                            try applyCustomUnset(alloc, &custom_specified, cand.custom_name, reg_opt, input.parent);
                        }
                        break;
                    },
                    .inherit => {
                        try applyCustomInherit(alloc, &custom_specified, cand.custom_name, reg_opt, input.parent);
                        break;
                    },
                    .unset => {
                        try applyCustomUnset(alloc, &custom_specified, cand.custom_name, reg_opt, input.parent);
                        break;
                    },
                    .initial => {
                        try applyCustomInitial(alloc, &custom_specified, cand.custom_name, reg_opt);
                        break;
                    },
                }
            } else {
                chosen = c0;
                break;
            }
        }
        if (chosen) |ch| {
            const cvs: []const parser.ComponentValue = switch (ch.value) {
                .custom => |x| x,
                .unparsed_var => |x| x,
                else => &.{},
            };
            try custom_specified.put(alloc, try alloc.dupe(u8, cand.custom_name), .{
                .source = ch.source,
                .cvs = cvs,
            });
        }
    }
    var resolver = CustomResolver{
        .allocator = alloc,
        .specified = &custom_specified,
        .reg_props = rp,
        .parent = input.parent,
    };
    var cit = custom_specified.iterator();
    while (cit.next()) |e| {
        _ = try resolver.resolve(e.key_ptr.*, 0);
    }
    return resolver.resolved;
}

noinline fn absolutizeRegisteredCustoms(
    a: Allocator,
    result: *ComputedStyle,
    rp: *const RegisteredMap,
    font_px: f64,
    root_font: f64,
    env: MediaEnv,
    cq: CqViewport,
    color_rgba: color_mod.Rgba,
    is_dark: bool,
) !void {
    const ctx = property_syntax.ComputeCtx{
        .font_px = font_px,
        .root_px = root_font,
        .viewport_w = env.width_px,
        .viewport_h = env.height_px,
        .cq_w = cq.w,
        .cq_h = cq.h,
        .color_rgba = color_rgba,
        .is_dark = is_dark,
    };
    var rit = result.customs.iterator();
    while (rit.next()) |e| {
        const reg = rp.get(e.key_ptr.*) orelse continue;
        if (try property_syntax.absolutize(a, e.value_ptr.source, e.value_ptr.cvs, reg.rule.syntax, ctx)) |abs_text| {
            const sv = values.parseSource(a, abs_text) catch continue;
            e.value_ptr.* = .{ .source = sv.source, .cvs = sv.values };
        }
    }
}

fn finishComputed(
    result: *ComputedStyle,
    a: Allocator,
    input: ComputeInput,
    all: []Candidate,
    index: ?*CascadeIndex,
    reg_props: ?*const RegisteredMap,
    already_inherited: bool,
    keep_scratch: *bool,
) !void {
    keep_scratch.* = false;
    if (!already_inherited) {
        if (input.parent) |p| {
            for (0..prop_count) |i| {
                if (result.slot_set[i] == 0) continue;
                const id: PropertyId = @enumFromInt(i);
                if (!properties.isLonghand(id)) continue;
                if (properties.meta(id).inherited and p.slot_set[i] != 0) {
                    result.slots[i] = p.slots[i];
                }
            }
            result.font_size_px = p.font_size_px;
            result.color_rgba = p.color_rgba;
        }
    }

    var has_custom = false;
    for (all) |c| {
        if (c.id == .custom) {
            has_custom = true;
            break;
        }
    }
    const use_reg = reg_props != null;
    if (reg_props) |rp| {
        result.customs = try resolveRegisteredCustoms(a, input, all, rp);
    } else if (has_custom) {
        const alloc = a;
        var custom_specified: std.StringArrayHashMapUnmanaged(CustomEntry) = .empty;
        if (input.parent) |p| {
            var it = p.customs.iterator();
            while (it.next()) |e| {
                try custom_specified.put(alloc, try alloc.dupe(u8, e.key_ptr.*), e.value_ptr.*);
            }
        }
        var seen_custom: std.StringArrayHashMapUnmanaged(void) = .empty;
        var group_buf: [32]Candidate = undefined;
        for (all) |cand| {
            if (cand.id != .custom) continue;
            if (seen_custom.get(cand.custom_name) != null) continue;
            try seen_custom.put(alloc, cand.custom_name, {});
            const group = try collectGroup(all, .custom, cand.custom_name, &group_buf, alloc);
            if (group.len == 0) continue;
            var chosen: ?Candidate = null;
            var i: usize = 0;
            while (i < group.len) : (i += 1) {
                const c0 = group[i];
                if (cssWideCustom(c0.source, c0.value)) |kw| {
                    switch (kw) {
                        .revert_layer => {
                            chosen = pickFrom(group[i + 1 ..], null, c0.layer_index);
                            break;
                        },
                        .inherit, .unset => {
                            if (input.parent) |p| {
                                if (p.customs.get(cand.custom_name)) |cv| {
                                    try custom_specified.put(alloc, try alloc.dupe(u8, cand.custom_name), cv);
                                }
                            }
                            break;
                        },
                        .initial, .revert => {
                            _ = custom_specified.swapRemove(cand.custom_name);
                            break;
                        },
                    }
                } else {
                    chosen = c0;
                    break;
                }
            }
            if (chosen) |ch| {
                const cvs: []const parser.ComponentValue = switch (ch.value) {
                    .custom => |x| x,
                    .unparsed_var => |x| x,
                    else => &.{},
                };
                try custom_specified.put(alloc, try alloc.dupe(u8, cand.custom_name), .{
                    .source = ch.source,
                    .cvs = cvs,
                });
            }
        }
        var stack: std.ArrayList([]const u8) = .empty;
        var customs_resolved: std.StringArrayHashMapUnmanaged(CustomEntry) = .empty;
        var cit = custom_specified.iterator();
        while (cit.next()) |e| {
            stack.clearRetainingCapacity();
            if (try substituteVar(alloc, e.value_ptr.source, e.value_ptr.cvs, &custom_specified, &stack)) |text| {
                const sv = values.parseSource(alloc, text) catch continue;
                try customs_resolved.put(alloc, e.key_ptr.*, .{ .source = sv.source, .cvs = sv.values });
            }
        }
        result.customs = customs_resolved;
    } else if (input.parent) |p| {
        result.customs = p.customs;
    }
    const customs_ref: *const std.StringArrayHashMapUnmanaged(CustomEntry) = &result.customs;
    const customs_ptr: usize = if (has_custom or use_reg)
        @intFromPtr(result)
    else if (input.parent) |p|
        @intFromPtr(p)
    else
        0;

    var seen: [prop_count]u8 = @splat(0);
    var from_scratch: [prop_count]u8 = @splat(0);
    var skip_var_cache: [prop_count]u8 = @splat(0);
    var group_buf: [32]Candidate = undefined;
    for (all) |c| {
        if (c.id == .custom) continue;
        if (!properties.isLonghand(c.id)) continue;
        const si = @intFromEnum(c.id);
        if (seen[si] != 0) continue;
        seen[si] = 1;
        const group = try collectGroup(all, c.id, "", &group_buf, a);
        var parsed_on_scratch = false;
        const specified: PropertyValue = blk: {
            if (group.len == 0) break :blk properties.staticInitial(c.id);
            var i: usize = 0;
            while (i < group.len) : (i += 1) {
                const c0 = group[i];
                var val = c0.value;
                if (val == .unparsed_var) {
                    const cvs = val.unparsed_var;
                    const key = VarKey{
                        .id = @intFromEnum(c.id),
                        .ptr = @intFromPtr(cvs.ptr),
                        .len = @intCast(cvs.len),
                        .cust = customs_ptr,
                    };
                    if (!use_reg) {
                        if (index) |idx| {
                            if (idx.var_cache.get(key)) |hit| break :blk hit;
                        }
                    }
                    const name = properties.cssName(c.id);
                    val = try reparseAfterVar(a, c0.source, c.id, name, cvs, customs_ref) orelse {
                        if (properties.meta(c.id).inherited) {
                            break :blk inheritValue(input.parent, c.id) orelse properties.staticInitial(c.id);
                        }
                        break :blk properties.staticInitial(c.id);
                    };
                    parsed_on_scratch = true;
                }
                if (cssWideOf(val)) |kw| {
                    const rest = group[i + 1 ..];
                    break :blk applyWideStatic(c.id, kw, input.parent, c0.origin, rest, c0.layer_index);
                }
                break :blk val;
            }
            break :blk properties.staticInitial(c.id);
        };
        result.slots[si] = specified;
        result.slot_set[si] = 1;
        if (parsed_on_scratch) {
            from_scratch[si] = 1;
            if (isContextDependent(specified)) skip_var_cache[si] = 1;
        }
    }

    const parent_font: f64 = if (input.parent) |p| p.font_size_px else input.root_font_size_px;
    const root_font = input.root_font_size_px;
    const cq = resolveCqViewport(input);
    const is_dark = resolveIsDark(result, input.env);

    var font_px = parent_font;
    const fs_i = @intFromEnum(PropertyId.font_size);
    if (result.slot_set[fs_i] != 0 and needsCompute(.font_size, result.slots[fs_i])) {
        const resolved = resolveValue(result.slots[fs_i], parent_font, root_font, input.env, cq, result.color_rgba, is_dark);
        result.slots[fs_i] = resolved;
        if (resolved == .length_percentage) {
            if (resolved.length_percentage == .length) font_px = resolved.length_percentage.length.value;
        }
    } else if (result.slot_set[fs_i] != 0) {
        if (result.slots[fs_i] == .length_percentage) {
            if (result.slots[fs_i].length_percentage == .length) font_px = result.slots[fs_i].length_percentage.length.value;
        }
    }
    result.font_size_px = font_px;

    var color_rgba = result.color_rgba;
    if (input.parent) |p| color_rgba = p.color_rgba;
    const col_i = @intFromEnum(PropertyId.color);
    if (result.slot_set[col_i] != 0 and needsCompute(.color, result.slots[col_i])) {
        const resolved = resolveValue(result.slots[col_i], font_px, root_font, input.env, cq, color_rgba, is_dark);
        result.slots[col_i] = resolved;
        if (resolved == .color) {
            if (resolved.color.toRgba()) |rgba| color_rgba = rgba;
        }
    } else if (result.slot_set[col_i] != 0) {
        if (result.slots[col_i] == .color) {
            if (result.slots[col_i].color.toRgba()) |rgba| color_rgba = rgba;
        }
    }
    result.color_rgba = color_rgba;

    if (reg_props) |rp| {
        try absolutizeRegisteredCustoms(a, result, rp, font_px, root_font, input.env, cq, color_rgba, is_dark);
    }

    for (&result.slots, result.slot_set, 0..) |*val, set, i| {
        if (set == 0) continue;
        if (i == fs_i or i == col_i) continue;
        const id: PropertyId = @enumFromInt(i);
        if (!properties.isLonghand(id)) continue;
        if (!needsCompute(id, val.*)) continue;
        val.* = resolveValue(val.*, font_px, root_font, input.env, cq, color_rgba, is_dark);
    }

    if (!use_reg) {
        if (index) |idx| {
            var cached: [prop_count]u8 = @splat(0);
            const cache_a = idx.arena.allocator();
            for (all) |c| {
                if (c.id == .custom or c.value != .unparsed_var) continue;
                if (!properties.isLonghand(c.id)) continue;
                const si = @intFromEnum(c.id);
                if (cached[si] != 0) continue;
                cached[si] = 1;
                if (from_scratch[si] == 0) continue;
                const v = result.slots[si];
                if (!isInlineValue(v)) {
                    keep_scratch.* = true;
                    continue;
                }
                if (skip_var_cache[si] != 0) continue;
                const cvs = c.value.unparsed_var;
                const key = VarKey{
                    .id = @intFromEnum(c.id),
                    .ptr = @intFromPtr(cvs.ptr),
                    .len = @intCast(cvs.len),
                    .cust = customs_ptr,
                };
                idx.var_cache.put(cache_a, key, v) catch {};
            }
        }
    }
}

fn collectGroup(
    all: []const Candidate,
    id: PropertyId,
    custom_name: []const u8,
    buf: []Candidate,
    extra_a: ?Allocator,
) ![]Candidate {
    var n: usize = 0;
    for (all) |c| {
        if (c.id != id) continue;
        if (id == .custom and !std.mem.eql(u8, c.custom_name, custom_name)) continue;
        n += 1;
    }
    const dest: []Candidate = if (n <= buf.len)
        buf[0..n]
    else
        try (extra_a orelse return error.OutOfMemory).alloc(Candidate, n);
    var i: usize = 0;
    for (all) |c| {
        if (c.id != id) continue;
        if (id == .custom and !std.mem.eql(u8, c.custom_name, custom_name)) continue;
        dest[i] = c;
        i += 1;
    }
    std.mem.sort(Candidate, dest, {}, candidateLessThan);
    return dest;
}

// ---- tests ----------------------------------------------------------------

const MockNode = struct {
    tag: []const u8,
    class_name: []const u8 = "",
    id: []const u8 = "",
    parent: ?*MockNode = null,
};

fn mockPtr(n: *const MockNode) Node {
    return @ptrCast(n);
}

fn asMock(node: Node) *const MockNode {
    return @ptrCast(@alignCast(node));
}

fn cTag(ctx: ?*anyopaque, node: Node) callconv(.c) matcher.Str {
    _ = ctx;
    return matcher.Str.fromSlice(asMock(node).tag);
}

fn cNs(ctx: ?*anyopaque, node: Node) callconv(.c) matcher.Str {
    _ = ctx;
    _ = node;
    return matcher.Str.fromSlice("");
}

fn cId(ctx: ?*anyopaque, node: Node) callconv(.c) matcher.Str {
    _ = ctx;
    return matcher.Str.fromSlice(asMock(node).id);
}

fn cClass(ctx: ?*anyopaque, node: Node, cls: [*]const u8, len: usize) callconv(.c) c_int {
    _ = ctx;
    const want = cls[0..len];
    var it = std.mem.tokenizeAny(u8, asMock(node).class_name, " ");
    while (it.next()) |w| {
        if (std.mem.eql(u8, w, want)) return 1;
    }
    return 0;
}

fn cAttr(ctx: ?*anyopaque, node: Node, name: [*]const u8, nlen: usize) callconv(.c) matcher.Str {
    _ = ctx;
    const key = name[0..nlen];
    if (std.ascii.eqlIgnoreCase(key, "class")) {
        return matcher.Str.fromSlice(asMock(node).class_name);
    }
    return matcher.Str.missing();
}

fn cWalk(ctx: ?*anyopaque, node: Node) callconv(.c) ?Node {
    _ = ctx;
    _ = node;
    return null;
}

fn cParent(ctx: ?*anyopaque, node: Node) callconv(.c) ?Node {
    _ = ctx;
    return if (asMock(node).parent) |p| mockPtr(p) else null;
}

fn cFlag(ctx: ?*anyopaque, node: Node) callconv(.c) c_int {
    _ = ctx;
    _ = node;
    return 1;
}

fn cPseudo(ctx: ?*anyopaque, node: Node, name: [*]const u8, len: usize) callconv(.c) c_int {
    _ = ctx;
    _ = node;
    _ = name;
    _ = len;
    return 0;
}

const test_vt = DomVTable{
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

fn parseAuthor(gpa: Allocator, css: []const u8) !cssom.StyleSheet {
    return cssom.parse(gpa, css);
}

fn computeAuthor(gpa: Allocator, sheet: *const cssom.StyleSheet, node: *const MockNode, parent: ?*const ComputedStyle) !ComputedStyle {
    return compute(gpa, .{
        .sheets = &.{.{ .sheet = sheet, .origin = .author }},
        .vtable = &test_vt,
        .node = mockPtr(node),
        .parent = parent,
    });
}

test "cascade origins and important" {
    const gpa = std.testing.allocator;
    var ua = try parseAuthor(gpa, "div { color: blue; width: 1px; }");
    defer ua.deinit();
    var author = try parseAuthor(gpa, "div { color: red; width: 2px !important; }");
    defer author.deinit();
    var node = MockNode{ .tag = "div" };
    var st = try compute(gpa, .{
        .sheets = &.{
            .{ .sheet = &ua, .origin = .user_agent },
            .{ .sheet = &author, .origin = .author },
        },
        .vtable = &test_vt,
        .node = mockPtr(&node),
    });
    defer st.deinit();
    const color = st.get(.color).?.color.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 1), color.r, 0.02);
    try std.testing.expectEqual(@as(f64, 2), st.get(.width).?.length_percentage.length.value);
}

test "cascade specificity and later order" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa, "div { color: blue; } .x { color: green; } div.x { color: red; }");
    defer sheet.deinit();
    var node = MockNode{ .tag = "div", .class_name = "x" };
    var st = try computeAuthor(gpa, &sheet, &node, null);
    defer st.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), st.get(.color).?.color.toRgba().?.r, 0.02);
}

test "cascade layers normal vs important" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\@layer a, b;
        \\@layer a { div { color: red; width: 1px !important; } }
        \\@layer b { div { color: blue; width: 2px !important; } }
        \\div { color: green; }
    );
    defer sheet.deinit();
    var node = MockNode{ .tag = "div" };
    var st = try computeAuthor(gpa, &sheet, &node, null);
    defer st.deinit();
    const c = st.get(.color).?.color.toRgba().?;
    try std.testing.expect(c.g > 0.5);
    try std.testing.expectEqual(@as(f64, 1), st.get(.width).?.length_percentage.length.value);
}

test "inline style beats author selectors" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa, "div { color: blue; }");
    defer sheet.deinit();
    var node = MockNode{ .tag = "div" };
    var st = try compute(gpa, .{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .vtable = &test_vt,
        .node = mockPtr(&node),
        .inline_style = "color: red",
    });
    defer st.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), st.get(.color).?.color.toRgba().?.r, 0.02);
}

test "inheritance color yes margin-top no" {
    const gpa = std.testing.allocator;
    var parent_sheet = try parseAuthor(gpa, "div { color: red; margin-top: 10px; }");
    defer parent_sheet.deinit();
    var child_sheet = try parseAuthor(gpa, "span { }");
    defer child_sheet.deinit();
    var parent_n = MockNode{ .tag = "div" };
    var child_n = MockNode{ .tag = "span", .parent = &parent_n };
    var pst = try computeAuthor(gpa, &parent_sheet, &parent_n, null);
    defer pst.deinit();
    var cst = try computeAuthor(gpa, &child_sheet, &child_n, &pst);
    defer cst.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), cst.get(.color).?.color.toRgba().?.r, 0.02);
    try std.testing.expectEqual(@as(f64, 0), cst.get(.margin_top).?.length_percentage.length.value);
}

test "inherit initial unset revert-layer" {
    const gpa = std.testing.allocator;
    var parent_sheet = try parseAuthor(gpa, "div { color: red; }");
    defer parent_sheet.deinit();
    var parent_n = MockNode{ .tag = "div" };
    var pst = try computeAuthor(gpa, &parent_sheet, &parent_n, null);
    defer pst.deinit();

    var inherit_s = try parseAuthor(gpa, "span { color: inherit; }");
    defer inherit_s.deinit();
    var span = MockNode{ .tag = "span", .parent = &parent_n };
    var st_i = try computeAuthor(gpa, &inherit_s, &span, &pst);
    defer st_i.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), st_i.get(.color).?.color.toRgba().?.r, 0.02);

    var init_s = try parseAuthor(gpa, "span { color: initial; }");
    defer init_s.deinit();
    var st_init = try computeAuthor(gpa, &init_s, &span, &pst);
    defer st_init.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 0), st_init.get(.color).?.color.toRgba().?.r, 0.02);

    var unset_s = try parseAuthor(gpa, "span { color: unset; margin-top: unset; }");
    defer unset_s.deinit();
    var st_u = try computeAuthor(gpa, &unset_s, &span, &pst);
    defer st_u.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), st_u.get(.color).?.color.toRgba().?.r, 0.02);
    try std.testing.expectEqual(@as(f64, 0), st_u.get(.margin_top).?.length_percentage.length.value);

    var layer_s = try parseAuthor(gpa,
        \\@layer a, b;
        \\@layer a { span { color: red; } }
        \\@layer b { span { color: revert-layer; } }
    );
    defer layer_s.deinit();
    var st_l = try computeAuthor(gpa, &layer_s, &span, &pst);
    defer st_l.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), st_l.get(.color).?.color.toRgba().?.r, 0.02);
}

test "var fallback and cycle" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\div {
        \\  --ok: 10px;
        \\  --a: var(--b);
        \\  --b: var(--a);
        \\  width: var(--ok);
        \\  height: var(--a, 3px);
        \\  min-width: var(--missing, 4px);
        \\}
    );
    defer sheet.deinit();
    var node = MockNode{ .tag = "div" };
    var st = try computeAuthor(gpa, &sheet, &node, null);
    defer st.deinit();
    try std.testing.expectEqual(@as(f64, 10), st.get(.width).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 3), st.get(.height).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 4), st.get(.min_width).?.length_percentage.length.value);
}

test "media and supports filter rules" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\@media print { div { color: red; } }
        \\@media screen { div { color: blue; } }
        \\@supports (display: flex) { div { width: 8px; } }
        \\@supports (display: not-a-value) { div { height: 9px; } }
    );
    defer sheet.deinit();
    var node = MockNode{ .tag = "div" };
    var st = try compute(gpa, .{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .env = .{ .media_type = "screen" },
        .vtable = &test_vt,
        .node = mockPtr(&node),
    });
    defer st.deinit();
    try std.testing.expect(st.get(.color).?.color.toRgba().?.b > 0.5);
    try std.testing.expectEqual(@as(f64, 8), st.get(.width).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, autoOrZero(st.get(.height))), autoOrZero(st.get(.height)));
    try std.testing.expect(st.get(.height).? == .auto or (st.get(.height).? == .length_percentage and st.get(.height).?.length_percentage.length.value == 0));
}

fn autoOrZero(v: ?PropertyValue) f64 {
    const val = v orelse return 0;
    return switch (val) {
        .auto => 0,
        .length_percentage => |lp| switch (lp) {
            .length => |l| l.value,
            else => 0,
        },
        else => 0,
    };
}

test "em rem vw currentcolor" {
    const gpa = std.testing.allocator;
    var parent_sheet = try parseAuthor(gpa, "div { font-size: 20px; color: red; }");
    defer parent_sheet.deinit();
    var parent_n = MockNode{ .tag = "div" };
    var pst = try computeAuthor(gpa, &parent_sheet, &parent_n, null);
    defer pst.deinit();

    var child_sheet = try parseAuthor(gpa,
        \\span {
        \\  font-size: 2em;
        \\  width: 2rem;
        \\  height: 10vw;
        \\  background-color: currentcolor;
        \\}
    );
    defer child_sheet.deinit();
    var span = MockNode{ .tag = "span", .parent = &parent_n };
    var st = try compute(gpa, .{
        .sheets = &.{.{ .sheet = &child_sheet, .origin = .author }},
        .env = .{ .width_px = 200, .height_px = 100 },
        .vtable = &test_vt,
        .node = mockPtr(&span),
        .parent = &pst,
        .root_font_size_px = 16,
    });
    defer st.deinit();
    try std.testing.expectEqual(@as(f64, 40), st.get(.font_size).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 32), st.get(.width).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 20), st.get(.height).?.length_percentage.length.value);
    try std.testing.expectApproxEqAbs(@as(f32, 1), st.get(.background_color).?.color.toRgba().?.r, 0.02);
}

test "nested ampersand selector" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa, "div { color: blue; &.x { color: red; } }");
    defer sheet.deinit();
    var node = MockNode{ .tag = "div", .class_name = "x" };
    var st = try computeAuthor(gpa, &sheet, &node, null);
    defer st.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), st.get(.color).?.color.toRgba().?.r, 0.02);
}

test "inherit cursor and letter-spacing not transform" {
    const gpa = std.testing.allocator;
    var parent_sheet = try parseAuthor(gpa, "div { cursor: pointer; letter-spacing: 2px; transform: rotate(1deg); }");
    defer parent_sheet.deinit();
    var child_sheet = try parseAuthor(gpa, "span { }");
    defer child_sheet.deinit();
    var parent_n = MockNode{ .tag = "div" };
    var child_n = MockNode{ .tag = "span", .parent = &parent_n };
    var pst = try computeAuthor(gpa, &parent_sheet, &parent_n, null);
    defer pst.deinit();
    var cst = try computeAuthor(gpa, &child_sheet, &child_n, &pst);
    defer cst.deinit();
    try std.testing.expectEqualStrings("pointer", cst.get(.cursor).?.keyword);
    try std.testing.expectEqual(@as(f64, 2), cst.get(.letter_spacing).?.length_percentage.length.value);
    try std.testing.expect(cst.get(.transform).? == .none);
}

test "child var() reads parent custom without own --*" {
    const gpa = std.testing.allocator;
    var parent_sheet = try parseAuthor(gpa, ":root { --accent: oklch(0.7 0.1 40); color: navy; }");
    defer parent_sheet.deinit();
    var child_sheet = try parseAuthor(gpa, "article { color: var(--accent); width: 10px; }");
    defer child_sheet.deinit();
    var root_n = MockNode{ .tag = "html" };
    var art_n = MockNode{ .tag = "article", .parent = &root_n };
    var rst = try computeAuthor(gpa, &parent_sheet, &root_n, null);
    defer rst.deinit();
    var cst = try computeAuthor(gpa, &child_sheet, &art_n, &rst);
    defer cst.deinit();
    const rgba = cst.get(.color).?.color.toRgba().?;
    try std.testing.expect(rgba.r > 0.5);
    try std.testing.expect(rgba.b < 0.5);
    try std.testing.expectEqual(@as(f64, 10), cst.get(.width).?.length_percentage.length.value);
}

fn expectEqualComputed(gpa: Allocator, indexed: ComputedStyle, linear: ComputedStyle) !void {
    try std.testing.expectApproxEqAbs(linear.font_size_px, indexed.font_size_px, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, linear.color_rgba.r), @as(f64, indexed.color_rgba.r), 0.02);
    try std.testing.expectApproxEqAbs(@as(f64, linear.color_rgba.g), @as(f64, indexed.color_rgba.g), 0.02);
    try std.testing.expectApproxEqAbs(@as(f64, linear.color_rgba.b), @as(f64, indexed.color_rgba.b), 0.02);
    for (std.meta.tags(PropertyId)) |id| {
        if (!properties.isLonghand(id)) continue;
        const a = try indexed.serializeNamed(gpa, properties.cssName(id));
        defer if (a) |s| gpa.free(s);
        const b = try linear.serializeNamed(gpa, properties.cssName(id));
        defer if (b) |s| gpa.free(s);
        if (a == null and b == null) continue;
        try std.testing.expect(a != null and b != null);
        try std.testing.expectEqualStrings(b.?, a.?);
    }
}

fn computeBoth(gpa: Allocator, sheet: *const cssom.StyleSheet, node: *const MockNode) !void {
    const input = ComputeInput{
        .sheets = &.{.{ .sheet = sheet, .origin = .author }},
        .vtable = &test_vt,
        .node = mockPtr(node),
    };
    var indexed = try compute(gpa, input);
    defer indexed.deinit();
    var linear = try computeUnindexed(gpa, input);
    defer linear.deinit();
    try expectEqualComputed(gpa, indexed, linear);
}

test "indexed cascade matches linear scan" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\#hero { color: red; }
        \\.card { color: blue; width: 10px; }
        \\div { color: green; }
        \\* { margin-top: 1px; }
        \\:is(.x, #y) { height: 4px; }
        \\@layer a, b;
        \\@layer a { .x { color: orange; } }
        \\@layer b { .x { color: purple; } }
        \\div { color: navy; &.x { color: pink; } }
        \\.x { --gap: 3px; padding-top: var(--gap); }
        \\.x { width: 8px !important; }
    );
    defer sheet.deinit();

    var n1 = MockNode{ .tag = "div", .class_name = "card x", .id = "hero" };
    try computeBoth(gpa, &sheet, &n1);
    var n2 = MockNode{ .tag = "span", .class_name = "x", .id = "y" };
    try computeBoth(gpa, &sheet, &n2);
    var n3 = MockNode{ .tag = "section" };
    try computeBoth(gpa, &sheet, &n3);
    var n4 = MockNode{ .tag = "div", .class_name = "x" };
    try computeBoth(gpa, &sheet, &n4);
}

test "PropertyValue and ComputedStyle sizes" {
    const BeforePV = union(enum) {
        css_wide: values.CssWideKeyword,
        unparsed_var: []const parser.ComponentValue,
        keyword: []const u8,
        auto,
        none,
        normal,
        length_percentage: values.LengthPercentage,
        color: color_mod.Color,
        number: f64,
        integer: i32,
        calc: calc.MathExpr,
        font_family: []const []const u8,
        raw: []const parser.ComponentValue,
        custom: []const parser.ComponentValue,
        time: values.Time,
    };
    try std.testing.expectEqual(@as(usize, 56), @sizeOf(BeforePV));
    try std.testing.expectEqual(@as(usize, 32), @sizeOf(PropertyValue));
    try std.testing.expect(@sizeOf(ComputedStyle) > @sizeOf(PropertyValue) * 100);
}

test "@property inherits false vs true and initial/inherit keywords" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\@property --no-inh {
        \\  syntax: "<color>";
        \\  inherits: false;
        \\  initial-value: rgb(0 255 0);
        \\}
        \\@property --yes-inh {
        \\  syntax: "<color>";
        \\  inherits: true;
        \\  initial-value: rgb(0 0 255);
        \\}
        \\div {
        \\  --no-inh: rgb(255 0 0);
        \\  --yes-inh: rgb(255 0 0);
        \\  color: var(--no-inh);
        \\}
        \\span {
        \\  color: var(--no-inh);
        \\  background-color: var(--yes-inh);
        \\}
        \\span.force-inh {
        \\  --no-inh: inherit;
        \\  --yes-inh: initial;
        \\  color: var(--no-inh);
        \\  background-color: var(--yes-inh);
        \\}
    );
    defer sheet.deinit();

    var parent_n = MockNode{ .tag = "div" };
    var child_n = MockNode{ .tag = "span", .parent = &parent_n };
    var child_force = MockNode{ .tag = "span", .class_name = "force-inh", .parent = &parent_n };

    var pst = try computeAuthor(gpa, &sheet, &parent_n, null);
    defer pst.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), pst.get(.color).?.color.toRgba().?.r, 0.02);

    var cst = try computeAuthor(gpa, &sheet, &child_n, &pst);
    defer cst.deinit();
    // --no-inh does NOT inherit -> green (initial-value)
    const c_col = cst.get(.color).?.color.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 0), c_col.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 1), c_col.g, 0.02);
    // --yes-inh inherits red from parent
    const c_bg = cst.get(.background_color).?.color.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 1), c_bg.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0), c_bg.b, 0.02);

    // Explicit inherit on inherits:false & initial on inherits:true
    var fst = try computeAuthor(gpa, &sheet, &child_force, &pst);
    defer fst.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), fst.get(.color).?.color.toRgba().?.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 1), fst.get(.background_color).?.color.toRgba().?.b, 0.02);
}

test "@property syntax validation and IACVT fallback" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\@property --c {
        \\  syntax: "<color> | none";
        \\  inherits: true;
        \\  initial-value: rgb(0 0 255);
        \\}
        \\@property --len {
        \\  syntax: "<length>";
        \\  inherits: false;
        \\  initial-value: 16px;
        \\}
        \\@property --num {
        \\  syntax: "<number>";
        \\  inherits: false;
        \\  initial-value: 1;
        \\}
        \\@property --pads {
        \\  syntax: "<length>+";
        \\  inherits: false;
        \\  initial-value: 2px 4px;
        \\}
        \\@property --palette {
        \\  syntax: "<color>#";
        \\  inherits: false;
        \\  initial-value: red, blue;
        \\}
        \\div {
        \\  --c: rgb(0 255 0);
        \\}
        \\span {
        \\  --c: 42px;
        \\  --len: not-a-length;
        \\  --num: 0.5;
        \\  --pads: 10px red;
        \\  --palette: green, 12px;
        \\  color: var(--c);
        \\  width: var(--len);
        \\  opacity: var(--num);
        \\}
    );
    defer sheet.deinit();

    var parent_n = MockNode{ .tag = "div" };
    var child_n = MockNode{ .tag = "span", .parent = &parent_n };

    var pst = try computeAuthor(gpa, &sheet, &parent_n, null);
    defer pst.deinit();

    var cst = try computeAuthor(gpa, &sheet, &child_n, &pst);
    defer cst.deinit();

    // --c is inherits:true and invalid on span -> inherits green from parent!
    const col = cst.get(.color).?.color.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 0), col.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 1), col.g, 0.02);
    // --len is inherits:false and invalid on span -> falls back to initial-value 16px
    try std.testing.expectEqual(@as(f64, 16), cst.get(.width).?.length_percentage.length.value);
    // --num is valid 0.5
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), cst.get(.opacity).?.number, 0.01);
    // --pads and --palette invalid -> fall back to their initial-values
    const pads_s = (try cst.serializeNamed(gpa, "--pads")).?;
    defer gpa.free(pads_s);
    try std.testing.expectEqualStrings("2px 4px", pads_s);
    const pal_s = (try cst.serializeNamed(gpa, "--palette")).?;
    defer gpa.free(pal_s);
    try std.testing.expect(std.mem.indexOf(u8, pal_s, "rgb(255 0 0)") != null);
    try std.testing.expect(std.mem.indexOf(u8, pal_s, "rgb(0 0 255)") != null);

    // Indexed vs unindexed differential check on child
    try computeBoth(gpa, &sheet, &parent_n);
}

test "@property inherits computed value (em -> px, currentcolor -> sRGB)" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\@property --gap {
        \\  syntax: "<length>";
        \\  inherits: true;
        \\  initial-value: 0px;
        \\}
        \\@property --ink {
        \\  syntax: "<color>";
        \\  inherits: true;
        \\  initial-value: black;
        \\}
        \\section {
        \\  font-size: 20px;
        \\  color: rgb(255 0 0);
        \\  --gap: 2em;
        \\  --ink: currentcolor;
        \\}
        \\div {
        \\  font-size: 10px;
        \\  color: rgb(0 0 255);
        \\  width: var(--gap);
        \\  background-color: var(--ink);
        \\}
    );
    defer sheet.deinit();

    var sec = MockNode{ .tag = "section" };
    var div = MockNode{ .tag = "div", .parent = &sec };

    var pst = try computeAuthor(gpa, &sheet, &sec, null);
    defer pst.deinit();
    const gap_parent = (try pst.serializeNamed(gpa, "--gap")).?;
    defer gpa.free(gap_parent);
    try std.testing.expectEqualStrings("40px", gap_parent);

    var cst = try computeAuthor(gpa, &sheet, &div, &pst);
    defer cst.deinit();
    // Inherited computed 40px (not 2 * 10px = 20px!)
    try std.testing.expectEqual(@as(f64, 40), cst.get(.width).?.length_percentage.length.value);
    // Inherited computed red (not child's blue!)
    const bg = cst.get(.background_color).?.color.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 1), bg.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0), bg.b, 0.02);
}

test "@property last valid definition wins" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\@property --w {
        \\  syntax: "<length>";
        \\  inherits: false;
        \\  initial-value: 10px;
        \\}
        \\@layer base {
        \\  @property --w {
        \\    syntax: "<length>";
        \\    inherits: false;
        \\    initial-value: 30px;
        \\  }
        \\}
        \\@property --w {
        \\  syntax: "<length>";
        \\  inherits: false;
        \\  initial-value: 1em;
        \\}
        \\div { width: var(--w); }
    );
    defer sheet.deinit();

    var n = MockNode{ .tag = "div" };
    var st = try computeAuthor(gpa, &sheet, &n, null);
    defer st.deinit();
    // Third @property is invalid (1em), so second (30px) wins!
    try std.testing.expectEqual(@as(f64, 30), st.get(.width).?.length_percentage.length.value);
}

test "@container size queries (classic, range, aspect-ratio, orientation, boolean)" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\.box { width: 10px; height: 10px; opacity: 1; }
        \\@container (min-width: 400px) { .box { width: 20px; } }
        \\@container (300px <= inline-size < 700px) { .box { height: 30px; } }
        \\@container (aspect-ratio >= 16 / 9) and (orientation: landscape) { .box { opacity: 0.5; } }
        \\@container (width) { .box { margin-top: 7px; } }
    );
    defer sheet.deinit();

    var node = MockNode{ .tag = "div", .class_name = "box" };
    const ancestors = [_]ContainerAncestor{.{
        .container_type = .size,
        .width_px = 500,
        .height_px = 250, // aspect-ratio = 2.0 >= 16/9 (1.777), landscape
    }};
    const input = ComputeInput{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .vtable = &test_vt,
        .node = mockPtr(&node),
        .containers = &ancestors,
    };
    var st = try compute(gpa, input);
    defer st.deinit();
    try std.testing.expectEqual(@as(f64, 20), st.get(.width).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 30), st.get(.height).?.length_percentage.length.value);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), st.get(.opacity).?.number, 0.01);
    try std.testing.expectEqual(@as(f64, 7), st.get(.margin_top).?.length_percentage.length.value);

    // Parity between CascadeIndex and unindexed scan
    var linear = try computeUnindexed(gpa, input);
    defer linear.deinit();
    try expectEqualComputed(gpa, st, linear);
}

test "@container style queries and Kleene 3-valued logic" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\@property --flag {
        \\  syntax: "<number>";
        \\  inherits: true;
        \\  initial-value: 0;
        \\}
        \\.parent {
        \\  --theme: dark;
        \\  --a: 1;
        \\  --b: 3;
        \\  --flag: 1;
        \\}
        \\.child { width: 1px; height: 1px; margin-top: 1px; margin-left: 1px; padding-top: 1px; }
        \\@container style(--theme: dark) { .child { width: 50px; } }
        \\@container style(--flag) { .child { height: 60px; } }
        \\@container style((--a: 1) and not (--b: 2)) { .child { margin-top: 70px; } }
        \\@container not (unknown-feat >= 10px) { .child { margin-left: 99px; } }
        \\@container (width >= 300px) or (unknown-feat >= 10px) { .child { padding-top: 80px; } }
        \\@container not ((width >= 500px) and (unknown-feat >= 10px)) { .child { padding-left: 90px; } }
    );
    defer sheet.deinit();

    var parent_n = MockNode{ .tag = "div", .class_name = "parent" };
    var child_n = MockNode{ .tag = "div", .class_name = "child", .parent = &parent_n };

    var pst = try computeAuthor(gpa, &sheet, &parent_n, null);
    defer pst.deinit();

    // Parent has container-type: normal (style() works on normal!), grandparent is inline-size 400px
    const ancestors = [_]ContainerAncestor{
        .{ .container_type = .normal, .style = &pst },
        .{ .container_type = .inline_size, .width_px = 400 },
    };
    const input = ComputeInput{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .vtable = &test_vt,
        .node = mockPtr(&child_n),
        .parent = &pst,
        .containers = &ancestors,
    };
    var cst = try compute(gpa, input);
    defer cst.deinit();
    try std.testing.expectEqual(@as(f64, 50), cst.get(.width).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 60), cst.get(.height).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 70), cst.get(.margin_top).?.length_percentage.length.value);
    // not unknown == unknown -> does NOT match -> stays 1px
    try std.testing.expectEqual(@as(f64, 1), cst.get(.margin_left).?.length_percentage.length.value);
    // true or unknown == true -> 80px
    try std.testing.expectEqual(@as(f64, 80), cst.get(.padding_top).?.length_percentage.length.value);
    // not (false and unknown) == not false == true -> 90px
    try std.testing.expectEqual(@as(f64, 90), cst.get(.padding_left).?.length_percentage.length.value);

    var linear = try computeUnindexed(gpa, input);
    defer linear.deinit();
    try expectEqualComputed(gpa, cst, linear);
}

test "@container named selection, axis skipping, nested @container, and cq* units" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\.outer { container: sidebar / size; }
        \\.inner { container: card / inline-size; }
        \\.target {
        \\  width: 50cqw;
        \\  height: 50cqh;
        \\  margin-top: 10cqmin;
        \\  margin-left: 10cqmax;
        \\  padding-top: 1px;
        \\  padding-left: 1px;
        \\}
        \\@container sidebar (width >= 600px) {
        \\  @container card (width >= 300px) {
        \\    .target { padding-top: 42px; }
        \\  }
        \\}
        \\@container (height >= 250px) {
        \\  .target { padding-left: 88px; }
        \\}
    );
    defer sheet.deinit();

    var outer_n = MockNode{ .tag = "section", .class_name = "outer" };
    var inner_n = MockNode{ .tag = "div", .class_name = "inner", .parent = &outer_n };
    var target_n = MockNode{ .tag = "span", .class_name = "target", .parent = &inner_n };

    var outer_st = try computeAuthor(gpa, &sheet, &outer_n, null);
    defer outer_st.deinit();
    var inner_st = try computeAuthor(gpa, &sheet, &inner_n, &outer_st);
    defer inner_st.deinit();

    // Nearest first: inner (card / inline-size, 400px), then outer (sidebar / size, 600x300)
    // Names & types are read automatically from outer_st / inner_st!
    const ancestors = [_]ContainerAncestor{
        .{ .width_px = 400, .height_px = 100, .style = &inner_st },
        .{ .width_px = 600, .height_px = 300, .style = &outer_st },
    };
    const input = ComputeInput{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .env = .{ .width_px = 1000, .height_px = 800 },
        .vtable = &test_vt,
        .node = mockPtr(&target_n),
        .parent = &inner_st,
        .containers = &ancestors,
    };
    var st = try compute(gpa, input);
    defer st.deinit();

    // cqw uses nearest inline-size/size container (inner: 400) -> 50% = 200px
    try std.testing.expectEqual(@as(f64, 200), st.get(.width).?.length_percentage.length.value);
    // cqh skips inner (inline-size only) and uses outer (size: 300) -> 50% = 150px
    try std.testing.expectEqual(@as(f64, 150), st.get(.height).?.length_percentage.length.value);
    // cqmin(400, 300) = 300 -> 10% = 30px; cqmax(400, 300) = 400 -> 10% = 40px
    try std.testing.expectEqual(@as(f64, 30), st.get(.margin_top).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 40), st.get(.margin_left).?.length_percentage.length.value);
    // Nested @container sidebar (600 >= 600) + card (400 >= 300) both match -> 42px
    try std.testing.expectEqual(@as(f64, 42), st.get(.padding_top).?.length_percentage.length.value);
    // (height >= 250px) skips inner (inline-size, height 100) and matches outer (size, height 300) -> 88px
    try std.testing.expectEqual(@as(f64, 88), st.get(.padding_left).?.length_percentage.length.value);

    // Fallback to viewport when NO size container ancestor exists
    var no_cq = try compute(gpa, .{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .env = .{ .width_px = 1000, .height_px = 800 },
        .vtable = &test_vt,
        .node = mockPtr(&target_n),
    });
    defer no_cq.deinit();
    try std.testing.expectEqual(@as(f64, 500), no_cq.get(.width).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 400), no_cq.get(.height).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 80), no_cq.get(.margin_top).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 100), no_cq.get(.margin_left).?.length_percentage.length.value);
    // No container -> @container rules do NOT match -> stay 1px
    try std.testing.expectEqual(@as(f64, 1), no_cq.get(.padding_top).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 1), no_cq.get(.padding_left).?.length_percentage.length.value);

    // Parity between CascadeIndex and unindexed
    var linear = try computeUnindexed(gpa, input);
    defer linear.deinit();
    try expectEqualComputed(gpa, st, linear);
}

test "@scope donut scope, :scope, direct declarations, and relative to (> .limit)" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\@scope (.card) to (.nested) {
        \\  padding-top: 12px;
        \\  :scope { width: 100px; }
        \\  :scope > p { height: 20px; }
        \\  span { margin-top: 8px; }
        \\}
        \\@scope (.wrap) to (> .limit) {
        \\  .item { margin-left: 33px; }
        \\}
    );
    defer sheet.deinit();

    // DOM: div.card > (p, div.nested > span)
    var card = MockNode{ .tag = "div", .class_name = "card" };
    var p_direct = MockNode{ .tag = "p", .parent = &card };
    var span_in = MockNode{ .tag = "span", .parent = &card };
    var nested = MockNode{ .tag = "div", .class_name = "nested", .parent = &card };
    var span_excluded = MockNode{ .tag = "span", .parent = &nested };
    var inner_card = MockNode{ .tag = "div", .class_name = "card", .parent = &nested };
    var span_reentered = MockNode{ .tag = "span", .parent = &inner_card };

    // .card itself: matches direct decl (padding-top: 12px) and :scope (width: 100px)
    var st_card = try computeAuthor(gpa, &sheet, &card, null);
    defer st_card.deinit();
    try std.testing.expectEqual(@as(f64, 12), st_card.get(.padding_top).?.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 100), st_card.get(.width).?.length_percentage.length.value);

    // Direct child p: matches :scope > p (height: 20px), NOT :scope (width stays auto)
    var st_p = try computeAuthor(gpa, &sheet, &p_direct, null);
    defer st_p.deinit();
    try std.testing.expectEqual(@as(f64, 20), st_p.get(.height).?.length_percentage.length.value);
    try std.testing.expect(st_p.get(.width).? == .auto);

    // span inside .card (outside .nested): matches margin-top: 8px
    var st_sin = try computeAuthor(gpa, &sheet, &span_in, null);
    defer st_sin.deinit();
    try std.testing.expectEqual(@as(f64, 8), st_sin.get(.margin_top).?.length_percentage.length.value);

    // .nested and span inside .nested: EXCLUDED by donut limit
    var st_nex = try computeAuthor(gpa, &sheet, &nested, null);
    defer st_nex.deinit();
    try std.testing.expectEqual(@as(f64, 0), st_nex.get(.padding_top).?.length_percentage.length.value);

    var st_sex = try computeAuthor(gpa, &sheet, &span_excluded, null);
    defer st_sex.deinit();
    try std.testing.expectEqual(@as(f64, 0), st_sex.get(.margin_top).?.length_percentage.length.value);

    // Re-entered inner .card inside .nested: INCLUDED again!
    var st_re = try computeAuthor(gpa, &sheet, &span_reentered, null);
    defer st_re.deinit();
    try std.testing.expectEqual(@as(f64, 8), st_re.get(.margin_top).?.length_percentage.length.value);

    // Relative `to (> .limit)`: excludes direct child .limit, includes deeper grandchild .limit!
    var wrap = MockNode{ .tag = "div", .class_name = "wrap" };
    var direct_lim = MockNode{ .tag = "div", .class_name = "limit item", .parent = &wrap };
    var mid = MockNode{ .tag = "div", .parent = &wrap };
    var deep_lim = MockNode{ .tag = "div", .class_name = "limit item", .parent = &mid };

    var st_dlim = try computeAuthor(gpa, &sheet, &direct_lim, null);
    defer st_dlim.deinit();
    try std.testing.expectEqual(@as(f64, 0), st_dlim.get(.margin_left).?.length_percentage.length.value);

    var st_deep = try computeAuthor(gpa, &sheet, &deep_lim, null);
    defer st_deep.deinit();
    try std.testing.expectEqual(@as(f64, 33), st_deep.get(.margin_left).?.length_percentage.length.value);

    // Parity CascadeIndex vs unindexed
    try computeBoth(gpa, &sheet, &card);
    try computeBoth(gpa, &sheet, &span_excluded);
    try computeBoth(gpa, &sheet, &deep_lim);
}

test "@scope proximity tie-breaking and zero prelude specificity" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\@scope (.light) {
        \\  p { color: rgb(0 255 0); }
        \\}
        \\@scope (.dark) {
        \\  p { color: rgb(255 0 0); }
        \\}
        \\@scope (.card) {
        \\  span { width: 44px; }
        \\}
        \\span { width: 99px; }
        \\@scope (#outer-id) {
        \\  a { height: 10px; }
        \\}
        \\.cls { height: 20px; }
    );
    defer sheet.deinit();

    // <div id="outer-id" class="dark"><div class="light"><p/></div></div>
    var dark = MockNode{ .tag = "div", .id = "outer-id", .class_name = "dark card" };
    var light = MockNode{ .tag = "div", .class_name = "light", .parent = &dark };
    var p = MockNode{ .tag = "p", .parent = &light };

    // .light (proximity 1) beats .dark (proximity 2) even though .dark appears AFTER .light!
    var st_p = try computeAuthor(gpa, &sheet, &p, null);
    defer st_p.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), st_p.get(.color).?.color.toRgba().?.g, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0), st_p.get(.color).?.color.toRgba().?.r, 0.02);

    // Scoped `span` (proximity 1) beats unscoped `span` (proximity max) even though unscoped is later!
    var sp = MockNode{ .tag = "span", .parent = &dark };
    var st_sp = try computeAuthor(gpa, &sheet, &sp, null);
    defer st_sp.deinit();
    try std.testing.expectEqual(@as(f64, 44), st_sp.get(.width).?.length_percentage.length.value);

    // Prelude `#outer-id` adds ZERO specificity to `a`: `.cls` (0,1,0) beats scoped `a` (0,0,1)!
    var link = MockNode{ .tag = "a", .class_name = "cls", .parent = &dark };
    var st_a = try computeAuthor(gpa, &sheet, &link, null);
    defer st_a.deinit();
    try std.testing.expectEqual(@as(f64, 20), st_a.get(.height).?.length_percentage.length.value);

    try computeBoth(gpa, &sheet, &p);
    try computeBoth(gpa, &sheet, &sp);
    try computeBoth(gpa, &sheet, &link);
}

test "@scope implicit scope root and nested @scope" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\@scope {
        \\  p { width: 77px; }
        \\}
        \\@scope (.outer) {
        \\  @scope (.inner) to (.stop) {
        \\    span { height: 55px; }
        \\  }
        \\}
    );
    defer sheet.deinit();

    var root = MockNode{ .tag = "body" };
    var host = MockNode{ .tag = "div", .class_name = "outer", .parent = &root };
    var other = MockNode{ .tag = "div", .parent = &root };
    var p_in = MockNode{ .tag = "p", .parent = &host };
    var p_out = MockNode{ .tag = "p", .parent = &other };

    // Implicit scope anchored at `host`
    const in_input = ComputeInput{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .vtable = &test_vt,
        .node = mockPtr(&p_in),
        .implicit_scope_root = mockPtr(&host),
    };
    var st_in = try compute(gpa, in_input);
    defer st_in.deinit();
    try std.testing.expectEqual(@as(f64, 77), st_in.get(.width).?.length_percentage.length.value);
    var lin_in = try computeUnindexed(gpa, in_input);
    defer lin_in.deinit();
    try expectEqualComputed(gpa, st_in, lin_in);

    var st_out = try compute(gpa, .{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .vtable = &test_vt,
        .node = mockPtr(&p_out),
        .implicit_scope_root = mockPtr(&host),
    });
    defer st_out.deinit();
    try std.testing.expect(st_out.get(.width).? == .auto);

    // Nested @scope: inside .outer > .inner -> matches; inside .outer > .inner > .stop -> excluded; inside .inner without .outer -> excluded
    var inner_ok = MockNode{ .tag = "div", .class_name = "inner", .parent = &host };
    var sp_ok = MockNode{ .tag = "span", .parent = &inner_ok };
    var stop = MockNode{ .tag = "div", .class_name = "stop", .parent = &inner_ok };
    var sp_stop = MockNode{ .tag = "span", .parent = &stop };
    var inner_no_outer = MockNode{ .tag = "div", .class_name = "inner", .parent = &other };
    var sp_no_outer = MockNode{ .tag = "span", .parent = &inner_no_outer };

    var st_ok = try computeAuthor(gpa, &sheet, &sp_ok, null);
    defer st_ok.deinit();
    try std.testing.expectEqual(@as(f64, 55), st_ok.get(.height).?.length_percentage.length.value);

    var st_stop = try computeAuthor(gpa, &sheet, &sp_stop, null);
    defer st_stop.deinit();
    try std.testing.expect(st_stop.get(.height).? == .auto);

    var st_no = try computeAuthor(gpa, &sheet, &sp_no_outer, null);
    defer st_no.deinit();
    try std.testing.expect(st_no.get(.height).? == .auto);

    try computeBoth(gpa, &sheet, &sp_ok);
    try computeBoth(gpa, &sheet, &sp_stop);
}

test "@starting-style top-level and nested in style rule" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\.box {
        \\  opacity: 1;
        \\  width: 100px;
        \\  @starting-style {
        \\    opacity: 0;
        \\  }
        \\}
        \\@starting-style {
        \\  .box {
        \\    width: 10px;
        \\  }
        \\}
    );
    defer sheet.deinit();

    var box = MockNode{ .tag = "div", .class_name = "box" };

    // starting_style = false: normal values (opacity 1, width 100px)
    const normal_in = ComputeInput{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .vtable = &test_vt,
        .node = mockPtr(&box),
        .starting_style = false,
    };
    var st_norm = try compute(gpa, normal_in);
    defer st_norm.deinit();
    try std.testing.expectApproxEqAbs(@as(f64, 1), st_norm.get(.opacity).?.number, 0.01);
    try std.testing.expectEqual(@as(f64, 100), st_norm.get(.width).?.length_percentage.length.value);

    // starting_style = true: both nested (opacity: 0) and top-level (width: 10px) apply!
    const start_in = ComputeInput{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .vtable = &test_vt,
        .node = mockPtr(&box),
        .starting_style = true,
    };
    var st_start = try compute(gpa, start_in);
    defer st_start.deinit();
    try std.testing.expectApproxEqAbs(@as(f64, 0), st_start.get(.opacity).?.number, 0.01);
    try std.testing.expectEqual(@as(f64, 10), st_start.get(.width).?.length_percentage.length.value);

    var lin_norm = try computeUnindexed(gpa, normal_in);
    defer lin_norm.deinit();
    try expectEqualComputed(gpa, st_norm, lin_norm);

    var lin_start = try computeUnindexed(gpa, start_in);
    defer lin_start.deinit();
    try expectEqualComputed(gpa, st_start, lin_start);
}

test "color-scheme and light-dark with prefers-color-scheme inheritance and forced dark" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\.root-both { color-scheme: light dark; color: light-dark(rgb(10 20 30), rgb(240 230 220)); }
        \\.child { background-color: light-dark(red, blue); }
        \\.forced-dark { color-scheme: dark; color: light-dark(red, lime); }
        \\.forced-light { color-scheme: light; color: light-dark(red, lime); }
        \\.normal-box { color-scheme: normal; color: light-dark(red, lime); }
    );
    defer sheet.deinit();

    var root = MockNode{ .tag = "div", .class_name = "root-both" };
    var child = MockNode{ .tag = "div", .class_name = "child" };
    var fdark = MockNode{ .tag = "div", .class_name = "forced-dark" };
    var flight = MockNode{ .tag = "div", .class_name = "forced-light" };
    var norm = MockNode{ .tag = "div", .class_name = "normal-box" };
    child.parent = &root;

    // 1) prefers_color_scheme = light (default): root-both & inherited child pick light
    const env_light = MediaEnv{ .prefers_color_scheme = "light" };
    var idx_light = try CascadeIndex.init(gpa, &.{.{ .sheet = &sheet, .origin = .author }}, env_light);
    defer idx_light.deinit();

    var st_root_l = try idx_light.computeStyle(gpa, .{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .env = env_light,
        .vtable = &test_vt,
        .node = mockPtr(&root),
    });
    defer st_root_l.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 10.0 / 255.0), st_root_l.color_rgba.r, 0.01);

    var st_child_l = try idx_light.computeStyle(gpa, .{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .env = env_light,
        .vtable = &test_vt,
        .node = mockPtr(&child),
        .parent = &st_root_l,
    });
    defer st_child_l.deinit();
    const bg_l = st_child_l.get(.background_color).?.color.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), bg_l.r, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), bg_l.b, 0.01);

    // Forced color-scheme: dark picks second color even when prefers_color_scheme is light
    var st_fdark = try idx_light.computeStyle(gpa, .{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .env = env_light,
        .vtable = &test_vt,
        .node = mockPtr(&fdark),
    });
    defer st_fdark.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), st_fdark.color_rgba.r, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), st_fdark.color_rgba.g, 0.01);

    // 2) prefers_color_scheme = dark: root-both & inherited child pick dark; forced-light & normal pick light
    const env_dark = MediaEnv{ .prefers_color_scheme = "dark" };
    var idx_dark = try CascadeIndex.init(gpa, &.{.{ .sheet = &sheet, .origin = .author }}, env_dark);
    defer idx_dark.deinit();

    var st_root_d = try idx_dark.computeStyle(gpa, .{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .env = env_dark,
        .vtable = &test_vt,
        .node = mockPtr(&root),
    });
    defer st_root_d.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 240.0 / 255.0), st_root_d.color_rgba.r, 0.01);

    var st_child_d = try idx_dark.computeStyle(gpa, .{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .env = env_dark,
        .vtable = &test_vt,
        .node = mockPtr(&child),
        .parent = &st_root_d,
    });
    defer st_child_d.deinit();
    const bg_d = st_child_d.get(.background_color).?.color.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), bg_d.r, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), bg_d.b, 0.01);

    var st_flight = try idx_dark.computeStyle(gpa, .{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .env = env_dark,
        .vtable = &test_vt,
        .node = mockPtr(&flight),
    });
    defer st_flight.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), st_flight.color_rgba.r, 0.01);

    var st_norm = try idx_dark.computeStyle(gpa, .{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .env = env_dark,
        .vtable = &test_vt,
        .node = mockPtr(&norm),
    });
    defer st_norm.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), st_norm.color_rgba.r, 0.01);

    // Parity: indexed vs computeUnindexed
    const dark_child_in = ComputeInput{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .env = env_dark,
        .vtable = &test_vt,
        .node = mockPtr(&child),
        .parent = &st_root_d,
    };
    var lin_child_d = try computeUnindexed(gpa, dark_child_in);
    defer lin_child_d.deinit();
    try expectEqualComputed(gpa, st_child_d, lin_child_d);
}

test "relative color from currentcolor and Values 4 math in cascade" {
    const gpa = std.testing.allocator;
    var sheet = try parseAuthor(gpa,
        \\.parent { color: rgb(255 0 0); font-size: 10px; }
        \\.item {
        \\  color: oklch(from currentcolor l c h / 0.5);
        \\  background-color: rgb(from currentcolor r g b / calc(alpha * 0.5));
        \\  width: hypot(3em, 4em);
        \\  height: round(up, 1.5em, 10px);
        \\}
    );
    defer sheet.deinit();

    var parent = MockNode{ .tag = "div", .class_name = "parent" };
    var item = MockNode{ .tag = "div", .class_name = "item" };
    item.parent = &parent;

    var st_parent = try computeAuthor(gpa, &sheet, &parent, null);
    defer st_parent.deinit();
    var st_item = try computeAuthor(gpa, &sheet, &item, &st_parent);
    defer st_item.deinit();

    // `color` resolves `from currentcolor` against parent's red -> red with alpha 0.5
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), st_item.color_rgba.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), st_item.color_rgba.g, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), st_item.color_rgba.a, 0.02);

    // `background-color` resolves `from currentcolor` against item's OWN computed color (alpha 0.5 * 0.5 = 0.25)
    const bg = st_item.get(.background_color).?.color.toRgba().?;
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), bg.r, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), bg.a, 0.02);

    // Values 4 math with em resolved in cascade (font-size inherited 10px)
    try std.testing.expectApproxEqAbs(@as(f64, 50.0), st_item.get(.width).?.length_percentage.length.value, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f64, 20.0), st_item.get(.height).?.length_percentage.length.value, 1e-6);

    // Parity with computeUnindexed
    const item_in = ComputeInput{
        .sheets = &.{.{ .sheet = &sheet, .origin = .author }},
        .vtable = &test_vt,
        .node = mockPtr(&item),
        .parent = &st_parent,
    };
    var lin = try computeUnindexed(gpa, item_in);
    defer lin.deinit();
    try expectEqualComputed(gpa, st_item, lin);
}
