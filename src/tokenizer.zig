//! CSS Syntax Module Level 3 tokenizer (§4) and input preprocessing.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Kind = enum(u32) {
    ident = 0,
    function = 1,
    at_keyword = 2,
    hash = 3,
    string = 4,
    bad_string = 5,
    url = 6,
    bad_url = 7,
    delim = 8,
    number = 9,
    percentage = 10,
    dimension = 11,
    whitespace = 12,
    cdo = 13,
    cdc = 14,
    colon = 15,
    semicolon = 16,
    comma = 17,
    left_square = 18,
    right_square = 19,
    left_paren = 20,
    right_paren = 21,
    left_curly = 22,
    right_curly = 23,
    eof = 24,
};

pub const HashType = enum(u8) { id, unrestricted };
pub const NumericType = enum(u8) { integer, number };

pub const Token = struct {
    kind: Kind,
    start: u32,
    end: u32,
    hash_type: HashType = .unrestricted,
    numeric_type: NumericType = .integer,
    /// For `<delim-token>`, the code point. 0 otherwise.
    delim: u21 = 0,

    pub fn lexeme(self: Token, source: []const u8) []const u8 {
        return source[self.start..self.end];
    }
};

pub const Tokenizer = struct {
    source: []const u8,
    pos: usize = 0,

    pub fn init(source: []const u8) Tokenizer {
        return .{ .source = source };
    }

    pub fn next(self: *Tokenizer) Token {
        return nextToken(self.source, &self.pos);
    }
};

const TokState = enum {
    start,
    comment,
    ws,
    ident_like,
    numeric,
    string_dq,
    string_sq,
    hash,
    at_keyword,
    plus,
    minus,
    dot,
    less_than,
    backslash,
    url,
};

