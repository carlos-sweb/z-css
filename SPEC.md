# Support Inventory — CSS Specification Scope

There is no single "CSS3" specification. Since CSS 2.1, CSS has been developed modularly. The current official baseline for implementers is **CSS Snapshot 2026** (W3C Group Note, 22 June 2026): <https://www.w3.org/TR/css-2026/>.

Living module catalog: <https://www.w3.org/Style/CSS/current-work>.

This document lists the full CSS surface targeted by `z-css` across the phases defined in `AGENTS.md`. Layout algorithms (box/flex/grid) are out of scope unless explicitly extended later; the parser and CSSOM still recognize and type-check the **syntax** of those properties.

Phase legend: **S** Syntax · **Sel** Selectors · **V** Values/CSSOM · **C** Cascade · **ABI** C API.

---

## 0. Reference Competitors (Scope Benchmark)

| Library | Role | Covered | Out of scope / gaps |
|---|---|---|---|
| **lexbor** | C99, HTML+CSS | Syntax 3, Selectors 4, declarations, CSSOM; unsupported at-rules kept as `*_custom` | Incomplete layout; `@media`/variables still evolving |
| **libcss** | C, NetSurf | Parser + selection engine, CSS 2.1 + partial CSS3, low memory footprint | Modern specs incomplete (nesting, Color 4/5, cascade layers) |
| **katana** | C, Gumbo-like | Stylesheet → immutable tree, fragment parsing | No CSSOM mutation; incomplete Syntax 3 conformance |

`z-css` targets **full Syntax 3 + Selectors 4 + strongly typed values + Cascade 5/6**, with a stable C ABI, in pure Zig.

---

## 1. Core Parsing (Phase 1) — CSS Syntax Module Level 3

Spec: <https://www.w3.org/TR/css-syntax-3/> (CRD, 1 Oct 2026). Supersedes CSS 2.1 §4.1, §4.2, §4.4, §G.

### 1.1 Input Preprocessing
- [x] Byte decoding → Unicode code points (UTF-8 in the Zig API; replacement handling per §3.3)
- [x] Leading UTF-8 BOM stripping
- [x] Normalize `CR`, `CR LF`, `FF` → `LF`
- [x] `U+0000` → `U+FFFD`
- [x] `@charset` rule recognition

### 1.2 Tokenizer (§4) — Token Kinds
- [x] `<ident-token>`
- [x] `<function-token>`
- [x] `<at-keyword-token>`
- [x] `<hash-token>` (`id` / `unrestricted`)
- [x] `<string-token>` / `<bad-string-token>`
- [x] `<url-token>` / `<bad-url-token>`
- [x] `<delim-token>`
- [x] `<number-token>` (integer / number)
- [x] `<percentage-token>`
- [x] `<dimension-token>`
- [x] `<whitespace-token>`
- [x] `<CDO-token>` `<!--` / `<CDC-token>` `-->`
- [x] `<colon-token>` `:` / `<semicolon-token>` `;` / `<comma-token>` `,`
- [x] `[](){}`
- [x] Implicit EOF
- [x] `/* */` comments (consumed, emit no token; unclosed comment is a parse error consumed until EOF)

### 1.3 Tokenizer Algorithms
- [x] Consume comments
- [x] Consume a token
- [x] Consume a numeric token
- [x] Consume an ident-like token
- [x] Consume a string token
- [x] Consume a url token
- [x] Consume an escaped code point
- [x] Consume an ident sequence
- [x] Consume a number
- [x] Consume the remnants of a bad url
- [x] Check if two code points are a valid escape
- [x] Check if three code points would start an ident sequence
- [x] Check if three code points would start a number

### 1.4 Component Value & Rule Parser (§5)
- [x] Parse a stylesheet
- [x] Parse a list of rules
- [x] Parse a rule
- [x] Parse a declaration
- [x] Parse a list of declarations (style attribute / declaration block)
- [x] Parse a component value
- [x] Parse a list of component values
- [x] Parse a comma-separated list of component values
- [x] Consume a list of rules (top-level flag: ignore CDO/CDC)
- [x] Consume an at-rule
- [x] Consume a qualified rule
- [x] Consume a style block's contents (declarations + nested rules)
- [x] Consume a declaration
- [x] Consume a component value
- [x] Consume a simple block `{}` `[]` `()`
- [x] Consume a function
- [x] Error recovery: never abort; discard only the invalid construct; close blocks/functions/strings at EOF

