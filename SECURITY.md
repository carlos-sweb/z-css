# Security Policy

## Supported Versions

| Version | Supported |
|---|---|
| `1.0.x` | Yes |
| `< 1.0.0` | No |

## Reporting a Vulnerability

Please report security issues privately using GitHub Security Advisories for [`carlos-sweb/z-css`](https://github.com/carlos-sweb/z-css/security/advisories/new).

Include:
- A minimal CSS or C/Zig reproducer.
- The `z-css` version or commit hash and Zig/C compiler versions.
- Expected vs. actual behavior (crash, memory leak, hang, or out-of-bounds access).

Please do not open public issues for unpatched security vulnerabilities. We aim to acknowledge reports within 72 hours and publish a fix as a patch release (`1.0.x`).

## Defensive Limits & Safety Guarantees

`z-css` is designed to parse untrusted external CSS safely:
- **No panics on untrusted input:** `unreachable` and `catch unreachable` are forbidden on external CSS parsing, selector matching, and cascade paths.
- **Hard recursion and traversal caps (`src/limits.zig`):**
  - `MAX_PARSE_DEPTH = 128` (blocks, functions, nested rules, `@container`, `@scope`, recursive color functions)
  - `MAX_SELECTOR_DEPTH = 64` (`:is()`, `:where()`, `:not()`, `:has()`)
  - `MAX_CALC_DEPTH = 64` (Values 4 math expressions)
  - `MAX_VAR_DEPTH = 64` (chained `var()` substitution and cycle detection)
  - `MAX_DOM_WALK = 4096` (guards against cyclic `DomVTable` callbacks)
- **Memory safety:** All unit, WPT, and pathological fuzz tests (`src/fuzz_test.zig`) run under `std.testing.allocator` with 0 leaks.
- **C ABI safety:** Every `zcss_*_destroy(NULL)` is a safe no-op, and invalid `NULL` arguments return `ZCSS_ERR_NULL` / `NULL` / `0`.
