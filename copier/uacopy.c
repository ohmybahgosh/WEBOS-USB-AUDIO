/*
 * uacopy: the copier for USB Audio's Speakers + USB.
 *
 * Reads the TV's sound feed (a capture device of the TV's own) and plays it
 * on a USB sound device, as cleanly as the source allows:
 *
 *   - the feed is read at 32 bits when it offers them, and everything in
 *     between runs in 64-bit floating point;
 *   - the two devices' clocks are kept in step by a windowed-sinc resampler
 *     whose ratio moves a few parts per million, never by dropping or
 *     repeating samples, and a device that can't play the feed's rate gets
 *     the same resampler at the right ratio;
 *   - channels (stereo, swapped, mono), balance, an equalizer (presets, your
 *     own bands, or an AutoEQ ParametricEQ.txt), boost with a look-ahead
 *     limiter that never clips, a night mode compressor and a smooth
 *     software volume;
 *   - TPDF dither down to the device's own bit depth.
 *
 * It talks to the kernel's sound devices directly (tinyalsa), so it's one
 * static file that needs nothing else on the TV.
 *
 *   uacopy -C CARD,DEV -P CARD,DEV [-c settings] [-s status] [-d delay ms]
 *   uacopy -i in.raw -o out.raw [file options]   (tests, no sound devices)
 *   uacopy -M CARD,DEV [-t seconds]              (measure a feed)
 *
 * Settings (-c) are "name=value" lines, read at start and again on SIGHUP:
 *   vol        software volume in dB (-90 to 0), or "mute"
 *   boost      0 to 12 dB, with the limiter keeping peaks under -1 dBFS
 *   balance    -100 (left) to 100 (right)
 *   channels   stereo, swap or mono
 *   eq         flat, bass, treble, voice, cinema, music, loudness or custom
 *   bands      custom bands: TYPE:Hz:dB:Q,...  (TYPE PK, LS or HS)
 *   eqfile     an AutoEQ ParametricEQ.txt (its Preamp and Filter lines)
 *   night      on: a gentle compressor, quiet parts up and loud parts down
 *   dither     on (default) or off
 *
 * Exit codes: 0 stopped, 2 a device couldn't be opened, 3 the feed stalled
 * (under half speed for 3 seconds), 1 anything else.
 *
 * Part of USB Audio (MIT License).  tinyalsa is BSD-3-Clause, see
 * tinyalsa/NOTICE.
 */

#define _GNU_SOURCE
#include <errno.h>
#include <math.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#ifndef UACOPY_NO_ALSA
#include <tinyalsa/pcm.h>
int pcm_get_xruns(struct pcm *pcm);
#endif

#define VERSION "1.0"
#define CH 2
#define MAXBANDS 16
#define PI 3.14159265358979323846

/* ------------------------------------------------------------ settings */

enum { CH_STEREO, CH_SWAP, CH_MONO };
enum { BQ_PK, BQ_LS, BQ_HS };

struct band { int type; double f, g, q; };

struct settings {
    double vol_db;      /* -90..0 */
    int mute;
    double boost_db;    /* 0..12 */
    double balance;     /* -1..1 */
    int channels;
    struct band bands[MAXBANDS];
    int nbands;
    double preamp_db;   /* from an eqfile, or worked out for boosts */
    int night;
    int dither;
    char eq[32];
};

static void settings_default(struct settings *s)
{
    memset(s, 0, sizeof *s);
    s->vol_db = 0;
    s->dither = 1;
    strcpy(s->eq, "flat");
}

static double clampd(double v, double lo, double hi) { return v < lo ? lo : v > hi ? hi : v; }

static void add_band(struct settings *s, int type, double f, double g, double q)
{
    if (s->nbands >= MAXBANDS || f < 10 || f > 22000 || q <= 0) return;
    s->bands[s->nbands].type = type;
    s->bands[s->nbands].f = f;
    s->bands[s->nbands].g = clampd(g, -24, 24);
    s->bands[s->nbands].q = clampd(q, 0.1, 20);
    s->nbands++;
}

/* The presets: gentle, broad moves, so none of them can sound broken */
static void preset(struct settings *s, const char *name)
{
    s->nbands = 0;
    if (!strcmp(name, "bass")) {
        add_band(s, BQ_LS, 105, 6, 0.7);
    } else if (!strcmp(name, "treble")) {
        add_band(s, BQ_HS, 6000, 4, 0.7);
    } else if (!strcmp(name, "voice")) {
        /* dialogue forward: less rumble, a lift where speech is clear */
        add_band(s, BQ_LS, 150, -4, 0.7);
        add_band(s, BQ_PK, 2500, 4, 1.0);
        add_band(s, BQ_PK, 5000, 2, 1.4);
    } else if (!strcmp(name, "cinema")) {
        add_band(s, BQ_LS, 80, 4, 0.7);
        add_band(s, BQ_PK, 2500, 2, 1.0);
        add_band(s, BQ_HS, 10000, 2, 0.7);
    } else if (!strcmp(name, "music")) {
        add_band(s, BQ_LS, 90, 3, 0.7);
        add_band(s, BQ_PK, 400, -1.5, 1.0);
        add_band(s, BQ_HS, 9000, 2.5, 0.7);
    } else if (!strcmp(name, "loudness")) {
        add_band(s, BQ_LS, 100, 5, 0.7);
        add_band(s, BQ_HS, 10000, 3, 0.7);
    }
}