pub fn nextToken(src: []const u8, pos_ptr: *usize) Token {
    var pos = pos_ptr.*;
    var start: u32 = @intCast(pos);

    sw: switch (TokState.start) {
        .start => {
            if (pos >= src.len) {
                pos_ptr.* = pos;
                const e: u32 = @intCast(pos);
                return .{ .kind = .eof, .start = e, .end = e };
            }
            start = @intCast(pos);
            const b = src[pos];
            switch (b) {
                ' ', '\t', '\n', '\r', 0x0C => {
                    pos += 1;
                    continue :sw .ws;
                },
                'a'...'z', 'A'...'Z', '_', 0x80...0xFF => continue :sw .ident_like,
                '0'...'9' => continue :sw .numeric,
                ':' => {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .colon, .start = start, .end = @intCast(pos) };
                },
                ';' => {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .semicolon, .start = start, .end = @intCast(pos) };
                },
                ',' => {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .comma, .start = start, .end = @intCast(pos) };
                },
                '(' => {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .left_paren, .start = start, .end = @intCast(pos) };
                },
                ')' => {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .right_paren, .start = start, .end = @intCast(pos) };
                },
                '{' => {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .left_curly, .start = start, .end = @intCast(pos) };
                },
                '}' => {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .right_curly, .start = start, .end = @intCast(pos) };
                },
                '[' => {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .left_square, .start = start, .end = @intCast(pos) };
                },
                ']' => {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .right_square, .start = start, .end = @intCast(pos) };
                },
                '/' => {
                    if (pos + 1 < src.len and src[pos + 1] == '*') {
                        pos += 2;
                        continue :sw .comment;
                    }
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .delim, .start = start, .end = @intCast(pos), .delim = '/' };
                },
                '-' => continue :sw .minus,
                '.' => continue :sw .dot,
                '#' => {
                    pos += 1;
                    continue :sw .hash;
                },
                '@' => {
                    pos += 1;
                    continue :sw .at_keyword;
                },
                '"' => {
                    pos += 1;
                    continue :sw .string_dq;
                },
                '\'' => {
                    pos += 1;
                    continue :sw .string_sq;
                },
                '+' => continue :sw .plus,
                '<' => continue :sw .less_than,
                '\\' => continue :sw .backslash,
                else => {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .delim, .start = start, .end = @intCast(pos), .delim = b };
                },
            }
        },
        .comment => {
            if (std.mem.indexOfPos(u8, src, pos, "*/")) |p| {
                pos = p + 2;
                continue :sw .start;
            }
            pos = src.len;
            pos_ptr.* = pos;
            const e: u32 = @intCast(pos);
            return .{ .kind = .eof, .start = e, .end = e };
        },
        .ws => {
            while (pos < src.len and (char_class[src[pos]] & CC_WS) != 0) pos += 1;
            pos_ptr.* = pos;
            return .{ .kind = .whitespace, .start = start, .end = @intCast(pos) };
        },
        .ident_like => {
            consumeIdentSequenceAt(src, &pos);
            if (pos < src.len and src[pos] == '(') {
                const name = src[start..pos];
                pos += 1;
                if (isUrlIdent(name)) {
                    while (pos < src.len and (char_class[src[pos]] & CC_WS) != 0) pos += 1;
                    if (pos < src.len and (src[pos] == '"' or src[pos] == '\'')) {
                        pos_ptr.* = pos;
                        return .{ .kind = .function, .start = start, .end = @intCast(pos) };
                    }
                    continue :sw .url;
                }
                pos_ptr.* = pos;
                return .{ .kind = .function, .start = start, .end = @intCast(pos) };
            }
            pos_ptr.* = pos;
            return .{ .kind = .ident, .start = start, .end = @intCast(pos) };
        },
        .numeric => {
            const numeric_type = consumeNumberAt(src, &pos);
            if (pos < src.len) {
                const nb = src[pos];
                if ((char_class[nb] & CC_IDENT_START) != 0) {
                    pos += 1;
                    consumeIdentSequenceAt(src, &pos);
                    pos_ptr.* = pos;
                    return .{ .kind = .dimension, .start = start, .end = @intCast(pos), .numeric_type = numeric_type };
                }
                if (nb == '%') {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .{ .kind = .percentage, .start = start, .end = @intCast(pos), .numeric_type = numeric_type };
                }
                if (wouldStartIdentSequenceAt(src, pos)) {
                    consumeIdentSequenceAt(src, &pos);
                    pos_ptr.* = pos;
                    return .{ .kind = .dimension, .start = start, .end = @intCast(pos), .numeric_type = numeric_type };
                }
            }
            pos_ptr.* = pos;
            return .{ .kind = .number, .start = start, .end = @intCast(pos), .numeric_type = numeric_type };
        },
        .string_dq => {
            const kind = consumeStringAt(src, &pos, '"');
            pos_ptr.* = pos;
            return .{ .kind = kind, .start = start, .end = @intCast(pos) };
        },
        .string_sq => {
            const kind = consumeStringAt(src, &pos, '\'');
            pos_ptr.* = pos;
            return .{ .kind = kind, .start = start, .end = @intCast(pos) };
        },
        .hash => {
            if (pos < src.len and (src[pos] >= 0x80 or (char_class[src[pos]] & CC_IDENT_CONT) != 0 or isValidEscapeAt(src, pos))) {
                const hash_type: HashType = if (wouldStartIdentSequenceAt(src, pos)) .id else .unrestricted;
                consumeIdentSequenceAt(src, &pos);
                pos_ptr.* = pos;
                return .{ .kind = .hash, .start = start, .end = @intCast(pos), .hash_type = hash_type };
            }
            pos_ptr.* = pos;
            return .{ .kind = .delim, .start = start, .end = @intCast(pos), .delim = '#' };
        },
        .at_keyword => {
            if (wouldStartIdentSequenceAt(src, pos)) {
                consumeIdentSequenceAt(src, &pos);
                pos_ptr.* = pos;
                return .{ .kind = .at_keyword, .start = start, .end = @intCast(pos) };
            }
            pos_ptr.* = pos;
            return .{ .kind = .delim, .start = start, .end = @intCast(pos), .delim = '@' };
        },
        .plus => {
            if (wouldStartNumberAt(src, pos)) continue :sw .numeric;
            pos += 1;
            pos_ptr.* = pos;
            return .{ .kind = .delim, .start = start, .end = @intCast(pos), .delim = '+' };
        },
        .minus => {
            if (pos + 2 < src.len and src[pos + 1] == '-' and src[pos + 2] == '>') {
                pos += 3;
                pos_ptr.* = pos;
                return .{ .kind = .cdc, .start = start, .end = @intCast(pos) };
            }
            if (wouldStartNumberAt(src, pos)) continue :sw .numeric;
            if (wouldStartIdentSequenceAt(src, pos)) continue :sw .ident_like;
            pos += 1;
            pos_ptr.* = pos;
            return .{ .kind = .delim, .start = start, .end = @intCast(pos), .delim = '-' };
        },
        .dot => {
            if (pos + 1 < src.len and (char_class[src[pos + 1]] & CC_DIGIT) != 0) continue :sw .numeric;
            pos += 1;
            pos_ptr.* = pos;
            return .{ .kind = .delim, .start = start, .end = @intCast(pos), .delim = '.' };
        },
        .less_than => {
            if (pos + 3 < src.len and src[pos + 1] == '!' and src[pos + 2] == '-' and src[pos + 3] == '-') {
                pos += 4;
                pos_ptr.* = pos;
                return .{ .kind = .cdo, .start = start, .end = @intCast(pos) };
            }
            pos += 1;
            pos_ptr.* = pos;
            return .{ .kind = .delim, .start = start, .end = @intCast(pos), .delim = '<' };
        },
        .backslash => {
            if (isValidEscapeAt(src, pos)) continue :sw .ident_like;
            pos += 1;
            pos_ptr.* = pos;
            return .{ .kind = .delim, .start = start, .end = @intCast(pos), .delim = '\\' };
        },
        .url => {
            const kind = consumeUrlAt(src, &pos);
            pos_ptr.* = pos;
            return .{ .kind = kind, .start = start, .end = @intCast(pos) };
        },
    }
}

