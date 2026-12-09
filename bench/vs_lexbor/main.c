/* Isolated z-css vs lexbor CSS parse harness. Not part of `zig build`. */
#include "z_css.h"

#include <lexbor/css/css.h>

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifndef CLOCK_MONOTONIC
#error "CLOCK_MONOTONIC is required"
#endif

static const int k_warmup = 3;
static const int k_default_iters = 20;

static volatile unsigned long long g_sink;

static const char *k_selectors[] = {
    "div",
    "div.card",
    "div.card.primary",
    "#hero",
    "section > .card",
    "article.item",
    "a.link",
    "html body div",
    "p + span",
    "li ~ li",
    "a[href]",
    "a[href=\"https://example.com\"]",
    "a[href^=\"https\"]",
    "a[href$=\".pdf\"]",
    "a[href*=\"docs\"]",
    "[class~=btn]",
    "[lang|=en]",
    "[title=hello i]",
    "input[type=text]",
    ":root",
    ":empty",
    ":first-child",
    ":last-child",
    ":nth-child(2n+1)",
    ":nth-child(odd)",
    ":nth-child(2n+1 of .x)",
    ":nth-last-child(-n+3)",
    ":is(.a, #b, div)",
    ":where(#id, .foo)",
    ":not(.item)",
    "div:not(#id)",
    ":has(> .item)",
    "div:has(span.note)",
    ".w-1\\/2",
    ".hover\\:bg-red-500:hover",
    ".sm\\:grid-cols-2",
    ".bg-\\[\\#1da1f2\\]",
    ".\\[\\&\\>p\\]\\:mt-4",
    "#id\\:1",
    "section.wrap-12 > .card:nth-child(2n+1)",
    "article#c42.card",
    "div.card > a.link:not(.disabled)",
    "nav a[href^=\"/\"]",
    "form .form-control:focus",
    "ul.menu > li + li",
    "table td:nth-child(3)",
    "*[data-i]",
    "h1, h2.foo, h3",
    ".btn.primary, .btn-lg",
    "main .grid > .cell",
};
static const size_t k_selector_count = sizeof(k_selectors) / sizeof(k_selectors[0]);

static void die(const char *msg) {
    fprintf(stderr, "vs_lexbor: %s\n", msg);
    exit(1);
}

static void *xmalloc(size_t n) {
    void *p = malloc(n);
    if (!p) {
        die("out of memory");
    }
    return p;
}

static char *read_file(const char *path, size_t *out_len) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        fprintf(stderr, "vs_lexbor: cannot open %s: %s\n", path, strerror(errno));
        exit(1);
    }
    if (fseek(f, 0, SEEK_END) != 0) {
        die("fseek failed");
    }
    long n = ftell(f);
    if (n < 0) {
        die("ftell failed");
    }
    if (fseek(f, 0, SEEK_SET) != 0) {
        die("fseek failed");
    }
    char *buf = xmalloc((size_t)n + 1);
    size_t got = fread(buf, 1, (size_t)n, f);
    fclose(f);
    buf[got] = '\0';
    *out_len = got;
    return buf;
}

static double now_s(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        die("clock_gettime failed");
    }
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static int cmp_double(const void *a, const void *b) {
    const double da = *(const double *)a;
    const double db = *(const double *)b;
    if (da < db) {
        return -1;
    }
    if (da > db) {
        return 1;
    }
    return 0;
}

static double median_s(double *samples, int n) {
    qsort(samples, (size_t)n, sizeof(double), cmp_double);
    if ((n % 2) == 1) {
        return samples[n / 2];
    }
    return 0.5 * (samples[n / 2 - 1] + samples[n / 2]);
}

static size_t lexbor_top_rules(const lxb_css_stylesheet_t *sst) {
    if (!sst || !sst->root) {
        return 0;
    }
    const lxb_css_rule_list_t *list = lxb_css_rule_list(sst->root);
    size_t n = 0;
    for (const lxb_css_rule_t *r = list->first; r; r = r->next) {
        n++;
    }
    return n;
}

static size_t lexbor_selector_complexes(const lxb_css_selector_list_t *list) {
    size_t n = 0;
    for (const lxb_css_selector_list_t *p = list; p; p = p->next) {
        n++;
    }
    return n;
}

