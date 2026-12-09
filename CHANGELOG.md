# Changelog

Todos los cambios relevantes de `z-css` se documentan en este archivo.
El proyecto sigue [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-08

Release `1.0.0` con **C ABI 1.0 congelada** y soporte completo del bloque moderno de CSS Snapshot 2026 (`@property`, `@container`, `@scope`, `@starting-style`, CSS Color 5 y CSS Values 4/5).

### Añadido
- **`@property` — CSS Properties and Values API 1 (`src/property_syntax.zig`, `src/at_rules.zig`, `src/cssom.zig`, `src/cascade.zig`):** registro tipado de custom properties (`syntax`, `inherits`, `initial-value` computacionalmente independiente), validación y fallback IACVT, herencia de valores computados (`em` → `px`, `currentcolor` → sRGB) y fast-path cero sobrecosto cuando no hay reglas `@property`.
- **`@container` y Container Queries — CSS Containment 3 (`src/properties.zig`, `src/props_parse.zig`, `src/at_rules.zig`, `src/cascade.zig`):** propiedades `container-type`, `container-name` y shorthand `container`; size queries (clásicas, rangos y booleanas), `style()` queries con lógica de 3 valores de Kleene, interfaz desacoplada `ContainerAncestor` y resolución de unidades `cqw`/`cqh`/`cqi`/`cqb`/`cqmin`/`cqmax`.
- **`@scope` y `@starting-style` — CSS Cascade 6 / Transitions 2 (`src/selector.zig`, `src/matcher.zig`, `src/at_rules.zig`, `src/cssom.zig`, `src/cascade.zig`):** *donut scope* (`@scope (<start>) to (<end>)`), pseudo-clase `:scope`, selectores relativos en `<scope-end>`, especificidad cero del prelude, desempate por proximidad en cascada, scope implícito y `@starting-style` top-level y anidado.
- **CSS Values 4/5 (`src/calc.zig`, `src/values.zig`):** constantes `pi`, `e`, `infinity`, `-infinity`, `NaN`; funciones `round()` (4 estrategias), `mod()`, `rem()`, `abs()`, `sign()`, `sin()`/`cos()`/`tan()`, `asin()`/`acos()`/`atan()`/`atan2()`, `pow()`, `sqrt()`, `hypot()`, `log()`, `exp()` con verificación de dimensiones, aritmética IEEE 754 segura y serialización roundtrip.
- **CSS Color 5 (`src/color.zig`, `src/properties.zig`, `src/props_parse.zig`, `src/cascade.zig`):** **Relative Color Syntax** (`from <color>`) en `rgb`/`hsl`/`hwb`/`lab`/`lch`/`oklab`/`oklch` con `calc()` sobre canales y resolución diferida de `from currentcolor`; propiedad `color-scheme` + `light-dark()` con `MediaEnv.prefers_color_scheme`; `color-mix()` completo en los 8 espacios con adaptación Bradford D65↔D50, interpolación polar (`shorter`/`longer`/`increasing`/`decreasing hue`), premultiplicación de alfa y multiplicador `p1 + p2 < 100%`. Registro total: **157 `PropertyId`** manteniendo `@sizeOf(PropertyValue) == 32`.
- **C ABI 1.0 congelada (`include/z_css.h`, `src/c_api.zig`, `src/c_check.c`):** macros `ZCSS_VERSION_MAJOR`/`MINOR`/`PATCH`, `zcss_version()`, `zcss_container_ancestor`, `zcss_compute_opts` extensible (`struct_size`) y `zcss_cascade_index_compute_ex()` (100% retrocompatible con la ABI `0.1.0`).
- **Hardening y WPT moderno (`src/fuzz_test.zig`, `src/wpt_test.zig`, `fixtures/modern_2026.css`):** estrés patológico de `@property`, `@container`, `@scope` × 200, colores relativos/mix/`light-dark()` recursivos × 200 y `round()`/`hypot()`/`atan2()` × 500; test integrado WPT 2026 con roundtrip y paridad `CascadeIndex` vs `computeUnindexed` (147 tests de módulo + 6 C ABI + `zcss-c-check` `-Werror`, 0 leaks).

### Rendimiento (`v1.0.0`, ReleaseFast, Intel Core i3-10100F)
- CSSOM 500 KB: **88.0 MB/s** (`5.82 ms` vs `9.15 ms` en `lexbor` v2.6.0, ratio **0.64**, ~1.57× más rápido).
- CSSOM `realworld.css`: **94.8 MB/s** (`0.03 ms` vs `0.04 ms` en `lexbor` v2.6.0, ratio **0.69**).
- Selectores sueltos: **596.6 ns/sel** (`1.68 M/s`, ratio **0.66** frente a `lexbor`).
- `cascade + computed` con `CascadeIndex`: **3.1 µs/elemento** (`327,287 el/s`).

## [0.1.0] - 2026-12-08

Primera release pública de `z-css`, motor CSS en Zig 0.17.0 alineado con el CSS Snapshot 2026.

### Añadido
- **Syntax 3 (`src/tokenizer.zig`, `src/parser.zig`):** preprocesado §3.3 con fast-path SIMD zero-copy para ASCII limpio, tokenizer con máquina de estados en labeled `switch` (`25` tipos de token, escapes hex/EOF §4.3.7–§4.3.8) y parser §5 de component values, reglas y declaraciones con recuperación ante errores (nunca aborta con CSS malformado).
- **Selectors 3/4 y Matching (`src/selector.zig`, `src/matcher.zig`):** AST completo, especificidad `(a, b, c)`, listas forgiving/unforgiving, `An+B` (`of S`), `:is()`, `:where()`, `:not()`, `:has()`, combinadores (` `, `>`, `+`, `~`), namespaces, atributos (`i`/`s`), nesting `&`, decodificación de escapes Tailwind (`unescapeIdent`) y motor de matching DOM-agnóstico right-to-left zero-alloc por `DomVTable`.
- **Values, Math y Color 4/5 (`src/values.zig`, `src/calc.zig`, `src/color.zig`):** unidades absolutas, fuente, viewport (`sv*`/`lv*`/`dv*`) y contenedor; `calc()`/`min()`/`max()`/`clamp()` con simplificación; 148 colores con nombre + `transparent`/`currentcolor`, hex 3/4/6/8, `rgb()`, `hsl()`, `hwb()`, `lab()`, `lch()`, `oklab()`, `oklch()` y `color-mix()`.
- **At-Rules (`src/at_rules.zig`):** `@media` (rangos y evaluación con `MediaEnv`), `@supports` (`SupportsChecker`), `@layer` (statements, bloques anónimos y jerárquicos), `@keyframes`, `@font-face`, `@import` y `@namespace`.
- **Propiedades y CSSOM (`src/properties.zig`, `src/props_parse.zig`, `src/cssom.zig`):** registro de 153 `PropertyId` (125 longhands, 27 shorthands y `custom`), `PropertyValue` compacto (32 B), parser CSSOM streaming single-pass con `BumpScratch` y serialización con roundtrip completo (incluyendo `@keyframes` y `@font-face`).
- **Cascade 5 y Computed Styles (`src/cascade.zig`):** cascada por origen, `!important`, `@layer` (normal vs important y sub-capas), inline, especificidad y orden; herencia, keywords CSS-wide, `var()` con fallback y detección de ciclos/IACVT, resolución de `em`/`rem`/`vw`/`vh`/`currentcolor` y `CascadeIndex` con buckets por id/clase/tag/universal.
- **C ABI y empaquetado (`src/c_api.zig`, `include/z_css.h`, `build.zig`, `build.zig.zon`):** librería estática `libzcss.a`, dinámica `libzcss.so`, header público `z_css.h`, descriptor `zcss.pc` (`Libs.private: -lm`), CLI `z-css` y ejemplos en `examples/basic.zig` y `examples/basic.c`.
- **Hardening, WPT y Benchmarks (`src/limits.zig`, `src/fuzz_test.zig`, `src/wpt_test.zig`, `src/bench.zig`, `bench/vs_lexbor/`):** topes de profundidad/recorrido DOM contra entradas hostiles, fuzzing determinista, suite WPT + `fixtures/realworld.css` con 0 memory leaks (`std.testing.allocator`) y harness aislado frente a `lexbor` v2.6.0.

### Rendimiento (ReleaseFast, Intel Core i3-10100F)
- CSSOM 500 KB: **94.1 MB/s** (`5.44 ms` vs `9.08 ms` en `lexbor` v2.6.0, ~1.67× más rápido).
- CSSOM `realworld.css`: **99.9 MB/s** (`0.03 ms` vs `0.04 ms` en `lexbor` v2.6.0).
- Selectores sueltos: **457.5 ns/sel** (`2.19 M/s`, ~2.10× sobre `lexbor`).
- `cascade + computed` con `CascadeIndex`: **2.9 µs/elemento** (`~346k el/s`).