fn consumeNumberAt(src: []const u8, pos_ptr: *usize) NumericType {
    var pos = pos_ptr.*;
    var numeric_type: NumericType = .integer;
    if (pos < src.len and (src[pos] == '+' or src[pos] == '-')) pos += 1;
    while (pos < src.len and (char_class[src[pos]] & CC_DIGIT) != 0) pos += 1;
    if (pos + 1 < src.len and src[pos] == '.' and (char_class[src[pos + 1]] & CC_DIGIT) != 0) {
        pos += 2;
        while (pos < src.len and (char_class[src[pos]] & CC_DIGIT) != 0) pos += 1;
        numeric_type = .number;
    }
    if (pos + 1 < src.len and (src[pos] == 'e' or src[pos] == 'E')) {
        const c2 = src[pos + 1];
        if ((char_class[c2] & CC_DIGIT) != 0) {
            pos += 2;
            while (pos < src.len and (char_class[src[pos]] & CC_DIGIT) != 0) pos += 1;
            pos_ptr.* = pos;
            return .number;
        }
        if ((c2 == '+' or c2 == '-') and pos + 2 < src.len and (char_class[src[pos + 2]] & CC_DIGIT) != 0) {
            pos += 3;
            while (pos < src.len and (char_class[src[pos]] & CC_DIGIT) != 0) pos += 1;
            pos_ptr.* = pos;
            return .number;
        }
    }
    pos_ptr.* = pos;
    return numeric_type;
}

fn consumeStringAt(src: []const u8, pos_ptr: *usize, ending: u8) Kind {
    var pos = pos_ptr.*;
    while (pos < src.len) {
        const b = src[pos];
        if (b == ending) {
            pos += 1;
            pos_ptr.* = pos;
            return .string;
        }
        if (b == '\n') {
            pos_ptr.* = pos;
            return .bad_string;
        }
        if (b == '\\') {
            pos += 1;
            if (pos >= src.len) {
                pos_ptr.* = pos;
                return .string;
            }
            if (src[pos] == '\n') {
                pos += 1;
                continue;
            }
            pos -= 1;
            consumeEscapedAt(src, &pos);
            continue;
        }
        pos += 1;
    }
    pos_ptr.* = pos;
    return .string;
}

fn consumeUrlAt(src: []const u8, pos_ptr: *usize) Kind {
    var pos = pos_ptr.*;
    while (pos < src.len and (char_class[src[pos]] & CC_WS) != 0) pos += 1;
    while (pos < src.len) {
        const b = src[pos];
        switch (b) {
            ')' => {
                pos += 1;
                pos_ptr.* = pos;
                return .url;
            },
            '"', '\'', '(' => {
                pos += 1;
                consumeBadUrlRemnantsAt(src, &pos);
                pos_ptr.* = pos;
                return .bad_url;
            },
            '\\' => {
                if (isValidEscapeAt(src, pos)) {
                    consumeEscapedAt(src, &pos);
                } else {
                    pos += 1;
                    consumeBadUrlRemnantsAt(src, &pos);
                    pos_ptr.* = pos;
                    return .bad_url;
                }
            },
            ' ', '\t', '\n', '\r', 0x0C => {
                while (pos < src.len and (char_class[src[pos]] & CC_WS) != 0) pos += 1;
                if (pos >= src.len) {
                    pos_ptr.* = pos;
                    return .url;
                }
                if (src[pos] == ')') {
                    pos += 1;
                    pos_ptr.* = pos;
                    return .url;
                }
                consumeBadUrlRemnantsAt(src, &pos);
                pos_ptr.* = pos;
                return .bad_url;
            },
            0x00...0x08, 0x0B, 0x0E...0x1F, 0x7F => {
                pos += 1;
                consumeBadUrlRemnantsAt(src, &pos);
                pos_ptr.* = pos;
                return .bad_url;
            },
            else => pos += 1,
        }
    }
    pos_ptr.* = pos;
    return .url;
}

