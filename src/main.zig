//! Testing CLI for z-css: tokenizes, parses, and inspects a CSS stylesheet.
const std = @import("std");
const Io = std.Io;
const z_css = @import("z_css");

const usage =
    \\z-css — CSS Syntax Level 3 tester
    \\
    \\Usage:
    \\  z-css [--tokens] [--ast] [--selectors] [file.css]
    \\
    \\Reads stdin if no file is given. Default: print both tokens and AST.
    \\
;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const gpa = init.gpa;
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);

    var want_tokens = false;
    var want_ast = false;
    var want_selectors = false;
    var path: ?[]const u8 = null;

    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--tokens")) {
            want_tokens = true;
        } else if (std.mem.eql(u8, arg, "--ast")) {
            want_ast = true;
        } else if (std.mem.eql(u8, arg, "--selectors")) {
            want_selectors = true;
        } else if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            try writeAll(io, usage);
            return;
        } else if (arg.len > 0 and arg[0] == '-') {
            try writeAll(io, "unknown flag; try --help\n");
            return;
        } else {
            path = arg;
        }
    }
    if (!want_tokens and !want_ast and !want_selectors) {
        want_tokens = true;
        want_ast = true;
    }

    const source = if (path) |p|
        try std.Io.Dir.cwd().readFileAlloc(io, p, arena, .limited(8 * 1024 * 1024))
    else
        try readStdin(io, arena);

    var stdout_buf: [4096]u8 = undefined;
    var stdout_w: Io.File.Writer = .init(.stdout(), io, &stdout_buf);
    const w = &stdout_w.interface;

    if (want_tokens) {
        const tokens = try z_css.tokenize(gpa, source);
        defer gpa.free(tokens);
        try w.print("== tokens ({d}) ==\n", .{tokens.len});
        for (tokens) |t| {
            try w.print("{s: <14} {d:>5}..{d:<5} `{s}`\n", .{
                kindName(t.kind),
                t.start,
                t.end,
                escapeSnippet(arena, t.lexeme(source)) catch t.lexeme(source),
            });
        }
        try w.writeByte('\n');
    }

    if (want_ast or want_selectors) {
        var sheet = try z_css.parseStylesheet(gpa, source);
        defer sheet.deinit();
        if (want_ast) {
            try w.print("== stylesheet ({d} top-level rules) ==\n", .{sheet.rules.len});
            for (sheet.rules) |rule| {
                try dumpRule(w, sheet, rule, 0);
            }
        }
        if (want_selectors) {
            try w.print("== selectors ==\n", .{});
            try dumpSelectors(w, &sheet, sheet.rules);
        }
    }

    try w.flush();
}

fn readStdin(io: Io, allocator: std.mem.Allocator) ![]u8 {
    var buf: [1024]u8 = undefined;
    var reader = std.Io.File.stdin().readerStreaming(io, &buf);
    return reader.interface.allocRemaining(allocator, .limited(8 * 1024 * 1024));
}

fn writeAll(io: Io, bytes: []const u8) !void {
    var buf: [256]u8 = undefined;
    var w: Io.File.Writer = .init(.stdout(), io, &buf);
    try w.interface.writeAll(bytes);
    try w.interface.flush();
}

fn kindName(k: z_css.Kind) []const u8 {
    return switch (k) {
        .ident => "ident",
        .function => "function",
        .at_keyword => "at-keyword",
        .hash => "hash",
        .string => "string",
        .bad_string => "bad-string",
        .url => "url",
        .bad_url => "bad-url",
        .delim => "delim",
        .number => "number",
        .percentage => "percentage",
        .dimension => "dimension",
        .whitespace => "whitespace",
        .cdo => "CDO",
        .cdc => "CDC",
        .colon => "colon",
        .semicolon => "semicolon",
        .comma => "comma",
        .left_square => "[",
        .right_square => "]",
        .left_paren => "(",
        .right_paren => ")",
        .left_curly => "{",
        .right_curly => "}",
        .eof => "EOF",
    };
}

fn escapeSnippet(allocator: std.mem.Allocator, s: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (s) |c| {
        switch (c) {
            '\n' => try out.appendSlice(allocator, "\\n"),
            '\r' => try out.appendSlice(allocator, "\\r"),
            '\t' => try out.appendSlice(allocator, "\\t"),
            else => try out.append(allocator, c),
        }
    }
    return out.toOwnedSlice(allocator);
}

fn indent(w: *Io.Writer, n: usize) !void {
    var i: usize = 0;
    while (i < n) : (i += 1) try w.writeAll("  ");
}

fn dumpRule(w: *Io.Writer, sheet: z_css.Stylesheet, rule: z_css.Rule, depth: usize) !void {
    switch (rule) {
        .qualified => |q| {
            try indent(w, depth);
            try w.print("style-rule `{s}`\n", .{trim(z_css.rulePreludeSlice(sheet.source, q.prelude))});
            for (q.declarations) |d| try dumpDecl(w, sheet, d, depth + 1);
            for (q.child_rules) |c| try dumpRule(w, sheet, c, depth + 1);
        },
        .at => |a| {
            try indent(w, depth);
            const name = a.name_token.lexeme(sheet.source);
            try w.print("at-rule `{s}` prelude `{s}` block={s}\n", .{
                name,
                trim(z_css.rulePreludeSlice(sheet.source, a.prelude)),
                if (a.has_block) "yes" else "no",
            });
            for (a.declarations) |d| try dumpDecl(w, sheet, d, depth + 1);
            for (a.child_rules) |c| try dumpRule(w, sheet, c, depth + 1);
        },
    }
}

fn dumpDecl(w: *Io.Writer, sheet: z_css.Stylesheet, d: z_css.Declaration, depth: usize) !void {
    try indent(w, depth);
    const val = z_css.rulePreludeSlice(sheet.source, d.value);
    try w.print("decl {s}: {s}{s}\n", .{
        d.name_token.lexeme(sheet.source),
        trim(val),
        if (d.important) " !important" else "",
    });
}

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\n\r");
}

fn dumpSelectors(w: *Io.Writer, sheet: *z_css.Stylesheet, rules: []const z_css.Rule) !void {
    const alloc = sheet.arena.allocator();
    for (rules) |rule| {
        switch (rule) {
            .qualified => |q| {
                const parsed = try z_css.parseSelectorListFromValues(alloc, sheet.source, q.prelude);
                if (parsed) |list| {
                    for (list.selectors) |sel| {
                        try z_css.selector.formatComplex(sel, w);
                        const spec = sel.specificity();
                        try w.print("  specificity ({d}, {d}, {d})\n", .{ spec.a, spec.b, spec.c });
                    }
                } else {
                    try w.print("invalid `{s}`\n", .{trim(z_css.rulePreludeSlice(sheet.source, q.prelude))});
                }
                try dumpSelectors(w, sheet, q.child_rules);
            },
            .at => |at| try dumpSelectors(w, sheet, at.child_rules),
        }
    }
}
