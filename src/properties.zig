//! Typed CSS properties, metadata, and shorthand expansion (Snapshot 2026 core).
const std = @import("std");
const Allocator = std.mem.Allocator;
const parser = @import("parser.zig");
const values = @import("values.zig");
const calc = @import("calc.zig");
const color_mod = @import("color.zig");
const limits = @import("limits.zig");
const extra = @import("props_parse.zig");

pub const ComponentValue = parser.ComponentValue;
pub const Declaration = parser.Declaration;
pub const CssWideKeyword = values.CssWideKeyword;
pub const LengthPercentage = values.LengthPercentage;
pub const Color = color_mod.Color;
pub const MathExpr = calc.MathExpr;
pub const ParseError = parser.ParseError;

pub const PropertyId = enum {
    display,
    position,
    top,
    right,
    bottom,
    left,
    width,
    height,
    min_width,
    min_height,
    max_width,
    max_height,
    margin_top,
    margin_right,
    margin_bottom,
    margin_left,
    padding_top,
    padding_right,
    padding_bottom,
    padding_left,
    box_sizing,
    overflow_x,
    overflow_y,
    z_index,
    float_,
    clear,
    flex_direction,
    flex_wrap,
    flex_grow,
    flex_shrink,
    flex_basis,
    justify_content,
    align_items,
    align_self,
    row_gap,
    column_gap,
    grid_template_columns,
    grid_template_rows,
    color,
    background_color,
    opacity,
    visibility,
    font_family,
    font_size,
    font_weight,
    font_style,
    line_height,
    text_align,
    text_decoration,
    inline_size,
    block_size,
    min_inline_size,
    max_inline_size,
    min_block_size,
    max_block_size,
    margin_inline_start,
    margin_inline_end,
    margin_block_start,
    margin_block_end,
    padding_inline_start,
    padding_inline_end,
    padding_block_start,
    padding_block_end,
    inset_inline_start,
    inset_inline_end,
    inset_block_start,
    inset_block_end,
    grid_column_start,
    grid_column_end,
    grid_row_start,
    grid_row_end,
    grid_auto_flow,
    grid_auto_columns,
    grid_auto_rows,
    justify_items,
    justify_self,
    align_content,
    background_image,
    background_position,
    background_size,
    background_repeat,
    box_shadow,
    text_shadow,
    aspect_ratio,
    object_fit,
    cursor,
    pointer_events,
    user_select,
    transform,
    transform_origin,
    transition_property,
    transition_duration,
    transition_timing_function,
    transition_delay,
    animation_name,
    animation_duration,
    animation_timing_function,
    animation_delay,
    animation_iteration_count,
    animation_direction,
    animation_fill_mode,
    animation_play_state,
    letter_spacing,
    word_spacing,
    white_space,
    text_transform,
    text_overflow,
    word_break,
    overflow_wrap,
    border_top_width,
    border_right_width,
    border_bottom_width,
    border_left_width,
    border_top_style,
    border_right_style,
    border_bottom_style,
    border_left_style,
    border_top_color,
    border_right_color,
    border_bottom_color,
    border_left_color,
    border_top_left_radius,
    border_top_right_radius,
    border_bottom_right_radius,
    border_bottom_left_radius,
    margin,
    padding,
    inset,
    gap,
    overflow,
    border,
    border_width,
    border_style,
    border_color,
    flex,
    border_radius,
    margin_inline,
    margin_block,
    padding_inline,
    padding_block,
    inset_inline,
    inset_block,
    grid_column,
    grid_row,
    grid_area,
    place_items,
    place_content,
    place_self,
    background,
    transition,
    animation,
    font,
    container_type,
    container_name,
    container,
    color_scheme,
    custom,
};

pub const PropertyMeta = struct {
    inherited: bool,
    initial_value: []const u8,
};

/// Compact color payload so PropertyValue stays in one or two machine words + tag.
pub const ColorValue = union(enum) {
    current_color,
    srgb: color_mod.Rgba,
    boxed: *const Color,

    pub fn toRgba(self: ColorValue) ?color_mod.Rgba {
        return switch (self) {
            .current_color => null,
            .srgb => |c| c.clamp01(),
            .boxed => |c| c.toRgba(),
        };
    }
};

pub const PropertyValue = union(enum) {
    css_wide: CssWideKeyword,
    unparsed_var: []const ComponentValue,
    keyword: []const u8,
    auto,
    none,
    normal,
    length_percentage: LengthPercentage,
    color: ColorValue,
    number: f64,
    integer: i32,
    calc: *const MathExpr,
    font_family: []const []const u8,
    raw: []const ComponentValue,
    custom: []const ComponentValue,
    time: values.Time,
};

pub const TypedDeclaration = struct {
    id: PropertyId,
    value: PropertyValue,
    important: bool,
    custom_name: ?[]const u8 = null,
};

const PropMap = std.StaticStringMap(PropertyId);

const property_map = PropMap.initComptime(.{
    .{ "display", .display },
    .{ "position", .position },
    .{ "top", .top },
    .{ "right", .right },
    .{ "bottom", .bottom },
    .{ "left", .left },
    .{ "width", .width },
    .{ "height", .height },
    .{ "min-width", .min_width },
    .{ "min-height", .min_height },
    .{ "max-width", .max_width },
    .{ "max-height", .max_height },
    .{ "margin-top", .margin_top },
    .{ "margin-right", .margin_right },
    .{ "margin-bottom", .margin_bottom },
    .{ "margin-left", .margin_left },
    .{ "padding-top", .padding_top },
    .{ "padding-right", .padding_right },
    .{ "padding-bottom", .padding_bottom },
    .{ "padding-left", .padding_left },
    .{ "box-sizing", .box_sizing },
    .{ "overflow-x", .overflow_x },
    .{ "overflow-y", .overflow_y },
    .{ "z-index", .z_index },
    .{ "float", .float_ },
    .{ "clear", .clear },
    .{ "flex-direction", .flex_direction },
    .{ "flex-wrap", .flex_wrap },
    .{ "flex-grow", .flex_grow },
    .{ "flex-shrink", .flex_shrink },
    .{ "flex-basis", .flex_basis },
    .{ "justify-content", .justify_content },
    .{ "align-items", .align_items },
    .{ "align-self", .align_self },
    .{ "row-gap", .row_gap },
    .{ "column-gap", .column_gap },
    .{ "grid-template-columns", .grid_template_columns },
    .{ "grid-template-rows", .grid_template_rows },
    .{ "color", .color },
    .{ "background-color", .background_color },
    .{ "opacity", .opacity },
    .{ "visibility", .visibility },
    .{ "font-family", .font_family },
    .{ "font-size", .font_size },
    .{ "font-weight", .font_weight },
    .{ "font-style", .font_style },
    .{ "line-height", .line_height },
    .{ "text-align", .text_align },
    .{ "text-decoration", .text_decoration },
    .{ "inline-size", .inline_size },
    .{ "block-size", .block_size },
    .{ "min-inline-size", .min_inline_size },
    .{ "max-inline-size", .max_inline_size },
    .{ "min-block-size", .min_block_size },
    .{ "max-block-size", .max_block_size },
    .{ "margin-inline-start", .margin_inline_start },
    .{ "margin-inline-end", .margin_inline_end },
    .{ "margin-block-start", .margin_block_start },
    .{ "margin-block-end", .margin_block_end },
    .{ "padding-inline-start", .padding_inline_start },
    .{ "padding-inline-end", .padding_inline_end },
    .{ "padding-block-start", .padding_block_start },
    .{ "padding-block-end", .padding_block_end },
    .{ "inset-inline-start", .inset_inline_start },
    .{ "inset-inline-end", .inset_inline_end },
    .{ "inset-block-start", .inset_block_start },
    .{ "inset-block-end", .inset_block_end },
    .{ "grid-column-start", .grid_column_start },
    .{ "grid-column-end", .grid_column_end },
    .{ "grid-row-start", .grid_row_start },
    .{ "grid-row-end", .grid_row_end },
    .{ "grid-auto-flow", .grid_auto_flow },
    .{ "grid-auto-columns", .grid_auto_columns },
    .{ "grid-auto-rows", .grid_auto_rows },
    .{ "justify-items", .justify_items },
    .{ "justify-self", .justify_self },
    .{ "align-content", .align_content },
    .{ "background-image", .background_image },
    .{ "background-position", .background_position },
    .{ "background-size", .background_size },
    .{ "background-repeat", .background_repeat },
    .{ "box-shadow", .box_shadow },
    .{ "text-shadow", .text_shadow },
    .{ "aspect-ratio", .aspect_ratio },
    .{ "object-fit", .object_fit },
    .{ "cursor", .cursor },
    .{ "pointer-events", .pointer_events },
    .{ "user-select", .user_select },
    .{ "transform", .transform },
    .{ "transform-origin", .transform_origin },
    .{ "transition-property", .transition_property },
    .{ "transition-duration", .transition_duration },
    .{ "transition-timing-function", .transition_timing_function },
    .{ "transition-delay", .transition_delay },
    .{ "animation-name", .animation_name },
    .{ "animation-duration", .animation_duration },
    .{ "animation-timing-function", .animation_timing_function },
    .{ "animation-delay", .animation_delay },
    .{ "animation-iteration-count", .animation_iteration_count },
    .{ "animation-direction", .animation_direction },
    .{ "animation-fill-mode", .animation_fill_mode },
    .{ "animation-play-state", .animation_play_state },
    .{ "letter-spacing", .letter_spacing },
    .{ "word-spacing", .word_spacing },
    .{ "white-space", .white_space },
    .{ "text-transform", .text_transform },
    .{ "text-overflow", .text_overflow },
    .{ "word-break", .word_break },
    .{ "overflow-wrap", .overflow_wrap },
    .{ "border-top-width", .border_top_width },
    .{ "border-right-width", .border_right_width },
    .{ "border-bottom-width", .border_bottom_width },
    .{ "border-left-width", .border_left_width },
    .{ "border-top-style", .border_top_style },
    .{ "border-right-style", .border_right_style },
    .{ "border-bottom-style", .border_bottom_style },
    .{ "border-left-style", .border_left_style },
    .{ "border-top-color", .border_top_color },
    .{ "border-right-color", .border_right_color },
    .{ "border-bottom-color", .border_bottom_color },
    .{ "border-left-color", .border_left_color },
    .{ "border-top-left-radius", .border_top_left_radius },
    .{ "border-top-right-radius", .border_top_right_radius },
    .{ "border-bottom-right-radius", .border_bottom_right_radius },
    .{ "border-bottom-left-radius", .border_bottom_left_radius },
    .{ "margin", .margin },
    .{ "padding", .padding },
    .{ "inset", .inset },
    .{ "gap", .gap },
    .{ "overflow", .overflow },
    .{ "border", .border },
    .{ "border-width", .border_width },
    .{ "border-style", .border_style },
    .{ "border-color", .border_color },
    .{ "flex", .flex },
    .{ "border-radius", .border_radius },
    .{ "margin-inline", .margin_inline },
    .{ "margin-block", .margin_block },
    .{ "padding-inline", .padding_inline },
    .{ "padding-block", .padding_block },
    .{ "inset-inline", .inset_inline },
    .{ "inset-block", .inset_block },
    .{ "grid-column", .grid_column },
    .{ "grid-row", .grid_row },
    .{ "grid-area", .grid_area },
    .{ "place-items", .place_items },
    .{ "place-content", .place_content },
    .{ "place-self", .place_self },
    .{ "background", .background },
    .{ "transition", .transition },
    .{ "animation", .animation },
    .{ "font", .font },
    .{ "container-type", .container_type },
    .{ "container-name", .container_name },
    .{ "container", .container },
    .{ "color-scheme", .color_scheme },
});

