#ifndef Z_CSS_H
#define Z_CSS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define ZCSS_VERSION_MAJOR 1
#define ZCSS_VERSION_MINOR 0
#define ZCSS_VERSION_PATCH 1

/* Returns a static NUL-terminated version string ("1.0.1"). Never NULL; do not free. */
const char *zcss_version(void);

typedef struct zcss_stylesheet zcss_stylesheet;

typedef enum zcss_status {
    ZCSS_OK = 0,
    ZCSS_ERR_NULL = 1,
    ZCSS_ERR_NOMEM = 2,
    ZCSS_ERR_INVALID = 3,
    ZCSS_ERR_TOO_LONG = 4,
} zcss_status;

typedef enum zcss_token_kind {
    ZCSS_TOK_IDENT = 0,
    ZCSS_TOK_FUNCTION = 1,
    ZCSS_TOK_AT_KEYWORD = 2,
    ZCSS_TOK_HASH = 3,
    ZCSS_TOK_STRING = 4,
    ZCSS_TOK_BAD_STRING = 5,
    ZCSS_TOK_URL = 6,
    ZCSS_TOK_BAD_URL = 7,
    ZCSS_TOK_DELIM = 8,
    ZCSS_TOK_NUMBER = 9,
    ZCSS_TOK_PERCENTAGE = 10,
    ZCSS_TOK_DIMENSION = 11,
    ZCSS_TOK_WHITESPACE = 12,
    ZCSS_TOK_CDO = 13,
    ZCSS_TOK_CDC = 14,
    ZCSS_TOK_COLON = 15,
    ZCSS_TOK_SEMICOLON = 16,
    ZCSS_TOK_COMMA = 17,
    ZCSS_TOK_LEFT_SQUARE = 18,
    ZCSS_TOK_RIGHT_SQUARE = 19,
    ZCSS_TOK_LEFT_PAREN = 20,
    ZCSS_TOK_RIGHT_PAREN = 21,
    ZCSS_TOK_LEFT_CURLY = 22,
    ZCSS_TOK_RIGHT_CURLY = 23,
    ZCSS_TOK_EOF = 24,
} zcss_token_kind;

typedef struct zcss_token {
    uint32_t kind;
    uint32_t start;
    uint32_t end;
} zcss_token;

/* Parse a stylesheet. `css` may be NULL (treated as empty). Returns NULL on allocation failure.
 * Caller owns the handle and must call zcss_stylesheet_destroy. */
zcss_stylesheet *zcss_parse_stylesheet(const char *css, size_t len);

/* Free a stylesheet. NULL is a no-op. */
void zcss_stylesheet_destroy(zcss_stylesheet *sheet);

/* Number of top-level rules. NULL sheet -> 0. */
size_t zcss_stylesheet_rule_count(const zcss_stylesheet *sheet);

/* Zero-copy view of the preprocessed source. Pointer valid until destroy of `sheet`. */
zcss_status zcss_stylesheet_source(const zcss_stylesheet *sheet, const char **ptr, size_t *len);

/* Tokenize CSS. On ZCSS_OK, *out_tokens is allocated; free with zcss_tokens_destroy. */
zcss_status zcss_tokenize(const char *css, size_t len, zcss_token **out_tokens, size_t *out_len);

/* Free a token buffer. NULL is a no-op. */
void zcss_tokens_destroy(zcss_token *tokens, size_t len);

typedef struct zcss_selector zcss_selector;

typedef struct zcss_str {
    const char *ptr;
    size_t len;
} zcss_str;

typedef struct zcss_dom_vtable {
    zcss_str (*tag_name)(void *ctx, const void *node);
    zcss_str (*namespace_uri)(void *ctx, const void *node);
    zcss_str (*id)(void *ctx, const void *node);
    int (*has_class)(void *ctx, const void *node, const char *cls, size_t len);
    zcss_str (*get_attribute)(void *ctx, const void *node, const char *name, size_t name_len);
    const void *(*parent_element)(void *ctx, const void *node);
    const void *(*prev_element_sibling)(void *ctx, const void *node);
    const void *(*next_element_sibling)(void *ctx, const void *node);
    const void *(*first_element_child)(void *ctx, const void *node);
    int (*is_empty)(void *ctx, const void *node);
    int (*matches_pseudo_class)(void *ctx, const void *node, const char *name, size_t len);
} zcss_dom_vtable;

/* Parse a selector list. NULL/invalid -> NULL. Caller owns; zcss_selector_destroy. */
zcss_selector *zcss_selector_parse(const char *css, size_t len);
/* NULL is a no-op. */
void zcss_selector_destroy(zcss_selector *sel);
zcss_status zcss_selector_specificity(const zcss_selector *sel, uint32_t *a, uint32_t *b, uint32_t *c);
/* Returns 1 on match, 0 on no match / NULL args. `node` lifetime is the call. */
int zcss_selector_matches(const zcss_selector *sel, const zcss_dom_vtable *vtable, const void *node, void *ctx);

typedef struct zcss_cssom zcss_cssom;

/* Typed CSSOM parse. Caller owns; zcss_cssom_destroy. NULL css -> empty sheet. */
zcss_cssom *zcss_cssom_parse(const char *css, size_t len);
/* NULL is a no-op. */
void zcss_cssom_destroy(zcss_cssom *om);
/* Number of top-level rules. NULL -> 0. */
size_t zcss_cssom_rule_count(const zcss_cssom *om);
/* On ZCSS_OK, *out_ptr is allocated; free with zcss_string_destroy. */
zcss_status zcss_cssom_serialize(const zcss_cssom *om, char **out_ptr, size_t *out_len);
/* Free a string from serialize / get_raw. NULL is a no-op. */
void zcss_string_destroy(char *ptr, size_t len);