static lxb_css_parser_t *lexbor_parser_new(void) {
    lxb_css_parser_t *parser = lxb_css_parser_create();
    if (!parser) {
        die("lxb_css_parser_create failed");
    }
    if (lxb_css_parser_init(parser, NULL) != LXB_STATUS_OK) {
        die("lxb_css_parser_init failed");
    }
    return parser;
}

typedef struct {
    const char *name;
    const char *css;
    size_t len;
} Payload;

static void sanity_cssom(const Payload *p) {
    zcss_cssom *om = zcss_cssom_parse(p->css, p->len);
    if (!om) {
        fprintf(stderr, "z-css CSSOM parse failed for %s\n", p->name);
        exit(1);
    }
    const size_t z_rules = zcss_cssom_rule_count(om);

    lxb_css_parser_t *parser = lexbor_parser_new();
    lxb_css_stylesheet_t *sst = lxb_css_stylesheet_parse(
        parser, (const lxb_char_t *)p->css, p->len);
    if (!sst || parser->status != LXB_STATUS_OK) {
        fprintf(stderr, "lexbor stylesheet parse failed for %s (status=%d)\n",
            p->name, (int)parser->status);
        exit(1);
    }
    const size_t l_rules = lexbor_top_rules(sst);

    printf("  %-18s  bytes=%zu\n", p->name, p->len);
    printf("    z-css CSSOM top-level rules:  %zu\n", z_rules);
    printf("    lexbor CSSOM top-level rules: %zu\n", l_rules);

    zcss_cssom_destroy(om);
    lxb_css_stylesheet_destroy(sst, true);
    lxb_css_parser_destroy(parser, true);
}

static void sanity_selectors(void) {
    size_t z_ok = 0;
    size_t l_ok = 0;
    size_t z_complex = 0;
    size_t l_complex = 0;

    lxb_css_parser_t *parser = lexbor_parser_new();
    for (size_t i = 0; i < k_selector_count; i++) {
        const char *s = k_selectors[i];
        const size_t n = strlen(s);

        zcss_selector *sel = zcss_selector_parse(s, n);
        if (sel) {
            z_ok++;
            z_complex++;
            zcss_selector_destroy(sel);
        }

        lxb_css_parser_clean(parser);
        lxb_css_selector_list_t *list = lxb_css_selectors_parse(
            parser, (const lxb_char_t *)s, n);
        if (list && parser->status == LXB_STATUS_OK) {
            l_ok++;
            l_complex += lexbor_selector_complexes(list);
            lxb_css_selector_list_destroy_memory(list);
        }
    }
    lxb_css_parser_destroy(parser, true);

    printf("  selector batch: %zu strings\n", k_selector_count);
    printf("    z-css parsed ok:   %zu / %zu\n", z_ok, k_selector_count);
    printf("    lexbor parsed ok:  %zu / %zu  (complex selectors=%zu)\n",
        l_ok, k_selector_count, l_complex);
    (void)z_complex;
}

static double bench_zcss_cssom(const Payload *p, int iters) {
    for (int i = 0; i < k_warmup; i++) {
        zcss_cssom *om = zcss_cssom_parse(p->css, p->len);
        if (!om) {
            die("z-css CSSOM warmup parse failed");
        }
        g_sink += zcss_cssom_rule_count(om);
        zcss_cssom_destroy(om);
    }
    double *samples = xmalloc((size_t)iters * sizeof(double));
    for (int i = 0; i < iters; i++) {
        const double t0 = now_s();
        zcss_cssom *om = zcss_cssom_parse(p->css, p->len);
        if (!om) {
            die("z-css CSSOM timed parse failed");
        }
        g_sink += zcss_cssom_rule_count(om);
        zcss_cssom_destroy(om);
        samples[i] = now_s() - t0;
    }
    const double med = median_s(samples, iters);
    free(samples);
    return med;
}