pub fn lookup(name: []const u8) ?PropertyId {
    if (isCustomName(name)) return .custom;
    if (name.len == 0 or name.len > 64) return null;
    // Fast path: 99.9% of CSS property names are already lowercase ASCII.
    if (property_map.get(name)) |id| return id;
    var has_upper = false;
    var buf: [64]u8 = undefined;
    for (name, 0..) |c, i| {
        if (c >= 0x80) return null;
        if (c >= 'A' and c <= 'Z') {
            has_upper = true;
            buf[i] = c + 32;
        } else {
            buf[i] = c;
        }
    }
    if (!has_upper) return null;
    return property_map.get(buf[0..name.len]);
}

pub fn isCustomName(name: []const u8) bool {
    return name.len >= 2 and name[0] == '-' and name[1] == '-';
}

pub fn cssName(id: PropertyId) []const u8 {
    return switch (id) {
        .display => "display",
        .position => "position",
        .top => "top",
        .right => "right",
        .bottom => "bottom",
        .left => "left",
        .width => "width",
        .height => "height",
        .min_width => "min-width",
        .min_height => "min-height",
        .max_width => "max-width",
        .max_height => "max-height",
        .margin_top => "margin-top",
        .margin_right => "margin-right",
        .margin_bottom => "margin-bottom",
        .margin_left => "margin-left",
        .padding_top => "padding-top",
        .padding_right => "padding-right",
        .padding_bottom => "padding-bottom",
        .padding_left => "padding-left",
        .box_sizing => "box-sizing",
        .overflow_x => "overflow-x",
        .overflow_y => "overflow-y",
        .z_index => "z-index",
        .float_ => "float",
        .clear => "clear",
        .flex_direction => "flex-direction",
        .flex_wrap => "flex-wrap",
        .flex_grow => "flex-grow",
        .flex_shrink => "flex-shrink",
        .flex_basis => "flex-basis",
        .justify_content => "justify-content",
        .align_items => "align-items",
        .align_self => "align-self",
        .row_gap => "row-gap",
        .column_gap => "column-gap",
        .grid_template_columns => "grid-template-columns",
        .grid_template_rows => "grid-template-rows",
        .color => "color",
        .background_color => "background-color",
        .opacity => "opacity",
        .visibility => "visibility",
        .font_family => "font-family",
        .font_size => "font-size",
        .font_weight => "font-weight",
        .font_style => "font-style",
        .line_height => "line-height",
        .text_align => "text-align",
        .text_decoration => "text-decoration",
        .inline_size => "inline-size",
        .block_size => "block-size",
        .min_inline_size => "min-inline-size",
        .max_inline_size => "max-inline-size",
        .min_block_size => "min-block-size",
        .max_block_size => "max-block-size",
        .margin_inline_start => "margin-inline-start",
        .margin_inline_end => "margin-inline-end",
        .margin_block_start => "margin-block-start",
        .margin_block_end => "margin-block-end",
        .padding_inline_start => "padding-inline-start",
        .padding_inline_end => "padding-inline-end",
        .padding_block_start => "padding-block-start",
        .padding_block_end => "padding-block-end",
        .inset_inline_start => "inset-inline-start",
        .inset_inline_end => "inset-inline-end",
        .inset_block_start => "inset-block-start",
        .inset_block_end => "inset-block-end",
        .grid_column_start => "grid-column-start",
        .grid_column_end => "grid-column-end",
        .grid_row_start => "grid-row-start",
        .grid_row_end => "grid-row-end",
        .grid_auto_flow => "grid-auto-flow",
        .grid_auto_columns => "grid-auto-columns",
        .grid_auto_rows => "grid-auto-rows",
        .justify_items => "justify-items",
        .justify_self => "justify-self",
        .align_content => "align-content",
        .background_image => "background-image",
        .background_position => "background-position",
        .background_size => "background-size",
        .background_repeat => "background-repeat",
        .box_shadow => "box-shadow",
        .text_shadow => "text-shadow",
        .aspect_ratio => "aspect-ratio",
        .object_fit => "object-fit",
        .cursor => "cursor",
        .pointer_events => "pointer-events",
        .user_select => "user-select",
        .transform => "transform",
        .transform_origin => "transform-origin",
        .transition_property => "transition-property",
        .transition_duration => "transition-duration",
        .transition_timing_function => "transition-timing-function",
        .transition_delay => "transition-delay",
        .animation_name => "animation-name",
        .animation_duration => "animation-duration",
        .animation_timing_function => "animation-timing-function",
        .animation_delay => "animation-delay",
        .animation_iteration_count => "animation-iteration-count",
        .animation_direction => "animation-direction",
        .animation_fill_mode => "animation-fill-mode",
        .animation_play_state => "animation-play-state",
        .letter_spacing => "letter-spacing",
        .word_spacing => "word-spacing",
        .white_space => "white-space",
        .text_transform => "text-transform",
        .text_overflow => "text-overflow",
        .word_break => "word-break",
        .overflow_wrap => "overflow-wrap",
        .border_top_width => "border-top-width",
        .border_right_width => "border-right-width",
        .border_bottom_width => "border-bottom-width",
        .border_left_width => "border-left-width",
        .border_top_style => "border-top-style",
        .border_right_style => "border-right-style",
        .border_bottom_style => "border-bottom-style",
        .border_left_style => "border-left-style",
        .border_top_color => "border-top-color",
        .border_right_color => "border-right-color",
        .border_bottom_color => "border-bottom-color",
        .border_left_color => "border-left-color",
        .border_top_left_radius => "border-top-left-radius",
        .border_top_right_radius => "border-top-right-radius",
        .border_bottom_right_radius => "border-bottom-right-radius",
        .border_bottom_left_radius => "border-bottom-left-radius",
        .margin => "margin",
        .padding => "padding",
        .inset => "inset",
        .gap => "gap",
        .overflow => "overflow",
        .border => "border",
        .border_width => "border-width",
        .border_style => "border-style",
        .border_color => "border-color",
        .flex => "flex",
        .border_radius => "border-radius",
        .margin_inline => "margin-inline",
        .margin_block => "margin-block",
        .padding_inline => "padding-inline",
        .padding_block => "padding-block",
        .inset_inline => "inset-inline",
        .inset_block => "inset-block",
        .grid_column => "grid-column",
        .grid_row => "grid-row",
        .grid_area => "grid-area",
        .place_items => "place-items",
        .place_content => "place-content",
        .place_self => "place-self",
        .background => "background",
        .transition => "transition",
        .animation => "animation",
        .font => "font",
        .container_type => "container-type",
        .container_name => "container-name",
        .container => "container",
        .color_scheme => "color-scheme",
        .custom => "--*",
    };
}

