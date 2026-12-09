#include "z_css.h"
#include <stdio.h>
#include <string.h>

typedef struct CNode {
    const char *tag;
    const char *id;
    const char *cls;
    struct CNode *parent;
    struct CNode *prev;
    struct CNode *next;
    struct CNode *first_child;
} CNode;

static zcss_str str_from(const char *s) {
    zcss_str out;
    out.ptr = s;
    out.len = s ? strlen(s) : 0;
    return out;
}

static zcss_str c_tag(void *ctx, const void *node) {
    (void)ctx;
    return str_from(((const CNode *)node)->tag);
}

static zcss_str c_ns(void *ctx, const void *node) {
    (void)ctx;
    (void)node;
    return str_from("");
}

static zcss_str c_id(void *ctx, const void *node) {
    (void)ctx;
    return str_from(((const CNode *)node)->id);
}

static int c_has_class(void *ctx, const void *node, const char *cls, size_t len) {
    (void)ctx;
    const CNode *n = (const CNode *)node;
    if (!n->cls || !cls) {
        return 0;
    }
    const char *p = n->cls;
    while (*p) {
        while (*p == ' ') {
            p++;
        }
        const char *start = p;
        while (*p && *p != ' ') {
            p++;
        }
        const size_t wlen = (size_t)(p - start);
        if (wlen == len && memcmp(start, cls, len) == 0) {
            return 1;
        }
    }
    return 0;
}

static zcss_str c_attr(void *ctx, const void *node, const char *name, size_t name_len) {
    (void)ctx;
    const CNode *n = (const CNode *)node;
    if (name && name_len == 5 && memcmp(name, "class", 5) == 0) {
        return str_from(n->cls);
    }
    zcss_str missing;
    missing.ptr = NULL;
    missing.len = 0;
    return missing;
}

static const void *c_parent(void *ctx, const void *node) {
    (void)ctx;
    return ((const CNode *)node)->parent;
}

static const void *c_prev(void *ctx, const void *node) {
    (void)ctx;
    return ((const CNode *)node)->prev;
}

static const void *c_next(void *ctx, const void *node) {
    (void)ctx;
    return ((const CNode *)node)->next;
}

static const void *c_first(void *ctx, const void *node) {
    (void)ctx;
    return ((const CNode *)node)->first_child;
}

static int c_empty(void *ctx, const void *node) {
    (void)ctx;
    return ((const CNode *)node)->first_child == NULL ? 1 : 0;
}

static int c_pseudo(void *ctx, const void *node, const char *name, size_t len) {
    (void)ctx;
    (void)node;
    (void)name;
    (void)len;
    return 0;
}

