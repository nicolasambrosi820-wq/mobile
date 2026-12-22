#include "polish.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static inline float cl(float v, float a, float b) { return v < a ? a : v > b ? b : v; }
static inline int ci(int v, int a, int b) { return v < a ? a : v > b ? b : v; }

/* Minimo o massimo su una finestra quadrata, prima in orizzontale poi in verticale. */
static void morph(const float *s, float *d, float *t, int w, int h, int r, int mx) {
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        float v = s[y * w + x];
        for (int k = -r; k <= r; k++) { float q = s[y * w + ci(x + k, 0, w - 1)]; if (mx ? q > v : q < v) v = q; }
        t[y * w + x] = v;
    }
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        float v = t[y * w + x];
        for (int k = -r; k <= r; k++) { float q = t[ci(y + k, 0, h - 1) * w + x]; if (mx ? q > v : q < v) v = q; }
        d[y * w + x] = v;
    }
}

static void blur(float *a, float *t, int w, int h, int r) {
    float n = 1.f / (2 * r + 1);
    for (int y = 0; y < h; y++) {
        float *p = a + y * w, s = 0;
        for (int k = -r; k <= r; k++) s += p[ci(k, 0, w - 1)];
        for (int x = 0; x < w; x++) { t[y * w + x] = s * n; s += p[ci(x + r + 1, 0, w - 1)] - p[ci(x - r, 0, w - 1)]; }
    }
    for (int x = 0; x < w; x++) {
        float s = 0;
        for (int k = -r; k <= r; k++) s += t[ci(k, 0, h - 1) * w + x];
        for (int y = 0; y < h; y++) { a[y * w + x] = s * n; s += t[ci(y + r + 1, 0, h - 1) * w + x] - t[ci(y - r, 0, h - 1) * w + x]; }
    }
}

/* Riempie i punti segnati con la media dei vicini buoni, dal bordo verso il centro. */
static void fill(float *c[3], uint8_t *bad, int w, int h, int passes) {
    int n = w * h;
    uint8_t *next = malloc(n);
    if (!next) return;
    for (int it = 0; it < passes; it++) {
        int left = 0;
        memcpy(next, bad, n);
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            int i = y * w + x;
            if (!bad[i]) continue;
            float s[3] = {0, 0, 0}, m = 0;
            for (int dy = -2; dy <= 2; dy++) for (int dx = -2; dx <= 2; dx++) {
                int xx = x + dx, yy = y + dy;
                if (xx < 0 || yy < 0 || xx >= w || yy >= h || bad[yy * w + xx]) continue;
                float g = 1.f / (1 + dx * dx + dy * dy);
                for (int k = 0; k < 3; k++) s[k] += c[k][yy * w + xx] * g;
                m += g;
            }
            if (m > 0) { for (int k = 0; k < 3; k++) c[k][i] = s[k] / m; next[i] = 0; } else left++;
        }
        memcpy(bad, next, n);
        if (!left) break;
    }
    free(next);
}

/* Liscia le superfici e lascia fermi i bordi. */
static int smooth(float *c[3], int w, int h, int r, float sigma) {
    int n = w * h;
    float *o = malloc(sizeof(float) * n * 3), lut[1024];
    if (!o) return 1;
    for (int i = 0; i < 1024; i++) { float d = i * 0.25f; lut[i] = expf(-d * d / (2 * sigma * sigma)); }
    float sp[17][17];
    for (int a = -r; a <= r; a++) for (int b = -r; b <= r; b++) sp[a + r][b + r] = expf(-(a * a + b * b) / (0.7f * r * r));
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int i = y * w + x;
        float c0 = c[0][i], c1 = c[1][i], c2 = c[2][i], s0 = 0, s1 = 0, s2 = 0, m = 0;
        for (int dy = -r; dy <= r; dy++) {
            int yy = y + dy;
            if (yy < 0 || yy >= h) continue;
            for (int dx = -r; dx <= r; dx++) {
                int xx = x + dx;
                if (xx < 0 || xx >= w) continue;
                int j = yy * w + xx;
                float a = c[0][j], b = c[1][j], e = c[2][j];
                float d = (fabsf(a - c0) + fabsf(b - c1) + fabsf(e - c2)) * 0.5f;
                float g = lut[ci((int)(d * 4), 0, 1023)] * sp[dy + r][dx + r];
                s0 += a * g; s1 += b * g; s2 += e * g; m += g;
            }
        }
        o[i] = s0 / m; o[n + i] = s1 / m; o[2 * n + i] = s2 / m;
    }
    for (int k = 0; k < 3; k++) memcpy(c[k], o + k * n, sizeof(float) * n);
    free(o);
    return 0;
}