pub fn meta(id: PropertyId) PropertyMeta {
    return switch (id) {
        .color, .visibility, .font_family, .font_size, .font_weight, .font_style, .line_height, .text_align, .cursor, .letter_spacing, .word_spacing, .white_space, .text_transform, .word_break, .overflow_wrap, .pointer_events, .user_select => .{
            .inherited = true,
            .initial_value = switch (id) {
                .color => "canvastext",
                .visibility => "visible",
                .font_family => "serif",
                .font_size => "medium",
                .font_weight => "normal",
                .font_style => "normal",
                .line_height => "normal",
                .text_align => "start",
                .cursor => "auto",
                .letter_spacing, .word_spacing, .white_space, .word_break, .overflow_wrap => "normal",
                .text_transform => "none",
                .pointer_events => "auto",
                .user_select => "auto",
                else => "",
            },
        },
        .display => .{ .inherited = false, .initial_value = "inline" },
        .position => .{ .inherited = false, .initial_value = "static" },
        .top, .right, .bottom, .left, .width, .height, .flex_basis, .inline_size, .block_size => .{ .inherited = false, .initial_value = "auto" },
        .min_width, .min_height, .min_inline_size, .min_block_size => .{ .inherited = false, .initial_value = "auto" },
        .max_width, .max_height, .max_inline_size, .max_block_size => .{ .inherited = false, .initial_value = "none" },
        .margin_top, .margin_right, .margin_bottom, .margin_left, .margin_inline_start, .margin_inline_end, .margin_block_start, .margin_block_end => .{ .inherited = false, .initial_value = "0" },
        .padding_top, .padding_right, .padding_bottom, .padding_left, .padding_inline_start, .padding_inline_end, .padding_block_start, .padding_block_end => .{ .inherited = false, .initial_value = "0" },
        .inset_inline_start, .inset_inline_end, .inset_block_start, .inset_block_end => .{ .inherited = false, .initial_value = "auto" },
        .box_sizing => .{ .inherited = false, .initial_value = "content-box" },
        .overflow_x, .overflow_y => .{ .inherited = false, .initial_value = "visible" },
        .z_index => .{ .inherited = false, .initial_value = "auto" },
        .float_ => .{ .inherited = false, .initial_value = "none" },
        .clear => .{ .inherited = false, .initial_value = "none" },
        .flex_direction => .{ .inherited = false, .initial_value = "row" },
        .flex_wrap => .{ .inherited = false, .initial_value = "nowrap" },
        .flex_grow => .{ .inherited = false, .initial_value = "0" },
        .flex_shrink => .{ .inherited = false, .initial_value = "1" },
        .justify_content, .justify_items, .align_content => .{ .inherited = false, .initial_value = "normal" },
        .align_items => .{ .inherited = false, .initial_value = "normal" },
        .align_self, .justify_self => .{ .inherited = false, .initial_value = "auto" },
        .row_gap, .column_gap => .{ .inherited = false, .initial_value = "normal" },
        .grid_template_columns, .grid_template_rows => .{ .inherited = false, .initial_value = "none" },
        .grid_column_start, .grid_column_end, .grid_row_start, .grid_row_end => .{ .inherited = false, .initial_value = "auto" },
        .grid_auto_flow => .{ .inherited = false, .initial_value = "row" },
        .grid_auto_columns, .grid_auto_rows => .{ .inherited = false, .initial_value = "auto" },
        .background_color => .{ .inherited = false, .initial_value = "transparent" },
        .background_image => .{ .inherited = false, .initial_value = "none" },
        .background_position => .{ .inherited = false, .initial_value = "0%" },
        .background_size => .{ .inherited = false, .initial_value = "auto" },
        .background_repeat => .{ .inherited = false, .initial_value = "repeat" },
        .box_shadow, .text_shadow => .{ .inherited = false, .initial_value = "none" },
        .aspect_ratio => .{ .inherited = false, .initial_value = "auto" },
        .object_fit => .{ .inherited = false, .initial_value = "fill" },
        .transform => .{ .inherited = false, .initial_value = "none" },
        .transform_origin => .{ .inherited = false, .initial_value = "50%" },
        .transition_property => .{ .inherited = false, .initial_value = "all" },
        .transition_duration, .transition_delay, .animation_duration, .animation_delay => .{ .inherited = false, .initial_value = "0s" },
        .transition_timing_function, .animation_timing_function => .{ .inherited = false, .initial_value = "ease" },
        .animation_name => .{ .inherited = false, .initial_value = "none" },
        .animation_iteration_count => .{ .inherited = false, .initial_value = "1" },
        .animation_direction => .{ .inherited = false, .initial_value = "normal" },
        .animation_fill_mode => .{ .inherited = false, .initial_value = "none" },
        .animation_play_state => .{ .inherited = false, .initial_value = "running" },
        .text_overflow => .{ .inherited = false, .initial_value = "clip" },
        .opacity => .{ .inherited = false, .initial_value = "1" },
        .text_decoration => .{ .inherited = false, .initial_value = "none" },
        .border_top_width, .border_right_width, .border_bottom_width, .border_left_width => .{ .inherited = false, .initial_value = "medium" },
        .border_top_style, .border_right_style, .border_bottom_style, .border_left_style => .{ .inherited = false, .initial_value = "none" },
        .border_top_color, .border_right_color, .border_bottom_color, .border_left_color => .{ .inherited = false, .initial_value = "currentcolor" },
        .border_top_left_radius, .border_top_right_radius, .border_bottom_right_radius, .border_bottom_left_radius => .{ .inherited = false, .initial_value = "0" },
        .container_type => .{ .inherited = false, .initial_value = "normal" },
        .container_name => .{ .inherited = false, .initial_value = "none" },
        .color_scheme => .{ .inherited = true, .initial_value = "normal" },
        .margin, .padding, .inset, .gap, .overflow, .border, .border_width, .border_style, .border_color, .flex, .border_radius, .margin_inline, .margin_block, .padding_inline, .padding_block, .inset_inline, .inset_block, .grid_column, .grid_row, .grid_area, .place_items, .place_content, .place_self, .background, .transition, .animation, .font, .container => .{ .inherited = false, .initial_value = "" },
        .custom => .{ .inherited = true, .initial_value = "" },
    };
}

const initial_serif: []const []const u8 = &.{"serif"};
const zero_px = PropertyValue{ .length_percentage = .{ .length = .{ .value = 0, .unit = .px } } };
const zero_pct = PropertyValue{ .length_percentage = .{ .percentage = 0 } };
const pct_50 = PropertyValue{ .length_percentage = .{ .percentage = 50 } };
const time_0 = PropertyValue{ .time = .{ .value = 0, .unit = .s } };

/// Allocator-free initial used values. Keyword slices are interned literals.
pub fn staticInitial(id: PropertyId) PropertyValue {
    return switch (id) {
        .color => .{ .color = .{ .srgb = .{ .r = 0, .g = 0, .b = 0, .a = 1 } } },
        .visibility => .{ .keyword = "visible" },
        .font_family => .{ .font_family = initial_serif },
        .font_size => .{ .keyword = "medium" },
        .font_weight, .font_style, .line_height, .letter_spacing, .word_spacing, .white_space, .word_break, .overflow_wrap, .justify_content, .justify_items, .align_content, .align_items, .row_gap, .column_gap, .animation_direction, .container_type, .color_scheme => .normal,
        .text_align => .{ .keyword = "start" },
        .cursor, .pointer_events, .user_select => .{ .keyword = "auto" },
        .text_transform, .float_, .clear, .grid_template_columns, .grid_template_rows, .background_image, .box_shadow, .text_shadow, .transform, .animation_name, .animation_fill_mode, .text_decoration, .border_top_style, .border_right_style, .border_bottom_style, .border_left_style, .container_name => .none,
        .display => .{ .keyword = "inline" },
        .position => .{ .keyword = "static" },
        .top, .right, .bottom, .left, .width, .height, .flex_basis, .inline_size, .block_size, .min_width, .min_height, .min_inline_size, .min_block_size, .inset_inline_start, .inset_inline_end, .inset_block_start, .inset_block_end, .z_index, .align_self, .justify_self, .grid_column_start, .grid_column_end, .grid_row_start, .grid_row_end, .grid_auto_columns, .grid_auto_rows, .aspect_ratio, .background_size => .auto,
        .max_width, .max_height, .max_inline_size, .max_block_size => .none,
        .margin_top, .margin_right, .margin_bottom, .margin_left, .margin_inline_start, .margin_inline_end, .margin_block_start, .margin_block_end, .padding_top, .padding_right, .padding_bottom, .padding_left, .padding_inline_start, .padding_inline_end, .padding_block_start, .padding_block_end, .border_top_left_radius, .border_top_right_radius, .border_bottom_right_radius, .border_bottom_left_radius => zero_px,
        .box_sizing => .{ .keyword = "content-box" },
        .overflow_x, .overflow_y => .{ .keyword = "visible" },
        .flex_direction, .grid_auto_flow => .{ .keyword = "row" },
        .flex_wrap => .{ .keyword = "nowrap" },
        .flex_grow => .{ .number = 0 },
        .flex_shrink, .opacity, .animation_iteration_count => .{ .number = 1 },
        .background_color => .{ .color = .{ .srgb = .{ .r = 0, .g = 0, .b = 0, .a = 0 } } },
        .background_position => zero_pct,
        .background_repeat => .{ .keyword = "repeat" },
        .object_fit => .{ .keyword = "fill" },
        .transform_origin => pct_50,
        .transition_property => .{ .keyword = "all" },
        .transition_duration, .transition_delay, .animation_duration, .animation_delay => time_0,
        .transition_timing_function, .animation_timing_function => .{ .keyword = "ease" },
        .animation_play_state => .{ .keyword = "running" },
        .text_overflow => .{ .keyword = "clip" },
        .border_top_width, .border_right_width, .border_bottom_width, .border_left_width => .{ .keyword = "medium" },
        .border_top_color, .border_right_color, .border_bottom_color, .border_left_color => .{ .color = .current_color },
        else => .auto,
    };
}

