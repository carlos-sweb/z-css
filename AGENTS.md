# AGENTS.md — Especificación y Reglas de `z-css`

## 1. Identidad y Entorno
- **Proyecto:** `z-css` — Motor CSS3 completo escrito en Zig puro.
- **Compilador:** **Zig 0.17.0** (estricto). Prohibido usar APIs deprecadas de versiones anteriores.
- **Entregables de compilación (`build.zig`):**
  1. Módulo Zig nativo (`z_css`).
  2. Librería estática C ABI (`libzcss.a`).
  3. Librería dinámica C ABI (`libzcss.so`).
  4. Header C público (`include/z_css.h`), sincronizado con los exports.

## 2. Alcance por Fases (Full CSS3)
1. **Fase 1 — Syntax (CSS Syntax Module Level 3):** Input preprocessing, Tokenizer (§4) y Parser de Component Values / Rules (§5), con manejo de errores conforme al spec (nunca abortar ante CSS malformado).
2. **Fase 2 — Selectors (Selectors Level 3/4):** Parser de selectores, cálculo de especificidad `(a, b, c)` y motor de matching desacoplado del DOM (vía interfaz/callbacks).
3. **Fase 3 — Values, Units & CSSOM:** Tipado fuerte de propiedades CSS3 (colores, longitudes, porcentajes, `calc()`, shorthands, funciones, `@keyframes`, `@font-face`), AST/CSSOM y serializador.
4. **Fase 4 — Cascade & Computed Styles:** Cascada (origen, especificidad, orden), herencia, `!important`, Custom Properties (`var()`), `@media` queries y resolución de estilos computados.
5. **Fase 5 — C ABI Completa:** Exposición estable en `src/c_api.zig` y `include/z_css.h` para parsear, consultar CSSOM, hacer matching y obtener estilos computados.

*(Nota: El motor de Layout —Box Model, Flexbox, Grid— queda fuera de `z-css` salvo extensión explícita en una fase posterior).*

## 3. Reglas de Arquitectura y Memoria
- **Memoria interna:** `std.mem.Allocator` explícito en toda API Zig. Uso de `ArenaAllocator` por `Stylesheet` y slices *zero-copy* sobre el buffer fuente siempre que sea posible.
- **C ABI (`src/c_api.zig`):**
  - Usar handles opacos (`*zcss_stylesheet`, `*zcss_style`) y funciones `export fn` con `callconv(.c)`.
  - Toda función que aloque memoria debe tener su par `zcss_*_destroy`.
  - Nunca cruzar slices de Zig ni `error unions` por la frontera C; usar `ptr + len` y códigos de estado `enum(c_int)`.
- **Seguridad:** Prohibido `unreachable` o `catch unreachable` en rutas que procesen entrada CSS externa.

## 4. Criterio de Aceptación Obligatorio
- Ninguna tarea está terminada sin tests unitarios (casos válidos, edge cases y CSS malformado).
- `zig build test` debe pasar con **0 errores y 0 memory leaks** (usando `std.testing.allocator`).
- Los exports C deben compilar sin warnings con `zig build`.