static int band_type(const char *t)
{
    if (!strncmp(t, "PK", 2) || !strncmp(t, "PEQ", 3)) return BQ_PK;
    if (!strncmp(t, "LS", 2)) return BQ_LS;
    if (!strncmp(t, "HS", 2)) return BQ_HS;
    return -1;
}

/* bands=PK:1000:3:1.0,LS:100:4:0.7 */
static void parse_bands(struct settings *s, const char *v)
{
    char buf[1024], *save = NULL, *tok;
    snprintf(buf, sizeof buf, "%s", v);
    s->nbands = 0;
    for (tok = strtok_r(buf, ",", &save); tok; tok = strtok_r(NULL, ",", &save)) {
        char t[8] = "";
        double f = 0, g = 0, q = 0.7;
        if (sscanf(tok, "%7[A-Z]:%lf:%lf:%lf", t, &f, &g, &q) >= 3 && band_type(t) >= 0)
            add_band(s, band_type(t), f, g, q);
    }
}

/* AutoEQ's ParametricEQ.txt:
 *   Preamp: -6.2 dB
 *   Filter 1: ON LSC Fc 105 Hz Gain 5.8 dB Q 0.70  */
static void parse_eqfile(struct settings *s, const char *path)
{
    FILE *f = fopen(path, "r");
    char line[256];
    s->nbands = 0;
    s->preamp_db = 0;
    if (!f) return;
    while (fgets(line, sizeof line, f)) {
        double v, fc, g, q;
        char on[8], t[8];
        if (sscanf(line, "Preamp: %lf", &v) == 1) s->preamp_db = clampd(v, -30, 0);
        else if (sscanf(line, "Filter %*d: %7s %7s Fc %lf Hz Gain %lf dB Q %lf", on, t, &fc, &g, &q) == 5
                 && !strcmp(on, "ON") && band_type(t) >= 0)
            add_band(s, band_type(t), fc, g, q);
    }
    fclose(f);
}

static void settings_load(struct settings *s, const char *path)
{
    FILE *f;
    char line[1100], eqfile[512] = "", bands[1024] = "";
    settings_default(s);
    if (!path || !(f = fopen(path, "r"))) return;
    while (fgets(line, sizeof line, f)) {
        char *eq = strchr(line, '='), *nl = strchr(line, '\n');
        if (nl) *nl = 0;
        if (!eq) continue;
        *eq++ = 0;
        if (!strcmp(line, "vol")) {
            if (!strcmp(eq, "mute")) s->mute = 1;
            else s->vol_db = clampd(atof(eq), -90, 0);
        } else if (!strcmp(line, "boost")) s->boost_db = clampd(atof(eq), 0, 12);
        else if (!strcmp(line, "balance")) s->balance = clampd(atof(eq), -100, 100) / 100.0;
        else if (!strcmp(line, "channels")) s->channels = !strcmp(eq, "swap") ? CH_SWAP : !strcmp(eq, "mono") ? CH_MONO : CH_STEREO;
        else if (!strcmp(line, "eq")) snprintf(s->eq, sizeof s->eq, "%s", eq);
        else if (!strcmp(line, "bands")) snprintf(bands, sizeof bands, "%s", eq);
        else if (!strcmp(line, "eqfile")) snprintf(eqfile, sizeof eqfile, "%s", eq);
        else if (!strcmp(line, "night")) s->night = !strcmp(eq, "on");
        else if (!strcmp(line, "dither")) s->dither = strcmp(eq, "off") != 0;
    }
    fclose(f);
    if (!strcmp(s->eq, "custom")) {
        if (eqfile[0]) parse_eqfile(s, eqfile);
        else parse_bands(s, bands);
    } else {
        preset(s, s->eq);
    }
}

/* ------------------------------------------------------------ equalizer */

struct biquad { double b0, b1, b2, a1, a2, z1[CH], z2[CH]; };

/* Robert Bristow-Johnson's cookbook */
static void biquad_set(struct biquad *b, const struct band *bd, double rate)
{
    double A = pow(10, bd->g / 40), w = 2 * PI * bd->f / rate;
    double cw = cos(w), sw = sin(w), al = sw / (2 * bd->q), a0, sa;
    switch (bd->type) {
    case BQ_LS:
        sa = 2 * sqrt(A) * al;
        a0 = (A + 1) + (A - 1) * cw + sa;
        b->b0 = A * ((A + 1) - (A - 1) * cw + sa) / a0;
        b->b1 = 2 * A * ((A - 1) - (A + 1) * cw) / a0;
        b->b2 = A * ((A + 1) - (A - 1) * cw - sa) / a0;
        b->a1 = -2 * ((A - 1) + (A + 1) * cw) / a0;
        b->a2 = ((A + 1) + (A - 1) * cw - sa) / a0;
        break;
    case BQ_HS:
        sa = 2 * sqrt(A) * al;
        a0 = (A + 1) - (A - 1) * cw + sa;
        b->b0 = A * ((A + 1) + (A - 1) * cw + sa) / a0;
        b->b1 = -2 * A * ((A - 1) + (A + 1) * cw) / a0;
        b->b2 = A * ((A + 1) + (A - 1) * cw - sa) / a0;
        b->a1 = 2 * ((A - 1) - (A + 1) * cw) / a0;
        b->a2 = ((A + 1) - (A - 1) * cw - sa) / a0;
        break;
    default:
        a0 = 1 + al / A;
        b->b0 = (1 + al * A) / a0;
        b->b1 = -2 * cw / a0;
        b->b2 = (1 - al * A) / a0;
        b->a1 = -2 * cw / a0;
        b->a2 = (1 - al / A) / a0;
    }
}

