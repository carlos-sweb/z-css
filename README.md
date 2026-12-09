# z-css

[![CI](https://github.com/carlos-sweb/z-css/actions/workflows/ci.yml/badge.svg)](https://github.com/carlos-sweb/z-css/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/carlos-sweb/z-css)](https://github.com/carlos-sweb/z-css/releases)
[![Zig](https://img.shields.io/badge/zig-0.17.0-f7a41d?logo=zig&logoColor=white)](https://ziglang.org/)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A pure **Zig 0.17.0** CSS engine aligned with [CSS Snapshot 2026](https://www.w3.org/TR/css-2026/): Syntax 3, Selectors 3/4 (`:scope`, `&` nesting), Values & Units 4/5 (`round()`, `mod()`, `rem()`, `abs()`, `sign()`, trigonometric, exponential, and constants), Color 4/5 (**Relative Color Syntax**, `light-dark()` + `color-scheme`, full `color-mix()` across all 8 spaces with polar hue interpolation), At-Rules (`@media`, `@supports`, `@layer`, `@property`, `@container` size/style + `cq*`, `@scope` donut scope, `@starting-style`, `@keyframes`, `@font-face`, `@import`, `@namespace`), **157 typed `PropertyId`s** + shorthands, single-pass streaming CSSOM with roundtrip serialization, Cascade 5/6 (`@layer`, `@scope` proximity, `var()`, inheritance), and a **frozen C ABI 1.0**. Layout engines (box/flex/grid) are out of scope.

Specification inventory: [`SPEC.md`](SPEC.md). Repository rules: [`AGENTS.md`](AGENTS.md). Roadmap: [`ROADMAP.md`](ROADMAP.md). Contributing: [`CONTRIBUTING.md`](CONTRIBUTING.md). Security: [`SECURITY.md`](SECURITY.md). Release history: [`CHANGELOG.md`](CHANGELOG.md).

## Building & Testing

Requires **Zig 0.17.0**.

```sh
zig build                        # z_css module, libzcss.a, libzcss.so, z_css.h, zcss.pc, CLI
zig build -Doptimize=ReleaseFast # optimized release artifacts
zig build test                   # unit/WPT/fuzz tests + zcss-c-check (-Wall -Wextra -Werror, 0 leaks)
zig build examples               # build and run examples/basic.zig and examples/basic.c
zig build fuzz -Dfuzz-iters=5000 # configurable leak-checked fuzz stress runner
zig build bench -- --iters 20    # internal ReleaseFast benchmark suite
zig build run -- fixtures/sample.css
```

## Using from Zig

Add `z-css` (`version = "1.0.1"`) with `zig fetch`:

```sh
zig fetch --save git+https://github.com/carlos-sweb/z-css#v1.0.1
```

Or use a local path dependency in `build.zig.zon`:

```zig
.dependencies = .{
    .z_css = .{ .path = "path/to/z-css" },
}
```

In `build.zig`:

```zig
const z_css = b.dependency("z_css", .{ .target = target, .optimize = optimize });
mod.addImport("z_css", z_css.module("z_css"));
```

Minimal example ([`examples/basic.zig`](examples/basic.zig)):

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

## Using from C (`pkg-config`, C ABI 1.0)

After running `zig build` (or `zig build -Doptimize=ReleaseFast`), `zcss.pc` (`Version: 1.0.1`) is installed under `zig-out/lib/pkgconfig`. Prebuilt C archives (`libzcss`, `include/z_css.h`, `zcss.pc`, `SHA256SUMS`) for `x86_64-linux`, `aarch64-linux`, `aarch64-macos`, and `x86_64-windows` are also attached to GitHub Releases so C consumers do not need Zig installed:

```sh
# Check installed version
PKG_CONFIG_PATH=zig-out/lib/pkgconfig pkg-config --modversion zcss  # 1.0.1

# Dynamic linking (libzcss.so)
gcc examples/basic.c \
  $(PKG_CONFIG_PATH=zig-out/lib/pkgconfig pkg-config --cflags --libs zcss) \
  -Wall -Wextra -Werror -o basic
LD_LIBRARY_PATH=zig-out/lib ./basic

# Static linking (libzcss.a; pulls Libs.private: -lm via --static)
gcc examples/basic.c \
  $(PKG_CONFIG_PATH=zig-out/lib/pkgconfig pkg-config --cflags zcss) \
  zig-out/lib/libzcss.a \
  $(PKG_CONFIG_PATH=zig-out/lib/pkgconfig pkg-config --libs-only-l --static zcss | sed 's/-lzcss//') \
  -Wall -Wextra -Werror -o basic_static
./basic_static
```

Minimal example ([`examples/basic.c`](examples/basic.c)) and extended `v1.0.0` API:

```c
#include "z_css.h"

zcss_cssom *om = zcss_cssom_parse(css, len);
zcss_cascade_index *idx = zcss_cascade_index_create(om, NULL);

/* CSS Snapshot 2026 options (@container, cq*, @scope, @starting-style, light-dark()) */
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

Measured on **Intel Core i3-10100F (x86_64)**, **Zig 0.17.0** (`-Doptimize=ReleaseFast`), and **GCC 16.2.1** (`-O3 -DNDEBUG`). `@sizeOf(PropertyValue)` = **32 B**.

### Internal Suite (`zig build bench -- --iters 20`)

Synthetic 500 KB payload (3,857 generated rules covering compound selectors, `@layer`, `@media`, `var()`, shorthands, `calc()`, `oklch()`, and `&` nesting) with a 200-element mock DOM:

| benchmark | ms/iter | throughput |
|---|---:|---|
| tokenizer | 2.22 ms | 230.3 MB/s (`11.9 ns/token`) |
| parser (syntax 3) | 7.34 ms | 69.8 MB/s (`3215 rules/sheet`) |
| cssom (sel+props) | 6.33 ms | 80.9 MB/s (`3215 rules/sheet`) |
| selector matching | 0.06 ms | 51.9 ns/eval (`19.28 M eval/s`) |
| cascade index init | 0.11 ms | (one-time) |
| cascade + computed | 0.61 ms | 3.1 µs/el (`327,287 el/s`) |

### Comparison vs. `lexbor` v2.6.0 (`bash bench/vs_lexbor/run.sh`)

Isolated C harness (`CLOCK_MONOTONIC`, 3 warmup + 20 iterations, median; `lexbor` v2.6.0 `e142a9b` compiled with CMake Release `-O3 -DNDEBUG` vs. `zig-out/lib/libzcss.a` in `ReleaseFast`):

| benchmark | `z-css` v1.0.0 | `lexbor` v2.6.0 | ratio z/l |
|---|---:|---:|---:|
| CSSOM `realworld.css` (2.9 KB) | **0.03 ms (94.8 MB/s)** | 0.04 ms (65.1 MB/s) | **0.69** (`z-css` 1.46×) |
| CSSOM `generated 500KB` (512 KB) | **5.82 ms (88.0 MB/s)** | 9.15 ms (56.0 MB/s) | **0.64** (`z-css` 1.57×) |
| Standalone selectors (50 lists) | **596.6 ns/sel (1.68 M/s)** | 898.7 ns/sel (1.11 M/s) | **0.66** (`z-css` 1.51×) |

**Parity & methodology notes:**
- Parity verified before timing: `realworld.css` **14/14** top-level rules, `generated 500KB` **3215/3215** top-level rules, selector batch **50/50** (`sink=150903`).
- Both engines parse and free the full stylesheet tree on every iteration. `lexbor` reuses a single `lxb_css_parser_t` cleaned between iterations, whereas `z-css` creates and destroys the full CSSOM handle per call and expands shorthands into typed longhands.

## C ABI 1.0 Artifacts (`zig build`)

| path | description |
|---|---|
| `zig-out/lib/libzcss.a` | static library (requires `-lm`) |
| `zig-out/lib/libzcss.so` | shared library |
| `zig-out/include/z_css.h` | public C ABI 1.0 header (`ZCSS_VERSION_*`, `zcss_version()`, `zcss_cascade_index_compute_ex`) |
| `zig-out/lib/pkgconfig/zcss.pc` | `pkg-config` metadata (`Version: 1.0.1`, `-lzcss`, `Libs.private: -lm`) |
| `zig-out/bin/z-css` | inspection CLI (`--tokens`, `--selectors`) |

Opaque handles (`zcss_stylesheet`, `zcss_selector`, `zcss_cssom`, `zcss_cascade_index`, `zcss_computed`). Every allocating function has a matching `zcss_*_destroy` (safe no-op on `NULL`). See [`include/z_css.h`](include/z_css.h).

## License

Licensed under the **MIT** License. See [`LICENSE`](LICENSE).
