# Inventario de soporte — CSS según la spec vigente

No existe un único documento “CSS3”. Desde CSS 2.1 el lenguaje es modular. La definición oficial actual para implementadores es **CSS Snapshot 2026** (W3C Group Note, 22 junio 2026): <https://www.w3.org/TR/css-2026/>.

Catálogo vivo de módulos: <https://www.w3.org/Style/CSS/current-work>.

Este archivo lista **todo** lo que `z-css` debe cubrir a lo largo de las fases de `AGENTS.md`. El motor de layout (box/flex/grid) queda fuera salvo extensión posterior; el parser sí debe reconocer la **sintaxis** de esas propiedades.

Leyenda de fases: **S** Syntax · **Sel** Selectors · **V** Values/CSSOM · **C** Cascade · **ABI** C API.

---

## 0. Competidores (referencia de alcance)

| Librería | Rol | Qué cubre | Qué no |
|---|---|---|---|
| **lexbor** | C99, HTML+CSS | Syntax 3, Selectors 4, declaraciones, CSSOM; at-rules no soportadas quedan `*_custom` | Layout incompleto; `@media`/variables aún en evolución |
| **libcss** | C, NetSurf | Parse + selection engine, CSS 2.1 + parte CSS3, bajo uso de memoria | Spec moderna incompleta (nesting, color-4, cascade layers) |
| **katana** | C, Gumbo-like | Stylesheet → árbol inmutable, fragment parsing | Sin mutación CSSOM; conformance Syntax 3 incompleta (wishlist) |

`z-css` apunta a **Syntax 3 completa + Selectors 4 + values tipados + cascada**, con ABI C estable, en Zig puro.

---

## 1. Núcleo de parsing (Fase 1) — CSS Syntax Module Level 3

Spec: <https://www.w3.org/TR/css-syntax-3/> (CRD, 1 oct 2026). Reemplaza CSS2 §4.1, §4.2, §4.4, §G.

### 1.1 Input preprocessing
- [ ] Decodificación de bytes → code points Unicode (UTF-8 en la API Zig; fallback encoding según spec cuando aplique)
- [ ] BOM UTF-8 inicial
- [ ] Normalizar `CR`, `CR LF`, `FF` → `LF`
- [ ] `U+0000` → `U+FFFD`
- [ ] `@charset` (determinación de encoding de stylesheet)

### 1.2 Tokenizer (§4) — tipos de token
- [ ] `<ident-token>`
- [ ] `<function-token>`
- [ ] `<at-keyword-token>`
- [ ] `<hash-token>` (`id` / `unrestricted`)
- [ ] `<string-token>` / `<bad-string-token>`
- [ ] `<url-token>` / `<bad-url-token>`
- [ ] `<delim-token>`
- [ ] `<number-token>` (integer / number)
- [ ] `<percentage-token>`
- [ ] `<dimension-token>`
- [ ] `<whitespace-token>`
- [ ] `<CDO-token>` `<!--` / `<CDC-token>` `-->`
- [ ] `<colon-token>` `:` / `<semicolon-token>` `;` / `<comma-token>` `,`
- [ ] `[](){}`
- [ ] EOF implícito
- [ ] Comentarios `/* */` (consumidos, no emiten token; comentario no cerrado = parse error, se consume hasta EOF)

### 1.3 Algoritmos del tokenizer
- [ ] Consume comments
- [ ] Consume a token
- [ ] Consume a numeric token
- [ ] Consume an ident-like token
- [ ] Consume a string token
- [ ] Consume a url token
- [ ] Consume an escaped code point
- [ ] Consume an ident sequence
- [ ] Consume a number
- [ ] Consume the remnants of a bad url
- [ ] Check if two code points are a valid escape
- [ ] Check if three code points would start an ident sequence
- [ ] Check if three code points would start a number

### 1.4 Parser de component values y rules (§5)
- [ ] Parse a stylesheet
- [ ] Parse a list of rules
- [ ] Parse a rule
- [ ] Parse a declaration
- [ ] Parse a list of declarations (style attribute / declaration block)
- [ ] Parse a component value
- [ ] Parse a list of component values
- [ ] Parse a comma-separated list of component values
- [ ] Consume a list of rules (top-level flag: ignorar CDO/CDC)
- [ ] Consume an at-rule
- [ ] Consume a qualified rule
- [ ] Consume a style block’s contents (declaraciones + reglas anidadas)
- [ ] Consume a declaration
- [ ] Consume a component value
- [ ] Consume a simple block `{}` `[]` `()`
- [ ] Consume a function
- [ ] Error recovery: no abortar; descartar solo el constructo inválido; cerrar bloques/funciones/strings al EOF