pub fn containsVar(source: []const u8, cvs: []const ComponentValue) bool {
    return containsVarDepth(source, cvs, 0);
}

fn containsVarDepth(source: []const u8, cvs: []const ComponentValue, depth: u32) bool {
    if (depth >= limits.MAX_PARSE_DEPTH) return true;
    for (cvs) |cv| {
        switch (cv) {
            .function => |f| {
                if (std.ascii.eqlIgnoreCase(values.functionName(source, f.name_token), "var")) return true;
                if (containsVarDepth(source, f.value, depth + 1)) return true;
            },
            .simple_block => |b| if (containsVarDepth(source, b.value, depth + 1)) return true,
            .token => {},
        }
    }
    return false;
}

fn eqlIdent(source: []const u8, t: parser.Token, name: []const u8) bool {
    return t.kind == .ident and std.ascii.eqlIgnoreCase(t.lexeme(source), name);
}

fn identIn(name: []const u8, comptime list: []const []const u8) bool {
    for (list) |item| {
        if (std.ascii.eqlIgnoreCase(name, item)) return true;
    }
    return false;
}

fn trimWsCvs(cvs: []const ComponentValue) []const ComponentValue {
    var a: usize = 0;
    var b = cvs.len;
    while (a < b and cvs[a] == .token and cvs[a].token.kind == .whitespace) a += 1;
    while (b > a and cvs[b - 1] == .token and cvs[b - 1].token.kind == .whitespace) b -= 1;
    return cvs[a..b];
}

fn onlyIdent(source: []const u8, cvs: []const ComponentValue) ?[]const u8 {
    const t = trimWsCvs(cvs);
    if (t.len != 1) return null;
    return switch (t[0]) {
        .token => |tok| if (tok.kind == .ident) tok.lexeme(source) else null,
        else => null,
    };
}

fn cssWide(source: []const u8, cvs: []const ComponentValue) ?CssWideKeyword {
    const name = onlyIdent(source, cvs) orelse return null;
    return values.parseCssWideKeywordFromIdent(name);
}

fn parseLp(source: []const u8, cvs: []const ComponentValue) ?LengthPercentage {
    return values.parseLengthPercentage(source, cvs);
}

fn parseCalcVal(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?MathExpr {
    var c = values.Cursor{ .source = source, .values = cvs };
    c.skipWs();
    const v = c.peek() orelse return null;
    switch (v) {
        .function => |f| {
            if (!calc.isMathFunctionName(values.functionName(source, f.name_token))) return null;
            _ = c.next();
            if (!c.atEnd()) return null;
            return calc.parse(allocator, source, cvs);
        },
        else => return calc.parse(allocator, source, cvs),
    }
}

fn lpOrCalc(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (parseLp(source, cvs)) |lp| return .{ .length_percentage = lp };
    if (try parseCalcVal(allocator, source, cvs)) |e| {
        return try boxCalc(allocator, e);
    }
    return null;
}

fn lpAutoOrCalc(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"auto"})) return .auto;
    }
    return lpOrCalc(allocator, source, cvs);
}

fn keywordValue(source: []const u8, cvs: []const ComponentValue, comptime allowed: []const []const u8) ?PropertyValue {
    const name = onlyIdent(source, cvs) orelse return null;
    if (identIn(name, allowed)) return .{ .keyword = name };
    return null;
}

const display_kw = [_][]const u8{ "inline", "block", "inline-block", "flex", "inline-flex", "grid", "inline-grid", "none", "contents", "list-item", "flow-root", "table", "inline-table" };
const position_kw = [_][]const u8{ "static", "relative", "absolute", "fixed", "sticky" };
const box_sizing_kw = [_][]const u8{ "content-box", "border-box" };
const overflow_kw = [_][]const u8{ "visible", "hidden", "clip", "scroll", "auto" };
const float_kw = [_][]const u8{ "none", "left", "right", "inline-start", "inline-end" };
const clear_kw = [_][]const u8{ "none", "left", "right", "both", "inline-start", "inline-end" };
const flex_dir_kw = [_][]const u8{ "row", "row-reverse", "column", "column-reverse" };
const flex_wrap_kw = [_][]const u8{ "nowrap", "wrap", "wrap-reverse" };
const justify_kw = [_][]const u8{ "normal", "flex-start", "flex-end", "center", "space-between", "space-around", "space-evenly", "start", "end", "stretch", "left", "right" };
const align_kw = [_][]const u8{ "normal", "stretch", "flex-start", "flex-end", "center", "baseline", "start", "end", "self-start", "self-end" };
const align_self_kw = [_][]const u8{ "auto", "normal", "stretch", "flex-start", "flex-end", "center", "baseline", "start", "end", "self-start", "self-end" };
const visibility_kw = [_][]const u8{ "visible", "hidden", "collapse" };
const font_size_kw = [_][]const u8{ "xx-small", "x-small", "small", "medium", "large", "x-large", "xx-large", "xxx-large", "smaller", "larger" };
const font_style_kw = [_][]const u8{ "normal", "italic", "oblique" };
const text_align_kw = [_][]const u8{ "start", "end", "left", "right", "center", "justify", "match-parent" };
const text_dec_kw = [_][]const u8{ "none", "underline", "overline", "line-through" };
const border_width_kw = [_][]const u8{ "thin", "medium", "thick" };
const border_style_kw = [_][]const u8{ "none", "hidden", "dotted", "dashed", "solid", "double", "groove", "ridge", "inset", "outset" };

fn parseColorVal(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    const c = try color_mod.parse(allocator, source, cvs) orelse return null;
    return .{ .color = try compactColor(allocator, c) };
}

pub fn compactColor(allocator: Allocator, c: Color) error{OutOfMemory}!ColorValue {
    return switch (c) {
        .current_color => .current_color,
        .srgb => |rgba| .{ .srgb = rgba },
        else => blk: {
            const p = try allocator.create(Color);
            p.* = c;
            break :blk .{ .boxed = p };
        },
    };
}

pub fn boxCalc(allocator: Allocator, e: MathExpr) error{OutOfMemory}!PropertyValue {
    if (e.asLength()) |len| return .{ .length_percentage = .{ .length = len } };
    const p = try allocator.create(MathExpr);
    p.* = e;
    return .{ .calc = p };
}

fn parseNumberVal(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    const n = values.parseNumber(source, cvs) orelse return null;
    return .{ .number = n };
}

fn parseIntegerVal(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    var c = values.Cursor{ .source = source, .values = cvs };
    c.skipWs();
    const t = c.peekToken() orelse return null;
    if (t.kind != .number) return null;
    const n = values.tokenNumber(source, t) orelse return null;
    if (@floor(n) != n) return null;
    _ = c.next();
    if (!c.atEnd()) return null;
    return .{ .integer = @intFromFloat(n) };
}

pub fn parseFontFamily(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    var buf: [8][]const u8 = undefined;
    var len: usize = 0;
    var spill: std.ArrayList([]const u8) = .empty;
    var spilled = false;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= cvs.len) : (i += 1) {
        const comma = if (i < cvs.len) switch (cvs[i]) {
            .token => |t| t.kind == .comma,
            else => false,
        } else true;
        if (!comma) continue;
        var c = values.Cursor{ .source = source, .values = cvs[start..i] };
        c.skipWs();
        const t = c.peekToken() orelse return null;
        const name: []const u8 = if (t.kind == .string)
            values.unwrapString(t.lexeme(source))
        else if (t.kind == .ident)
            t.lexeme(source)
        else
            return null;
        if (!spilled) {
            if (len < buf.len) {
                buf[len] = name;
                len += 1;
            } else {
                try spill.ensureTotalCapacity(allocator, 16);
                spill.appendSliceAssumeCapacity(buf[0..len]);
                try spill.append(allocator, name);
                spilled = true;
            }
        } else {
            try spill.append(allocator, name);
        }
        start = i + 1;
    }
    const count = if (spilled) spill.items.len else len;
    if (count == 0) return null;
    if (spilled) return .{ .font_family = try spill.toOwnedSlice(allocator) };
    return .{ .font_family = try allocator.dupe([]const u8, buf[0..len]) };
}

fn parseFontWeight(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{ "normal", "bold", "bolder", "lighter" })) return .{ .keyword = id };
    }
    const n = values.parseNumber(source, cvs) orelse return null;
    if (n < 1 or n > 1000) return null;
    return .{ .number = n };
}

fn parseLineHeight(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"normal"})) return .normal;
    }
    if (values.parseNumber(source, cvs)) |n| return .{ .number = n };
    return lpOrCalc(allocator, source, cvs);
}

fn parseZIndex(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"auto"})) return .auto;
    }
    return parseIntegerVal(source, cvs);
}

fn parseGap(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"normal"})) return .normal;
    }
    return lpOrCalc(allocator, source, cvs);
}

fn parseMaxSize(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"none"})) return .none;
    }
    return lpOrCalc(allocator, source, cvs);
}

fn parseMinSize(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{ "auto", "min-content", "max-content" })) return .{ .keyword = id };
    }
    return lpOrCalc(allocator, source, cvs);
}