static inline double biquad_run(struct biquad *b, int c, double x)
{
    double y = b->b0 * x + b->z1[c];
    b->z1[c] = b->b1 * x - b->a1 * y + b->z2[c];
    b->z2[c] = b->b2 * x - b->a2 * y;
    return y;
}

/* The equalizer's highest point, so a preamp can keep its boosts under 0 dBFS */
static double eq_peak_db(struct biquad *bq, int n, double rate)
{
    double peak = 0;
    for (double f = 20; f < 20000 && f < rate / 2; f *= 1.02) {
        double w = 2 * PI * f / rate, mag = 1;
        for (int i = 0; i < n; i++) {
            /* |H(e^jw)| */
            double cr = cos(w), ci = -sin(w), c2r = cos(2 * w), c2i = -sin(2 * w);
            double nr = bq[i].b0 + bq[i].b1 * cr + bq[i].b2 * c2r, ni = bq[i].b1 * ci + bq[i].b2 * c2i;
            double dr = 1 + bq[i].a1 * cr + bq[i].a2 * c2r, di = bq[i].a1 * ci + bq[i].a2 * c2i;
            mag *= sqrt((nr * nr + ni * ni) / (dr * dr + di * di));
        }
        if (20 * log10(mag) > peak) peak = 20 * log10(mag);
    }
    return peak;
}

/* ------------------------------------------------------------ resampler
 *
 * Windowed sinc (Kaiser), 50 zero crossings each side, 1024 phases with
 * linear interpolation between neighbouring phases.  Its cutoff sits
 * halfway between 20 kHz and the lower Nyquist frequency.  The ratio can
 * move on every sample, which is how the two clocks are kept in step.
 */

#define RS_ZC 50
#define RS_TAPS (2 * RS_ZC)
#define RS_PHASES 1024

struct resampler {
    float *h;            /* (RS_PHASES + 1) * RS_TAPS */
    double *buf[CH];     /* input history */
    int len, cap;        /* samples in buf, its size */
    double t;            /* position in the input, from buf[0] */
};

static double bessel_i0(double x)
{
    double s = 1, t = 1;
    for (int k = 1; k < 50; k++) {
        t *= (x / (2 * k)) * (x / (2 * k));
        s += t;
        if (t < 1e-20 * s) break;
    }
    return s;
}

static int rs_init(struct resampler *r, double in_rate, double out_rate)
{
    double lo = in_rate < out_rate ? in_rate : out_rate;
    double fc = (20000 + lo / 2) / 2 / in_rate;   /* cycles per input sample */
    double beta = 10.0, ib = bessel_i0(beta);
    if (fc > 0.5) fc = 0.5;
    memset(r, 0, sizeof *r);
    r->h = malloc(sizeof(float) * (RS_PHASES + 1) * RS_TAPS);
    if (!r->h) return -1;
    for (int p = 0; p <= RS_PHASES; p++) {
        double frac = (double)p / RS_PHASES;
        for (int k = 0; k < RS_TAPS; k++) {
            /* tap k sits at input sample (k - RS_ZC + 1), the output at frac */
            double x = (k - RS_ZC + 1) - frac;
            double sinc = x == 0 ? 2 * fc : sin(2 * PI * fc * x) / (PI * x);
            double u = x / (RS_ZC + 1);
            double win = fabs(u) >= 1 ? 0 : bessel_i0(beta * sqrt(1 - u * u)) / ib;
            r->h[p * RS_TAPS + k] = (float)(sinc * win);
        }
    }
    r->cap = 16384;
    for (int c = 0; c < CH; c++) {
        r->buf[c] = calloc(r->cap, sizeof(double));
        if (!r->buf[c]) return -1;
    }
    /* start with half a filter of silence, so the first output is centred */
    r->len = RS_ZC;
    r->t = RS_ZC - 1;
    return 0;
}

static void rs_push(struct resampler *r, const double *x, int frames)
{
    /* drop what no output can reach any more */
    int drop = (int)r->t - RS_ZC;
    if (drop > 0) {
        for (int c = 0; c < CH; c++) memmove(r->buf[c], r->buf[c] + drop, (r->len - drop) * sizeof(double));
        r->len -= drop;
        r->t -= drop;
    }
    if (r->len + frames > r->cap) {
        int nc = (r->len + frames) * 2;
        for (int c = 0; c < CH; c++) r->buf[c] = realloc(r->buf[c], nc * sizeof(double));
        r->cap = nc;
    }
    for (int i = 0; i < frames; i++)
        for (int c = 0; c < CH; c++) r->buf[c][r->len + i] = x[i * CH + c];
    r->len += frames;
}

/* As many output frames as the input allows, stepping `step` input samples
 * per output frame */
static int rs_pull(struct resampler *r, double *out, int max, double step)
{
    int n = 0;
    while (n < max) {
        int i = (int)r->t;
        if (i + RS_ZC >= r->len) break;
        double frac = r->t - i, ph = frac * RS_PHASES;
        int p = (int)ph;
        double w = ph - p;
        const float *h0 = r->h + p * RS_TAPS, *h1 = h0 + RS_TAPS;
        int base = i - RS_ZC + 1;
        double acc[CH] = { 0 };
        for (int k = 0; k < RS_TAPS; k++) {
            double hk = h0[k] + (h1[k] - h0[k]) * w;
            for (int c = 0; c < CH; c++) acc[c] += hk * r->buf[c][base + k];
        }
        for (int c = 0; c < CH; c++) out[n * CH + c] = acc[c];
        n++;
        r->t += step;
    }
    return n;
}