fn consumeBadUrlRemnantsAt(src: []const u8, pos_ptr: *usize) void {
    var pos = pos_ptr.*;
    while (pos < src.len) {
        const b = src[pos];
        if (b == ')') {
            pos += 1;
            pos_ptr.* = pos;
            return;
        }
        if (b == '\\' and isValidEscapeAt(src, pos)) {
            consumeEscapedAt(src, &pos);
            continue;
        }
        pos += 1;
    }
    pos_ptr.* = pos;
}

inline fn consumeIdentSequenceAt(src: []const u8, pos_ptr: *usize) void {
    var pos = pos_ptr.*;
    while (pos < src.len and (char_class[src[pos]] & CC_IDENT_CONT) != 0) pos += 1;
    if (pos < src.len and (src[pos] >= 0x80 or src[pos] == '\\')) {
        consumeIdentSequenceSlow(src, &pos);
    }
    pos_ptr.* = pos;
}

fn consumeIdentSequenceSlow(src: []const u8, pos_ptr: *usize) void {
    var pos = pos_ptr.*;
    while (pos < src.len) {
        const b = src[pos];
        if ((char_class[b] & CC_IDENT_CONT) != 0) {
            pos += 1;
            continue;
        }
        if (b >= 0x80) {
            const p = peekFull(src, pos) orelse break;
            pos += p.len;
            continue;
        }
        if (b == '\\' and isValidEscapeAt(src, pos)) {
            consumeEscapedAt(src, &pos);
            continue;
        }
        break;
    }
    pos_ptr.* = pos;
}

fn consumeEscapedAt(src: []const u8, pos_ptr: *usize) void {
    var pos = pos_ptr.*;
    if (pos >= src.len) return;
    pos += 1; // '\'
    if (pos >= src.len) {
        pos_ptr.* = pos;
        return;
    }
    const b = src[pos];
    if ((char_class[b] & CC_HEX) != 0) {
        var n: u8 = 0;
        while (n < 6 and pos < src.len and (char_class[src[pos]] & CC_HEX) != 0) : (n += 1) {
            pos += 1;
        }
        if (pos < src.len and (char_class[src[pos]] & CC_WS) != 0) pos += 1;
        pos_ptr.* = pos;
        return;
    }
    if (b < 0x80) {
        pos += 1;
    } else if (peekFull(src, pos)) |p| {
        pos += p.len;
    }
    pos_ptr.* = pos;
}

inline fn isValidEscapeAt(src: []const u8, pos: usize) bool {
    if (pos >= src.len or src[pos] != '\\') return false;
    // CSS Syntax §4.3.8: a `\` before EOF is a valid escape.
    if (pos + 1 >= src.len) return true;
    return src[pos + 1] != '\n';
}

inline fn wouldStartIdentSequenceAt(src: []const u8, pos: usize) bool {
    if (pos >= src.len) return false;
    const c1 = src[pos];
    if (c1 >= 0x80 or (char_class[c1] & CC_IDENT_START) != 0) return true;
    if (c1 == '-') {
        if (pos + 1 >= src.len) return false;
        const c2 = src[pos + 1];
        if (c2 >= 0x80 or c2 == '-' or (char_class[c2] & CC_IDENT_START) != 0) return true;
        if (c2 == '\\') {
            if (pos + 2 >= src.len) return false;
            return src[pos + 2] != '\n';
        }
        return false;
    }
    if (c1 == '\\') {
        if (pos + 1 >= src.len) return false;
        return src[pos + 1] != '\n';
    }
    return false;
}