fn parseFlexBasis(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{ "auto", "content", "min-content", "max-content" })) {
            if (identIn(id, &.{"auto"})) return .auto;
            return .{ .keyword = id };
        }
    }
    return lpOrCalc(allocator, source, cvs);
}

fn parseGridTemplate(source: []const u8, cvs: []const ComponentValue) ?PropertyValue {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"none"})) return .none;
    }
    var c = values.Cursor{ .source = source, .values = cvs };
    c.skipWs();
    if (c.peek() == null) return null;
    return .{ .raw = cvs };
}

fn parseLonghand(allocator: Allocator, source: []const u8, id: PropertyId, cvs: []const ComponentValue) ParseError!?PropertyValue {
    return switch (id) {
        .display => keywordValue(source, cvs, &display_kw),
        .position => keywordValue(source, cvs, &position_kw),
        .box_sizing => keywordValue(source, cvs, &box_sizing_kw),
        .overflow_x, .overflow_y => keywordValue(source, cvs, &overflow_kw),
        .float_ => keywordValue(source, cvs, &float_kw),
        .clear => keywordValue(source, cvs, &clear_kw),
        .flex_direction => keywordValue(source, cvs, &flex_dir_kw),
        .flex_wrap => keywordValue(source, cvs, &flex_wrap_kw),
        .justify_content => keywordValue(source, cvs, &justify_kw),
        .align_items => keywordValue(source, cvs, &align_kw),
        .align_self => keywordValue(source, cvs, &align_self_kw),
        .visibility => keywordValue(source, cvs, &visibility_kw),
        .font_style => keywordValue(source, cvs, &font_style_kw),
        .text_align => keywordValue(source, cvs, &text_align_kw),
        .text_decoration => keywordValue(source, cvs, &text_dec_kw),
        .top, .right, .bottom, .left, .width, .height, .margin_top, .margin_right, .margin_bottom, .margin_left => try lpAutoOrCalc(allocator, source, cvs),
        .padding_top, .padding_right, .padding_bottom, .padding_left, .border_top_left_radius, .border_top_right_radius, .border_bottom_right_radius, .border_bottom_left_radius => try lpOrCalc(allocator, source, cvs),
        .min_width, .min_height => try parseMinSize(allocator, source, cvs),
        .max_width, .max_height => try parseMaxSize(allocator, source, cvs),
        .flex_basis => try parseFlexBasis(allocator, source, cvs),
        .row_gap, .column_gap => try parseGap(allocator, source, cvs),
        .color, .background_color, .border_top_color, .border_right_color, .border_bottom_color, .border_left_color => try parseColorVal(allocator, source, cvs),
        .opacity, .flex_grow, .flex_shrink => parseNumberVal(source, cvs),
        .z_index => parseZIndex(source, cvs),
        .font_family => try parseFontFamily(allocator, source, cvs),
        .font_size => keywordValue(source, cvs, &font_size_kw) orelse try lpOrCalc(allocator, source, cvs),
        .font_weight => parseFontWeight(source, cvs),
        .line_height => try parseLineHeight(allocator, source, cvs),
        .border_top_width, .border_right_width, .border_bottom_width, .border_left_width => keywordValue(source, cvs, &border_width_kw) orelse try lpOrCalc(allocator, source, cvs),
        .border_top_style, .border_right_style, .border_bottom_style, .border_left_style => keywordValue(source, cvs, &border_style_kw),
        .grid_template_columns, .grid_template_rows => parseGridTemplate(source, cvs),
        .margin, .padding, .inset, .gap, .overflow, .border, .border_width, .border_style, .border_color, .flex, .border_radius, .custom => null,
        else => try extra.parseLonghand(allocator, source, id, cvs),
    };
}

const Arg = []const ComponentValue;

fn collectArgs(cvs: []const ComponentValue) struct { args: [8]Arg, len: usize } {
    var args: [8]Arg = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (i < cvs.len and n < args.len) {
        switch (cvs[i]) {
            .token => |t| if (t.kind == .whitespace) {
                i += 1;
                continue;
            },
            else => {},
        }
        const start = i;
        i += 1;
        args[n] = cvs[start..i];
        n += 1;
    }
    return .{ .args = args, .len = n };
}

const BoxArgs = struct {
    vals: [4]PropertyValue,
    len: usize,
};

fn expandBox4Into(
    out: *std.ArrayList(TypedDeclaration),
    out_alloc: Allocator,
    ids: *const [4]PropertyId,
    box: BoxArgs,
    important: bool,
) ParseError!void {
    const vals = box.vals;
    var t: [4]PropertyValue = undefined;
    switch (box.len) {
        1 => t = .{ vals[0], vals[0], vals[0], vals[0] },
        2 => t = .{ vals[0], vals[1], vals[0], vals[1] },
        3 => t = .{ vals[0], vals[1], vals[2], vals[1] },
        4 => t = .{ vals[0], vals[1], vals[2], vals[3] },
        else => return,
    }
    try out.ensureUnusedCapacity(out_alloc, 4);
    for (ids, t) |id, v| {
        out.appendAssumeCapacity(.{ .id = id, .value = v, .important = important });
    }
}

const margin_ids = [4]PropertyId{ .margin_top, .margin_right, .margin_bottom, .margin_left };
const padding_ids = [4]PropertyId{ .padding_top, .padding_right, .padding_bottom, .padding_left };
const inset_ids = [4]PropertyId{ .top, .right, .bottom, .left };
const bw_ids = [4]PropertyId{ .border_top_width, .border_right_width, .border_bottom_width, .border_left_width };
const bs_ids = [4]PropertyId{ .border_top_style, .border_right_style, .border_bottom_style, .border_left_style };
const bc_ids = [4]PropertyId{ .border_top_color, .border_right_color, .border_bottom_color, .border_left_color };
const br_ids = [4]PropertyId{ .border_top_left_radius, .border_top_right_radius, .border_bottom_right_radius, .border_bottom_left_radius };

fn parseBoxArgs(allocator: Allocator, source: []const u8, cvs: []const ComponentValue, comptime kind: enum { margin, padding, inset, border_width, border_style, border_color, radius }) ParseError!?BoxArgs {
    const collected = collectArgs(cvs);
    if (collected.len < 1 or collected.len > 4) return null;
    var parsed: [4]PropertyValue = undefined;
    for (collected.args[0..collected.len], 0..) |arg, i| {
        const v: ?PropertyValue = switch (kind) {
            .margin, .inset => try lpAutoOrCalc(allocator, source, arg),
            .padding, .radius => try lpOrCalc(allocator, source, arg),
            .border_width => keywordValue(source, arg, &border_width_kw) orelse try lpOrCalc(allocator, source, arg),
            .border_style => keywordValue(source, arg, &border_style_kw),
            .border_color => try parseColorVal(allocator, source, arg),
        };
        parsed[i] = v orelse return null;
    }
    return .{ .vals = parsed, .len = collected.len };
}

fn parseOverflowShorthand(source: []const u8, cvs: []const ComponentValue) ?[2]PropertyValue {
    const collected = collectArgs(cvs);
    if (collected.len < 1 or collected.len > 2) return null;
    const a = keywordValue(source, collected.args[0], &overflow_kw) orelse return null;
    const b = if (collected.len == 2) keywordValue(source, collected.args[1], &overflow_kw) orelse return null else a;
    return .{ a, b };
}

