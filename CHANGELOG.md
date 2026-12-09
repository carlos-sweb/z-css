# Changelog

All notable changes to `z-css` are documented in this file.
This project adheres to [Semantic Versioning](https://semver.org/).

## [1.0.1] - 2026-12-09

Patch release focused on OSS hygiene, English-only documentation, CI cleanup, and clean `zig fetch` packaging. 100% backwards-compatible with C ABI 1.0.

### Added
- **MIT License & OSS Governance:** added `LICENSE`, `SECURITY.md` (vulnerability reporting + `src/limits.zig` safety bounds), `CONTRIBUTING.md` (engineering invariants and pre-PR checklist), and `ROADMAP.md`, all included in `build.zig.zon`.
- **README Badges & Metadata:** added CI, release, Zig 0.17.0, and MIT badges to `README.md` plus GitHub repository topics.

### Changed
- **100% English Repository:** translated `AGENTS.md` (with mandatory English-only rule), `README.md`, `CHANGELOG.md`, `SPEC.md`, and remaining source docstrings to technical English.
- **CI Node 24 Compatibility:** upgraded `.github/workflows/ci.yml` to `actions/checkout@v7` and direct Zig `0.17.0` tarball download (0 Node.js 20 deprecation warnings).
- **Fixture Deduplication:** wired `fixtures/realworld.css` and `fixtures/modern_2026.css` directly into `src/wpt_test.zig` via `build.zig` anonymous imports and removed duplicate copies from `src/`.

## [1.0.0] - 2026-12-08

Release `1.0.0` with a **frozen C ABI 1.0** and full support for the modern CSS Snapshot 2026 feature set (`@property`, `@container`, `@scope`, `@starting-style`, CSS Color 5, and CSS Values 4/5).

### Added
- **`@property` — CSS Properties and Values API Level 1 (`src/property_syntax.zig`, `src/at_rules.zig`, `src/cssom.zig`, `src/cascade.zig`):** typed custom property registration (`syntax`, `inherits`, computationally independent `initial-value`), type validation and IACVT fallback, computed-value inheritance (`em` → `px`, `currentcolor` → sRGB), and a zero-overhead fast path when no `@property` rules exist.
- **`@container` & Container Queries — CSS Containment Level 3 (`src/properties.zig`, `src/props_parse.zig`, `src/at_rules.zig`, `src/cascade.zig`):** `container-type`, `container-name`, and `container` shorthand; size queries (classic, range, and boolean), `style()` queries with Kleene 3-valued logic, layout-decoupled `ContainerAncestor` interface, and `cqw`/`cqh`/`cqi`/`cqb`/`cqmin`/`cqmax` unit resolution.
- **`@scope` & `@starting-style` — CSS Cascade 6 / Transitions 2 (`src/selector.zig`, `src/matcher.zig`, `src/at_rules.zig`, `src/cssom.zig`, `src/cascade.zig`):** donut scope (`@scope (<start>) to (<end>)`), `:scope` pseudo-class, relative selectors in `<scope-end>`, zero prelude specificity, proximity tie-breaking in cascade, implicit scope root, and top-level/nested `@starting-style`.
- **CSS Values 4/5 (`src/calc.zig`, `src/values.zig`):** `pi`, `e`, `infinity`, `-infinity`, `NaN` constants; `round()` (4 strategies), `mod()`, `rem()`, `abs()`, `sign()`, `sin()`/`cos()`/`tan()`, `asin()`/`acos()`/`atan()`/`atan2()`, `pow()`, `sqrt()`, `hypot()`, `log()`, and `exp()` with dimension checking, safe IEEE 754 arithmetic, and roundtrip serialization.
- **CSS Color 5 (`src/color.zig`, `src/properties.zig`, `src/props_parse.zig`, `src/cascade.zig`):** **Relative Color Syntax** (`from <color>`) across `rgb`/`hsl`/`hwb`/`lab`/`lch`/`oklab`/`oklch` with `calc()` over channel keywords and deferred `from currentcolor` resolution; `color-scheme` + `light-dark()` with `MediaEnv.prefers_color_scheme`; full `color-mix()` across all 8 color spaces with Bradford D65↔D50 adaptation, polar hue interpolation (`shorter`/`longer`/`increasing`/`decreasing hue`), premultiplied alpha, and `p1 + p2 < 100%` alpha multiplier. Total registry: **157 `PropertyId`s** while preserving `@sizeOf(PropertyValue) == 32`.
- **Frozen C ABI 1.0 (`include/z_css.h`, `src/c_api.zig`, `src/c_check.c`):** `ZCSS_VERSION_MAJOR`/`MINOR`/`PATCH` macros, `zcss_version()`, `zcss_container_ancestor`, extensible `zcss_compute_opts` (`struct_size`), and `zcss_cascade_index_compute_ex()` (100% backwards-compatible with `0.1.0`).
- **Modern Hardening & WPT (`src/fuzz_test.zig`, `src/wpt_test.zig`, `fixtures/modern_2026.css`):** pathological stress tests for `@property`, `@container` × 200, `@scope` × 200, recursive relative/`color-mix()`/`light-dark()` × 200, and `round()`/`hypot()`/`atan2()` × 500; integrated WPT 2026 test with roundtrip serialization and `CascadeIndex` vs. `computeUnindexed` parity (147 module tests + 6 C ABI tests + `zcss-c-check` `-Werror`, 0 leaks).

### Performance (`v1.0.0`, ReleaseFast, Intel Core i3-10100F)
- CSSOM 500 KB: **88.0 MB/s** (`5.82 ms` vs. `9.15 ms` in `lexbor` v2.6.0, ratio **0.64**, ~1.57× faster).
- CSSOM `realworld.css`: **94.8 MB/s** (`0.03 ms` vs. `0.04 ms` in `lexbor` v2.6.0, ratio **0.69**).
- Standalone selectors: **596.6 ns/sel** (`1.68 M/s`, ratio **0.66** vs. `lexbor`).
- `cascade + computed` with `CascadeIndex`: **3.1 µs/element** (`327,287 el/s`).

## [0.1.0] - 2026-12-08

First public release of `z-css`, a pure Zig 0.17.0 CSS engine aligned with CSS Snapshot 2026.

### Added
- **Syntax 3 (`src/tokenizer.zig`, `src/parser.zig`):** §3.3 input preprocessing with SIMD zero-copy fast path for clean ASCII, labeled-`switch` state-machine tokenizer (25 token kinds, §4.3.7–§4.3.8 hex/EOF escapes), and §5 parser for component values, rules, and declarations with full error recovery (never aborts on malformed CSS).
- **Selectors 3/4 & Matching (`src/selector.zig`, `src/matcher.zig`):** full AST, `(a, b, c)` specificity, forgiving/unforgiving lists, `An+B` (`of S`), `:is()`, `:where()`, `:not()`, `:has()`, combinators (` `, `>`, `+`, `~`), namespaces, attributes (`i`/`s`), `&` nesting, Tailwind-style escape decoding (`unescapeIdent`), and a DOM-agnostic right-to-left zero-alloc matcher via `DomVTable`.
- **Values, Math & Color 4/5 (`src/values.zig`, `src/calc.zig`, `src/color.zig`):** absolute, font, viewport (`sv*`/`lv*`/`dv*`), and container units; `calc()`/`min()`/`max()`/`clamp()` simplification; 148 named colors + `transparent`/`currentcolor`, 3/4/6/8-digit hex, `rgb()`, `hsl()`, `hwb()`, `lab()`, `lch()`, `oklab()`, `oklch()`, and `color-mix()`.
- **At-Rules (`src/at_rules.zig`):** `@media` (range syntax and `MediaEnv` evaluation), `@supports` (`SupportsChecker`), `@layer` (statements, anonymous and hierarchical blocks), `@keyframes`, `@font-face`, `@import`, and `@namespace`.
- **Properties & CSSOM (`src/properties.zig`, `src/props_parse.zig`, `src/cssom.zig`):** 153 `PropertyId`s (125 longhands, 27 shorthands, and `custom`), compact 32 B `PropertyValue`, single-pass streaming CSSOM parser with `BumpScratch`, and roundtrip serialization (including `@keyframes` and `@font-face`).
- **Cascade 5 & Computed Styles (`src/cascade.zig`):** cascade by origin, `!important`, `@layer` (normal vs. important and sub-layers), inline, specificity, and source order; inheritance, CSS-wide keywords, `var()` with fallback and cycle/IACVT handling, `em`/`rem`/`vw`/`vh`/`currentcolor` resolution, and `CascadeIndex` bucketed by id/class/tag/universal.
- **C ABI & Packaging (`src/c_api.zig`, `include/z_css.h`, `build.zig`, `build.zig.zon`):** `libzcss.a`, `libzcss.so`, `z_css.h`, `zcss.pc` (`Libs.private: -lm`), `z-css` CLI, and examples in `examples/basic.zig` and `examples/basic.c`.
- **Hardening, WPT & Benchmarks (`src/limits.zig`, `src/fuzz_test.zig`, `src/wpt_test.zig`, `src/bench.zig`, `bench/vs_lexbor/`):** depth/DOM-walk caps against hostile inputs, deterministic fuzzing, WPT suite + `fixtures/realworld.css` with 0 memory leaks (`std.testing.allocator`), and isolated benchmark harness vs. `lexbor` v2.6.0.

### Performance (ReleaseFast, Intel Core i3-10100F)
- CSSOM 500 KB: **94.1 MB/s** (`5.44 ms` vs. `9.08 ms` in `lexbor` v2.6.0, ~1.67× faster).
- CSSOM `realworld.css`: **99.9 MB/s** (`0.03 ms` vs. `0.04 ms` in `lexbor` v2.6.0).
- Standalone selectors: **457.5 ns/sel** (`2.19 M/s`, ~2.10× over `lexbor`).
- `cascade + computed` with `CascadeIndex`: **2.9 µs/element** (`~346k el/s`).