inline fn wouldStartNumberAt(src: []const u8, pos: usize) bool {
    if (pos >= src.len) return false;
    const c1 = src[pos];
    if ((char_class[c1] & CC_DIGIT) != 0) return true;
    if (c1 == '+' or c1 == '-') {
        if (pos + 1 >= src.len) return false;
        const c2 = src[pos + 1];
        if ((char_class[c2] & CC_DIGIT) != 0) return true;
        if (c2 == '.' and pos + 2 < src.len and (char_class[src[pos + 2]] & CC_DIGIT) != 0) return true;
        return false;
    }
    if (c1 == '.') {
        if (pos + 1 >= src.len) return false;
        return (char_class[src[pos + 1]] & CC_DIGIT) != 0;
    }
    return false;
}

const CC_WS: u8 = 1;
const CC_DIGIT: u8 = 2;
const CC_HEX: u8 = 4;
const CC_IDENT_START: u8 = 8;
const CC_IDENT_CONT: u8 = 16;

const char_class: [256]u8 = blk: {
    var t: [256]u8 = @splat(0);
    t[' '] = CC_WS;
    t['\t'] = CC_WS;
    t['\n'] = CC_WS;
    t['\r'] = CC_WS;
    t[0x0C] = CC_WS;
    var d: u8 = 0;
    while (d <= 9) : (d += 1) {
        t['0' + d] = CC_DIGIT | CC_HEX | CC_IDENT_CONT;
    }
    var h: u8 = 0;
    while (h < 6) : (h += 1) {
        t['a' + h] = CC_IDENT_START | CC_IDENT_CONT | CC_HEX;
        t['A' + h] = CC_IDENT_START | CC_IDENT_CONT | CC_HEX;
    }
    var L: u8 = 6;
    while (L < 26) : (L += 1) {
        t['a' + L] = CC_IDENT_START | CC_IDENT_CONT;
        t['A' + L] = CC_IDENT_START | CC_IDENT_CONT;
    }
    t['_'] = CC_IDENT_START | CC_IDENT_CONT;
    t['-'] = CC_IDENT_CONT;
    break :blk t;
};

fn isUrlIdent(name: []const u8) bool {
    if (name.len != 3) return false;
    return (name[0] | 32) == 'u' and (name[1] | 32) == 'r' and (name[2] | 32) == 'l';
}

const Peeked = struct { cp: u21, len: usize };

fn peekFull(source: []const u8, pos: usize) ?Peeked {
    if (pos >= source.len) return null;
    const first = source[pos];
    if (first < 0x80) return .{ .cp = first, .len = 1 };
    const seq_len = std.unicode.utf8ByteSequenceLength(first) catch return .{ .cp = 0xFFFD, .len = 1 };
    if (pos + seq_len > source.len) return .{ .cp = 0xFFFD, .len = 1 };
    const cp = std.unicode.utf8Decode(source[pos..][0..seq_len]) catch return .{ .cp = 0xFFFD, .len = 1 };
    return .{ .cp = cp, .len = seq_len };
}

fn peekAt(source: []const u8, pos: usize) ?u21 {
    const p = peekFull(source, pos) orelse return null;
    return p.cp;
}

pub fn isWhitespace(cp: u21) bool {
    return cp == '\n' or cp == '\t' or cp == ' ' or cp == '\r' or cp == 0x0C;
}

pub fn isDigit(cp: u21) bool {
    return cp >= '0' and cp <= '9';
}

pub fn isHex(cp: u21) bool {
    return isDigit(cp) or (cp >= 'a' and cp <= 'f') or (cp >= 'A' and cp <= 'F');
}

pub fn isLetter(cp: u21) bool {
    return (cp >= 'a' and cp <= 'z') or (cp >= 'A' and cp <= 'Z');
}

pub fn isIdentStart(cp: u21) bool {
    return isLetter(cp) or cp == '_' or cp >= 0x80;
}

pub fn isIdent(cp: u21) bool {
    return isIdentStart(cp) or isDigit(cp) or cp == '-';
}

fn isNonPrintable(cp: u21) bool {
    return (cp >= 0x00 and cp <= 0x08) or cp == 0x0B or (cp >= 0x0E and cp <= 0x1F) or cp == 0x7F;
}

pub fn isValidEscape(c1: u21, c2: u21) bool {
    return c1 == '\\' and c2 != '\n';
}

fn hexNibble(c: u8) ?u32 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

