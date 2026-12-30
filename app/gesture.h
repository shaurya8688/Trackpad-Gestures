// Gesture recognition: plain C, no macOS dependencies. x and y run 0..1, y = 0 at the bottom.
#include <math.h>
#include <string.h>

#define PAD_ASPECT  1.55   // trackpad width / height
#define ZONE_LOW    0.37   // taps are sorted into a 3 x 3 grid at these lines
#define ZONE_HIGH   0.63
#define SHAPES      4
#define SHAPE_PTS   64
#define SHAPE_MATCH 0.115  // how closely a drawing must match (0 = identical)
#define ONE_MATCH   0.085  // one finger also moves the pointer, so be stricter: closer match...
#define ONE_MIN     0.32   // ...and a bigger drawing
#define MAX_PATH    512

typedef struct { double x, y; } Pt;
typedef struct { int used, closed; Pt p[SHAPE_PTS]; } Shape;

typedef struct {
    int leftEdge, rightEdge;                    // which edge strips are in use
    int slideFingers, tapFingers, extraFingers, shapeFingers;
    int tapDouble;                              // zone taps need two quick taps
    double edgeWidth;                           // strip width (share of trackpad width)
    double slideStep;                           // slide distance per notch (smaller = faster)
    double tapTime;                             // longest tap, in seconds
    double shapeMin;                            // smallest drawing (share of trackpad height)
    Shape shape[SHAPES];
} Config;

typedef enum { G_RIGHT_UP, G_RIGHT_DOWN, G_LEFT_UP, G_LEFT_DOWN,
               G_ZONE,                          // + 0..8, top-left to bottom-right
               G_EXTRA = G_ZONE + 9, G_SHAPE,   // + 0..3
               G_EDGE_BEGIN = G_SHAPE + SHAPES, G_EDGE_HOLD, G_EDGE_END, G_COUNT } Gesture;
typedef void (*GestureFn)(Gesture g, void *ctx);
enum { M_NONE, M_CANDIDATE, M_SLIDE };

typedef struct {
    int active, peak, mode, left, pathLen, overflow, tapCount, edgeChecked;
    double t0, anchorY, tapDrift;
    Pt start, tap0, tapLast;
    double prevTapT;                            // first half of a double tap; kept between touches
    Pt prevTap;
    Pt path[MAX_PATH];
} Engine;

static double dist(Pt a, Pt b) { return hypot(a.x - b.x, a.y - b.y); }

static double pathSize(const Pt *p, int n) {
    double x0 = p[0].x, x1 = x0, y0 = p[0].y, y1 = y0;
    for (int i = 1; i < n; i++) {
        x0 = fmin(x0, p[i].x); x1 = fmax(x1, p[i].x);
        y0 = fmin(y0, p[i].y); y1 = fmax(y1, p[i].y);
    }
    return fmax(x1 - x0, y1 - y0);
}

// 0 for a straight stroke; larger the further the path bends away from a straight line.
static double pathBend(const Pt *p, int n) {
    Pt c = { 0, 0 };
    for (int i = 0; i < n; i++) { c.x += p[i].x / n; c.y += p[i].y / n; }
    double xx = 0, yy = 0, xy = 0;
    for (int i = 0; i < n; i++) {
        double a = p[i].x - c.x, b = p[i].y - c.y;
        xx += a * a; yy += b * b; xy += a * b;
    }
    double m = (xx + yy) / 2, d = sqrt((xx - yy) * (xx - yy) / 4 + xy * xy);
    return m + d > 0 ? sqrt(fmax(0, m - d) / (m + d)) : 0;
}

// Even spacing, centred, longest side = 1. Returns 0 if there is nothing to work with.
static int makeShape(const Pt *p, int n, Shape *s) {
    memset(s, 0, sizeof *s);
    if (n < 6) return 0;
    double len = 0, size = pathSize(p, n);
    for (int i = 1; i < n; i++) len += dist(p[i], p[i-1]);
    if (len <= 0 || size <= 0) return 0;
    double step = len / (SHAPE_PTS - 1), walked = 0;
    int k = 1;
    s->p[0] = p[0];
    for (int i = 1; i < n && k < SHAPE_PTS; i++) {
        double d = dist(p[i], p[i-1]);
        while (k < SHAPE_PTS && walked + d >= k * step && d > 0) {
            double u = (k * step - walked) / d;
            s->p[k].x = p[i-1].x + (p[i].x - p[i-1].x) * u;
            s->p[k].y = p[i-1].y + (p[i].y - p[i-1].y) * u;
            k++;
        }
        walked += d;
    }
    while (k < SHAPE_PTS) s->p[k++] = p[n-1];
    Pt c = { 0, 0 };
    for (int i = 0; i < SHAPE_PTS; i++) { c.x += s->p[i].x / SHAPE_PTS; c.y += s->p[i].y / SHAPE_PTS; }
    for (int i = 0; i < SHAPE_PTS; i++) {
        s->p[i].x = (s->p[i].x - c.x) / size;
        s->p[i].y = (s->p[i].y - c.y) / size;
    }
    s->closed = dist(s->p[0], s->p[SHAPE_PTS-1]) < 0.35;
    s->used = 1;
    return 1;
}

// Average gap between two shapes, drawn from either end; closed shapes may start anywhere.
static double shapeGap(const Shape *a, const Shape *b) {
    double best = 1e9;
    int shifts = a->closed && b->closed ? SHAPE_PTS : 1;
    for (int rev = 0; rev < 2; rev++)
        for (int s = 0; s < shifts; s += 2) {
            double sum = 0;
            for (int i = 0; i < SHAPE_PTS; i++)
                sum += dist(a->p[i], b->p[((rev ? SHAPE_PTS - 1 - i : i) + s) % SHAPE_PTS]);
            best = fmin(best, sum / SHAPE_PTS);
        }
    return best;
}