### 1.5 CSS Style Attributes
Spec: <https://www.w3.org/TR/css-style-attr/>
- [ ] Parsear declaración-list embebida (API `parseDeclarationList`)

---

## 2. Selectores (Fase 2)

### 2.1 Selectors Level 3 (oficial Snapshot)
- [ ] `*` type class id
- [ ] Atributo: `[attr]` `[attr=val]` `~=` `|=` `^=` `$=` `*=` (i/s flags en L4)
- [ ] Combinadores: descendiente, `>`, `+`, `~`
- [ ] `:root` `:empty` `:first-child` `:last-child` `:only-child` `:first-of-type` `:last-of-type` `:only-of-type`
- [ ] `:nth-child()` `:nth-last-child()` `:nth-of-type()` `:nth-last-of-type()`
- [ ] `:not()` (un compuesto en L3)
- [ ] `:link` `:visited` `:hover` `:active` `:focus` `:target` `:enabled` `:disabled` `:checked` `:indeterminate`
- [ ] `:lang()`
- [ ] `::first-line` `::first-letter` `::before` `::after` `::selection`
- [ ] Especificidad `(a, b, c)`

### 2.2 Selectors Level 4 (interop rugoso / Snapshot)
- [ ] `:is()` `:where()` `:has()` ; listas en `:not()`
- [ ] `:scope` `:defined` `:focus-within` `:focus-visible` `:dir()` `:any-link`
- [ ] `:open` `:popover-open` `:modal` `:fullscreen` `:placeholder-shown`
- [ ] `:default` `:valid` `:invalid` `:required` `:optional` `:user-valid` `:user-invalid`
- [ ] `:nth-child(An+B of S)` / `:nth-last-child(...)`
- [ ] Combinador columna `||` (opcional, poca adopción)
- [ ] Matching vía callbacks/interfaz, sin DOM propio

### 2.3 CSS Namespaces Level 3
- [ ] `@namespace`
- [ ] Selectores con prefijo de namespace `|` `ns|` `*|`

### 2.4 CSS Nesting Level 1
- [ ] Style rules anidadas
- [ ] `&` nesting selector
- [ ] `@nest` (histórico; el snapshot usa nesting directo)
- [ ] Nested `@media` / `@supports` / otras nested group rules

### 2.5 CSS Pseudo-Elements Level 4 / Shadow / Highlight
- [ ] `::marker` `::placeholder` `::file-selector-button` `::backdrop`
- [ ] `::part()` `::slotted()` (CSS Shadow Parts / Scoping)
- [ ] `::highlight()` (Custom Highlight API)
- [ ] `::view-transition` y pseudos de View Transitions

---

## 3. Values, Units y at-rules (Fase 3)

### 3.1 CSS Values and Units Level 3 / 4 / 5
- [ ] Tipos: `<ident>` `<custom-ident>` `<string>` `<url>` `<number>` `<integer>` `<percentage>` `<length>` `<angle>` `<time>` `<frequency>` `<resolution>` `<ratio>`
- [ ] Unidades absolutas: `px` `cm` `mm` `in` `pt` `pc` `Q`
- [ ] Relativas de fuente: `em` `ex` `ch` `rem` `rex` `cap` `ic` `lh` `rlh`
- [ ] Viewport: `vw` `vh` `vmin` `vmax` + L4 `sv*` `lv*` `dv*` `vi` `vb`
- [ ] Container: `cqw` `cqh` `cqi` `cqb` `cqmin` `cqmax`
- [ ] `calc()` `min()` `max()` `clamp()`
- [ ] L5: `abs()` `sign()` `round()` `mod()` `rem()` `sin/cos/tan/asin/acos/atan/atan2` `pow/sqrt/hypot/log/exp`
- [ ] `attr()` `url()` `src()`
- [ ] `toggle()` `random()` (L5, tracking)
- [ ] Math constants `e` `pi` `infinity` `NaN`

### 3.2 CSS Custom Properties / Variables Level 1
- [ ] `--*` custom properties
- [ ] `var()` con fallback
- [ ] Ciclos y `unset` at computed-value time (Fase 4)

### 3.3 CSS Environment Variables Level 1
- [ ] `env()` y `safe-area-inset-*`