### 1.5 CSS Style Attributes
Spec: <https://www.w3.org/TR/css-style-attr/>
- [x] Parse embedded declaration lists (`parseDeclarationList`)

---

## 2. Selectors (Phase 2)

### 2.1 Selectors Level 3 (Snapshot Baseline)
- [x] `*`, type, class, id
- [x] Attribute selectors: `[attr]` `[attr=val]` `~=` `|=` `^=` `$=` `*=` (`i`/`s` flags from Level 4)
- [x] Combinators: descendant, `>`, `+`, `~`
- [x] `:root` `:empty` `:first-child` `:last-child` `:only-child` `:first-of-type` `:last-of-type` `:only-of-type`
- [x] `:nth-child()` `:nth-last-child()` `:nth-of-type()` `:nth-last-of-type()`
- [x] `:not()` (single compound in L3, selector list in L4)
- [x] `:link` `:visited` `:hover` `:active` `:focus` `:target` `:enabled` `:disabled` `:checked` `:indeterminate`
- [x] `:lang()`
- [x] `::first-line` `::first-letter` `::before` `::after` `::selection`
- [x] Specificity `(a, b, c)`

### 2.2 Selectors Level 4 (Rough Interop / Snapshot)
- [x] `:is()` `:where()` `:has()`; selector lists in `:not()`
- [x] `:scope` `:defined` `:focus-within` `:focus-visible` `:dir()` `:any-link`
- [x] `:open` `:popover-open` `:modal` `:fullscreen` `:placeholder-shown`
- [x] `:default` `:valid` `:invalid` `:required` `:optional` `:user-valid` `:user-invalid`
- [x] `:nth-child(An+B of S)` / `:nth-last-child(...)`
- [ ] Column combinator `||` (optional, low adoption)
- [x] DOM-agnostic matching via callback vtable

### 2.3 CSS Namespaces Level 3
- [x] `@namespace`
- [x] Namespace-prefixed selectors `|` `ns|` `*|`

### 2.4 CSS Nesting Level 1
- [x] Nested style rules
- [x] `&` nesting selector
- [ ] `@nest` (legacy; Snapshot uses direct nesting)
- [x] Nested `@media` / `@supports` / `@container` / `@scope` / `@starting-style` group rules

### 2.5 CSS Pseudo-Elements Level 4 / Shadow / Highlight
- [x] `::marker` `::placeholder` `::file-selector-button` `::backdrop`
- [x] `::part()` `::slotted()` (CSS Shadow Parts / Scoping)
- [x] `::highlight()` (Custom Highlight API)
- [x] `::view-transition` and View Transitions pseudo-elements

---

## 3. Values, Units, and At-Rules (Phase 3)

### 3.1 CSS Values and Units Level 3 / 4 / 5
- [x] Types: `<ident>` `<custom-ident>` `<string>` `<url>` `<number>` `<integer>` `<percentage>` `<length>` `<angle>` `<time>` `<frequency>` `<resolution>` `<ratio>`
- [x] Absolute units: `px` `cm` `mm` `in` `pt` `pc` `Q`
- [x] Font-relative units: `em` `ex` `ch` `rem` `lh` `rlh` (tracking `rex` `cap` `ic`)
- [x] Viewport units: `vw` `vh` `vmin` `vmax` + L4 `sv*` `lv*` `dv*` `vi` `vb`
- [x] Container units: `cqw` `cqh` `cqi` `cqb` `cqmin` `cqmax`
- [x] `calc()` `min()` `max()` `clamp()`
- [x] L4/L5 math: `abs()` `sign()` `round()` `mod()` `rem()` `sin`/`cos`/`tan`/`asin`/`acos`/`atan`/`atan2` `pow`/`sqrt`/`hypot`/`log`/`exp`
- [x] `url()` `src()` (tracking `attr()` L5)
- [ ] `toggle()` `random()` (L5, tracking)
- [x] Math constants: `e` `pi` `infinity` `-infinity` `NaN`