static double bench_lexbor_cssom(const Payload *p, int iters) {
    lxb_css_parser_t *parser = lexbor_parser_new();
    for (int i = 0; i < k_warmup; i++) {
        lxb_css_parser_clean(parser);
        lxb_css_stylesheet_t *sst = lxb_css_stylesheet_parse(
            parser, (const lxb_char_t *)p->css, p->len);
        if (!sst) {
            die("lexbor CSSOM warmup parse failed");
        }
        g_sink += lexbor_top_rules(sst);
        lxb_css_stylesheet_destroy(sst, true);
    }
    double *samples = xmalloc((size_t)iters * sizeof(double));
    for (int i = 0; i < iters; i++) {
        const double t0 = now_s();
        lxb_css_parser_clean(parser);
        lxb_css_stylesheet_t *sst = lxb_css_stylesheet_parse(
            parser, (const lxb_char_t *)p->css, p->len);
        if (!sst) {
            die("lexbor CSSOM timed parse failed");
        }
        g_sink += lexbor_top_rules(sst);
        lxb_css_stylesheet_destroy(sst, true);
        samples[i] = now_s() - t0;
    }
    lxb_css_parser_destroy(parser, true);
    const double med = median_s(samples, iters);
    free(samples);
    return med;
}

static double bench_zcss_selectors(int iters) {
    for (int w = 0; w < k_warmup; w++) {
        for (size_t i = 0; i < k_selector_count; i++) {
            zcss_selector *sel = zcss_selector_parse(k_selectors[i], strlen(k_selectors[i]));
            if (sel) {
                g_sink++;
                zcss_selector_destroy(sel);
            }
        }
    }
    double *samples = xmalloc((size_t)iters * sizeof(double));
    for (int n = 0; n < iters; n++) {
        const double t0 = now_s();
        for (size_t i = 0; i < k_selector_count; i++) {
            zcss_selector *sel = zcss_selector_parse(k_selectors[i], strlen(k_selectors[i]));
            if (sel) {
                g_sink++;
                zcss_selector_destroy(sel);
            }
        }
        samples[n] = now_s() - t0;
    }
    const double med = median_s(samples, iters);
    free(samples);
    return med;
}

static double bench_lexbor_selectors(int iters) {
    lxb_css_parser_t *parser = lexbor_parser_new();
    for (int w = 0; w < k_warmup; w++) {
        for (size_t i = 0; i < k_selector_count; i++) {
            lxb_css_parser_clean(parser);
            lxb_css_selector_list_t *list = lxb_css_selectors_parse(
                parser, (const lxb_char_t *)k_selectors[i], strlen(k_selectors[i]));
            if (list) {
                g_sink += lexbor_selector_complexes(list);
                lxb_css_selector_list_destroy_memory(list);
            }
        }
    }
    double *samples = xmalloc((size_t)iters * sizeof(double));
    for (int n = 0; n < iters; n++) {
        const double t0 = now_s();
        for (size_t i = 0; i < k_selector_count; i++) {
            lxb_css_parser_clean(parser);
            lxb_css_selector_list_t *list = lxb_css_selectors_parse(
                parser, (const lxb_char_t *)k_selectors[i], strlen(k_selectors[i]));
            if (list) {
                g_sink += lexbor_selector_complexes(list);
                lxb_css_selector_list_destroy_memory(list);
            }
        }
        samples[n] = now_s() - t0;
    }
    lxb_css_parser_destroy(parser, true);
    const double med = median_s(samples, iters);
    free(samples);
    return med;
}

static void print_cssom_row(const char *payload, size_t bytes, double z_s, double l_s) {
    const double z_ms = z_s * 1e3;
    const double l_ms = l_s * 1e3;
    const double mb = (double)bytes / 1e6;
    const double z_mbs = mb / z_s;
    const double l_mbs = mb / l_s;
    const double ratio = z_s / l_s;
    printf("%-18s  %8.2f  %8.1f    %8.2f  %8.1f    %6.2f%s\n",
        payload, z_ms, z_mbs, l_ms, l_mbs, ratio,
        ratio < 1.0 ? "  (z-css faster)" : "  (lexbor faster)");
}

static void print_sel_row(double z_batch_s, double l_batch_s) {
    const double z_ns = (z_batch_s / (double)k_selector_count) * 1e9;
    const double l_ns = (l_batch_s / (double)k_selector_count) * 1e9;
    const double z_ps = (double)k_selector_count / z_batch_s;
    const double l_ps = (double)k_selector_count / l_batch_s;
    const double ratio = z_batch_s / l_batch_s;
    printf("%-18s  %8.1f  %8.2f    %8.1f  %8.2f    %6.2f%s\n",
        "selector parse", z_ns, z_ps / 1e6, l_ns, l_ps / 1e6, ratio,
        ratio < 1.0 ? "  (z-css faster)" : "  (lexbor faster)");
}