fn parseGapShorthand(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?[2]PropertyValue {
    const collected = collectArgs(cvs);
    if (collected.len < 1 or collected.len > 2) return null;
    const a = try parseGap(allocator, source, collected.args[0]) orelse return null;
    const b = if (collected.len == 2) try parseGap(allocator, source, collected.args[1]) orelse return null else a;
    return .{ a, b };
}

fn parseBorderShorthand(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?struct { width: PropertyValue, style: PropertyValue, color: PropertyValue } {
    const collected = collectArgs(cvs);
    if (collected.len == 0 or collected.len > 3) return null;
    var width: ?PropertyValue = null;
    var style: ?PropertyValue = null;
    var col: ?PropertyValue = null;
    for (collected.args[0..collected.len]) |arg| {
        if (keywordValue(source, arg, &border_width_kw) orelse try lpOrCalc(allocator, source, arg)) |w| {
            if (width != null) return null;
            width = w;
            continue;
        }
        if (keywordValue(source, arg, &border_style_kw)) |s| {
            if (style != null) return null;
            style = s;
            continue;
        }
        if (try parseColorVal(allocator, source, arg)) |c| {
            if (col != null) return null;
            col = c;
            continue;
        }
        return null;
    }
    return .{
        .width = width orelse .{ .keyword = "medium" },
        .style = style orelse .{ .keyword = "none" },
        .color = col orelse .{ .color = .current_color },
    };
}

fn parseFlexShorthand(allocator: Allocator, source: []const u8, cvs: []const ComponentValue) ParseError!?struct { grow: PropertyValue, shrink: PropertyValue, basis: PropertyValue } {
    if (onlyIdent(source, cvs)) |id| {
        if (identIn(id, &.{"none"})) {
            return .{ .grow = .{ .number = 0 }, .shrink = .{ .number = 0 }, .basis = .auto };
        }
        if (identIn(id, &.{"auto"})) {
            return .{ .grow = .{ .number = 1 }, .shrink = .{ .number = 1 }, .basis = .auto };
        }
        if (identIn(id, &.{"initial"})) return null;
    }
    const collected = collectArgs(cvs);
    if (collected.len == 0 or collected.len > 3) return null;
    var grow: ?PropertyValue = null;
    var shrink: ?PropertyValue = null;
    var basis: ?PropertyValue = null;
    for (collected.args[0..collected.len]) |arg| {
        if (grow == null) {
            if (parseNumberVal(source, arg)) |n| {
                grow = n;
                continue;
            }
        } else if (shrink == null) {
            if (parseNumberVal(source, arg)) |n| {
                shrink = n;
                continue;
            }
        }
        if (basis == null) {
            if (try parseFlexBasis(allocator, source, arg)) |b| {
                basis = b;
                continue;
            }
        }
        return null;
    }
    return .{
        .grow = grow orelse .{ .number = 1 },
        .shrink = shrink orelse .{ .number = 1 },
        .basis = basis orelse .{ .length_percentage = .{ .percentage = 0 } },
    };
}

pub fn parseDeclaration(allocator: Allocator, source: []const u8, decl: Declaration) ParseError![]TypedDeclaration {
    return parseNamedDeclaration(allocator, source, decl.name_token.lexeme(source), decl.value, decl.important);
}

pub fn parseNamedDeclaration(
    allocator: Allocator,
    source: []const u8,
    name: []const u8,
    cvs: []const ComponentValue,
    important: bool,
) ParseError![]TypedDeclaration {
    var out: std.ArrayList(TypedDeclaration) = .empty;
    try parseNamedDeclarationInto(allocator, source, name, cvs, important, null, false, &out, allocator);
    return out.toOwnedSlice(allocator);
}

/// Parses a single named declaration directly into `out`, avoiding intermediate
/// slice allocations. When `has_var_hint` is non-null, skips scanning `cvs` for `var()`.
/// When `clone_cvs` is true, clones any `ComponentValue` slices retained in `.custom`,
/// `.unparsed_var`, or `.raw` into `allocator` so `cvs` may live in a scratch buffer.
pub fn parseNamedDeclarationInto(
    allocator: Allocator,
    source: []const u8,
    name: []const u8,
    cvs: []const ComponentValue,
    important: bool,
    has_var_hint: ?bool,
    clone_cvs: bool,
    out: *std.ArrayList(TypedDeclaration),
    out_alloc: Allocator,
) ParseError!void {
    const id = lookup(name) orelse return;

    if (id == .custom) {
        const stored = if (clone_cvs) try parser.cloneComponentValues(allocator, cvs) else cvs;
        try out.append(out_alloc, .{ .id = .custom, .value = .{ .custom = stored }, .important = important, .custom_name = name });
        return;
    }

    const has_var = if (has_var_hint) |h| h else containsVar(source, cvs);
    if (has_var) {
        const stored = if (clone_cvs) try parser.cloneComponentValues(allocator, cvs) else cvs;
        try out.append(out_alloc, .{ .id = id, .value = .{ .unparsed_var = stored }, .important = important });
        return;
    }

    const trimmed = trimWsCvs(cvs);
    if (trimmed.len == 0) return;

    if (trimmed.len == 1 and trimmed[0] == .token and trimmed[0].token.kind == .ident) {
        if (values.parseCssWideKeywordFromIdent(trimmed[0].token.lexeme(source))) |kw| {
            const longs = longhandsOf(id);
            if (longs.len == 0) {
                try out.append(out_alloc, .{ .id = id, .value = .{ .css_wide = kw }, .important = important });
                return;
            }
            try out.ensureUnusedCapacity(out_alloc, longs.len);
            for (longs) |lid| out.appendAssumeCapacity(.{ .id = lid, .value = .{ .css_wide = kw }, .important = important });
            return;
        }
    }

    const start_len = out.items.len;
    switch (id) {
        .margin => {
            const vals = try parseBoxArgs(allocator, source, trimmed, .margin) orelse return;
            try expandBox4Into(out, out_alloc, &margin_ids, vals, important);
        },
        .padding => {
            const vals = try parseBoxArgs(allocator, source, trimmed, .padding) orelse return;
            try expandBox4Into(out, out_alloc, &padding_ids, vals, important);
        },
        .inset => {
            const vals = try parseBoxArgs(allocator, source, trimmed, .inset) orelse return;
            try expandBox4Into(out, out_alloc, &inset_ids, vals, important);
        },
        .border_width => {
            const vals = try parseBoxArgs(allocator, source, trimmed, .border_width) orelse return;
            try expandBox4Into(out, out_alloc, &bw_ids, vals, important);
        },
        .border_style => {
            const vals = try parseBoxArgs(allocator, source, trimmed, .border_style) orelse return;
            try expandBox4Into(out, out_alloc, &bs_ids, vals, important);
        },
        .border_color => {
            const vals = try parseBoxArgs(allocator, source, trimmed, .border_color) orelse return;
            try expandBox4Into(out, out_alloc, &bc_ids, vals, important);
        },
        .border_radius => {
            const vals = try parseBoxArgs(allocator, source, trimmed, .radius) orelse return;
            try expandBox4Into(out, out_alloc, &br_ids, vals, important);
        },
        .overflow => {
            const pair = parseOverflowShorthand(source, trimmed) orelse return;
            try out.ensureUnusedCapacity(out_alloc, 2);
            out.appendAssumeCapacity(.{ .id = .overflow_x, .value = pair[0], .important = important });
            out.appendAssumeCapacity(.{ .id = .overflow_y, .value = pair[1], .important = important });
        },
        .gap => {
            const pair = try parseGapShorthand(allocator, source, trimmed) orelse return;
            try out.ensureUnusedCapacity(out_alloc, 2);
            out.appendAssumeCapacity(.{ .id = .row_gap, .value = pair[0], .important = important });
            out.appendAssumeCapacity(.{ .id = .column_gap, .value = pair[1], .important = important });
        },
        .border => {
            const b = try parseBorderShorthand(allocator, source, trimmed) orelse return;
            try out.ensureUnusedCapacity(out_alloc, 12);
            for (bw_ids) |wid| out.appendAssumeCapacity(.{ .id = wid, .value = b.width, .important = important });
            for (bs_ids) |sid| out.appendAssumeCapacity(.{ .id = sid, .value = b.style, .important = important });
            for (bc_ids) |cid| out.appendAssumeCapacity(.{ .id = cid, .value = b.color, .important = important });
        },
        .flex => {
            const f = try parseFlexShorthand(allocator, source, trimmed) orelse return;
            try out.ensureUnusedCapacity(out_alloc, 3);
            out.appendAssumeCapacity(.{ .id = .flex_grow, .value = f.grow, .important = important });
            out.appendAssumeCapacity(.{ .id = .flex_shrink, .value = f.shrink, .important = important });
            out.appendAssumeCapacity(.{ .id = .flex_basis, .value = f.basis, .important = important });
        },
        else => {
            if (!try extra.parseShorthandInto(allocator, source, id, trimmed, important, out, out_alloc)) {
                const v = try parseLonghand(allocator, source, id, trimmed) orelse return;
                try out.append(out_alloc, .{ .id = id, .value = v, .important = important });
            }
        },
    }

    if (clone_cvs) {
        var prev_src: ?[]const ComponentValue = null;
        var prev_cloned: []const ComponentValue = &.{};
        for (out.items[start_len..]) |*d| {
            if (d.value == .raw) {
                const raw = d.value.raw;
                if (prev_src) |ps| {
                    if (ps.ptr == raw.ptr and ps.len == raw.len) {
                        d.value = .{ .raw = prev_cloned };
                        continue;
                    }
                }
                const cloned = try parser.cloneComponentValues(allocator, raw);
                prev_src = raw;
                prev_cloned = cloned;
                d.value = .{ .raw = cloned };
            }
        }
    }
}

const longhand_mask: [std.meta.tags(PropertyId).len]u8 = blk: {
    @setEvalBranchQuota(4000);
    var m: [std.meta.tags(PropertyId).len]u8 = @splat(0);
    for (std.meta.tags(PropertyId)) |id| {
        if (longhandsOf(id).len == 0 and id != .custom) m[@intFromEnum(id)] = 1;
    }
    break :blk m;
};

pub fn isLonghand(id: PropertyId) bool {
    return longhand_mask[@intFromEnum(id)] != 0;
}

fn longhandsOf(id: PropertyId) []const PropertyId {
    return switch (id) {
        .margin => &margin_ids,
        .padding => &padding_ids,
        .inset => &inset_ids,
        .border_width => &bw_ids,
        .border_style => &bs_ids,
        .border_color => &bc_ids,
        .border_radius => &br_ids,
        .overflow => &.{ .overflow_x, .overflow_y },
        .gap => &.{ .row_gap, .column_gap },
        .flex => &.{ .flex_grow, .flex_shrink, .flex_basis },
        .border => &.{
            .border_top_width,  .border_right_width,  .border_bottom_width,  .border_left_width,
            .border_top_style,  .border_right_style,  .border_bottom_style,  .border_left_style,
            .border_top_color,  .border_right_color,  .border_bottom_color,  .border_left_color,
        },
        .margin_inline => &.{ .margin_inline_start, .margin_inline_end },
        .margin_block => &.{ .margin_block_start, .margin_block_end },
        .padding_inline => &.{ .padding_inline_start, .padding_inline_end },
        .padding_block => &.{ .padding_block_start, .padding_block_end },
        .inset_inline => &.{ .inset_inline_start, .inset_inline_end },
        .inset_block => &.{ .inset_block_start, .inset_block_end },
        .grid_column => &.{ .grid_column_start, .grid_column_end },
        .grid_row => &.{ .grid_row_start, .grid_row_end },
        .grid_area => &.{ .grid_row_start, .grid_column_start, .grid_row_end, .grid_column_end },
        .place_items => &.{ .align_items, .justify_items },
        .place_content => &.{ .align_content, .justify_content },
        .place_self => &.{ .align_self, .justify_self },
        .background => &.{ .background_image, .background_position, .background_size, .background_repeat, .background_color },
        .transition => &.{ .transition_property, .transition_duration, .transition_timing_function, .transition_delay },
        .animation => &.{ .animation_name, .animation_duration, .animation_timing_function, .animation_delay, .animation_iteration_count, .animation_direction, .animation_fill_mode, .animation_play_state },
        .font => &.{ .font_style, .font_weight, .font_size, .line_height, .font_family },
        .container => &.{ .container_name, .container_type },
        else => &.{},
    };
}

pub fn parseDeclarationList(allocator: Allocator, source: []const u8, decls: []const Declaration) ParseError![]TypedDeclaration {
    var out: std.ArrayList(TypedDeclaration) = .empty;
    try out.ensureTotalCapacity(allocator, decls.len);
    for (decls) |d| {
        try parseNamedDeclarationInto(allocator, source, d.name_token.lexeme(source), d.value, d.important, null, false, &out, allocator);
    }
    return out.toOwnedSlice(allocator);
}

pub fn serializeValue(source: []const u8, value: PropertyValue, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    switch (value) {
        .css_wide => |kw| try writer.writeAll(kw.name()),
        .unparsed_var, .raw, .custom => |cvs| try serializeCvs(source, cvs, writer),
        .keyword => |k| try writer.writeAll(k),
        .auto => try writer.writeAll("auto"),
        .none => try writer.writeAll("none"),
        .normal => try writer.writeAll("normal"),
        .length_percentage => |lp| switch (lp) {
            .length => |l| try writer.print("{d}{s}", .{ l.value, l.unit.name() }),
            .percentage => |p| try writer.print("{d}%", .{p}),
        },
        .color => |c| try serializeColor(c, writer),
        .number => |n| try writer.print("{d}", .{n}),
        .integer => |n| try writer.print("{d}", .{n}),
        .calc => |e| try serializeCalc(e.*, writer),
        .font_family => |names| {
            for (names, 0..) |n, i| {
                if (i != 0) try writer.writeAll(", ");
                try writer.writeAll(n);
            }
        },
        .time => |t| try writer.print("{d}{s}", .{ t.value, t.unit.name() }),
    }
}

fn serializeColor(c: ColorValue, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    switch (c) {
        .current_color => try writer.writeAll("currentcolor"),
        .boxed => |p| try p.serialize(writer),
        .srgb => |rgba| {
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
        },
    }
}

fn serializeCalc(e: MathExpr, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try e.serialize(writer);
}

pub fn serializeCvs(source: []const u8, cvs: []const ComponentValue, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    for (cvs) |cv| {
        try writeCv(source, cv, writer);
    }
}

fn writeCv(source: []const u8, cv: ComponentValue, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    switch (cv) {
        .token => |t| try writer.writeAll(t.lexeme(source)),
        .function => |f| {
            try writer.writeAll(f.name_token.lexeme(source));
            try serializeCvs(source, f.value, writer);
            try writer.writeByte(')');
        },
        .simple_block => |b| {
            try writer.writeAll(b.associated.lexeme(source));
            try serializeCvs(source, b.value, writer);
            const close: u8 = switch (b.associated.kind) {
                .left_curly => '}',
                .left_square => ']',
                else => ')',
            };
            try writer.writeByte(close);
        },
    }
}

fn declsOf(allocator: Allocator, css: []const u8) !struct { sheet: parser.Stylesheet, typed: []TypedDeclaration } {
    var sheet = try parser.parseStylesheet(allocator, css);
    errdefer sheet.deinit();
    const typed = try parseDeclarationList(sheet.arena.allocator(), sheet.source, sheet.rules[0].qualified.declarations);
    return .{ .sheet = sheet, .typed = typed };
}

test "typed properties and invalid discard" {
    const gpa = std.testing.allocator;
    var r = try declsOf(gpa, "a { display: flex; color: red; width: 10px; }");
    defer r.sheet.deinit();
    try std.testing.expectEqual(@as(usize, 3), r.typed.len);
    try std.testing.expectEqual(PropertyId.display, r.typed[0].id);
    try std.testing.expectEqualStrings("flex", r.typed[0].value.keyword);
    try std.testing.expect(r.typed[1].value == .color);
    try std.testing.expectEqual(@as(f64, 10), r.typed[2].value.length_percentage.length.value);

    var bad = try declsOf(gpa, "a { color: not-a-color; display: 12px; width: red; }");
    defer bad.sheet.deinit();
    try std.testing.expectEqual(@as(usize, 0), bad.typed.len);
}

test "shorthand expansion 1-4 values and important" {
    const gpa = std.testing.allocator;
    var r = try declsOf(gpa, "a { margin: 1px 2px 3px 4px !important; padding: 5px; inset: 1px 2px; gap: 8px 16px; overflow: hidden auto; }");
    defer r.sheet.deinit();
    try std.testing.expectEqual(PropertyId.margin_top, r.typed[0].id);
    try std.testing.expect(r.typed[0].important);
    try std.testing.expectEqual(@as(f64, 1), r.typed[0].value.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 2), r.typed[1].value.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 3), r.typed[2].value.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 4), r.typed[3].value.length_percentage.length.value);
    try std.testing.expectEqual(PropertyId.padding_top, r.typed[4].id);
    try std.testing.expectEqual(@as(f64, 5), r.typed[4].value.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 5), r.typed[5].value.length_percentage.length.value);
    try std.testing.expectEqual(PropertyId.top, r.typed[8].id);
    try std.testing.expectEqual(PropertyId.right, r.typed[9].id);
    try std.testing.expectEqual(@as(f64, 1), r.typed[8].value.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 2), r.typed[9].value.length_percentage.length.value);
    try std.testing.expectEqual(PropertyId.row_gap, r.typed[12].id);
    try std.testing.expectEqual(PropertyId.column_gap, r.typed[13].id);
    try std.testing.expectEqualStrings("hidden", r.typed[14].value.keyword);
    try std.testing.expectEqualStrings("auto", r.typed[15].value.keyword);
}

