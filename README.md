# z-css

Motor CSS escrito en **Zig 0.17.0**, alineado con el [CSS Snapshot 2026](https://www.w3.org/TR/css-2026/): Syntax 3, Selectors 3/4 (`:scope`, nesting `&`), Values & Units 4/5 (`round()`, `mod()`, `rem()`, `abs()`, `sign()`, trigonométricas, exponenciales y constantes), Color 4/5 (**Relative Color Syntax**, `light-dark()` + `color-scheme`, `color-mix()` en los 8 espacios con interpolación polar), At-Rules (`@media`, `@supports`, `@layer`, `@property`, `@container` size/style + `cq*`, `@scope` *donut scope*, `@starting-style`, `@keyframes`, `@font-face`, `@import`, `@namespace`), **157 `PropertyId`** tipados + shorthands, CSSOM single-pass con serialización roundtrip, Cascade 5/6 (`@layer`, proximidad `@scope`, `var()`, herencia) y **C ABI 1.0 congelada**. No incluye layout (box/flex/grid).

Inventario de especificación: [`SPEC.md`](SPEC.md). Reglas del repositorio: [`AGENTS.md`](AGENTS.md). Historial de cambios: [`CHANGELOG.md`](CHANGELOG.md).

## Compilar y testear

Requiere **Zig 0.17.0**.

```sh
zig build                        # módulo z_css, libzcss.a, libzcss.so, z_css.h, zcss.pc, CLI
zig build -Doptimize=ReleaseFast # entregables optimizados
zig build test                   # tests unitarios/WPT/fuzz + zcss-c-check (-Wall -Wextra -Werror, 0 leaks)
zig build examples               # compila y ejecuta examples/basic.zig y examples/basic.c
zig build bench -- --iters 20    # benchmarks internos en ReleaseFast
zig build run -- fixtures/sample.css
```

## Uso desde Zig

Añade `z-css` (`version = "1.0.0"`) con `zig fetch`:

```sh
zig fetch --save git+https://github.com/<org>/z-css#v1.0.0
```

O con dependencia local en `build.zig.zon`:

```zig
.dependencies = .{
    .z_css = .{ .path = "path/to/z-css" },
}
```

En `build.zig`:

```zig
const z_css = b.dependency("z_css", .{ .target = target, .optimize = optimize });
mod.addImport("z_css", z_css.module("z_css"));
```

Ejemplo mínimo ([`examples/basic.zig`](examples/basic.zig)):

```zig
const z_css = @import("z_css");

var sheet = try z_css.parseCssom(gpa, "div.card { color: tomato; width: 24px; }");
defer sheet.deinit();
var index = try z_css.CascadeIndex.init(gpa, &.{.{ .sheet = &sheet }}, .{});
defer index.deinit();
var style = try index.computeStyle(gpa, .{ .sheets = &.{}, .vtable = &vtable, .node = node });
defer style.deinit();
_ = style.get(.color);
_ = style.get(.width);
```

## Uso desde C (`pkg-config`, C ABI 1.0)

Tras ejecutar `zig build` (o `zig build -Doptimize=ReleaseFast`), el paquete `zcss.pc` (`Version: 1.0.0`) queda en `zig-out/lib/pkgconfig`:

```sh
# Verificar versión
PKG_CONFIG_PATH=zig-out/lib/pkgconfig pkg-config --modversion zcss  # 1.0.0

# Enlace dinámico (libzcss.so)
gcc examples/basic.c \
  $(PKG_CONFIG_PATH=zig-out/lib/pkgconfig pkg-config --cflags --libs zcss) \
  -Wall -Wextra -Werror -o basic
LD_LIBRARY_PATH=zig-out/lib ./basic

# Enlace estático (libzcss.a; usa Libs.private: -lm vía --static)
gcc examples/basic.c \
  $(PKG_CONFIG_PATH=zig-out/lib/pkgconfig pkg-config --cflags zcss) \
  zig-out/lib/libzcss.a \
  $(PKG_CONFIG_PATH=zig-out/lib/pkgconfig pkg-config --libs-only-l --static zcss | sed 's/-lzcss//') \
  -Wall -Wextra -Werror -o basic_static
./basic_static
```

Ejemplo mínimo ([`examples/basic.c`](examples/basic.c)) y API extendida `v1.0.0`:

```c
#include "z_css.h"

zcss_cssom *om = zcss_cssom_parse(css, len);
zcss_cascade_index *idx = zcss_cascade_index_create(om, NULL);

/* Opciones Snapshot 2026 (@container, cq*, @scope, @starting-style, light-dark()) */
zcss_compute_opts opts = {
    .struct_size = sizeof(opts),
    .starting_style = 1,
    .prefers_color_scheme = ZCSS_SCHEME_DARK,
    .containers = ancestors,
    .containers_len = ancestors_len,
};
zcss_computed *st = zcss_cascade_index_compute_ex(idx, &vt, node, NULL, &opts);
float r, g, b, a;
zcss_computed_get_color(st, "color", 5, &r, &g, &b, &a);
double px;
zcss_computed_get_length_px(st, "width", 5, &px);
```

## Benchmarks (`v1.0.0`)

Medidos en **Intel Core i3-10100F (x86_64)**, **Zig 0.17.0** (`-Doptimize=ReleaseFast`) y **GCC 16.2.1** (`-O3 -DNDEBUG`). `@sizeOf(PropertyValue)` = **32 B**.

### Suite interna (`zig build bench -- --iters 20`)

Payload sintético de 500 KB (3857 reglas: selectores compuestos, `@layer`, `@media`, `var()`, shorthands, `calc()`, `oklch()`, nesting `&`) y DOM mock de 200 elementos:

| benchmark | ms/iter | throughput |
|---|---:|---|
| tokenizer | 2.22 ms | 230.3 MB/s (`11.9 ns/token`) |
| parser (syntax 3) | 7.34 ms | 69.8 MB/s (`3215 rules/sheet`) |
| cssom (sel+props) | 6.33 ms | 80.9 MB/s (`3215 rules/sheet`) |
| selector matching | 0.06 ms | 51.9 ns/eval (`19.28 M eval/s`) |
| cascade index init | 0.11 ms | (una vez) |
| cascade + computed | 0.61 ms | 3.1 µs/el (`327,287 el/s`) |

### Comparativa frente a `lexbor` v2.6.0 (`bash bench/vs_lexbor/run.sh`)

Harness C aislado (`CLOCK_MONOTONIC`, 3 warmup + 20 iteraciones, mediana; `lexbor` v2.6.0 `e142a9b` compilado con CMake Release `-O3 -DNDEBUG` frente a `zig-out/lib/libzcss.a` en `ReleaseFast`):

| benchmark | `z-css` v1.0.0 | `lexbor` v2.6.0 | ratio z/l |
|---|---:|---:|---:|
| CSSOM `realworld.css` (2.9 KB) | **0.03 ms (94.8 MB/s)** | 0.04 ms (65.1 MB/s) | **0.69** (`z-css` 1.46×) |
| CSSOM `generated 500KB` (512 KB) | **5.82 ms (88.0 MB/s)** | 9.15 ms (56.0 MB/s) | **0.64** (`z-css` 1.57×) |
| Selectores sueltos (50 listas) | **596.6 ns/sel (1.68 M/s)** | 898.7 ns/sel (1.11 M/s) | **0.66** (`z-css` 1.51×) |

**Notas de paridad y metodología:**
- Paridad verificada antes del cronómetro: `realworld.css` **14/14** reglas top-level, `generated 500KB` **3215/3215** reglas top-level, lote de selectores **50/50** (`sink=150903`).
- Ambos parsean y liberan el árbol completo en cada iteración. `lexbor` reutiliza un `lxb_css_parser_t` limpiado entre iteraciones, mientras `z-css` crea y destruye el handle completo por llamada y expande shorthands a longhands en CSSOM.

## Entregables C ABI 1.0 (`zig build`)

| path | descripción |
|---|---|
| `zig-out/lib/libzcss.a` | librería estática (requiere `-lm`) |
| `zig-out/lib/libzcss.so` | librería dinámica |
| `zig-out/include/z_css.h` | header público C ABI 1.0 (`ZCSS_VERSION_*`, `zcss_version()`, `zcss_cascade_index_compute_ex`) |
| `zig-out/lib/pkgconfig/zcss.pc` | metadata `pkg-config` (`Version: 1.0.0`, `-lzcss`, `Libs.private: -lm`) |
| `zig-out/bin/z-css` | CLI de inspección (`--tokens`, `--selectors`) |

Handles opacos (`zcss_stylesheet`, `zcss_selector`, `zcss_cssom`, `zcss_cascade_index`, `zcss_computed`). Toda función que aloca memoria tiene su par `zcss_*_destroy` (safe ante `NULL`). Ver [`include/z_css.h`](include/z_css.h).

## Licencia

Distribuido bajo licencia **MIT**. Ver [`LICENSE`](LICENSE).
