# z-css Roadmap (`v1.0.0` -> `v1.1.0`)

This roadmap defines the post-`v1.0.0` engineering plan to mature `z-css` into a production-ready OSS CSS engine for real layout engines and C/Zig consumers.

## Audit Baseline (`main` @ `6bd5848`)

Already completed since `v1.0.0` (no duplicate work scheduled):
- **MIT License & Packaging:** `LICENSE` added and included in `build.zig.zon` (`4aaab7a`).
- **Node 24 CI Cleanup:** `.github/workflows/ci.yml` upgraded to `actions/checkout@v7` with direct Zig `0.17.0` tarball install; 0 deprecation annotations (`4aaab7a`).
- **100% English Repository:** `AGENTS.md`, `README.md`, `CHANGELOG.md`, `SPEC.md`, and source docstrings translated to English with 0 Spanish residue (`6bd5848`).
- **Existing Logical Properties:** `inline-size`, `block-size`, `min/max-inline/block-size`, `margin-inline/block(-start/end)`, `padding-inline/block(-start/end)`, and `inset-inline/block(-start/end)` are already typed in `src/properties.zig` (157 `PropertyId`s total).

Observed gaps addressed below:
- Duplicate fixtures (`fixtures/realworld.css` vs. `src/wpt_realworld.css` and `fixtures/modern_2026.css` vs. `src/wpt_modern_2026.css`).
- Missing OSS governance docs (`SECURITY.md`, `CONTRIBUTING.md`), README badges, and GitHub repository topics.
- Single-platform Linux-only CI with no sanitizer job, no standalone `zig build fuzz` target, and no prebuilt C release binaries.
- No automated upstream `web-platform-tests/wpt` runner, missing layout-critical properties (logical borders, `writing-mode`, `direction`, `order`, `flex-flow`, `grid-template-areas`, `outline*`, `contain`, `content-visibility`, `clip-path`, `filter`, `will-change`, `accent-color`), no `@import` resolver callback, and no real HTML DOM integration example.

## Global Invariants

Every phase below MUST preserve:
1. `@sizeOf(PropertyValue) == 32` (verified by unit test).
2. **0 errors and 0 memory leaks** under `std.testing.allocator` in `zig build test`.
3. **100% backwards compatibility with C ABI 1.0** (`include/z_css.h`, `-Wall -Wextra -Werror`, safe `NULL` handling).
4. **No `unreachable` / `catch unreachable`** on untrusted CSS input paths; respect caps in `src/limits.zig`.
5. **Exact parity (`14/14`, `3215/3215`, `50/50`) and non-regression** against `lexbor` v2.6.0 in `bash bench/vs_lexbor/run.sh`.
6. **English-only repository rule** per `AGENTS.md`.

---

## Milestone 1 — `v1.0.1` (OSS Hygiene & Packaging)

### Phase 1.1 — Deduplicate Test Fixtures via `build.zig`
- **Dependencies:** None.
- **Scope:**
  - Modify: `build.zig`, `src/wpt_test.zig` (wire `fixtures/realworld.css` and `fixtures/modern_2026.css` via `addAnonymousImport` on the test module).
  - Delete: `src/wpt_realworld.css`, `src/wpt_modern_2026.css`.
  - Keep `fixtures/realworld.css` untouched to preserve `vs_lexbor` parity.
- **Invariants / Constraints:**
  - `fixtures/realworld.css` byte-identical (`2914` bytes, `14/14` rules).
  - `zig build test` passes with 0 leaks and no duplicate copies in `src/`.
- **Acceptance Criteria:**
  - `test ! -e src/wpt_realworld.css && test ! -e src/wpt_modern_2026.css`
  - `zig build test`
  - `bash bench/vs_lexbor/run.sh` (parity `14/14`, `3215/3215`, `50/50`)
- **Estimated Effort / Risk:** Low / Low.