/* ------------------------------------------------------------ the chain */

struct chain {
    double rate;
    struct settings s;
    struct biquad bq[MAXBANDS];
    double pre;                 /* linear preamp before the equalizer */
    double gl, gr;              /* balance */
    double vol, vol_now;        /* software volume, and where its ramp is */
    double boost;
    /* night mode: RMS compressor */
    double env, cgain;
    /* limiter */
    double *la;                 /* look-ahead delay line */
    double *lreq;               /* each frame's needed gain */
    int lalen, lapos;
    double lg;                  /* gain now */
    double gr_min;              /* lowest gain this second, for the status */
    long clips;
    /* dither */
    uint32_t rng;
};

static void chain_apply(struct chain *k, const struct settings *s)
{
    double peak;
    k->s = *s;
    for (int i = 0; i < s->nbands; i++) {
        double z1[CH], z2[CH];
        memcpy(z1, k->bq[i].z1, sizeof z1);
        memcpy(z2, k->bq[i].z2, sizeof z2);
        biquad_set(&k->bq[i], &s->bands[i], k->rate);
        memcpy(k->bq[i].z1, z1, sizeof z1);
        memcpy(k->bq[i].z2, z2, sizeof z2);
    }
    /* keep the equalizer's boosts from reaching full scale: an eqfile's own
     * preamp, or one worked out from the curve */
    peak = s->nbands ? eq_peak_db(k->bq, s->nbands, k->rate) : 0;
    k->pre = pow(10, (s->preamp_db < 0 ? s->preamp_db : -peak) / 20);
    k->gl = s->balance > 0 ? 1 - s->balance : 1;
    k->gr = s->balance < 0 ? 1 + s->balance : 1;
    k->vol = s->mute ? 0 : pow(10, s->vol_db / 20);
    k->boost = pow(10, s->boost_db / 20);
}

static int chain_init(struct chain *k, double rate, const struct settings *s)
{
    memset(k, 0, sizeof *k);
    k->rate = rate;
    k->lalen = (int)(rate * 0.002);        /* 2 ms look-ahead */
    k->la = calloc(k->lalen * CH, sizeof(double));
    k->lreq = calloc(k->lalen, sizeof(double));
    if (!k->la || !k->lreq) return -1;
    for (int i = 0; i < k->lalen; i++) k->lreq[i] = 1;
    k->lg = 1;
    k->gr_min = 1;
    k->cgain = 1;
    k->rng = 0x12345678u;
    chain_apply(k, s);
    k->vol_now = 0;                        /* fades in from silence */
    return 0;
}

/* x: frames of stereo in [-1, 1), processed in place */
static void chain_run(struct chain *k, double *x, int frames)
{
    /* with boost the ceiling is -1 dBFS; without, the limiter only stops a
     * real clip (an equalizer boost past the preamp, say) */
    const double ceiling = k->s.boost_db > 0 ? pow(10, -1.0 / 20) : 0.99999;
    const double att = 1 - exp(-5.0 / k->lalen);
    const double rel = 1 - exp(-1.0 / (k->rate * 0.150));
    const double vstep = 1.0 / (k->rate * 0.050);  /* 50 ms volume ramps */
    const double ca = 1 - exp(-1.0 / (k->rate * 0.010)), cr = 1 - exp(-1.0 / (k->rate * 0.250));
    for (int n = 0; n < frames; n++) {
        double l = x[n * CH], r = x[n * CH + 1], t;
        switch (k->s.channels) {
        case CH_SWAP: t = l; l = r; r = t; break;
        case CH_MONO: l = r = (l + r) * 0.5; break;
        }
        l *= k->pre * k->gl;
        r *= k->pre * k->gr;
        for (int i = 0; i < k->s.nbands; i++) {
            l = biquad_run(&k->bq[i], 0, l);
            r = biquad_run(&k->bq[i], 1, r);
        }
        if (k->s.night) {
            /* above -30 dBFS: 3:1, with 6 dB of make-up */
            double p = (l * l + r * r) * 0.5, lvl, g;
            k->env += (p > k->env ? ca : cr) * (p - k->env);
            lvl = 10 * log10(k->env + 1e-20);
            g = lvl > -30 ? (-30 + (lvl + 30) / 3) - lvl : 0;
            g = pow(10, (g + 6) / 20);
            k->cgain += (g - k->cgain) * ca;
            l *= k->cgain;
            r *= k->cgain;
        }
        /* software volume, ramped so changes never click */
        if (k->vol_now < k->vol) { k->vol_now += vstep; if (k->vol_now > k->vol) k->vol_now = k->vol; }
        else if (k->vol_now > k->vol) { k->vol_now -= vstep; if (k->vol_now < k->vol) k->vol_now = k->vol; }
        l *= k->vol_now * k->boost;
        r *= k->vol_now * k->boost;
        /* look-ahead limiter: the gain falls before a peak arrives */
        {
            double pk = fabs(l) > fabs(r) ? fabs(l) : fabs(r);
            double need = pk > ceiling ? ceiling / pk : 1, target = need, ol, or_;
            k->lreq[k->lapos] = need;
            for (int i = 0; i < k->lalen; i++) if (k->lreq[i] < target) target = k->lreq[i];
            k->lg += (target < k->lg ? att : rel) * (target - k->lg);
            if (k->lg < k->gr_min) k->gr_min = k->lg;
            ol = k->la[k->lapos * CH] * k->lg;
            or_ = k->la[k->lapos * CH + 1] * k->lg;
            k->la[k->lapos * CH] = l;
            k->la[k->lapos * CH + 1] = r;
            k->lapos = (k->lapos + 1) % k->lalen;
            /* what the 1% left after the attack could still let through */
            if (fabs(ol) > ceiling) { ol = ol > 0 ? ceiling : -ceiling; k->clips++; }
            if (fabs(or_) > ceiling) { or_ = or_ > 0 ? ceiling : -ceiling; k->clips++; }
            x[n * CH] = ol;
            x[n * CH + 1] = or_;
        }
    }
}