test "flex and border shorthands" {
    const gpa = std.testing.allocator;
    var r = try declsOf(gpa, "a { flex: 1; border: 1px solid red; }");
    defer r.sheet.deinit();
    try std.testing.expectEqual(PropertyId.flex_grow, r.typed[0].id);
    try std.testing.expectEqual(@as(f64, 1), r.typed[0].value.number);
    try std.testing.expectEqual(PropertyId.flex_shrink, r.typed[1].id);
    try std.testing.expectEqual(PropertyId.flex_basis, r.typed[2].id);
    try std.testing.expectEqual(PropertyId.border_top_width, r.typed[3].id);
    try std.testing.expectEqual(PropertyId.border_top_style, r.typed[7].id);
    try std.testing.expectEqual(PropertyId.border_top_color, r.typed[11].id);
}

test "var and custom properties preserved" {
    const gpa = std.testing.allocator;
    var r = try declsOf(gpa, "a { color: var(--x, red); --x: 1px; margin: var(--m); }");
    defer r.sheet.deinit();
    try std.testing.expectEqual(@as(usize, 3), r.typed.len);
    try std.testing.expect(r.typed[0].value == .unparsed_var);
    try std.testing.expectEqual(PropertyId.custom, r.typed[1].id);
    try std.testing.expectEqualStrings("--x", r.typed[1].custom_name.?);
    try std.testing.expectEqual(PropertyId.margin, r.typed[2].id);
    try std.testing.expect(r.typed[2].value == .unparsed_var);
}

test "property metadata inherited" {
    try std.testing.expect(meta(.color).inherited);
    try std.testing.expect(meta(.font_size).inherited);
    try std.testing.expect(!meta(.margin_top).inherited);
    try std.testing.expect(!meta(.display).inherited);
    try std.testing.expectEqualStrings("inline", meta(.display).initial_value);
}

test "logical shorthands expand 1-2 values" {
    const gpa = std.testing.allocator;
    var r = try declsOf(gpa, "a { margin-inline: 1px 2px !important; padding-block: 4px; inset-inline: auto 3px; }");
    defer r.sheet.deinit();
    try std.testing.expectEqual(PropertyId.margin_inline_start, r.typed[0].id);
    try std.testing.expect(r.typed[0].important);
    try std.testing.expectEqual(@as(f64, 1), r.typed[0].value.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 2), r.typed[1].value.length_percentage.length.value);
    try std.testing.expectEqual(PropertyId.padding_block_start, r.typed[2].id);
    try std.testing.expectEqual(@as(f64, 4), r.typed[2].value.length_percentage.length.value);
    try std.testing.expectEqual(@as(f64, 4), r.typed[3].value.length_percentage.length.value);
    try std.testing.expect(r.typed[4].value == .auto);
    try std.testing.expectEqual(PropertyId.inset_inline_end, r.typed[5].id);
}