### 3.2 CSS Custom Properties / Variables Level 1 & Properties and Values API 1
- [x] `--*` custom properties
- [x] `var()` with fallback
- [x] Cycle detection and IACVT/`unset` at computed-value time (Phase 4)
- [x] `@property` typed registration (`syntax`, `inherits`, `initial-value`)

### 3.3 CSS Environment Variables Level 1
- [ ] `env()` and `safe-area-inset-*` (tracking)

### 3.4 CSS Color Level 3 / 4 / 5 (+ Color Adjust)
- [x] Named keywords (148 + `transparent`/`currentcolor`), `#rgb` `#rgba` `#rrggbb` `#rrggbbaa`
- [x] `rgb()` `rgba()` `hsl()` `hsla()` (comma and space-separated; `/` alpha)
- [x] `hwb()` `lab()` `lch()` `oklab()` `oklch()` `color-mix()` (all 8 spaces + polar hue interpolation)
- [x] Relative Color Syntax (`from <color>` with channel keywords and `calc()`)
- [x] `light-dark()` and `color-scheme`
- [x] `opacity`
- [ ] `color()` `contrast-color()` `device-cmyk()` `forced-color-adjust` `print-color-adjust` HDR (`css-color-hdr-1`) — tracking

### 3.5 At-Rules (Prelude + Block per Rule Grammar)

| At-rule | Module | Phase |
|---|---|---|
| `@charset` | Syntax | S |
| `@import` | Cascade | S/C |
| `@namespace` | Namespaces | Sel |
| `@media` | Conditional / MQ | S/C |
| `@supports` | Conditional 3/4/5 | S/C |
| `@layer` | Cascade 5 | C |
| `@scope` | Cascade 6 | C |
| `@container` | Contain 3 | C |
| `@page` / `@margin` | Paged Media 3 | V |
| `@font-face` | Fonts 3/4 | V |
| `@font-feature-values` | Fonts 3/4 | V |
| `@font-palette-values` | Fonts 4 | V |
| `@keyframes` | Animations 1 | V |
| `@counter-style` | Counter Styles 3 | V |
| `@property` | Properties & Values API | V/C |
| `@starting-style` | Transitions 2 | V/C |
| `@view-transition` | View Transitions 2 | V |
| `@position-try` | Anchor Positioning | V |
| `@color-profile` | Color 5 | V |
| `@document` | legacy; parse as unknown at-rule | S |
| unknown at-rules | Syntax: preserve prelude + block | S |

### 3.6 CSS Conditional Rules 3/4/5 + Media Queries 3/4/5
- [x] Nestable `@media`
- [x] MQ3/4 features: `width` `height` `aspect-ratio` `orientation` `resolution` `color` `hover`
- [x] MQ5: `prefers-color-scheme` (tracking `prefers-reduced-motion`, `prefers-contrast`, `forced-colors`, `dynamic-range`, `scripting`, `display-mode`)
- [x] Range syntax `(width >= 600px)`, `(400px <= width <= 1000px)` and `or`/`not`/`and`
- [x] `@supports` property declarations and `selector()`
- [x] `@supports` unknown functions → false (forward-compatible)

### 3.7 Properties by Module (Snapshot 2026 Official + Reliable CR)

The Phase 1 declaration parser accepts any property name and preserves component values. Strongly typed CSSOM (Phase 3+) covers 157 `PropertyId`s across core modules:

**Official (Snapshot §2.1):**
- CSS Box 3: `margin-*` `padding-*` `margin` `padding`
- CSS Color 4: `color` `opacity` + color functions
- CSS Backgrounds 3: `background*` `border*` `border-radius` `box-shadow` `border-image*`
- CSS Images 3: `object-fit` `object-position` `image-orientation` `image-rendering`; `url()` `linear-gradient()` `radial-gradient()` `repeating-*` `image-set()`
- CSS Fonts 3: `font` `font-family` `font-size` `font-weight` `font-style` `font-variant` `font-stretch` `line-height` `@font-face` descriptors
- CSS Writing Modes 3: `direction` `unicode-bidi` `writing-mode` `text-orientation` `text-combine-upright`
- CSS Multi-column 1: `columns` `column-count` `column-width` `column-gap` `column-rule*` `column-span` `column-fill`
- CSS Flexbox 1: `display:flex|inline-flex` `flex*` `flex-direction` `flex-wrap` `justify-content` `align-items` `align-self` `align-content` `order`
- CSS UI 3: `cursor` `outline*` `box-sizing` `text-overflow` `caret-color` `resize`
- CSS Contain 1: `contain`
- CSS Transforms 1: `transform` `transform-origin` `transform-box`
- Compositing 1: `mix-blend-mode` `isolation` `background-blend-mode`
- CSS Easing 1: `linear()` `cubic-bezier()` `steps()` `ease` `ease-in` `ease-out` `ease-in-out` `step-start` `step-end`
- CSS Counter Styles 3: `@counter-style` + descriptors

**Reliable CR (Snapshot §2.2):**
- MQ4 (above)
- CSS Scroll Snap 1: `scroll-snap-type` `scroll-snap-align` `scroll-snap-stop` `scroll-padding*` `scroll-margin*`
- CSS Scrollbars 1: `scrollbar-color` `scrollbar-width`
- CSS Grid 1/2: `display:grid|inline-grid` `grid*` `grid-template*` `grid-auto-*` `gap` `row-gap` `column-gap` `grid-area` `grid-row*` `grid-column*` subgrid
- CSS Cascade 5: `@layer` `layer()`
- CSS Color Adjust 1: `color-scheme` `forced-color-adjust` `print-color-adjust`
- CSS Conditional 4: `@supports selector()`

**Fairly Stable (Snapshot §2.3):**
- CSS Display 3: `display` (`block` `inline` `flow-root` `contents` `none` `list-item` …) `order`
- CSS Writing Modes 4
- CSS Break 3: `break-before/after/inside` `orphans` `widows` `box-decoration-break`
- CSS Align 3: `justify-*` `align-*` `place-*` `gap`
- CSS Shapes 1: `shape-outside` `shape-image-threshold` `shape-margin`
- CSS Text 3: `text-transform` `white-space` `tab-size` `word-break` `line-break` `hyphens` `overflow-wrap` `word-wrap` `text-align` `text-align-all` `text-align-last` `text-justify` `word-spacing` `letter-spacing` `hanging-punctuation`
- CSS Text Decoration 3: `text-decoration*` `text-underline-position` `text-emphasis*` `text-shadow`
- CSS Masking 1: `clip-path` `clip-rule` `mask*` `mask-border*` `clip`
- CSS Speech 1 (aural)
- CSS View Transitions 1: `view-transition-name` pseudo-elements

**Rough Interop (Snapshot §2.4) — parser acceptance:**
- CSS Transitions 1/2 & Animations 1: `transition*` `animation*` `@keyframes` `@starting-style`
- CSS Will Change 1: `will-change`
- Filter Effects 1: `filter` `flood-*` `color-interpolation-filters` `lighting-color`
- CSS Font Loading 3 (runtime API, not stylesheet syntax)
- CSS Sizing 3: `width` `height` `min/max-*` `box-sizing` `aspect-ratio` `min-content` `max-content` `fit-content`
- CSS Transforms 2: 3D `perspective` `translate` `rotate` `scale` `transform-style` `backface-visibility`
- CSS Lists 3: `list-style*` `counter-reset` `counter-increment` `counter-set` `::marker`
- CSS Logical 1: `margin/padding/border/inset-block/inline-*` `block-size` `inline-size`
- CSS Position 3: `position` `top` `right` `bottom` `left` `inset*` `z-index` `sticky`
- CSS Fonts 4: `font-variation-settings` `font-optical-sizing` `font-palette` `font-display` `size-adjust`
- Motion Path 1: `offset*`
- CSS Scroll Anchoring 1: `overflow-anchor`
- CSS Color 5 (Relative Color Syntax, `light-dark()`, `color-mix()`)
- CSS Contain 2/3: `content-visibility`, `container-type`, `container-name`, `container`, `@container`
- CSS Nesting 1
- CSSOM / CSSOM View / Geometry (serialization in Phase 3 / C ABI)