/* ------------------------------------------------------------ formats */

enum { F_S16, F_S24_3, F_S24_4, F_S32, F_FLOAT };

static int fmt_bytes(int f) { return f == F_S16 ? 2 : f == F_S24_3 ? 3 : 4; }
static int fmt_bits(int f) { return f == F_S16 ? 16 : f == F_FLOAT ? 32 : 24; }
static const char *fmt_name(int f)
{
    static const char *n[] = { "S16_LE", "S24_3LE", "S24_LE", "S32_LE", "FLOAT_LE" };
    return n[f];
}
static int fmt_parse(const char *s)
{
    for (int f = F_S16; f <= F_FLOAT; f++) if (!strcmp(s, fmt_name(f))) return f;
    return -1;
}

static void to_double(const void *in, int fmt, double *out, int n)
{
    const uint8_t *b = in;
    for (int i = 0; i < n; i++) {
        switch (fmt) {
        case F_S16: out[i] = (int16_t)(b[2 * i] | b[2 * i + 1] << 8) / 32768.0; break;
        case F_S24_3: { int32_t v = b[3 * i] | b[3 * i + 1] << 8 | b[3 * i + 2] << 16; if (v & 0x800000) v -= 0x1000000; out[i] = v / 8388608.0; break; }
        case F_S24_4: { int32_t v; memcpy(&v, b + 4 * i, 4); v = (int32_t)((uint32_t)v << 8) >> 8; out[i] = v / 8388608.0; break; }
        case F_S32: { int32_t v; memcpy(&v, b + 4 * i, 4); out[i] = v / 2147483648.0; break; }
        default: { float v; memcpy(&v, b + 4 * i, 4); out[i] = v; }
        }
    }
}

static inline double rnd(uint32_t *s)
{
    *s ^= *s << 13; *s ^= *s >> 17; *s ^= *s << 5;
    return *s / 4294967296.0;
}

/* TPDF dither at the format's last bit, then round */
static void from_double(const double *in, int fmt, void *out, int n, int dither, uint32_t *rng)
{
    uint8_t *b = out;
    double scale = fmt == F_S16 ? 32768.0 : 8388608.0, top = scale - 1;
    for (int i = 0; i < n; i++) {
        double v = in[i];
        if (fmt == F_FLOAT) { float f = (float)v; memcpy(b + 4 * i, &f, 4); continue; }
        v *= scale;
        if (dither) v += rnd(rng) - rnd(rng);
        v = floor(v + 0.5);
        if (v > top) v = top;
        if (v < -scale) v = -scale;
        int32_t q = (int32_t)v;
        switch (fmt) {
        case F_S16: b[2 * i] = q & 255; b[2 * i + 1] = (q >> 8) & 255; break;
        case F_S24_3: b[3 * i] = q & 255; b[3 * i + 1] = (q >> 8) & 255; b[3 * i + 2] = (q >> 16) & 255; break;
        case F_S24_4: memcpy(b + 4 * i, &q, 4); break;
        default: { int32_t w = (int32_t)((uint32_t)q << 8); memcpy(b + 4 * i, &w, 4); }
        }
    }
}

/* ------------------------------------------------------------ helpers */

static volatile sig_atomic_t stop_now, reload_now, frames_in_now;

static void on_signal(int sig)
{
    if (sig == SIGHUP) reload_now = 1;
    else stop_now = 1;
}