test "place-items and grid-area shorthands" {
    const gpa = std.testing.allocator;
    var r = try declsOf(gpa, "a { place-items: center start; grid-area: 1 / 2 / 3 / 4; }");
    defer r.sheet.deinit();
    try std.testing.expectEqual(PropertyId.align_items, r.typed[0].id);
    try std.testing.expectEqualStrings("center", r.typed[0].value.keyword);
    try std.testing.expectEqual(PropertyId.justify_items, r.typed[1].id);
    try std.testing.expectEqualStrings("start", r.typed[1].value.keyword);
    try std.testing.expectEqual(PropertyId.grid_row_start, r.typed[2].id);
    try std.testing.expectEqual(@as(i32, 1), r.typed[2].value.integer);
    try std.testing.expectEqual(@as(i32, 2), r.typed[3].value.integer);
    try std.testing.expectEqual(@as(i32, 3), r.typed[4].value.integer);
    try std.testing.expectEqual(@as(i32, 4), r.typed[5].value.integer);
}

test "background gradients box-shadow transform" {
    const gpa = std.testing.allocator;
    var r = try declsOf(gpa, "a { background: linear-gradient(red, blue), url(a.png); box-shadow: inset 1px 2px 3px red; transform: translate(10px, 20px) rotate(45deg); }");
    defer r.sheet.deinit();
    try std.testing.expectEqual(PropertyId.background_image, r.typed[0].id);
    try std.testing.expect(r.typed[0].value == .raw);
    try std.testing.expectEqual(PropertyId.background_color, r.typed[4].id);
    try std.testing.expectEqual(PropertyId.box_shadow, r.typed[5].id);
    try std.testing.expect(r.typed[5].value == .raw);
    try std.testing.expectEqual(PropertyId.transform, r.typed[6].id);
    try std.testing.expect(r.typed[6].value == .raw);
}

test "transition cubic-bezier animation and font shorthands" {
    const gpa = std.testing.allocator;
    var r = try declsOf(gpa, "a { transition: color 0.2s cubic-bezier(0.4, 0, 0.2, 1); animation: fade 1s ease-in 0s 2 alternate; font: italic bold 16px/1.5 Arial, sans-serif; }");
    defer r.sheet.deinit();
    try std.testing.expectEqual(PropertyId.transition_property, r.typed[0].id);
    try std.testing.expectEqualStrings("color", r.typed[0].value.keyword);
    try std.testing.expectEqual(PropertyId.transition_duration, r.typed[1].id);
    try std.testing.expectEqual(@as(f64, 0.2), r.typed[1].value.time.value);
    try std.testing.expectEqual(PropertyId.transition_timing_function, r.typed[2].id);
    try std.testing.expect(r.typed[2].value == .raw);
    try std.testing.expectEqual(PropertyId.animation_name, r.typed[4].id);
    try std.testing.expectEqualStrings("fade", r.typed[4].value.keyword);
    try std.testing.expectEqual(PropertyId.animation_iteration_count, r.typed[8].id);
    try std.testing.expectEqual(@as(f64, 2), r.typed[8].value.number);
    try std.testing.expectEqual(PropertyId.animation_direction, r.typed[9].id);
    try std.testing.expectEqual(PropertyId.font_style, r.typed[12].id);
    try std.testing.expectEqualStrings("italic", r.typed[12].value.keyword);
    try std.testing.expectEqual(PropertyId.font_size, r.typed[14].id);
    try std.testing.expectEqual(@as(f64, 16), r.typed[14].value.length_percentage.length.value);
    try std.testing.expectEqual(PropertyId.line_height, r.typed[15].id);
    try std.testing.expectEqual(@as(f64, 1.5), r.typed[15].value.number);
    try std.testing.expectEqual(PropertyId.font_family, r.typed[16].id);
}

test "new properties reject invalid values" {
    const gpa = std.testing.allocator;
    var r = try declsOf(gpa, "a { cursor: 12px; transform: foo(); transition: color cubic-bezier(2, 0, 0, 1); box-shadow: red; letter-spacing: left; }");
    defer r.sheet.deinit();
    try std.testing.expectEqual(@as(usize, 0), r.typed.len);
}

test "PropertyValue is compact" {
    try std.testing.expect(@sizeOf(PropertyValue) <= 32);
    try std.testing.expect(@sizeOf(ColorValue) <= 24);
}

test "logical and motion metadata" {
    try std.testing.expect(meta(.cursor).inherited);
    try std.testing.expect(meta(.letter_spacing).inherited);
    try std.testing.expect(meta(.pointer_events).inherited);
    try std.testing.expect(!meta(.transform).inherited);
    try std.testing.expect(!meta(.box_shadow).inherited);
    try std.testing.expect(!meta(.background_image).inherited);
    try std.testing.expectEqualStrings("none", meta(.transform).initial_value);
    try std.testing.expectEqualStrings("auto", meta(.cursor).initial_value);
    try std.testing.expect(!meta(.container_type).inherited);
    try std.testing.expect(!meta(.container_name).inherited);
    try std.testing.expectEqualStrings("normal", meta(.container_type).initial_value);
    try std.testing.expectEqualStrings("none", meta(.container_name).initial_value);
}

test "container-type, container-name, and container shorthand" {
    const gpa = std.testing.allocator;
    var ok = try declsOf(gpa,
        \\a {
        \\  container-type: inline-size;
        \\  container-name: card sidebar;
        \\  container: hero / size !important;
        \\  container: only-name;
        \\}
    );
    defer ok.sheet.deinit();
    try std.testing.expectEqual(@as(usize, 6), ok.typed.len);
    try std.testing.expectEqual(PropertyId.container_type, ok.typed[0].id);
    try std.testing.expectEqualStrings("inline-size", ok.typed[0].value.keyword);
    try std.testing.expectEqual(PropertyId.container_name, ok.typed[1].id);
    try std.testing.expectEqualStrings("card sidebar", ok.typed[1].value.keyword);
    try std.testing.expectEqual(PropertyId.container_name, ok.typed[2].id);
    try std.testing.expectEqualStrings("hero", ok.typed[2].value.keyword);
    try std.testing.expect(ok.typed[2].important);
    try std.testing.expectEqual(PropertyId.container_type, ok.typed[3].id);
    try std.testing.expectEqualStrings("size", ok.typed[3].value.keyword);
    try std.testing.expect(ok.typed[3].important);
    try std.testing.expectEqual(PropertyId.container_name, ok.typed[4].id);
    try std.testing.expectEqualStrings("only-name", ok.typed[4].value.keyword);
    try std.testing.expectEqual(PropertyId.container_type, ok.typed[5].id);
    try std.testing.expect(ok.typed[5].value == .normal);

    // Reserved names and invalid types must be rejected
    var bad = try declsOf(gpa,
        \\a {
        \\  container-name: and;
        \\  container-name: not;
        \\  container-name: or;
        \\  container-name: card none;
        \\  container-name: card or sidebar;
        \\  container-type: block;
        \\  container: and / inline-size;
        \\  container: card / invalid;
        \\  container: a / size / extra;
        \\}
    );
    defer bad.sheet.deinit();
    try std.testing.expectEqual(@as(usize, 0), bad.typed.len);

    // var() and CSS-wide preserved
    var special = try declsOf(gpa, "a { container: var(--c); container: initial; }");
    defer special.sheet.deinit();
    try std.testing.expectEqual(@as(usize, 3), special.typed.len);
    try std.testing.expect(special.typed[0].value == .unparsed_var);
    try std.testing.expectEqual(PropertyId.container_name, special.typed[1].id);
    try std.testing.expectEqual(CssWideKeyword.initial, special.typed[1].value.css_wide);
    try std.testing.expectEqual(PropertyId.container_type, special.typed[2].id);
    try std.testing.expectEqual(CssWideKeyword.initial, special.typed[2].value.css_wide);
}

test "color-scheme property parsing metadata and PropertyValue size" {
    const gpa = std.testing.allocator;
    try std.testing.expectEqual(@as(usize, 32), @sizeOf(PropertyValue));
    try std.testing.expect(meta(.color_scheme).inherited);
    try std.testing.expectEqualStrings("normal", meta(.color_scheme).initial_value);

    var ok = try declsOf(gpa,
        \\a {
        \\  color-scheme: normal;
        \\  color-scheme: light dark;
        \\  color-scheme: only dark;
        \\  color-scheme: light only;
        \\  color-scheme: dark custom-theme;
        \\}
    );
    defer ok.sheet.deinit();
    try std.testing.expectEqual(@as(usize, 5), ok.typed.len);
    try std.testing.expect(ok.typed[0].value == .normal);
    try std.testing.expectEqualStrings("light dark", ok.typed[1].value.keyword);
    try std.testing.expectEqualStrings("only dark", ok.typed[2].value.keyword);
    try std.testing.expectEqualStrings("light only", ok.typed[3].value.keyword);
    try std.testing.expectEqualStrings("dark custom-theme", ok.typed[4].value.keyword);

    var bad = try declsOf(gpa,
        \\a {
        \\  color-scheme: only;
        \\  color-scheme: normal light;
        \\  color-scheme: light only dark;
        \\  color-scheme: only light only;
        \\  color-scheme: 10px;
        \\}
    );
    defer bad.sheet.deinit();
    try std.testing.expectEqual(@as(usize, 0), bad.typed.len);
}