### Phase 1.2 — OSS Governance Docs, Badges & Repository Metadata
- **Dependencies:** Phase 1.1.
- **Scope:**
  - Create: `SECURITY.md` (vulnerability reporting process, supported versions, and hard safety caps from `src/limits.zig`), `CONTRIBUTING.md` (Zig 0.17.0 setup, English-only rule, `@sizeOf(PropertyValue) == 32`, leak-free tests, C ABI stability rules, `bench/vs_lexbor/run.sh` workflow).
  - Modify: `README.md` (add CI status, latest release, Zig 0.17.0, and MIT license badges), `build.zig.zon` (include `SECURITY.md`, `CONTRIBUTING.md` if desired in package paths).
  - GitHub metadata: configure repository topics (`zig`, `css`, `css-parser`, `cssom`, `cascade`, `c-abi`, `web-standards`) via `gh repo edit`.
- **Invariants / Constraints:**
  - Strict English only (0 Spanish residue).
  - No changes to `src/` or `include/z_css.h`.
- **Acceptance Criteria:**
  - Spanish diacritics audit (`git grep -nP '[\x{00E1}\x{00E9}\x{00ED}\x{00F3}\x{00FA}\x{00F1}\x{00BF}\x{00A1}]'`) returns 0 matches.
  - `zig build && zig build test` passes cleanly.
  - `gh repo view --json repositoryTopics` reflects configured topics.
- **Estimated Effort / Risk:** Low / Low.

### Phase 1.3 — Cut Clean `v1.0.1` Package Release
- **Dependencies:** Phases 1.1, 1.2.
- **Scope:**
  - Modify: `build.zig.zon` (`version = "1.0.1"`), `build.zig` (`zcss.pc` `Version: 1.0.1`), `include/z_css.h` (`ZCSS_VERSION_PATCH 1`), `src/c_api.zig` (`"1.0.1"`), `src/c_check.c`, `src/root.zig` (`"1.0.1"`), `CHANGELOG.md` (`## [1.0.1]`), `README.md` (`#v1.0.1` fetch snippet).
  - Tag `v1.0.1` and publish GitHub Release so `zig fetch` resolves a clean tarball containing `LICENSE`, English docs, and deduplicated fixtures.
- **Invariants / Constraints:**
  - 100% binary/source compatible with C ABI 1.0 (only patch macro/string bump).
  - `pkg-config --modversion zcss` outputs `1.0.1`.
- **Acceptance Criteria:**
  - `zig build && zig build -Doptimize=ReleaseFast && zig build test && zig build examples`
  - `PKG_CONFIG_PATH=zig-out/lib/pkgconfig pkg-config --modversion zcss` -> `1.0.1`
  - `zig fetch` smoke test against the `v1.0.1` archive succeeds.
  - `gh run watch --exit-status` green with 0 annotations.
- **Estimated Effort / Risk:** Low / Low.

---

## Milestone 2 — CI, Sanitizers & Binary Distribution

### Phase 2.1 — Multi-Platform CI Matrix & Cross-Compilation
- **Dependencies:** Milestone 1 (`v1.0.1`).
- **Scope:**
  - Modify: `.github/workflows/ci.yml` to run a matrix across `ubuntu-latest`, `macos-latest` (`aarch64-macos`), and `windows-latest` (`x86_64-windows`), plus a Linux cross-compile verification job (`zig build -Dtarget=aarch64-linux-gnu -Doptimize=ReleaseFast` and `aarch64-linux-musl`).
  - Minor portability adjustments if needed in `build.zig` (e.g., Windows `.dll`/`.lib` and macOS `.dylib` install paths / `pkg-config` flags).
- **Invariants / Constraints:**
  - Zero Node 20 actions (all actions Node 24+ or direct shell tarball install).
  - Linux `gcc` + `pkg-config` dynamic and static checks remain green.
- **Acceptance Criteria:**
  - `zig build -Dtarget=aarch64-linux-gnu -Doptimize=ReleaseFast` succeeds locally.
  - All matrix jobs in `.github/workflows/ci.yml` pass with 0 annotations.
- **Estimated Effort / Risk:** Medium / Medium (platform-specific shared library/linker flags on macOS/Windows).

### Phase 2.2 — C Sanitizers (ASan/UBSan) & Configurable Fuzz Target
- **Dependencies:** Phase 2.1.
- **Scope:**
  - Modify: `build.zig` (add `zig build fuzz` step with configurable options such as `-Dfuzz-iters` / `--fuzz` passthrough for `src/fuzz_test.zig`), `.github/workflows/ci.yml` (add sanitizer job compiling `src/c_check.c` and `examples/basic.c` against `libzcss.a` with `-fsanitize=address,undefined -fno-omit-frame-pointer -Wall -Wextra -Werror` and running time-bounded fuzz smoke).
