/* Minimal C consumer: parse CSSOM, CascadeIndex, print computed color/width. */
#include "z_css.h"
#include <stdio.h>
#include <string.h>

typedef struct Node {
    const char *tag;
    const char *id;
    const char *cls;
} Node;

static zcss_str str_from(const char *s) {
    zcss_str out;
    out.ptr = s;
    out.len = s ? strlen(s) : 0;
    return out;
}

static zcss_str c_tag(void *ctx, const void *node) {
    (void)ctx;
    return str_from(((const Node *)node)->tag);
}

static zcss_str c_ns(void *ctx, const void *node) {
    (void)ctx;
    (void)node;
    return str_from("");
}

static zcss_str c_id(void *ctx, const void *node) {
    (void)ctx;
    return str_from(((const Node *)node)->id);
}

static int c_has_class(void *ctx, const void *node, const char *cls, size_t len) {
    (void)ctx;
    const Node *n = (const Node *)node;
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
    const Node *n = (const Node *)node;
    if (name && name_len == 5 && memcmp(name, "class", 5) == 0) {
        return str_from(n->cls);
    }
    zcss_str missing;
    missing.ptr = NULL;
    missing.len = 0;
    return missing;
}

static const void *c_none(void *ctx, const void *node) {
    (void)ctx;
    (void)node;
    return NULL;
}

static int c_true(void *ctx, const void *node) {
    (void)ctx;
    (void)node;
    return 1;
}

static int c_pseudo(void *ctx, const void *node, const char *name, size_t len) {
    (void)ctx;
    (void)node;
    (void)name;
    (void)len;
    return 0;
}

int main(void) {
    const char *css = "div.card { color: tomato; width: 24px; }";
    zcss_cssom *om = zcss_cssom_parse(css, strlen(css));
    if (!om) {
        fprintf(stderr, "parse failed\n");
        return 1;
    }

    zcss_cascade_index *idx = zcss_cascade_index_create(om, NULL);
    if (!idx) {
        fprintf(stderr, "index failed\n");
        zcss_cssom_destroy(om);
        return 1;
    }

    Node node = { .tag = "div", .id = "", .cls = "card" };
    zcss_dom_vtable vt = {
        .tag_name = c_tag,
        .namespace_uri = c_ns,
        .id = c_id,
        .has_class = c_has_class,
        .get_attribute = c_attr,
        .parent_element = c_none,
        .prev_element_sibling = c_none,
        .next_element_sibling = c_none,
        .first_element_child = c_none,
        .is_empty = c_true,
        .matches_pseudo_class = c_pseudo,
    };

    zcss_computed *st = zcss_cascade_index_compute(idx, &vt, &node, NULL, NULL, NULL, 0);
    if (!st) {
        fprintf(stderr, "compute failed\n");
        zcss_cascade_index_destroy(idx);
        zcss_cssom_destroy(om);
        return 1;
    }

    float r = 0, g = 0, b = 0, a = 0;
    if (zcss_computed_get_color(st, "color", 5, &r, &g, &b, &a) != ZCSS_OK) {
        fprintf(stderr, "color failed\n");
        zcss_computed_style_destroy(st);
        zcss_cascade_index_destroy(idx);
        zcss_cssom_destroy(om);
        return 1;
    }
    double width = 0;
    if (zcss_computed_get_length_px(st, "width", 5, &width) != ZCSS_OK) {
        fprintf(stderr, "width failed\n");
        zcss_computed_style_destroy(st);
        zcss_cascade_index_destroy(idx);
        zcss_cssom_destroy(om);
        return 1;
    }

    printf("color: rgb(%.0f %.0f %.0f / %.2f)\n", r * 255.0, g * 255.0, b * 255.0, a);
    printf("width: %.0fpx\n", width);

    zcss_computed_style_destroy(st);
    zcss_cascade_index_destroy(idx);
    zcss_cssom_destroy(om);
    return 0;
}
