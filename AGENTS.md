# AGENTS.md — `z-css` Specification and Engineering Rules

> **Language Rule:** All code, identifiers, comments, docstrings, test names, documentation, and commit messages MUST be written in English.

## 1. Identity & Environment
- **Project:** `z-css` — Pure Zig CSS engine aligned with CSS Snapshot 2026.
- **Compiler:** **Zig 0.17.0** (strict). Deprecated APIs from older Zig versions are forbidden.
- **Build artifacts (`build.zig`):**
  1. Native Zig module (`z_css`).
  2. Static C ABI library (`libzcss.a`).
  3. Shared C ABI library (`libzcss.so`).
  4. Public C header (`include/z_css.h`), kept in sync with all C exports, plus `zcss.pc` pkg-config metadata.

## 2. Phased Scope (CSS Snapshot 2026)
1. **Phase 1 — Syntax (CSS Syntax Module Level 3):** Input preprocessing, Tokenizer (§4), and Component Value / Rule Parser (§5) with spec-compliant error recovery (never abort on malformed CSS).
2. **Phase 2 — Selectors (Selectors Level 3/4):** Selector parser, specificity calculation `(a, b, c)`, and DOM-agnostic matching engine (via callback vtable).
3. **Phase 3 — Values, Units & CSSOM:** Strongly typed CSS properties (colors, lengths, percentages, `calc()` / Values 4 math, Color 4/5, shorthands, functions, `@keyframes`, `@font-face`, `@property`, `@container`, `@scope`, `@starting-style`), AST/CSSOM, and serializer.
4. **Phase 4 — Cascade & Computed Styles:** Cascade (origin, `!important`, `@layer`, inline, specificity, `@scope` proximity, source order), inheritance, Custom Properties (`var()` / `@property`), `@media`/`@supports`/`@container`/`@starting-style` evaluation, and computed style resolution.
5. **Phase 5 — Stable C ABI:** Frozen C ABI 1.0 in `src/c_api.zig` and `include/z_css.h` for parsing, querying CSSOM, selector matching, and computing styles.

*(Note: Layout algorithms — Box Model, Flexbox, Grid — remain outside `z-css` unless explicitly extended in a future phase.)*

## 3. Architecture & Memory Rules
- **Internal memory:** Explicit `std.mem.Allocator` across all Zig APIs. Use an `ArenaAllocator` per `Stylesheet` and zero-copy slices into the source buffer whenever possible.
- **C ABI (`src/c_api.zig`):**
  - Use opaque handles (`*zcss_stylesheet`, `*zcss_computed`, etc.) and `export fn` with `callconv(.c)`.
  - Every allocating function must have a matching `zcss_*_destroy` (safe no-op on `NULL`).
  - Never pass Zig slices or error unions across the C boundary; use `ptr + len` and `enum(c_int)` status codes.
- **Safety:** `unreachable` and `catch unreachable` are forbidden on any path that processes untrusted external CSS input. Respect depth/walk caps in `src/limits.zig`.

## 4. Mandatory Acceptance Criteria
- No task is complete without unit tests covering valid inputs, edge cases, and malformed CSS.
- `zig build test` must pass with **0 errors and 0 memory leaks** (using `std.testing.allocator`).
- C exports and checks must compile cleanly with `-Wall -Wextra -Werror` under `zig build` and `zig build test`.