### 3.4 CSS Color Level 3 / 4 / 5 (+ HDR, Color Adjust)
- [ ] Keywords, `#rgb` `#rgba` `#rrggbb` `#rrggbbaa`
- [ ] `rgb()` `rgba()` `hsl()` `hsla()` (coma y space-separated; `/` alpha)
- [ ] `hwb()` `lab()` `lch()` `oklab()` `oklch()` `color()` `color-mix()`
- [ ] `light-dark()` `contrast-color()` `device-cmyk()`
- [ ] `opacity`
- [ ] `color-scheme` `forced-color-adjust` `print-color-adjust`
- [ ] HDR (`css-color-hdr-1`) — tracking

### 3.5 At-rules a reconocer (prelude + block según gramática propia)

| At-rule | Módulo | Fase |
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
| `@property` | Properties & Values API | V |
| `@starting-style` | Transitions 2 | V |
| `@view-transition` | View Transitions 2 | V |
| `@position-try` | Anchor Positioning | V |
| `@color-profile` | Color 5 | V |
| `@document` | histórico, parsear como unknown at-rule | S |
| desconocidas | Syntax: conservar prelude+block | S |

### 3.6 CSS Conditional Rules 3/4/5 + Media Queries 3/4/5
- [ ] `@media` anidable; tipos de media deprecados en MQ4
- [ ] Features MQ3/4: `width` `height` `aspect-ratio` `orientation` `resolution` `scan` `grid` `update` `overflow-block/inline` `color` `color-index` `monochrome` `color-gamut` `pointer` `hover` `any-pointer` `any-hover`
- [ ] MQ5: `prefers-color-scheme` `prefers-reduced-motion` `prefers-contrast` `prefers-reduced-data` `forced-colors` `dynamic-range` `scripting` `display-mode` `prefers-reduced-transparency`
- [ ] Range syntax `(width >= 600px)` y `or`/`not`/`and`
- [ ] `@supports` property, selector(), font-tech(), font-format()
- [ ] `@supports` unknown functions → false (forward-compat)

### 3.7 Propiedades por módulo (oficial Snapshot 2026 + CR fiable)

El parser de declaraciones debe **aceptar** el nombre y conservar component values (Fase 1). El tipado fuerte (Fase 3) cubre la gramática de cada propiedad.

**Oficiales (Snapshot §2.1):**
- CSS Box 3: `margin-*` `padding-*` `margin` `padding`
- CSS Color 4: `color` `opacity` + funciones de color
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
- CSS Counter Styles 3: `@counter-style` + system/symbols/additive/negative/prefix/suffix/range/pad/speak-as/fallback

**CR fiables (Snapshot §2.2):**
- MQ4 (arriba)
- CSS Scroll Snap 1: `scroll-snap-type` `scroll-snap-align` `scroll-snap-stop` `scroll-padding*` `scroll-margin*`
- CSS Scrollbars 1: `scrollbar-color` `scrollbar-width`
- CSS Grid 1/2: `display:grid|inline-grid` `grid*` `grid-template*` `grid-auto-*` `gap` `row-gap` `column-gap` `grid-area` `grid-row*` `grid-column*` subgrid
- CSS Cascade 5: `@layer` `layer()`
- CSS Color Adjust 1: `color-scheme` `forced-color-adjust` `print-color-adjust`
- CSS Conditional 4: `@supports selector()`

**Estables con poca experiencia (Snapshot §2.3):**
- CSS Display 3: `display` (`block` `inline` `flow-root` `contents` `none` `list-item` …) `order` (con flex/grid)
- CSS Writing Modes 4
- CSS Break 3: `break-before/after/inside` `orphans` `widows` `box-decoration-break`
- CSS Align 3: `justify-*` `align-*` `place-*` `gap`
- CSS Shapes 1: `shape-outside` `shape-image-threshold` `shape-margin`
- CSS Text 3: `text-transform` `white-space` `tab-size` `word-break` `line-break` `hyphens` `overflow-wrap` `word-wrap` `text-align` `text-align-all` `text-align-last` `text-justify` `word-spacing` `letter-spacing` `hanging-punctuation`
- CSS Text Decoration 3: `text-decoration*` `text-underline-position` `text-emphasis*` `text-shadow`
- CSS Masking 1: `clip-path` `clip-rule` `mask*` `mask-border*` `clip`
- CSS Speech 1 (aural)
- CSS View Transitions 1: `view-transition-name` pseudos