fn isSurrogateCp(cp: u32) bool {
    return cp >= 0xD800 and cp <= 0xDFFF;
}

/// CSS Syntax §4.3.7: decode ident/hash escapes. Returns `raw` when there is no `\`.
pub fn unescapeIdent(allocator: Allocator, raw: []const u8) error{OutOfMemory}![]const u8 {
    if (std.mem.indexOfScalar(u8, raw, '\\') == null) return raw;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, raw.len);
    var i: usize = 0;
    while (i < raw.len) {
        if (raw[i] != '\\') {
            try out.append(allocator, raw[i]);
            i += 1;
            continue;
        }
        i += 1;
        if (i >= raw.len) {
            try out.appendSlice(allocator, "\u{FFFD}");
            break;
        }
        if (hexNibble(raw[i])) |_| {
            var val: u32 = 0;
            var n: u8 = 0;
            while (n < 6 and i < raw.len) : (n += 1) {
                const nib = hexNibble(raw[i]) orelse break;
                val = val * 16 + nib;
                i += 1;
            }
            if (i < raw.len and isWhitespace(raw[i])) i += 1;
            const cp: u21 = if (val == 0 or val > 0x10FFFF or isSurrogateCp(val)) 0xFFFD else @intCast(val);
            var buf: [4]u8 = undefined;
            const nenc = std.unicode.utf8Encode(cp, &buf) catch {
                try out.appendSlice(allocator, "\u{FFFD}");
                continue;
            };
            try out.appendSlice(allocator, buf[0..nenc]);
        } else {
            const seq_len = std.unicode.utf8ByteSequenceLength(raw[i]) catch 1;
            if (i + seq_len > raw.len) {
                try out.appendSlice(allocator, "\u{FFFD}");
                break;
            }
            try out.appendSlice(allocator, raw[i..][0..seq_len]);
            i += seq_len;
        }
    }
    return out.toOwnedSlice(allocator);
}

pub fn wouldStartIdent(c1: u21, c2: u21, c3: u21) bool {
    if (isIdentStart(c1)) return true;
    if (c1 == '-') {
        if (isIdentStart(c2) or c2 == '-') return true;
        return isValidEscape(c2, c3);
    }
    return isValidEscape(c1, c2);
}

pub fn wouldStartNum(c1: u21, c2: u21, c3: u21) bool {
    if (isDigit(c1)) return true;
    if (c1 == '+' or c1 == '-') {
        if (isDigit(c2)) return true;
        return c2 == '.' and isDigit(c3);
    }
    return c1 == '.' and isDigit(c2);
}

fn stripBom(source: []const u8) []const u8 {
    if (source.len >= 3 and source[0] == 0xEF and source[1] == 0xBB and source[2] == 0xBF) {
        return source[3..];
    }
    return source;
}

/// True when §3.3 rewriting is required (`\r` `\f` `\0` or non-ASCII).
pub fn needsNormalize(source: []const u8) bool {
    var i: usize = 0;
    const n = source.len;
    while (i + 16 <= n) : (i += 16) {
        const ptr: *const [16]u8 = @ptrCast(source[i..].ptr);
        const chunk: @Vector(16, u8) = ptr.*;
        const cr: @Vector(16, u8) = @splat('\r');
        const ff: @Vector(16, u8) = @splat(0x0C);
        const z: @Vector(16, u8) = @splat(0);
        const high: @Vector(16, u8) = @splat(0x80);
        if (@reduce(.Or, chunk == cr) or @reduce(.Or, chunk == ff) or
            @reduce(.Or, chunk == z) or @reduce(.Or, chunk >= high))
            return true;
    }
    while (i < n) : (i += 1) {
        const c = source[i];
        if (c == '\r' or c == 0x0C or c == 0 or c >= 0x80) return true;
    }
    return false;
}

/// Zero-copy when the input is clean ASCII (no `\r`/`\f`/`\0`/non-ASCII).
/// Otherwise allocates a rewritten buffer from `allocator`.
pub fn prepareInput(allocator: Allocator, source: []const u8) error{OutOfMemory}![]const u8 {
    const src = stripBom(source);
    if (!needsNormalize(src)) return src;
    return preprocessFrom(allocator, src);
}

/// CSS Syntax §3.3 input preprocessing (always returns an owned copy).
pub fn preprocess(allocator: Allocator, source: []const u8) error{OutOfMemory}![]u8 {
    const src = stripBom(source);
    if (!needsNormalize(src)) return allocator.dupe(u8, src);
    return preprocessFrom(allocator, src);
}