static double now_s(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

static double db(double v) { return v > 1e-10 ? 20 * log10(v) : -200; }

static int parse_dev(const char *s, unsigned *card, unsigned *dev)
{
    if (!s) return -1;
    if (!strncmp(s, "hw:", 3)) s += 3;
    return sscanf(s, "%u,%u", card, dev) == 2 ? 0 : -1;
}

static void usage(void)
{
    fprintf(stderr,
        "uacopy " VERSION ": copy the TV's sound feed to a USB sound device\n"
        "  uacopy -C CARD,DEV -P CARD,DEV [-c settings] [-s status] [-d delay ms]\n"
        "  uacopy -M CARD,DEV [-t seconds]      measure a feed\n"
        "  uacopy -i IN -o OUT [--in-format F] [--out-format F] [--in-rate R]\n"
        "         [--out-rate R] [--ppm N] [-c settings]   files, for tests\n");
}

/* ------------------------------------------------------------ file mode */

static int run_files(const char *in, const char *out, int ifmt, int ofmt, double irate,
                     double orate, double ppm, const char *conf)
{
    FILE *fi = fopen(in, "rb"), *fo = fopen(out, "wb");
    struct settings s;
    struct chain k;
    struct resampler r;
    int blk = 1024, ib = fmt_bytes(ifmt) * CH, ob = fmt_bytes(ofmt) * CH, got;
    uint8_t *raw = malloc(blk * ib), *oraw;
    double *x = malloc(sizeof(double) * blk * CH), *y;
    int ymax = blk * 4 + 64;
    double step = irate / orate * (1 + ppm * 1e-6);
    if (!fi || !fo || !raw || !x) { perror("uacopy"); return 1; }
    y = malloc(sizeof(double) * ymax * CH);
    oraw = malloc(ymax * ob);
    settings_load(&s, conf);
    if (chain_init(&k, irate, &s) || rs_init(&r, irate, orate)) return 1;
    k.vol_now = k.vol;                      /* no fade-in for measurements */
    while ((got = (int)fread(raw, ib, blk, fi)) > 0) {
        to_double(raw, ifmt, x, got * CH);
        chain_run(&k, x, got);
        rs_push(&r, x, got);
        int n = rs_pull(&r, y, ymax, step);
        from_double(y, ofmt, oraw, n * CH, k.s.dither, &k.rng);
        fwrite(oraw, ob, n, fo);
    }
    /* flush the filter's tail */
    memset(x, 0, sizeof(double) * blk * CH);
    for (int i = 0; i < 2; i++) {
        chain_run(&k, x, blk);
        rs_push(&r, x, blk);
        int n = rs_pull(&r, y, ymax, step);
        from_double(y, ofmt, oraw, n * CH, k.s.dither, &k.rng);
        fwrite(oraw, ob, n, fo);
    }
    fprintf(stderr, "clips %ld limiter %.2f dB\n", k.clips, db(k.gr_min));
    fclose(fi);
    fclose(fo);
    return 0;
}

#ifndef UACOPY_NO_ALSA

/* ------------------------------------------------------------ devices */

static enum pcm_format to_pcm(int f)
{
    switch (f) {
    case F_S16: return PCM_FORMAT_S16_LE;
    case F_S24_3: return PCM_FORMAT_S24_3LE;
    case F_S24_4: return PCM_FORMAT_S24_LE;
    default: return PCM_FORMAT_S32_LE;
    }
}

/* Open the first format and rate the device takes */
static struct pcm *open_dev(unsigned card, unsigned dev, unsigned flags, const int *fmts, int nf,
                            const unsigned *rates, int nr, unsigned period_ms, unsigned buffer_ms,
                            unsigned start_ms, int *fmt_out, unsigned *rate_out)
{
    for (int r = 0; r < nr; r++) {
        for (int f = 0; f < nf; f++) {
            struct pcm_config cfg;
            struct pcm *p;
            memset(&cfg, 0, sizeof cfg);
            cfg.channels = CH;
            cfg.rate = rates[r];
            cfg.format = to_pcm(fmts[f]);
            cfg.period_size = rates[r] * period_ms / 1000;
            cfg.period_count = (buffer_ms + period_ms - 1) / period_ms;
            if (cfg.period_count < 2) cfg.period_count = 2;
            if (flags & PCM_IN) cfg.start_threshold = 1;
            else cfg.start_threshold = rates[r] * start_ms / 1000;
            p = pcm_open(card, dev, flags, &cfg);
            if (p && pcm_is_ready(p)) {
                *fmt_out = fmts[f];
                *rate_out = rates[r];
                return p;
            }
            if (p) pcm_close(p);
        }
    }
    return NULL;
}

static void realtime(void)
{
    struct sched_param sp;
    memset(&sp, 0, sizeof sp);
    sp.sched_priority = 60;
    sched_setscheduler(0, SCHED_FIFO, &sp);
    mlockall(MCL_CURRENT | MCL_FUTURE);
}

static void on_alarm(int sig)
{
    /* the feed hasn't moved for 3 seconds: it's stalled, so say so and go */
    static int last = -1, still;
    (void)sig;
    if (frames_in_now == last) {
        if (++still >= 3) {
            static const char m[] = "uacopy: the feed stalled\n";
            ssize_t w = write(2, m, sizeof m - 1);
            (void)w;
            _exit(3);
        }
    } else {
        still = 0;
    }
    last = frames_in_now;
}

static int run_measure(unsigned card, unsigned dev, double secs)
{
    static const int fmts[] = { F_S32, F_S16 };
    static const unsigned rates[] = { 48000 };
    int fmt, frames, total = 0, period;
    unsigned rate;
    long long nonzero_low = 0, samples = 0;
    double sum2 = 0, peak = 0, dc[CH] = { 0 }, t0;
    struct pcm *p = open_dev(card, dev, PCM_IN, fmts, 2, rates, 1, 10, 200, 0, &fmt, &rate);
    uint8_t *raw;
    double *x;
    if (!p) { fprintf(stderr, "uacopy: can't open hw:%u,%u\n", card, dev); return 2; }
    period = rate / 100;
    raw = malloc(period * fmt_bytes(fmt) * CH);
    x = malloc(sizeof(double) * period * CH);
    t0 = now_s();
    while (now_s() - t0 < secs) {
        frames = pcm_readi(p, raw, period);
        if (frames <= 0) break;
        to_double(raw, fmt, x, frames * CH);
        for (int i = 0; i < frames * CH; i++) {
            double a = fabs(x[i]);
            sum2 += x[i] * x[i];
            if (a > peak) peak = a;
            dc[i % CH] += x[i];
            if (fmt == F_S32) { int32_t v; memcpy(&v, raw + 4 * i, 4); if (v & 0xff) nonzero_low++; }
        }
        samples += frames * CH;
        total += frames;
    }
    double el = now_s() - t0;
    printf("feed hw:%u,%u\nformat %s\nrate %u\nframes_per_second %.0f\npeak_dbfs %.1f\nrms_dbfs %.1f\n"
           "dc_left %.6f\ndc_right %.6f\nbits_below_24 %s\n",
           card, dev, fmt_name(fmt), rate, total / el, db(peak), db(sqrt(sum2 / (samples ? samples : 1))),
           dc[0] / (total ? total : 1), dc[1] / (total ? total : 1),
           fmt == F_S32 ? (nonzero_low ? "yes" : "no") : "n/a");
    pcm_close(p);
    return 0;
}

static void write_status(const char *path, const char *text)
{
    char tmp[512];
    FILE *f;
    if (!path) return;
    snprintf(tmp, sizeof tmp, "%s.new", path);
    if (!(f = fopen(tmp, "w"))) return;
    fputs(text, f);
    fclose(f);
    rename(tmp, path);
}

static int run_devices(unsigned icard, unsigned idev, unsigned ocard, unsigned odev,
                       const char *conf, const char *status, unsigned delay_ms)
{
    static const int ifmts[] = { F_S32, F_S16 };
    static const int ofmts[] = { F_S32, F_S24_4, F_S24_3, F_S16 };
    static const unsigned irates[] = { 48000 };
    unsigned orates[] = { 48000, 44100, 96000, 88200, 32000, 192000 };
    const unsigned period_ms = 5, hw_target_ms = delay_ms < 60 ? delay_ms : 60;
    int ifmt, ofmt, iframes, iper, oper, ymax;
    unsigned irate, orate;
    struct pcm *pin, *pout;
    struct settings s;
    struct chain k;
    struct resampler r;
    uint8_t *iraw, *oraw;
    double *x, *y, *dl = NULL;
    long dlen = 0, dpos = 0;
    double ppm = 0, integ = 0, err_avg = 0, t_stat, frames_sec = 0, t_ctl = now_s();
    long xr_in0, xr_out0;
    char st[512];

    settings_load(&s, conf);
    pin = open_dev(icard, idev, PCM_IN, ifmts, 2, irates, 1, period_ms, 100, 0, &ifmt, &irate);
    if (!pin) { fprintf(stderr, "uacopy: can't open the feed hw:%u,%u: %s\n", icard, idev, "no format it takes"); return 2; }
    pout = open_dev(ocard, odev, PCM_OUT, ofmts, 4, orates, 6, period_ms, hw_target_ms + 40, hw_target_ms, &ofmt, &orate);
    if (!pout) { fprintf(stderr, "uacopy: can't open the USB device hw:%u,%u\n", ocard, odev); pcm_close(pin); return 2; }

    iper = irate * period_ms / 1000;
    oper = orate * period_ms / 1000;
    ymax = oper * 4 + 64;
    iraw = malloc(iper * fmt_bytes(ifmt) * CH);
    x = malloc(sizeof(double) * iper * CH);
    y = malloc(sizeof(double) * ymax * CH);
    oraw = calloc(ymax, fmt_bytes(ofmt) * CH);
    if (chain_init(&k, irate, &s) || rs_init(&r, irate, orate) || !iraw || !x || !y || !oraw) return 1;
    /* the delay beyond what the USB device's buffer holds: a delay line */
    if (delay_ms > hw_target_ms) {
        dlen = (long)irate * (delay_ms - hw_target_ms) / 1000;
        dl = calloc(dlen * CH, sizeof(double));
        if (!dl) return 1;
    }
    realtime();

    /* prefill the USB device to its target with silence, which starts it */
    {
        unsigned target = orate * hw_target_ms / 1000, done = 0;
        memset(oraw, 0, ymax * fmt_bytes(ofmt) * CH);
        while (done < target) {
            int w = pcm_writei(pout, oraw, target - done < (unsigned)ymax ? target - done : (unsigned)ymax);
            if (w <= 0) break;
            done += w;
        }
    }
    fprintf(stderr, "uacopy: hw:%u,%u %s %u Hz -> hw:%u,%u %s %u Hz, delay %u ms\n",
            icard, idev, fmt_name(ifmt), irate, ocard, odev, fmt_name(ofmt), orate, delay_ms);

    signal(SIGALRM, on_alarm);
    {
        struct itimerval it = { { 1, 0 }, { 1, 0 } };
        setitimer(ITIMER_REAL, &it, NULL);
    }
    xr_in0 = 0;
    xr_out0 = 0;
    t_stat = now_s();
    double peak_in = 0, peak_out = 0;
    long in_count = 0, slow = 0;
    while (!stop_now) {
        if (reload_now) {
            reload_now = 0;
            settings_load(&s, conf);
            chain_apply(&k, &s);
        }
        iframes = pcm_readi(pin, iraw, iper);
        if (iframes < 0) { usleep(2000); continue; }
        frames_in_now += iframes;
        in_count += iframes;
        to_double(iraw, ifmt, x, iframes * CH);
        for (int i = 0; i < iframes * CH; i++) if (fabs(x[i]) > peak_in) peak_in = fabs(x[i]);
        chain_run(&k, x, iframes);
        if (dl) {
            for (int i = 0; i < iframes; i++) {
                for (int c = 0; c < CH; c++) {
                    double t = dl[dpos * CH + c];
                    dl[dpos * CH + c] = x[i * CH + c];
                    x[i * CH + c] = t;
                }
                dpos = (dpos + 1) % dlen;
            }
        }
        rs_push(&r, x, iframes);

        /* the clocks: keep the USB device's queue at its target, by moving
         * the ratio a few parts per million */
        {
            long d = pcm_get_delay(pout);
            double target = orate * hw_target_ms / 1000.0;
            double tc = now_s(), dt = tc - t_ctl;
            t_ctl = tc;
            if (d >= 0) {
                /* milliseconds too much queued, smoothed over half a second;
                 * 20 ppm per ms now, plus 2 ppm per ms for every second it
                 * lasts, so a steady drift ends up with no offset at all */
                double e = (d - target) * 1000.0 / orate;
                err_avg += (e - err_avg) * clampd(dt / 0.5, 0, 1);
                integ = clampd(integ + 2 * err_avg * dt, -800, 800);
                ppm = clampd(20 * err_avg + integ, -1000, 1000);
            }
        }
        double step = (double)irate / orate * (1 + ppm * 1e-6);
        int n = rs_pull(&r, y, ymax, step);
        for (int i = 0; i < n * CH; i++) if (fabs(y[i]) > peak_out) peak_out = fabs(y[i]);
        from_double(y, ofmt, oraw, n * CH, k.s.dither && fmt_bits(ofmt) <= 24, &k.rng);
        if (n > 0 && pcm_writei(pout, oraw, n) < 0) {
            /* tinyalsa restarts it after an underrun: fill it back up */
            memset(oraw, 0, n * fmt_bytes(ofmt) * CH);
        }

        double tn = now_s();
        if (tn - t_stat >= 1.0) {
            frames_sec = in_count / (tn - t_stat);
            slow = frames_sec < irate / 2 ? slow + 1 : 0;
            snprintf(st, sizeof st,
                     "in=hw:%u,%u %s %u\nout=hw:%u,%u %s %u\nframes_per_second=%.0f\nppm=%.1f\n"
                     "queue_ms=%.1f\ndelay_ms=%u\nxruns_in=%u\nxruns_out=%u\npeak_in_db=%.1f\n"
                     "peak_out_db=%.1f\nlimiter_db=%.1f\nclips=%ld\neq=%s\nbands=%d\n",
                     icard, idev, fmt_name(ifmt), irate, ocard, odev, fmt_name(ofmt), orate, frames_sec, ppm,
                     err_avg + hw_target_ms, delay_ms, pcm_get_xruns(pin) - (unsigned)xr_in0,
                     pcm_get_xruns(pout) - (unsigned)xr_out0, db(peak_in), db(peak_out), db(k.gr_min),
                     k.clips, k.s.eq, k.s.nbands);
            write_status(status, st);
            peak_in = peak_out = 0;
            k.gr_min = 1;
            in_count = 0;
            t_stat = tn;
            if (slow >= 3) {
                fprintf(stderr, "uacopy: the feed runs at %.0f frames a second, under half speed\n", frames_sec);
                pcm_close(pin);
                pcm_close(pout);
                return 3;
            }
        }
    }
    pcm_close(pin);
    pcm_close(pout);
    return 0;
}
#endif

int main(int argc, char **argv)
{
    const char *cap = NULL, *play = NULL, *conf = NULL, *status = NULL, *in = NULL, *out = NULL, *meas = NULL;
    int ifmt = F_S32, ofmt = F_FLOAT;
    double irate = 48000, orate = 48000, ppm = 0, secs = 3;
    unsigned delay = 100;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : NULL;
        if (!strcmp(a, "-C") && v) { cap = v; i++; }
        else if (!strcmp(a, "-P") && v) { play = v; i++; }
        else if (!strcmp(a, "-c") && v) { conf = v; i++; }
        else if (!strcmp(a, "-s") && v) { status = v; i++; }
        else if (!strcmp(a, "-d") && v) { delay = (unsigned)clampd(atof(v), 20, 1000); i++; }
        else if (!strcmp(a, "-i") && v) { in = v; i++; }
        else if (!strcmp(a, "-o") && v) { out = v; i++; }
        else if (!strcmp(a, "-M") && v) { meas = v; i++; }
        else if (!strcmp(a, "-t") && v) { secs = clampd(atof(v), 1, 30); i++; }
        else if (!strcmp(a, "--in-format") && v) { ifmt = fmt_parse(v); i++; }
        else if (!strcmp(a, "--out-format") && v) { ofmt = fmt_parse(v); i++; }
        else if (!strcmp(a, "--in-rate") && v) { irate = atof(v); i++; }
        else if (!strcmp(a, "--out-rate") && v) { orate = atof(v); i++; }
        else if (!strcmp(a, "--ppm") && v) { ppm = atof(v); i++; }
        else if (!strcmp(a, "--version")) { puts("uacopy " VERSION); return 0; }
        else { usage(); return 1; }
    }
    signal(SIGINT, on_signal);
    signal(SIGTERM, on_signal);
    signal(SIGHUP, on_signal);
    if (in && out) {
        if (ifmt < 0 || ofmt < 0 || irate < 8000 || orate < 8000) { usage(); return 1; }
        return run_files(in, out, ifmt, ofmt, irate, orate, ppm, conf);
    }
#ifndef UACOPY_NO_ALSA
    {
        unsigned c1, d1, c2, d2;
        if (meas && !parse_dev(meas, &c1, &d1)) return run_measure(c1, d1, secs);
        if (!parse_dev(cap, &c1, &d1) && !parse_dev(play, &c2, &d2))
            return run_devices(c1, d1, c2, d2, conf, status, delay);
    }
#endif
    usage();
    return 1;
}