int main(int argc, char **argv) {
    int iters = k_default_iters;
    const char *realworld = NULL;
    const char *gen500k = NULL;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--iters") == 0) {
            if (i + 1 >= argc) {
                die("missing value for --iters");
            }
            iters = atoi(argv[++i]);
            if (iters < 1) {
                iters = 1;
            }
        } else if (strcmp(argv[i], "--realworld") == 0) {
            if (i + 1 >= argc) {
                die("missing value for --realworld");
            }
            realworld = argv[++i];
        } else if (strcmp(argv[i], "--gen500k") == 0) {
            if (i + 1 >= argc) {
                die("missing value for --gen500k");
            }
            gen500k = argv[++i];
        } else if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
            fprintf(stderr,
                "usage: vs_lexbor --realworld path.css --gen500k path.css [--iters N]\n");
            return 0;
        } else {
            fprintf(stderr, "unknown arg: %s\n", argv[i]);
            return 1;
        }
    }
    if (!realworld || !gen500k) {
        die("need --realworld and --gen500k");
    }

    size_t real_len = 0;
    size_t gen_len = 0;
    char *real_css = read_file(realworld, &real_len);
    char *gen_css = read_file(gen500k, &gen_len);
    Payload payloads[2] = {
        { .name = "realworld.css", .css = real_css, .len = real_len },
        { .name = "generated 500KB", .css = gen_css, .len = gen_len },
    };

    printf("z-css vs lexbor  (CLOCK_MONOTONIC, warmup %d, iters %d, median)\n",
        k_warmup, iters);
    printf("selector batch: %zu lists/iter\n\n", k_selector_count);

    printf("== parity (sanity, before timing) ==\n");
    for (int i = 0; i < 2; i++) {
        sanity_cssom(&payloads[i]);
    }
    sanity_selectors();
    printf("\n");

    printf("== CSSOM stylesheet parse (zcss_cssom_parse vs lxb_css_stylesheet_parse) ==\n");
    printf("%-18s  %8s  %8s    %8s  %8s    %s\n",
        "payload", "z-css ms", "MB/s", "lexbor ms", "MB/s", "ratio z/l");
    printf("%-18s  %8s  %8s    %8s  %8s    %s\n",
        "------------------", "--------", "--------", "--------", "--------", "----------");
    for (int i = 0; i < 2; i++) {
        const double z_s = bench_zcss_cssom(&payloads[i], iters);
        const double l_s = bench_lexbor_cssom(&payloads[i], iters);
        print_cssom_row(payloads[i].name, payloads[i].len, z_s, l_s);
    }
    printf("\n");

    printf("== selector list parse (zcss_selector_parse vs lxb_css_selectors_parse) ==\n");
    printf("%-18s  %8s  %8s    %8s  %8s    %s\n",
        "benchmark", "z ns/sel", "M/s", "lxb ns/sel", "M/s", "ratio z/l");
    printf("%-18s  %8s  %8s    %8s  %8s    %s\n",
        "------------------", "--------", "--------", "--------", "--------", "----------");
    {
        const double z_s = bench_zcss_selectors(iters);
        const double l_s = bench_lexbor_selectors(iters);
        print_sel_row(z_s, l_s);
    }
    printf("\n");

    printf("Notes:\n");
    printf("- CSSOM: both parse Syntax + Selectors + typed declarations and free the tree.\n");
    printf("- lexbor reuses one lxb_css_parser_t (cleaned each iter); z-css allocates a full\n");
    printf("  CSSOM handle per zcss_cssom_parse / zcss_selector_parse call.\n");
    printf("- Syntax-only is not 1:1: zcss_parse_stylesheet is a Syntax-3 AST, while lexbor's\n");
    printf("  public CSS entry point always builds a typed stylesheet. Not timed in the table.\n");
    printf("- sink=%llu (dead-code guard)\n", (unsigned long long)g_sink);

    free(real_css);
    free(gen_css);
    return 0;
}