- **Invariants / Constraints:**
  - `zig build test` remains fast (<5s incremental) with 0 leaks.
  - Zero ASan/UBSan violations across all C ABI entry points and NULL/corrupt-input paths.
- **Acceptance Criteria:**
  - `zig build fuzz` runs cleanly with 0 leaks/panics.
  - ASan/UBSan builds of `src/c_check.c` and `examples/basic.c` exit 0 cleanly in CI.
- **Estimated Effort / Risk:** Low / Medium (ensuring Zig static lib + C sanitizer runtime link cleanly on Linux).

### Phase 2.3 — Automated Prebuilt C Binary Releases (`v*` Tags)
- **Dependencies:** Phases 2.1, 2.2.
- **Scope:**
  - Create: `.github/workflows/release.yml` triggered on `push.tags: ['v*']`.
  - Package and attach prebuilt archives + `SHA256SUMS` to GitHub Releases for `x86_64-linux`, `aarch64-linux`, `aarch64-macos`, and `x86_64-windows`, each containing `lib/` (`libzcss.a` + shared lib + `pkgconfig/zcss.pc`), `include/z_css.h`, `bin/z-css`, `LICENSE`, and `README.md`.
  - Document prebuilt C consumption in `README.md`.
- **Invariants / Constraints:**
  - Deterministic archive layout with relocatable `prefix=${pcfiledir}/../..` in `zcss.pc`.
  - Smoke-test extracting and linking the Linux tarball with `gcc` + `pkg-config` inside the release workflow before upload.
- **Acceptance Criteria:**
  - Dry-run packaging script/workflow succeeds on all 4 targets and verifies `sha256sum -c SHA256SUMS`.
  - Extracted Linux archive compiles and runs `examples/basic.c` without Zig installed.
- **Estimated Effort / Risk:** Medium / Low.

---

## Milestone 3 — `v1.1.0` (WPT Conformance & Layout-Ready Engine)

### Phase 3.1 — Reproducible Upstream WPT Conformance Harness
- **Dependencies:** Milestone 2.
- **Scope:**
  - Create: `bench/wpt/` (isolated harness, excluded from `zig build test`, mirroring `bench/vs_lexbor/`): `run.sh` (pinned shallow clone of `web-platform-tests/wpt` under `.cache/`), test extractor/runner targeting `css/css-syntax`, `css/selectors`, `css/css-color`, and `css/css-cascade`, and a report generator outputting pass-rate summaries (Markdown/JSON).
  - Modify: `.gitignore` (ignore `bench/wpt/.cache/`), `README.md` (document reproducible WPT command and baseline scores).
- **Invariants / Constraints:**
  - Does not slow down or add network dependencies to `zig build` / `zig build test`.
  - Zero crashes or leaks on any WPT fixture.
- **Acceptance Criteria:**
  - `bash bench/wpt/run.sh` executes end-to-end and outputs per-module pass counts and percentages.
  - `zig build test` remains self-contained and offline.
- **Estimated Effort / Risk:** High / Medium (WPT test harnesses are browser-JS driven; requires clean extraction of declarative/parsing/serialization subtests).

### Phase 3.2 — Layout-Ready Property Expansion & `@import` Resolution Callback
- **Dependencies:** Phase 3.1 (provides conformance signal for new properties/cascade rules).
- **Scope:**
  - Modify: `src/properties.zig`, `src/props_parse.zig`, `src/cssom.zig`, `src/cascade.zig`:
    - Logical borders & writing direction: `border-inline*`, `border-block*`, `border-start-start-radius`, `border-start-end-radius`, `border-end-start-radius`, `border-end-end-radius`, `writing-mode`, `direction`.
    - Layout/Visual essentials: `order`, `flex-flow`, `grid-template-areas`, `grid-template`, `outline` (`outline-width`, `outline-style`, `outline-color`, `outline-offset`), `vertical-align`, `text-indent`, `overscroll-behavior` (`-x`/`-y`), `overflow-anchor`, `contain`, `content-visibility`, `clip-path`, `filter`, `will-change`, `object-position`, `accent-color`.
    - `@import` resolution callback (`ImportResolver` in Zig; cycle/depth guard via `limits.MAX_PARSE_DEPTH`; honors `@import ... layer(...) supports(...) <media>`).
  - Modify (additive minor C ABI 1.1 only if exposing `@import` resolver): `include/z_css.h`, `src/c_api.zig`, `src/c_check.c`.