int main(void) {
    zcss_stylesheet_destroy(NULL);
    zcss_selector_destroy(NULL);
    zcss_cssom_destroy(NULL);
    zcss_computed_style_destroy(NULL);
    zcss_tokens_destroy(NULL, 0);
    zcss_string_destroy(NULL, 0);
    if (zcss_stylesheet_rule_count(NULL) != 0) {
        fprintf(stderr, "null rule_count\n");
        return 20;
    }
    if (zcss_selector_matches(NULL, NULL, NULL, NULL) != 0) {
        fprintf(stderr, "null matches\n");
        return 21;
    }
    if (zcss_tokenize(NULL, 0, NULL, NULL) != ZCSS_ERR_NULL) {
        fprintf(stderr, "tokenize null out\n");
        return 22;
    }
    if (zcss_computed_get_color(NULL, "color", 5, NULL, NULL, NULL, NULL) != ZCSS_ERR_NULL) {
        fprintf(stderr, "get_color null\n");
        return 23;
    }
    if (zcss_computed_get_length_px(NULL, "width", 5, NULL) != ZCSS_ERR_NULL) {
        fprintf(stderr, "get_length null\n");
        return 24;
    }
    if (zcss_computed_get_raw(NULL, "color", 5, NULL, NULL) != ZCSS_ERR_NULL) {
        fprintf(stderr, "get_raw null\n");
        return 25;
    }

    zcss_stylesheet *empty_sheet = zcss_parse_stylesheet(NULL, 0);
    if (!empty_sheet) {
        fprintf(stderr, "empty parse failed\n");
        return 26;
    }
    zcss_stylesheet_destroy(empty_sheet);

    static const char corrupt[] = { '{', '{', '{', '{', '{', '\0', (char)0xff, ' ', ':', 'i', 's', '(', ':', 'i', 's', '(' };
    zcss_cssom *bad_om = zcss_cssom_parse(corrupt, sizeof(corrupt));
    if (!bad_om) {
        fprintf(stderr, "corrupt cssom parse failed\n");
        return 27;
    }
    zcss_cssom_destroy(bad_om);

    const char *css = "h1 { color: red; }";
    zcss_stylesheet *sheet = zcss_parse_stylesheet(css, strlen(css));
    if (!sheet) {
        fprintf(stderr, "parse failed\n");
        return 1;
    }
    const size_t n = zcss_stylesheet_rule_count(sheet);
    const char *src = NULL;
    size_t src_len = 0;
    if (zcss_stylesheet_source(sheet, &src, &src_len) != ZCSS_OK) {
        zcss_stylesheet_destroy(sheet);
        return 2;
    }
    zcss_stylesheet_destroy(sheet);

    zcss_token *tokens = NULL;
    size_t ntok = 0;
    if (zcss_tokenize(css, strlen(css), &tokens, &ntok) != ZCSS_OK) {
        return 3;
    }
    zcss_tokens_destroy(tokens, ntok);

    if (n != 1) {
        fprintf(stderr, "expected 1 rule, got %zu\n", n);
        return 4;
    }

    CNode section;
    CNode p;
    memset(&section, 0, sizeof(section));
    memset(&p, 0, sizeof(p));
    section.tag = "section";
    p.tag = "p";
    p.cls = "item";
    p.parent = &section;
    section.first_child = &p;

    zcss_dom_vtable vt;
    memset(&vt, 0, sizeof(vt));
    vt.tag_name = c_tag;
    vt.namespace_uri = c_ns;
    vt.id = c_id;
    vt.has_class = c_has_class;
    vt.get_attribute = c_attr;
    vt.parent_element = c_parent;
    vt.prev_element_sibling = c_prev;
    vt.next_element_sibling = c_next;
    vt.first_element_child = c_first;
    vt.is_empty = c_empty;
    vt.matches_pseudo_class = c_pseudo;

    const char *sel_src = "section > .item";
    zcss_selector *sel = zcss_selector_parse(sel_src, strlen(sel_src));
    if (!sel) {
        fprintf(stderr, "selector parse failed\n");
        return 5;
    }
    uint32_t a = 0;
    uint32_t b = 0;
    uint32_t c = 0;
    if (zcss_selector_specificity(sel, &a, &b, &c) != ZCSS_OK) {
        zcss_selector_destroy(sel);
        return 6;
    }
    if (a != 0 || b != 1 || c != 1) {
        fprintf(stderr, "unexpected specificity (%u, %u, %u)\n", a, b, c);
        zcss_selector_destroy(sel);
        return 7;
    }
    if (zcss_selector_matches(sel, &vt, &p, NULL) != 1) {
        fprintf(stderr, "expected match on p.item\n");
        zcss_selector_destroy(sel);
        return 8;
    }
    if (zcss_selector_matches(sel, &vt, &section, NULL) != 0) {
        fprintf(stderr, "section should not match section > .item\n");
        zcss_selector_destroy(sel);
        return 9;
    }
    zcss_selector_destroy(sel);

    const char *om_src = "div { margin: 1px 2px; color: red; }";
    zcss_cssom *om = zcss_cssom_parse(om_src, strlen(om_src));
    if (!om) {
        fprintf(stderr, "cssom parse failed\n");
        return 10;
    }
    if (zcss_cssom_rule_count(om) != 1) {
        zcss_cssom_destroy(om);
        return 11;
    }
    char *serialized = NULL;
    size_t slen = 0;
    if (zcss_cssom_serialize(om, &serialized, &slen) != ZCSS_OK || !serialized) {
        zcss_cssom_destroy(om);
        return 12;
    }
    if (!strstr(serialized, "margin-top") || !strstr(serialized, "color")) {
        fprintf(stderr, "serialize missing properties: %s\n", serialized);
        zcss_string_destroy(serialized, slen);
        zcss_cssom_destroy(om);
        return 13;
    }
    zcss_string_destroy(serialized, slen);
    zcss_cssom_destroy(om);

    const char *comp_css = "p.item { color: red; width: 10px; }";
    zcss_cssom *comp_om = zcss_cssom_parse(comp_css, strlen(comp_css));
    if (!comp_om) {
        fprintf(stderr, "compute cssom parse failed\n");
        return 14;
    }
    zcss_computed *st = zcss_compute_style(comp_om, &vt, &p, NULL, NULL, NULL, 0, NULL);
    if (!st) {
        fprintf(stderr, "compute style failed\n");
        zcss_cssom_destroy(comp_om);
        return 15;
    }
    float cr = 0, cg = 0, cb = 0, ca = 0;
    if (zcss_computed_get_color(st, "color", 5, &cr, &cg, &cb, &ca) != ZCSS_OK || cr < 0.9f) {
        fprintf(stderr, "expected computed color red, got %f %f %f %f\n", cr, cg, cb, ca);
        zcss_computed_style_destroy(st);
        zcss_cssom_destroy(comp_om);
        return 16;
    }
    double px = 0;
    if (zcss_computed_get_length_px(st, "width", 5, &px) != ZCSS_OK || px != 10.0) {
        fprintf(stderr, "expected computed width 10px, got %f\n", px);
        zcss_computed_style_destroy(st);
        zcss_cssom_destroy(comp_om);
        return 17;
    }
    char *raw = NULL;
    size_t raw_len = 0;
    if (zcss_computed_get_raw(st, "color", 5, &raw, &raw_len) != ZCSS_OK || !raw) {
        fprintf(stderr, "computed get_raw failed\n");
        zcss_computed_style_destroy(st);
        zcss_cssom_destroy(comp_om);
        return 18;
    }
    zcss_string_destroy(raw, raw_len);
    zcss_computed_style_destroy(st);

    zcss_cascade_index_destroy(NULL);
    zcss_cascade_index *idx = zcss_cascade_index_create(comp_om, NULL);
    if (!idx) {
        fprintf(stderr, "cascade index create failed\n");
        zcss_cssom_destroy(comp_om);
        return 19;
    }
    zcss_computed *st2 = zcss_cascade_index_compute(idx, &vt, &p, NULL, NULL, NULL, 0);
    if (!st2) {
        fprintf(stderr, "cascade index compute failed\n");
        zcss_cascade_index_destroy(idx);
        zcss_cssom_destroy(comp_om);
        return 28;
    }
    cr = 0;
    if (zcss_computed_get_color(st2, "color", 5, &cr, &cg, &cb, &ca) != ZCSS_OK || cr < 0.9f) {
        fprintf(stderr, "index computed color expected red\n");
        zcss_computed_style_destroy(st2);
        zcss_cascade_index_destroy(idx);
        zcss_cssom_destroy(comp_om);
        return 29;
    }
    zcss_computed_style_destroy(st2);
    zcss_cascade_index_destroy(idx);
    zcss_cssom_destroy(comp_om);

    /* ABI 1.0: version macros and runtime string */
    if (ZCSS_VERSION_MAJOR != 1 || ZCSS_VERSION_MINOR != 0 || ZCSS_VERSION_PATCH != 0) {
        fprintf(stderr, "unexpected version macros\n");
        return 30;
    }
    if (strcmp(zcss_version(), "1.0.0") != 0) {
        fprintf(stderr, "unexpected zcss_version: %s\n", zcss_version());
        return 31;
    }

    /* ABI 1.0: compute_ex with @property + @container + @scope + @starting-style + light-dark() */
    const char *modern_css =
        "@property --pad { syntax: '<length>'; inherits: false; initial-value: 8px; }\n"
        ".card { color-scheme: light dark; }\n"
        "@scope (.card) to (.stop) {\n"
        "  .item {\n"
        "    color: light-dark(rgb(10 20 30), rgb(240 230 220));\n"
        "    padding-left: var(--pad);\n"
        "    opacity: 1;\n"
        "    @starting-style { opacity: 0; }\n"
        "  }\n"
        "}\n"
        "@container panel (width >= 400px) {\n"
        "  .item { width: 50cqw; }\n"
        "}\n";
    zcss_cssom *mod_om = zcss_cssom_parse(modern_css, strlen(modern_css));
    if (!mod_om) {
        fprintf(stderr, "modern cssom parse failed\n");
        return 32;
    }
    zcss_cascade_index *mod_idx = zcss_cascade_index_create(mod_om, NULL);
    if (!mod_idx) {
        fprintf(stderr, "modern cascade index failed\n");
        zcss_cssom_destroy(mod_om);
        return 33;
    }

    /* Negative NULL / bad struct_size checks on compute_ex */
    if (zcss_cascade_index_compute_ex(NULL, &vt, &p, NULL, NULL) != NULL) {
        fprintf(stderr, "compute_ex null index should fail\n");
        return 34;
    }
    zcss_compute_opts bad_opts;
    memset(&bad_opts, 0, sizeof(bad_opts));
    if (zcss_cascade_index_compute_ex(mod_idx, &vt, &p, NULL, &bad_opts) != NULL) {
        fprintf(stderr, "compute_ex struct_size=0 should fail\n");
        return 35;
    }
    bad_opts.struct_size = sizeof(bad_opts);
    bad_opts.containers = NULL;
    bad_opts.containers_len = 1;
    if (zcss_cascade_index_compute_ex(mod_idx, &vt, &p, NULL, &bad_opts) != NULL) {
        fprintf(stderr, "compute_ex null containers with len>0 should fail\n");
        return 36;
    }

    CNode card;
    CNode item;
    memset(&card, 0, sizeof(card));
    memset(&item, 0, sizeof(item));
    card.tag = "div";
    card.cls = "card";
    item.tag = "p";
    item.cls = "item";
    item.parent = &card;
    card.first_child = &item;

    zcss_compute_opts card_opts;
    memset(&card_opts, 0, sizeof(card_opts));
    card_opts.struct_size = sizeof(card_opts);
    card_opts.prefers_color_scheme = ZCSS_SCHEME_DARK;
    zcss_computed *card_st = zcss_cascade_index_compute_ex(mod_idx, &vt, &card, NULL, &card_opts);
    if (!card_st) {
        fprintf(stderr, "card compute_ex failed\n");
        return 37;
    }

    zcss_container_ancestor anc;
    memset(&anc, 0, sizeof(anc));
    anc.name = "panel";
    anc.name_len = 5;
    anc.container_type = ZCSS_CONTAINER_INLINE_SIZE;
    anc.width_px = 500.0;
    anc.height_px = -1.0;
    anc.style = card_st;

    zcss_compute_opts item_opts;
    memset(&item_opts, 0, sizeof(item_opts));
    item_opts.struct_size = sizeof(item_opts);
    item_opts.parent = card_st;
    item_opts.starting_style = 1;
    item_opts.prefers_color_scheme = ZCSS_SCHEME_DARK;
    item_opts.containers = &anc;
    item_opts.containers_len = 1;

    zcss_computed *item_st = zcss_cascade_index_compute_ex(mod_idx, &vt, &item, NULL, &item_opts);
    if (!item_st) {
        fprintf(stderr, "item compute_ex failed\n");
        return 38;
    }
    /* light-dark() with inherited color-scheme: light dark + ZCSS_SCHEME_DARK -> rgb(240 230 220) */
    if (zcss_computed_get_color(item_st, "color", 5, &cr, &cg, &cb, &ca) != ZCSS_OK || cr < 0.9f) {
        fprintf(stderr, "expected dark light-dark color, got %f %f %f %f\n", cr, cg, cb, ca);
        return 39;
    }
    /* @container panel (width >= 400px) + 50cqw of 500px -> 250px */
    if (zcss_computed_get_length_px(item_st, "width", 5, &px) != ZCSS_OK || px != 250.0) {
        fprintf(stderr, "expected 250px from 50cqw, got %f\n", px);
        return 40;
    }
    /* @property --pad initial-value 8px */
    if (zcss_computed_get_length_px(item_st, "padding-left", 12, &px) != ZCSS_OK || px != 8.0) {
        fprintf(stderr, "expected 8px from @property --pad, got %f\n", px);
        return 41;
    }
    /* @starting-style opacity: 0 */
    char *op_raw = NULL;
    size_t op_len = 0;
    if (zcss_computed_get_raw(item_st, "opacity", 7, &op_raw, &op_len) != ZCSS_OK || !op_raw || op_len != 1 || memcmp(op_raw, "0", 1) != 0) {
        fprintf(stderr, "expected starting-style opacity 0, got len=%zu\n", op_len);
        return 42;
    }
    zcss_string_destroy(op_raw, op_len);
    /* Zero-length property lookup returns ZCSS_ERR_INVALID safely */
    if (zcss_computed_get_length_px(item_st, "", 0, &px) != ZCSS_ERR_INVALID) {
        fprintf(stderr, "expected ZCSS_ERR_INVALID for empty prop name\n");
        return 43;
    }

    zcss_computed_style_destroy(item_st);
    zcss_computed_style_destroy(card_st);
    zcss_cascade_index_destroy(mod_idx);
    zcss_cssom_destroy(mod_om);
    return 0;
}