typedef struct zcss_computed zcss_computed;

typedef struct zcss_media_env {
    const char *media_type;
    size_t media_type_len;
    double width_px;
    double height_px;
} zcss_media_env;

typedef enum zcss_container_type {
    ZCSS_CONTAINER_NORMAL = 0,
    ZCSS_CONTAINER_INLINE_SIZE = 1,
    ZCSS_CONTAINER_SIZE = 2,
} zcss_container_type;

typedef enum zcss_color_scheme_pref {
    ZCSS_SCHEME_DEFAULT = 0, /* inherit from index/env (default: light) */
    ZCSS_SCHEME_LIGHT = 1,
    ZCSS_SCHEME_DARK = 2,
} zcss_color_scheme_pref;

/* Layout-decoupled ancestor container descriptor (nearest ancestor first).
 * `name` may be NULL or `name_len == 0` to read `container-name` from `style`.
 * Negative or NaN `width_px`/`height_px` denotes an unknown axis size.
 * All pointers are borrowed for the duration of the compute call. */
typedef struct zcss_container_ancestor {
    const char *name;
    size_t name_len;
    uint32_t container_type; /* zcss_container_type */
    double width_px;
    double height_px;
    const zcss_computed *style;
} zcss_container_ancestor;

/* Extensible options for zcss_cascade_index_compute_ex.
 * Callers must set `struct_size = sizeof(zcss_compute_opts)` (or pass NULL for defaults).
 * All pointers are borrowed for the duration of the call; the returned style does not alias them. */
typedef struct zcss_compute_opts {
    size_t struct_size;
    const zcss_computed *parent;
    const char *inline_css;
    size_t inline_len;
    double root_font_size_px;        /* <= 0 -> default 16.0 */
    int starting_style;              /* non-zero -> evaluate @starting-style rules */
    uint32_t prefers_color_scheme;   /* zcss_color_scheme_pref */
    const void *implicit_scope_root; /* NULL -> document root */
    const zcss_container_ancestor *containers;
    size_t containers_len;
} zcss_compute_opts;

/* Compute style for `node`. `om`, `vtable`, and `node` are required (NULL -> NULL).
 * `parent` / `inline_css` / `env` may be NULL. Caller owns; zcss_computed_style_destroy.
 * `om` and `parent` must outlive the call; the result does not alias them. */
zcss_computed *zcss_compute_style(
    const zcss_cssom *om,
    const zcss_dom_vtable *vtable,
    const void *node,
    void *ctx,
    const zcss_computed *parent,
    const char *inline_css,
    size_t inline_len,
    const zcss_media_env *env);
/* NULL is a no-op. */
void zcss_computed_style_destroy(zcss_computed *style);

typedef struct zcss_cascade_index zcss_cascade_index;

/* Precompile rule buckets for `om`. `om` must outlive the index. `env` may be NULL.
 * Caller owns; zcss_cascade_index_destroy. */
zcss_cascade_index *zcss_cascade_index_create(const zcss_cssom *om, const zcss_media_env *env);
/* NULL is a no-op. */
void zcss_cascade_index_destroy(zcss_cascade_index *index);
/* Compute using a prebuilt index. Same lifetime rules as zcss_compute_style. */
zcss_computed *zcss_cascade_index_compute(
    zcss_cascade_index *index,
    const zcss_dom_vtable *vtable,
    const void *node,
    void *ctx,
    const zcss_computed *parent,
    const char *inline_css,
    size_t inline_len);

/* Compute using a prebuilt index with full CSS Snapshot 2026 options
 * (@container, cq*, @scope implicit root, @starting-style, prefers-color-scheme).
 * `index`, `vtable`, and `node` are required (NULL -> NULL).
 * `opts` may be NULL (defaults). If non-NULL, `opts->struct_size` must be >= sizeof(size_t).
 * If `opts->containers_len > 0` and `opts->containers == NULL`, returns NULL.
 * Caller owns the returned handle; free with zcss_computed_style_destroy. */
zcss_computed *zcss_cascade_index_compute_ex(
    zcss_cascade_index *index,
    const zcss_dom_vtable *vtable,
    const void *node,
    void *ctx,
    const zcss_compute_opts *opts);

/* Query computed sRGB color channels in [0, 1]. Returns ZCSS_OK, ZCSS_ERR_NULL, or ZCSS_ERR_INVALID. */
zcss_status zcss_computed_get_color(
    const zcss_computed *style,
    const char *name,
    size_t name_len,
    float *r,
    float *g,
    float *b,
    float *a);
/* Query computed length in CSS px. Returns ZCSS_OK, ZCSS_ERR_NULL, or ZCSS_ERR_INVALID. */
zcss_status zcss_computed_get_length_px(
    const zcss_computed *style,
    const char *name,
    size_t name_len,
    double *px);
/* Serialize a computed property (including `--*` custom properties).
 * On ZCSS_OK, *out_ptr is allocated; free with zcss_string_destroy. */
zcss_status zcss_computed_get_raw(
    const zcss_computed *style,
    const char *name,
    size_t name_len,
    char **out_ptr,
    size_t *out_len);

#ifdef __cplusplus
}
#endif

#endif /* Z_CSS_H */