fn preprocessFrom(allocator: Allocator, source: []const u8) error{OutOfMemory}![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, source.len);

    var i: usize = 0;
    while (i < source.len) {
        const c = source[i];
        if (c == '\r') {
            try out.append(allocator, '\n');
            if (i + 1 < source.len and source[i + 1] == '\n') i += 1;
            i += 1;
        } else if (c == 0x0C) {
            try out.append(allocator, '\n');
            i += 1;
        } else if (c == 0) {
            try out.appendSlice(allocator, "\u{FFFD}");
            i += 1;
        } else if (c < 0x80) {
            try out.append(allocator, c);
            i += 1;
        } else {
            const seq_len = std.unicode.utf8ByteSequenceLength(c) catch {
                try out.appendSlice(allocator, "\u{FFFD}");
                i += 1;
                continue;
            };
            if (i + seq_len > source.len) {
                try out.appendSlice(allocator, "\u{FFFD}");
                i += 1;
                continue;
            }
            const slice = source[i..][0..seq_len];
            const cp = std.unicode.utf8Decode(slice) catch {
                try out.appendSlice(allocator, "\u{FFFD}");
                i += 1;
                continue;
            };
            if (cp == 0) {
                try out.appendSlice(allocator, "\u{FFFD}");
            } else {
                try out.appendSlice(allocator, slice);
            }
            i += seq_len;
        }
    }
    return out.toOwnedSlice(allocator);
}

pub fn tokenizeAll(allocator: Allocator, source: []const u8) error{ OutOfMemory, SourceTooLong }![]Token {
    if (source.len > std.math.maxInt(u32)) return error.SourceTooLong;
    var pos: usize = 0;
    var list: std.ArrayList(Token) = .empty;
    errdefer list.deinit(allocator);
    try list.ensureTotalCapacity(allocator, source.len / 3 + 8);
    while (true) {
        const tok = @call(.always_inline, nextToken, .{ source, &pos });
        try list.append(allocator, tok);
        if (tok.kind == .eof) break;
    }
    return list.toOwnedSlice(allocator);
}

fn kindsOf(source: []const u8, allocator: Allocator) ![]Kind {
    const tokens = try tokenizeAll(allocator, source);
    defer allocator.free(tokens);
    const kinds = try allocator.alloc(Kind, tokens.len);
    for (tokens, kinds) |tok, *k| k.* = tok.kind;
    return kinds;
}

test "tokenize ident, class, hash" {
    const gpa = std.testing.allocator;
    const kinds = try kindsOf(".foo #bar", gpa);
    defer gpa.free(kinds);
    try std.testing.expectEqualSlices(Kind, &.{ .delim, .ident, .whitespace, .hash, .eof }, kinds);
}

test "tokenize numbers dimension percentage" {
    const gpa = std.testing.allocator;
    const tokens = try tokenizeAll(gpa, "10 1.5 -2px 50% 1e3");
    defer gpa.free(tokens);
    try std.testing.expectEqual(Kind.number, tokens[0].kind);
    try std.testing.expectEqual(NumericType.integer, tokens[0].numeric_type);
    try std.testing.expectEqual(Kind.number, tokens[2].kind);
    try std.testing.expectEqual(NumericType.number, tokens[2].numeric_type);
    try std.testing.expectEqual(Kind.dimension, tokens[4].kind);
    try std.testing.expectEqual(Kind.percentage, tokens[6].kind);
    try std.testing.expectEqual(Kind.number, tokens[8].kind);
    try std.testing.expectEqual(NumericType.number, tokens[8].numeric_type);
}

test "tokenize strings and comments" {
    const gpa = std.testing.allocator;
    const kinds = try kindsOf("/* c */ \"hi\" 'x'", gpa);
    defer gpa.free(kinds);
    try std.testing.expectEqualSlices(Kind, &.{ .whitespace, .string, .whitespace, .string, .eof }, kinds);
}

test "tokenize function vs url" {
    const gpa = std.testing.allocator;
    const tokens = try tokenizeAll(gpa, "rgb(1,2) url(img.png) url(\"a\")");
    defer gpa.free(tokens);
    try std.testing.expectEqual(Kind.function, tokens[0].kind);
    try std.testing.expectEqual(Kind.url, tokens[6].kind);
    try std.testing.expectEqual(Kind.function, tokens[8].kind);
}