static int matchShape(const Config *cfg, const Pt *path, int n) {
    Shape s;
    int one = cfg->shapeFingers == 1;
    if (n < 6 || pathSize(path, n) < (one ? fmax(ONE_MIN, cfg->shapeMin) : cfg->shapeMin) || !makeShape(path, n, &s)) return -1;
    int best = -1;
    double gap = one ? ONE_MATCH : SHAPE_MATCH;
    for (int i = 0; i < SHAPES; i++) {
        if (!cfg->shape[i].used) continue;
        double g = shapeGap(&s, &cfg->shape[i]);
        if (g < gap) { gap = g; best = i; }
    }
    return best;
}

static void circleShape(Shape *s) {
    Pt p[80];
    for (int i = 0; i < 80; i++) {
        double a = M_PI / 2 - i / 79.0 * 2 * M_PI;
        p[i].x = cos(a); p[i].y = sin(a);
    }
    makeShape(p, 80, s);
}

static int zoneOf(Pt p) {
    int col = p.x < ZONE_LOW ? 0 : p.x > ZONE_HIGH ? 2 : 1;
    int row = p.y > ZONE_HIGH ? 0 : p.y < ZONE_LOW ? 2 : 1;
    return row * 3 + col;
}

// Call once per trackpad frame with the fingers currently touching.
static void engineFeed(Engine *e, const Pt *f, int n, double t, const Config *cfg,
                       GestureFn emit, void *ctx) {
    if (n == 0) {
        if (!e->active) return;
        double held = t - e->t0, prevT = e->prevTapT;
        int shape;
        e->prevTapT = 0;
        if (e->mode == M_SLIDE) emit(G_EDGE_END, ctx);
        else if ((e->peak == cfg->tapFingers || e->peak == cfg->extraFingers)
                 && held < cfg->tapTime && e->tapDrift < (e->peak == 1 ? 0.015 : 0.04)) {
            if (e->peak != cfg->tapFingers) emit(G_EXTRA, ctx);
            else if (!cfg->tapDouble || (prevT > 0 && e->t0 - prevT < 0.3 && dist(e->tapLast, e->prevTap) < 0.15))
                emit((Gesture)(G_ZONE + zoneOf(e->tapLast)), ctx);
            else { e->prevTapT = t; e->prevTap = e->tapLast; }
        }
        else if (e->peak == cfg->shapeFingers && held < 5.0 && !e->overflow
                 && (shape = matchShape(cfg, e->path, e->pathLen)) >= 0)
            emit((Gesture)(G_SHAPE + shape), ctx);
        e->active = 0;
        return;
    }
    if (!e->active) {
        double keepT = e->prevTapT;
        Pt keep = e->prevTap;
        memset(e, 0, sizeof *e);
        e->prevTapT = keepT; e->prevTap = keep;
        e->active = 1; e->t0 = t;
    }
    if (n > e->peak) e->peak = n;

    Pt c = { 0, 0 };
    double minX = 1, maxX = 0;
    for (int i = 0; i < n; i++) {
        c.x += f[i].x / n; c.y += f[i].y / n;
        minX = fmin(minX, f[i].x); maxX = fmax(maxX, f[i].x);
    }

    // Edge slide: judged once, when the right number of fingers has landed.
    if (!e->edgeChecked && n == cfg->slideFingers) {
        e->edgeChecked = 1;
        e->left = cfg->leftEdge && minX < cfg->edgeWidth;
        if (t - e->t0 < 0.2 && (e->left || (cfg->rightEdge && maxX > 1 - cfg->edgeWidth))) {
            e->mode = M_CANDIDATE;
            e->start = c;
            emit(G_EDGE_BEGIN, ctx);
        }
    }
    if (e->mode == M_CANDIDATE) {
        double dx = fabs(c.x - e->start.x) * PAD_ASPECT, dy = fabs(c.y - e->start.y);
        if (n != cfg->slideFingers || dx > 0.10) e->mode = M_NONE;
        else if (dy > 0.04) {
            e->mode = dy > 2 * dx ? M_SLIDE : M_NONE;
            e->anchorY = c.y;
        }
    }
    if (e->mode == M_SLIDE) {
        emit(G_EDGE_HOLD, ctx);
        if (n != cfg->slideFingers) return;
        while (c.y - e->anchorY >= cfg->slideStep) { e->anchorY += cfg->slideStep; emit(e->left ? G_LEFT_UP : G_RIGHT_UP, ctx); }
        while (e->anchorY - c.y >= cfg->slideStep) { e->anchorY -= cfg->slideStep; emit(e->left ? G_LEFT_DOWN : G_RIGHT_DOWN, ctx); }
        return;
    }

    if (n == e->peak) {
        if (n != e->tapCount) { e->tapCount = n; e->tap0 = c; }   // another finger landed
        e->tapLast = c;
        e->tapDrift = fmax(e->tapDrift, dist(c, e->tap0));
    }
    if (n == cfg->shapeFingers) {
        c.x *= PAD_ASPECT;
        if (!e->pathLen || dist(c, e->path[e->pathLen-1]) > 0.01) {
            if (e->pathLen < MAX_PATH) e->path[e->pathLen++] = c; else e->overflow = 1;
        }
    }
}
