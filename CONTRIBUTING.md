# Contributing to `z-css`

Thank you for contributing to `z-css`. All repository rules in [`AGENTS.md`](AGENTS.md) apply to every pull request.

## Language Rule

All code, identifiers, comments, docstrings, test names, documentation, and commit messages **must be written in English**.

## Prerequisites

- **Zig 0.17.0** (strict; deprecated APIs from older Zig releases are forbidden).
- `gcc` and `pkg-config` for external C ABI verification.
- `cmake` and `git` (optional) for running the isolated `bench/vs_lexbor/run.sh` comparison.

## Engineering Invariants

1. **Compact value representation:** `@sizeOf(PropertyValue)` must stay `<= 32` bytes (enforced by unit test in `src/properties.zig`). Box large/cold payloads in the stylesheet arena and keep hot paths lean.
2. **Zero memory leaks:** Use explicit `std.mem.Allocator` across all Zig APIs. `zig build test` runs under `std.testing.allocator` and must pass with 0 leaks.
3. **Hostile-input safety:** Never use `unreachable` or `catch unreachable` on untrusted CSS input paths. Respect all caps in `src/limits.zig` and add malformed/edge-case tests for every new feature.
4. **C ABI 1.0 backwards compatibility:** Do not break existing struct layouts, symbols, or signatures in `include/z_css.h` and `src/c_api.zig`. Every allocating export must have a `zcss_*_destroy` safe on `NULL`, and `src/c_check.c` must compile cleanly with `-Wall -Wextra -Werror`.
5. **Performance & parity:** Keep cold features out of hot paths (`noinline` helpers) and preserve exact parity (`14/14`, `3215/3215`, `50/50`) and non-regression against `lexbor` in `bench/vs_lexbor/run.sh`.

## Pre-PR Verification Checklist

```sh
zig build
zig build -Doptimize=ReleaseFast
zig build test
zig build examples
zig build bench -- --iters 20
bash bench/vs_lexbor/run.sh
```

Verify external C linking via `pkg-config`:

```sh
PKG_CONFIG_PATH=zig-out/lib/pkgconfig pkg-config --modversion zcss
gcc examples/basic.c $(PKG_CONFIG_PATH=zig-out/lib/pkgconfig pkg-config --cflags --libs zcss) \
  -Wall -Wextra -Werror -o /tmp/zcss_check && LD_LIBRARY_PATH=zig-out/lib /tmp/zcss_check
```