**Interop rugoso (Snapshot §2.4) — parser debe aceptar:**
- CSS Transitions 1 / Animations 1: `transition*` `animation*` `@keyframes`
- CSS Will Change 1: `will-change`
- Filter Effects 1: `filter` `flood-*` `color-interpolation-filters` `lighting-color`
- CSS Font Loading 3 (API, no stylesheet)
- CSS Sizing 3: `width` `height` `min/max-*` `box-sizing` `aspect-ratio` keywords `min-content` `max-content` `fit-content`
- CSS Transforms 2: 3D `perspective` `translate` `rotate` `scale` `transform-style` `backface-visibility`
- CSS Lists 3: `list-style*` `counter-reset` `counter-increment` `counter-set` `::marker`
- CSS Logical 1: `margin/padding/border/inset-block/inline-*` `block-size` `inline-size`
- CSS Position 3: `position` `top` `right` `bottom` `left` `inset*` `z-index` `sticky`
- CSS Fonts 4: `font-variation-settings` `font-optical-sizing` `font-palette` `font-display` `size-adjust`
- Motion Path 1: `offset*`
- CSS Scroll Anchoring 1: `overflow-anchor`
- CSS Color 5 (funciones)
- CSS Contain 2: `content-visibility` style containment
- CSS Nesting 1
- CSSOM / CSSOM View / Geometry (APIs; serialización en Fase 3/ABI)

### 3.8 Módulos en Exploring (current-work) — tracking, no bloquean Fase 1

CSS Overflow 3/4/5, Images 4, Text 4, Text-decor 4, UI 4 (`accent-color`, `caret-*`, `appearance`, `nav-*`, `user-select`, `input-security`), Inline 3 (`text-box-trim`), Box 4, Borders 4, Backgrounds 4, Display 4, Position 4, Grid 3 (masonry), Multicol 2, Cascade 6 (`@scope`), Conditional 5, Contain 3 (`@container`), Anchor Positioning 1/2, View Transitions 2, Scroll Snap 2, Easing 2, Values 5, Animations 2, Transitions 2, Scroll-driven Animations, Mixins/Functions (`@function` `@mixin`), Gap Decorations, Env 1, Overscroll, Ruby, Tables 3, Paged Media 3, Generated Content 3, Exclusions, Regions, Viewport, Round Display, Spatial Nav, Highlight API, Typed OM, Paint API, Properties & Values API, Layout API, Color HDR, Image Animation, Linked Parameters, Selectors 5.

Unknown properties / at-rules / functions: **conservar** (forward-compatible parsing). Declaración con cualquier valor no soportado se ignora **entera** al aplicar cascada, nunca parcialmente.

---

## 4. Cascade & computed (Fase 4)

- [ ] Orígenes: UA / user / author (+ animations / transitions)
- [ ] `!important`
- [ ] Especificidad de selectores
- [ ] Orden de aparición
- [ ] `@layer` (Cascade 5) y capas anidadas / `layer()`
- [ ] `@import` con `layer()` y `supports()`
- [ ] Herencia vs `initial` `inherit` `unset` `revert` `revert-layer`
- [ ] Custom properties y sustitución `var()`
- [ ] `@media` / `@supports` / `@container` al computar
- [ ] Specified → cascaded → specified → computed → used → actual (parser se detiene en computed)

---

## 5. C ABI (Fase 5; esqueleto desde Fase 1)

- [ ] `zcss_parse_stylesheet` / `zcss_stylesheet_destroy`
- [ ] Consulta de reglas / declaraciones (ptr+len)
- [ ] Tokenize opcional para tooling
- [ ] Matching y computed styles cuando existan Fases 2–4
- [ ] Códigos `enum(c_int)`; handles opacos; par `*_destroy` por cada alloc

---

## 6. Fuera de alcance (salvo fase posterior)

- Algoritmos de layout: containing block, BFC, flex formatting, grid placement, floats, fragmentation visual
- Painting, compositing runtime, font raster, GPU
- CSSOM View (scrollIntoView, visualViewport) como runtime
- Resize Observer, Font Loading events, Web Animations API runtime
- HTML parser / DOM (el matching se desacopla con callbacks)

---

## 7. Orden de implementación

1. **Fase 1 (este hito):** preprocess, tokenizer §4, parser §5, dump CLI, C ABI mínima, tests.
2. **Fase 2:** Selectors 3 luego 4, especificidad, matching.
3. **Fase 3:** values/units, colores, shorthands, at-rules tipadas, serialización.
4. **Fase 4:** cascada, herencia, variables, media/supports.
5. **Fase 5:** ABI C completa alineada con CSSOM.

Tests: válidos, edge y malformados. `zig build test` sin leaks.