- **Invariants / Constraints:**
  - `@sizeOf(PropertyValue) == 32` strictly preserved (keep `ComputedStyle` compact; audit stack frame size).
  - Zero hot-path regression in `zig build bench -- --iters 20` (cascade ~3.1 µs/el) and `bash bench/vs_lexbor/run.sh` (ratio <= 0.65 on 500 KB, parity `14/14`, `3215/3215`, `50/50`).
  - Zero breaking changes to C ABI 1.0 structs/functions.
- **Acceptance Criteria:**
  - Unit + roundtrip + cascade tests for every added property and `@import` resolution (including circular `@import` protection and `layer()`/`supports()`/`media` filtering).
  - `zig build test` passes with 0 errors, 0 leaks, `-Wall -Wextra -Werror`.
  - `zig build bench -- --iters 20` and `bash bench/vs_lexbor/run.sh` show 0 regression.
- **Estimated Effort / Risk:** High / Medium (growing `PropertyId` enum increases `ComputedStyle` slot array size; must benchmark cache impact carefully).

### Phase 3.3 — Real HTML DOM Integration Example & `v1.1.0` Release
- **Dependencies:** Phase 3.2.
- **Scope:**
  - Create: `examples/html_dom.zig` (or `examples/html_dom.c`) connecting `DomVTable` to a real parsed HTML DOM tree (minimal spec-compliant HTML tree builder or lightweight parser consumer, zero mock nodes) to compute styles across an entire HTML document (`<style>` + inline `style=""` + `@container`/`@scope`/`light-dark()`).
  - Modify: `build.zig` (register in `zig build examples`), `build.zig.zon`, `include/z_css.h`, `src/c_api.zig`, `src/root.zig`, `CHANGELOG.md`, `README.md`, `SPEC.md` for `v1.1.0`.
- **Invariants / Constraints:**
  - Zero external runtime dependencies added to `z_css` core library.
  - `zig build examples` builds and executes all examples cleanly with 0 leaks.
- **Acceptance Criteria:**
  - `zig build && zig build -Doptimize=ReleaseFast && zig build test && zig build examples`
  - `bash bench/vs_lexbor/run.sh` & `bash bench/wpt/run.sh` pass with documented `v1.1.0` metrics.
  - Tag `v1.1.0` triggers `.github/workflows/release.yml` and publishes verified multi-platform C artifacts.
- **Estimated Effort / Risk:** Medium / Low.

---

## Execution Summary

| Milestone | Phase | Focus | Depends On | Effort / Risk | Status |
|---|---|---|---|---|---|
| `v1.0.1` | 1.1 | Deduplicate `fixtures/` via `build.zig` | — | Low / Low | Done |
| `v1.0.1` | 1.2 | `SECURITY.md`, `CONTRIBUTING.md`, badges, topics | 1.1 | Low / Low | Done |
| `v1.0.1` | 1.3 | Tag & publish clean `v1.0.1` package | 1.1, 1.2 | Low / Low | Done |
| CI/Dist | 2.1 | Multi-OS CI matrix + `aarch64-linux` cross-compile | 1.3 | Medium / Medium | Planned |
| CI/Dist | 2.2 | ASan/UBSan C check + `zig build fuzz` target | 2.1 | Low / Medium | Planned |
| CI/Dist | 2.3 | Automated `v*` prebuilt C tarballs + `SHA256SUMS` | 2.1, 2.2 | Medium / Low | Planned |
| `v1.1.0` | 3.1 | Upstream `web-platform-tests/wpt` runner & report | 2.3 | High / Medium | Planned |
| `v1.1.0` | 3.2 | Layout-ready properties + `@import` resolver | 3.1 | High / Medium | Planned |
| `v1.1.0` | 3.3 | Real HTML DOM `DomVTable` example & `v1.1.0` release | 3.2 | Medium / Low | Planned |
