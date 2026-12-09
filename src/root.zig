//! z-css — CSS parser (Zig 0.17). Fase 1 Syntax 3 + Fase 2A Selectors.
const std = @import("std");

pub const tokenizer = @import("tokenizer.zig");
pub const parser = @import("parser.zig");
pub const selector = @import("selector.zig");
pub const matcher = @import("matcher.zig");
pub const values = @import("values.zig");
pub const calc = @import("calc.zig");
pub const color = @import("color.zig");
pub const at_rules = @import("at_rules.zig");
pub const property_syntax = @import("property_syntax.zig");
pub const properties = @import("properties.zig");
pub const cssom = @import("cssom.zig");
pub const cascade = @import("cascade.zig");
pub const limits = @import("limits.zig");
pub const fuzz_test = @import("fuzz_test.zig");
pub const wpt_test = @import("wpt_test.zig");

pub const Kind = tokenizer.Kind;
pub const Token = tokenizer.Token;
pub const Tokenizer = tokenizer.Tokenizer;
pub const HashType = tokenizer.HashType;
pub const NumericType = tokenizer.NumericType;

pub const Stylesheet = parser.Stylesheet;
pub const Rule = parser.Rule;
pub const QualifiedRule = parser.QualifiedRule;
pub const AtRule = parser.AtRule;
pub const Declaration = parser.Declaration;
pub const ComponentValue = parser.ComponentValue;
pub const Function = parser.Function;
pub const SimpleBlock = parser.SimpleBlock;
pub const ParseError = parser.ParseError;

pub const preprocess = tokenizer.preprocess;
pub const tokenize = tokenizer.tokenizeAll;
pub const parseStylesheet = parser.parseStylesheet;
pub const parseDeclarationList = parser.parseDeclarationList;
pub const parseComponentValueList = parser.parseComponentValueList;
pub const rulePreludeSlice = parser.rulePreludeSlice;

pub const Specificity = selector.Specificity;
pub const SelectorList = selector.SelectorList;
pub const ComplexSelector = selector.ComplexSelector;
pub const CompoundSelector = selector.CompoundSelector;
pub const SimpleSelector = selector.SimpleSelector;
pub const Combinator = selector.Combinator;
pub const parseSelectorList = selector.parseSelectorList;
pub const parseSelectorListFromValues = selector.parseSelectorListFromValues;

pub const DomVTable = matcher.DomVTable;
pub const DomStr = matcher.Str;
pub const matches = matcher.matches;

pub const Length = values.Length;
pub const LengthUnit = values.LengthUnit;
pub const Angle = values.Angle;
pub const Time = values.Time;
pub const Frequency = values.Frequency;
pub const Resolution = values.Resolution;
pub const LengthPercentage = values.LengthPercentage;
pub const Ratio = values.Ratio;
pub const Url = values.Url;
pub const CustomIdent = values.CustomIdent;
pub const CssWideKeyword = values.CssWideKeyword;
pub const MathExpr = calc.MathExpr;
pub const RoundStrategy = calc.RoundStrategy;
pub const Color = color.Color;
pub const Rgba = color.Rgba;
pub const HueInterpolation = color.HueInterpolation;
pub const ColorResolveCtx = color.ResolveCtx;

pub const InterpretedAtRule = at_rules.Interpreted;
pub const MediaQueryList = at_rules.MediaQueryList;
pub const MediaEnv = at_rules.MediaEnv;
pub const SupportsChecker = at_rules.SupportsChecker;
pub const PropertyRule = at_rules.PropertyRule;
pub const PropertySyntax = property_syntax.Syntax;
pub const ContainerRule = at_rules.ContainerRule;
pub const ContainerCondition = at_rules.ContainerCondition;
pub const ScopeRule = at_rules.ScopeRule;
pub const StartingStyleRule = at_rules.StartingStyleRule;
pub const Kleene = at_rules.Kleene;
pub const interpretAtRule = at_rules.interpret;

pub const PropertyId = properties.PropertyId;
pub const PropertyValue = properties.PropertyValue;
pub const TypedDeclaration = properties.TypedDeclaration;
pub const CssomStyleSheet = cssom.StyleSheet;
pub const parseCssom = cssom.parse;

pub const Origin = cascade.Origin;
pub const ComputedStyle = cascade.ComputedStyle;
pub const ComputeInput = cascade.ComputeInput;
pub const SheetRef = cascade.SheetRef;
pub const ContainerType = cascade.ContainerType;
pub const ContainerAncestor = cascade.ContainerAncestor;
pub const CascadeIndex = cascade.CascadeIndex;
pub const computeStyle = cascade.compute;

pub const version = "1.0.0";

test {
    std.testing.refAllDecls(@This());
    _ = tokenizer;
    _ = parser;
    _ = selector;
    _ = matcher;
    _ = values;
    _ = calc;
    _ = color;
    _ = at_rules;
    _ = property_syntax;
    _ = properties;
    _ = cssom;
    _ = cascade;
    _ = limits;
    _ = fuzz_test;
    _ = wpt_test;
}