test "tokenize at-keyword CDO CDC brackets" {
    const gpa = std.testing.allocator;
    const kinds = try kindsOf("@media <!-- --> [](){}", gpa);
    defer gpa.free(kinds);
    try std.testing.expectEqual(Kind.at_keyword, kinds[0]);
    try std.testing.expectEqual(Kind.cdo, kinds[2]);
    try std.testing.expectEqual(Kind.cdc, kinds[4]);
}

test "malformed unclosed string becomes string at EOF" {
    const gpa = std.testing.allocator;
    const tokens = try tokenizeAll(gpa, "\"oops");
    defer gpa.free(tokens);
    try std.testing.expectEqual(Kind.string, tokens[0].kind);
    try std.testing.expectEqual(Kind.eof, tokens[1].kind);
}

test "malformed newline in string is bad-string" {
    const gpa = std.testing.allocator;
    const tokens = try tokenizeAll(gpa, "\"oops\nfoo");
    defer gpa.free(tokens);
    try std.testing.expectEqual(Kind.bad_string, tokens[0].kind);
}

test "unclosed comment is skipped until EOF" {
    const gpa = std.testing.allocator;
    const kinds = try kindsOf("a /* never", gpa);
    defer gpa.free(kinds);
    try std.testing.expectEqualSlices(Kind, &.{ .ident, .whitespace, .eof }, kinds);
}

test "hash id vs unrestricted" {
    const gpa = std.testing.allocator;
    const tokens = try tokenizeAll(gpa, "#fff #123");
    defer gpa.free(tokens);
    try std.testing.expectEqual(Kind.hash, tokens[0].kind);
    try std.testing.expectEqual(HashType.id, tokens[0].hash_type);
    try std.testing.expectEqual(Kind.hash, tokens[2].kind);
    try std.testing.expectEqual(HashType.unrestricted, tokens[2].hash_type);
}

test "custom property ident" {
    const gpa = std.testing.allocator;
    const tokens = try tokenizeAll(gpa, "--color");
    defer gpa.free(tokens);
    try std.testing.expectEqual(Kind.ident, tokens[0].kind);
}

test "preprocess CR LF NUL BOM" {
    const gpa = std.testing.allocator;
    const bom_cr = "\xEF\xBB\xBF a\r\nb\r\x00c\x0Cd";
    const out = try preprocess(gpa, bom_cr);
    defer gpa.free(out);
    try std.testing.expectEqualStrings(" a\nb\n\u{FFFD}c\nd", out);
}

test "garbage input still tokenizes" {
    const gpa = std.testing.allocator;
    const tokens = try tokenizeAll(gpa, "}}}\n@@@ \\\n");
    defer gpa.free(tokens);
    try std.testing.expect(tokens[tokens.len - 1].kind == .eof);
}

test "prepareInput zero-copy clean ascii" {
    const src = "div { color: red; }";
    const out = try prepareInput(std.testing.allocator, src);
    try std.testing.expectEqual(@intFromPtr(src.ptr), @intFromPtr(out.ptr));
    try std.testing.expectEqualStrings(src, out);
}

test "prepareInput rewrites cr and does not alias" {
    const gpa = std.testing.allocator;
    const src = "a\r\nb";
    const out = try prepareInput(gpa, src);
    defer gpa.free(out);
    try std.testing.expectEqualStrings("a\nb", out);
}

test "preprocess empty and invalid utf8" {
    const gpa = std.testing.allocator;
    const empty = try preprocess(gpa, "");
    defer gpa.free(empty);
    try std.testing.expectEqual(@as(usize, 0), empty.len);

    const bad = try preprocess(gpa, "a\xff\x80b");
    defer gpa.free(bad);
    try std.testing.expect(std.unicode.utf8ValidateSlice(bad));
    try std.testing.expect(std.mem.indexOf(u8, bad, "\u{FFFD}") != null);
}

test "unclosed comment and string at eof" {
    const gpa = std.testing.allocator;
    const a = try tokenizeAll(gpa, "/* never ends");
    defer gpa.free(a);
    try std.testing.expectEqual(Kind.eof, a[a.len - 1].kind);
    const b = try tokenizeAll(gpa, "'also open");
    defer gpa.free(b);
    try std.testing.expectEqual(Kind.string, b[0].kind);
}