int polish_card(uint8_t *px, int w, int h) {
    if (w < 64 || h < 64) return 1;
    int n = w * h, bad_alloc = 0;
    float *buf = malloc(sizeof(float) * n * 8);
    uint8_t *bad = calloc(n, 1), *seen = calloc(n, 1);
    int *queue = malloc(sizeof(int) * n);
    if (!buf || !bad || !seen || !queue) { free(buf); free(bad); free(seen); free(queue); return 1; }
    float *c[3] = {buf, buf + n, buf + 2 * n}, *l = buf + 3 * n, *a = buf + 4 * n, *b = buf + 5 * n, *t = buf + 6 * n, *e = buf + 7 * n;
    float unit = w / 1000.f;

    /* 1. Bordo e angoli: fuori dalla sagoma arrotondata c'è il tavolo. Si ricopia il punto della tessera più vicino. */
    float in = cl(6 * unit, 2, 24), rad = 46 * unit;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        float X = cl(x, in, w - 1 - in), Y = cl(y, in, h - 1 - in);
        float cx = cl(X, in + rad, w - 1 - in - rad), cy = cl(Y, in + rad, h - 1 - in - rad);
        float dx = X - cx, dy = Y - cy, d = sqrtf(dx * dx + dy * dy);
        if (d > rad) { X = cx + dx * rad / d; Y = cy + dy * rad / d; }
        const uint8_t *p = px + ((int)Y * w + (int)X) * 4;
        for (int k = 0; k < 3; k++) c[k][y * w + x] = p[k];
    }

    /* 2. Bianco: le zone chiare e poco colorate della tessera diventano bianche davvero. */
    int hist[3][256] = {{0}}, all[256] = {0}, paper = 0;
    for (int i = 0; i < n; i++) all[(int)((c[0][i] + 2 * c[1][i] + c[2][i]) / 4)]++;
    int top = 255, acc = 0;
    while (top > 1 && (acc += all[top]) < n / 100) top--;
    for (int i = 0; i < n; i++) {
        float hi = fmaxf(c[0][i], fmaxf(c[1][i], c[2][i])), lo = fminf(c[0][i], fminf(c[1][i], c[2][i]));
        if (hi > top * 0.8f && (hi - lo) < hi * 0.3f) { paper++; for (int k = 0; k < 3; k++) hist[k][(int)c[k][i]]++; }
    }
    float gain[3] = {1, 1, 1};
    int white_ok = 1;
    if (paper > n / 40) {
        float mid[3];
        for (int k = 0; k < 3; k++) { int m = 0, v = 0; while (v < 255 && (m += hist[k][v]) < paper / 2) v++; mid[k] = fmaxf(v, 1); }
        /* Una lampada ingiallisce il bianco. Se invece la zona chiara è azzurra, verde o rosa è il colore della tessera: resta com'è. */
        float spread = fmaxf(mid[0], fmaxf(mid[1], mid[2])) - fminf(mid[0], fminf(mid[1], mid[2]));
        white_ok = spread < 9 || (mid[0] >= mid[1] - 3 && mid[1] >= mid[2] - 3 && (mid[0] - mid[1]) < (mid[1] - mid[2]) * 1.6f + 6);
        for (int k = 0; k < 3; k++) gain[k] = white_ok ? cl(249.f / mid[k], 0.9f, 1.9f) : cl(236.f / fmaxf(mid[0], fmaxf(mid[1], mid[2])), 1.f, 1.35f);
        /* Una tessera grigia non deve diventare bianca: la luce sale al massimo di un quarto. */
        float least = fminf(gain[0], fminf(gain[1], gain[2]));
        if (least > 1.25f) for (int k = 0; k < 3; k++) gain[k] *= 1.25f / least;
        if (mid[0] * gain[0] < 235) white_ok = 0;
    } else {
        float g = cl(240.f / fmaxf(top, 1), 1.f, 1.35f);
        gain[0] = gain[1] = gain[2] = g;
    }
    /* Sui colori pieni la correzione è più leggera, altrimenti cambiano tinta. */
    float even = powf(gain[0] * gain[1] * gain[2], 1.f / 3);
    for (int i = 0; i < n; i++) {
        float hi = fmaxf(c[0][i], fmaxf(c[1][i], c[2][i])), lo = fminf(c[0][i], fminf(c[1][i], c[2][i]));
        float sat = hi > 1 ? (hi - lo) / hi : 0, m = cl((sat - 0.3f) / 0.3f, 0, 1) * 0.62f;
        for (int k = 0; k < 3; k++) c[k][i] = cl(c[k][i] * (gain[k] * (1 - m) + even * m), 0, 255);
    }

    /* 3. Graffi: sono luce bianca riflessa in più, quindi si tolgono sottraendola. Il disegno sotto non cambia. */
    for (int turn = 0; turn < 3; turn++) {
        int r = ci((int)((turn == 0 ? 2.2f : turn == 1 ? 4.f : 2.8f) * unit + .5f), 1, 9);
        for (int i = 0; i < n; i++) l[i] = 0.3f * c[0][i] + 0.59f * c[1][i] + 0.11f * c[2][i];
        morph(l, a, t, w, h, r, 0); morph(a, b, t, w, h, r, 1);
        for (int i = 0; i < n; i++) e[i] = l[i] - b[i];
        /* Vicino a un bordo forte ci sono lettere e disegni: lì si va piano. */
        morph(l, a, t, w, h, 2, 1); morph(l, b, t, w, h, 2, 0);
        for (int i = 0; i < n; i++) a[i] = cl((a[i] - b[i] - 45.f) / 25.f, 0, 1);
        morph(a, b, t, w, h, 2, 1);
        blur(b, t, w, h, 2);
        for (int i = 0; i < n; i++) {
            float d = e[i] * cl((60.f - e[i]) / 20.f, 0, 1) * (1 - b[i]) * cl((190.f - l[i]) / 40.f, 0, 1);  /* sul bianco i graffi non si vedono */
            for (int k = 0; k < 3; k++) c[k][i] = fmaxf(0, c[k][i] - d);
        }
    }

    /* 4. Puntini di sporco: macchie piccole e isolate. */
    for (int i = 0; i < n; i++) l[i] = 0.3f * c[0][i] + 0.59f * c[1][i] + 0.11f * c[2][i];
    memcpy(a, l, sizeof(float) * n);
    blur(a, t, w, h, ci((int)(18 * unit), 6, 60));
    for (int dark = 0; dark < 2; dark++) {
    /* Prima i puntini scuri sul chiaro, poi quelli chiari sullo scuro. */
    memset(seen, 0, n);
    for (int i = 0; i < n; i++) e[i] = dark ? (l[i] > a[i] + 22 && a[i] < 150) : (l[i] < 205 && l[i] < a[i] - 14);
    int maxArea = (int)((dark ? 45 : 190) * unit * unit), gap = (int)(15 * unit);
    for (int s = 0; s < n; s++) {
        if (!e[s] || seen[s]) continue;
        int q = 0, z = 0, x0 = w, x1 = 0, y0 = h, y1 = 0;
        queue[z++] = s; seen[s] = 1;
        while (q < z) {
            int i = queue[q++], x = i % w, y = i / w;
            if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y;
            for (int dy = -1; dy <= 1; dy++) for (int dx = -1; dx <= 1; dx++) {
                int xx = x + dx, yy = y + dy;
                if (xx < 0 || yy < 0 || xx >= w || yy >= h) continue;
                int j = yy * w + xx;
                if (e[j] && !seen[j]) { seen[j] = 1; queue[z++] = j; }
            }
        }
        if (z > maxArea) continue;
        /* Isolata: intorno c'è solo fondo. */
        int others = 0, around = 0, light = 0;
        for (int y = ci(y0 - gap, 0, h - 1); y <= ci(y1 + gap, 0, h - 1); y++) for (int x = ci(x0 - gap, 0, w - 1); x <= ci(x1 + gap, 0, w - 1); x++) {
            int j = y * w + x, inside = x >= x0 - 2 && x <= x1 + 2 && y >= y0 - 2 && y <= y1 + 2;
            if (inside) continue;
            around++; if (dark ? l[j] > a[j] + 16 : l[j] < 238) others++; if (dark ? l[j] < 170 : l[j] > 215) light++;
        }
        if (others > around / 60 || light < around * 9 / 10) continue;
        int grow = ci((int)(4 * unit), 2, 10);
        for (int y = ci(y0 - grow, 0, h - 1); y <= ci(y1 + grow, 0, h - 1); y++) for (int x = ci(x0 - grow, 0, w - 1); x <= ci(x1 + grow, 0, w - 1); x++) bad[y * w + x] = 1;
    }
    }
    fill(c, bad, w, h, 40);

    /* 5. Superfici lisce, come stampate. */
    int sr = ci((int)(4 * unit + .5f), 2, 8);
    bad_alloc |= smooth(c, w, h, sr, 12); bad_alloc |= smooth(c, w, h, sr, 9); bad_alloc |= smooth(c, w, h, sr, 7);

    /* 6. Bordi netti: ogni pixel di un bordo va verso il lato a cui somiglia di più. */
    for (int turn = 0; turn < 2; turn++) {
        for (int i = 0; i < n; i++) l[i] = 0.3f * c[0][i] + 0.59f * c[1][i] + 0.11f * c[2][i];
        for (int k = 0; k < 3; k++) memcpy((k == 0 ? a : k == 1 ? b : t), c[k], sizeof(float) * n);
        const float *src[3] = {a, b, t};
        for (int y = 2; y < h - 2; y++) for (int x = 2; x < w - 2; x++) {
            int i = y * w + x, hiI = i, loI = i;
            for (int dy = -2; dy <= 2; dy++) for (int dx = -2; dx <= 2; dx++) {
                int j = i + dy * w + dx;
                if (l[j] > l[hiI]) hiI = j;
                if (l[j] < l[loI]) loI = j;
            }
            float span = l[hiI] - l[loI];
            if (span < 26) continue;
            float p = (l[i] - l[loI]) / span, s = p * p * (3 - 2 * p), k = cl((span - 26) / 40, 0, 1) * 0.75f;
            for (int q = 0; q < 3; q++) c[q][i] = src[q][i] * (1 - k) + (src[q][loI] * (1 - s) + src[q][hiI] * s) * k;
        }
    }

    /* 7. Colori un po' più pieni, bianchi puliti. */
    for (int i = 0; i < n; i++) {
        float g = 0.3f * c[0][i] + 0.59f * c[1][i] + 0.11f * c[2][i];
        float hi = fmaxf(c[0][i], fmaxf(c[1][i], c[2][i])), lo = fminf(c[0][i], fminf(c[1][i], c[2][i]));
        float white = cl((lo - 205) / 30, 0, 1) * cl(1 - (hi - lo - 10) / 22, 0, 1);
        if (!white_ok) white = 0;
        for (int k = 0; k < 3; k++) {
            float v = g + (c[k][i] - g) * 1.08f;
            v = 255 * (0.82f * (v / 255) + 0.18f * (v / 255) * (v / 255) * (3 - 2 * v / 255));
            v += (252 - v) * white;
            px[i * 4 + k] = (uint8_t)cl(v + .5f, 0, 255);
        }
        px[i * 4 + 3] = 255;
    }
    free(buf); free(bad); free(seen); free(queue);
    return bad_alloc;
}