### 3.8 Exploring Modules (current-work) — Tracked

CSS Overflow 3/4/5, Images 4, Text 4, Text-decor 4, UI 4 (`accent-color`, `caret-*`, `appearance`, `nav-*`, `user-select`, `input-security`), Inline 3 (`text-box-trim`), Box 4, Borders 4, Backgrounds 4, Display 4, Position 4, Grid 3 (masonry), Multicol 2, Cascade 6 (`@scope`), Conditional 5, Contain 3 (`@container`), Anchor Positioning 1/2, View Transitions 2, Scroll Snap 2, Easing 2, Values 5, Animations 2, Transitions 2, Scroll-driven Animations, Mixins/Functions (`@function` `@mixin`), Gap Decorations, Env 1, Overscroll, Ruby, Tables 3, Paged Media 3, Generated Content 3, Exclusions, Regions, Viewport, Round Display, Spatial Nav, Highlight API, Typed OM, Paint API, Properties & Values API, Layout API, Color HDR, Image Animation, Linked Parameters, Selectors 5.

Unknown properties, at-rules, and functions are **preserved** during Syntax 3 parsing (forward-compatible). Declarations with unsupported values are dropped **as a whole** during CSSOM/cascade application, never partially.

---

## 4. Cascade & Computed Styles (Phase 4)

- [x] Origins: UA / user / author
- [x] `!important`
- [x] Selector specificity
- [x] `@scope` proximity tie-breaking (Cascade 6)
- [x] Source order
- [x] `@layer` (Cascade 5) including nested sub-layers and `layer()`
- [x] `@import` with `layer()` and `supports()`
- [x] Inheritance vs. `initial` `inherit` `unset` `revert` `revert-layer`
- [x] Custom properties, `@property`, and `var()` substitution
- [x] `@media` / `@supports` / `@container` / `@scope` / `@starting-style` evaluation at compute time
- [x] Value pipeline: specified → cascaded → computed (engine stops at computed values; used/actual require layout)

---

## 5. C ABI (Phase 5 / Frozen 1.0)

- [x] `zcss_version()` + `ZCSS_VERSION_MAJOR/MINOR/PATCH`
- [x] `zcss_parse_stylesheet` / `zcss_stylesheet_destroy`
- [x] Rule/source queries (`ptr + len`)
- [x] `zcss_tokenize` / `zcss_tokens_destroy` for tooling
- [x] Selector parsing, specificity, and DOM-vtable matching
- [x] CSSOM parse, serialize, `CascadeIndex`, `zcss_compute_style`, `zcss_cascade_index_compute`, and `zcss_cascade_index_compute_ex`
- [x] `enum(c_int)` status codes; opaque handles; matching `*_destroy` for every allocation

---

## 6. Out of Scope (Unless Extended Later)

- Layout algorithms: containing block, BFC, flex formatting, grid placement, floats, visual fragmentation
- Painting, runtime compositing, font rasterization, GPU rendering
- CSSOM View runtime (`scrollIntoView`, `visualViewport`)
- Resize Observer, Font Loading events, Web Animations API runtime
- HTML parser / DOM storage (matching is decoupled via `DomVTable` callbacks)

---

## 7. Implementation Milestones

1. **Phase 1:** preprocessing, tokenizer §4, parser §5, CLI dump, minimal C ABI, unit tests.
2. **Phase 2:** Selectors 3/4, specificity, DOM-agnostic matching.
3. **Phase 3:** values/units, colors, shorthands, typed at-rules, CSSOM serialization.
4. **Phase 4:** Cascade 5/6, inheritance, `var()`, `@media`/`@supports`/`@container`/`@scope`/`@starting-style`, `CascadeIndex`.
5. **Phase 5 (v1.0.0):** Frozen C ABI 1.0, modern hardening/WPT suite, and release packaging.

All milestones require unit tests for valid cases, edge cases, and malformed CSS with `zig build test` passing with 0 leaks.