static void strip(const uint8_t *px, int w, int h, int x0, int x1, int y0, int y1, float o[3]) {
    float m = 0; o[0] = o[1] = o[2] = 0;
    for (int y = ci(y0, 0, h - 1); y <= ci(y1, 0, h - 1); y++) for (int x = ci(x0, 0, w - 1); x <= ci(x1, 0, w - 1); x++) {
        for (int k = 0; k < 3; k++) o[k] += px[(y * w + x) * 4 + k];
        m++;
    }
    for (int k = 0; k < 3; k++) o[k] /= m > 0 ? m : 1;
}

void cover_box(uint8_t *px, int w, int h, int x, int y, int bw, int bh) {
    int x0 = ci(x, 4, w - 6), x1 = ci(x + bw, x0 + 1, w - 5), y0 = ci(y, 4, h - 6), y1 = ci(y + bh, y0 + 1, h - 5);
    int cw = x1 - x0 + 1, ch = y1 - y0 + 1;
    float *T = malloc(sizeof(float) * 3 * (cw * 2 + ch * 2));
    if (!T) return;
    float *B = T + 3 * cw, *L = B + 3 * cw, *R = L + 3 * ch;
    for (int i = 0; i < cw; i++) { strip(px, w, h, x0 + i - 6, x0 + i + 6, y0 - 5, y0 - 1, T + 3 * i); strip(px, w, h, x0 + i - 6, x0 + i + 6, y1 + 1, y1 + 5, B + 3 * i); }
    for (int i = 0; i < ch; i++) { strip(px, w, h, x0 - 5, x0 - 1, y0 + i - 6, y0 + i + 6, L + 3 * i); strip(px, w, h, x1 + 1, x1 + 5, y0 + i - 6, y0 + i + 6, R + 3 * i); }
    for (int j = 0; j < ch; j++) for (int i = 0; i < cw; i++) {
        float a = 1.f / (j + 1), b = 1.f / (ch - j), c = 1.f / (i + 1), d = 1.f / (cw - i), m = a + b + c + d;
        for (int k = 0; k < 3; k++)
            px[((y0 + j) * w + x0 + i) * 4 + k] = (uint8_t)cl((T[3 * i + k] * a + B[3 * i + k] * b + L[3 * j + k] * c + R[3 * j + k] * d) / m + .5f, 0, 255);
    }
    free(T);
}
