// Spectrum analyser for the Patternflow norns mod.
//
// Listens to what norns is sending to its outputs, measures 16 bands 40
// times a second and sends them to relay.py. Built and started by
// spectrum.sh. It only copies audio out of JACK, never into it.
//
// The flag file holds Patternflow's IP address. spectrum.lua writes it when
// the Norns Spectrum pattern is chosen and deletes it afterwards; this
// program quits when it is gone. The state file is for the menu to show.
//
// Each lane carries a 23-bit packet, as in arc/norns_arc/pattern.cpp, but
// the top six bits are a four-bit counter and which four bands these are.
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <jack/jack.h>
#include <math.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define FLAG_FILE "/tmp/patternflow-spectrum.on"
#define STATE_FILE "/tmp/patternflow-spectrum.state"
#define LOCK_FILE "/tmp/patternflow-spectrum.lock"
#define RELAY_PORT 9002

#define RATE 40
#define BANDS 16
#define LOW_HZ 40.0f
#define HIGH_HZ 16000.0f
#define LONG 4096   // enough detail to tell bass notes apart
#define SHORT 1024  // quick enough for hi-hats
#define SPLIT_HZ 500.0f
#define RING 16384  // power of two

#define SHOW_DB 42.0f     // from the bottom of a bar to the top
#define QUIET_DB -62.0f   // below this counts as silence
#define TILT_DB 1.5f      // lift per octave: music has less treble
#define RELAX_DB 3.0f     // how fast the scale follows quieter music, per second

static jack_port_t *in_port[2];
static float ring[RING];
static _Atomic uint32_t written;
static volatile sig_atomic_t quit;

static int process(jack_nframes_t n, void *arg) {
    (void)arg;
    const float *l = jack_port_get_buffer(in_port[0], n);
    const float *r = jack_port_get_buffer(in_port[1], n);
    uint32_t w = atomic_load_explicit(&written, memory_order_relaxed);
    for (jack_nframes_t i = 0; i < n; i++) {
        ring[(w + i) & (RING - 1)] = 0.5f * (l[i] + r[i]);
    }
    atomic_store_explicit(&written, w + n, memory_order_release);
    return 0;
}

static void on_shutdown(void *arg) { (void)arg; quit = 1; }
static void on_signal(int s) { (void)s; quit = 1; }

static void fft(float *re, float *im, int n) {
    for (int i = 1, j = 0; i < n; i++) {
        int bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) {
            float t = re[i]; re[i] = re[j]; re[j] = t;
            t = im[i]; im[i] = im[j]; im[j] = t;
        }
    }
    for (int len = 2; len <= n; len <<= 1) {
        const float a = -2.0f * (float)M_PI / (float)len;
        const float wr = cosf(a), wi = sinf(a);
        for (int i = 0; i < n; i += len) {
            float cr = 1.0f, ci = 0.0f;
            for (int k = 0; k < len / 2; k++) {
                const int p = i + k, q = p + len / 2;
                const float xr = re[q] * cr - im[q] * ci;
                const float xi = re[q] * ci + im[q] * cr;
                re[q] = re[p] - xr; im[q] = im[p] - xi;
                re[p] += xr; im[p] += xi;
                const float t = cr * wr - ci * wi;
                ci = cr * wi + ci * wr;
                cr = t;
            }
        }
    }
}

// power at each frequency over the latest n samples; a full-scale sine
// adds up to 1
static void measure(float *power, int n) {
    static float re[LONG], im[LONG];
    const uint32_t end = atomic_load_explicit(&written, memory_order_acquire);
    for (int i = 0; i < n; i++) {
        const float w = 0.5f - 0.5f * cosf(2.0f * (float)M_PI * (float)i / (float)n);
        re[i] = ring[(end - (uint32_t)n + (uint32_t)i) & (RING - 1)] * w;
        im[i] = 0.0f;
    }
    fft(re, im, n);
    const float scale = 4.0f / ((float)n * (float)n) * 4.0f / 1.5f;
    for (int i = 0; i <= n / 2; i++) {
        power[i] = (re[i] * re[i] + im[i] * im[i]) * scale;
    }
}

// sum the power between two frequencies, counting part-covered bins in part
static float band_power(const float *power, int n, float rate, float lo, float hi) {
    const float width = rate / (float)n;
    float sum = 0.0f;
    for (int i = 1; i <= n / 2; i++) {
        const float a = ((float)i - 0.5f) * width, b = a + width;
        const float from = a > lo ? a : lo, to = b < hi ? b : hi;
        if (to > from) sum += power[i] * (to - from) / width;
    }
    return sum;
}

static size_t put_string(char *out, size_t at, const char *s) {
    const size_t n = strlen(s), padded = (n / 4 + 1) * 4;
    memset(out + at, 0, padded);
    memcpy(out + at, s, n);
    return at + padded;
}

static double lane_value(uint32_t group, uint32_t levels) {
    uint32_t bits = group << 17 | levels << 1;
    if (!__builtin_parity(bits)) bits |= 1;
    return (bits + 0.5) / 8388608.0;
}

static void report(const char *state) {
    printf("%s\n", state);
    FILE *f = fopen(STATE_FILE, "w");
    if (!f) return;
    fprintf(f, "%s\n", state);
    fclose(f);
}

// Only one copy may run. One that has just been told to stop needs a
// moment, so wait for it before deciding it is staying.
static int take_lock(void) {
    const int lock = open(LOCK_FILE, O_CREAT | O_RDWR, 0666);
    for (int i = 0; lock >= 0 && i < 20; i++) {
        if (flock(lock, LOCK_EX | LOCK_NB) == 0) return 1;
        usleep(100000);
    }
    return 0;
}

static int read_ip(char *ip, size_t size) {
    FILE *f = fopen(FLAG_FILE, "r");
    if (!f) return 0;
    char line[64] = "";
    if (fgets(line, sizeof line, f)) {
        line[strcspn(line, "\r\n ")] = 0;
        if (line[0]) snprintf(ip, size, "%s", line);
    }
    fclose(f);
    return ip[0] != 0;
}

// listen to whatever feeds the physical outputs
static int connect_to_output(jack_client_t *client) {
    int ok = 1;
    for (int c = 0; c < 2; c++) {
        char sink[32], fallback[32];
        snprintf(sink, sizeof sink, "system:playback_%d", c + 1);
        snprintf(fallback, sizeof fallback, "crone:output_%d", c + 1);
        int linked = 0;
        jack_port_t *port = jack_port_by_name(client, sink);
        const char **from = port ? jack_port_get_all_connections(client, port) : NULL;
        for (int i = 0; from && from[i]; i++) {
            const int e = jack_connect(client, from[i], jack_port_name(in_port[c]));
            if (e == 0 || e == EEXIST) { linked = 1; printf("listening to %s\n", from[i]); }
        }
        if (from) jack_free(from);
        if (!linked) {
            const int e = jack_connect(client, fallback, jack_port_name(in_port[c]));
            linked = e == 0 || e == EEXIST;
            if (linked) printf("listening to %s\n", fallback);
        }
        ok = ok && linked;
    }
    return ok;
}

int main(void) {
    char ip[64] = "";
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (!take_lock()) return 0;
    if (!read_ip(ip, sizeof ip)) return 0;
    signal(SIGTERM, on_signal);
    signal(SIGINT, on_signal);

    jack_client_t *client = jack_client_open("pfspectrum", JackNoStartServer, NULL);
    if (!client) { report("can't reach JACK"); return 1; }
    jack_set_process_callback(client, process, NULL);
    jack_on_shutdown(client, on_shutdown, NULL);
    for (int c = 0; c < 2; c++) {
        in_port[c] = jack_port_register(client, c ? "in_2" : "in_1",
                                        JACK_DEFAULT_AUDIO_TYPE, JackPortIsInput, 0);
        if (!in_port[c]) { report("can't reach JACK"); jack_client_close(client); return 1; }
    }
    if (jack_activate(client) != 0 || !connect_to_output(client)) {
        report("can't hear norns");
        jack_client_close(client);
        return 1;
    }
    const float rate = (float)jack_get_sample_rate(client);
    printf("spectrum running, realtime: %s\n", jack_is_realtime(client) ? "yes" : "no");
    report("listening");

    const int sock = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in relay = {.sin_family = AF_INET, .sin_port = htons(RELAY_PORT)};
    inet_pton(AF_INET, "127.0.0.1", &relay.sin_addr);

    static float longp[LONG / 2 + 1], shortp[SHORT / 2 + 1];
    float top = -30.0f;
    uint32_t tick = 0;
    struct timespec next;
    clock_gettime(CLOCK_MONOTONIC, &next);
    while (!quit) {
        if (tick % 4 == 0 && !read_ip(ip, sizeof ip)) break;
        measure(longp, LONG);
        measure(shortp, SHORT);

        float db[BANDS], loudest = -200.0f;
        for (int b = 0; b < BANDS; b++) {
            const float lo = LOW_HZ * powf(HIGH_HZ / LOW_HZ, (float)b / BANDS);
            const float hi = LOW_HZ * powf(HIGH_HZ / LOW_HZ, (float)(b + 1) / BANDS);
            const float p = lo < SPLIT_HZ ? band_power(longp, LONG, rate, lo, hi)
                                          : band_power(shortp, SHORT, rate, lo, hi);
            db[b] = 10.0f * log10f(p + 1e-20f);
            if (db[b] < QUIET_DB) db[b] = -200.0f;
            else db[b] += TILT_DB * log2f(sqrtf(lo * hi) / 1000.0f);
            if (db[b] > loudest) loudest = db[b];
        }
        top -= RELAX_DB / RATE;
        if (loudest > top) top = loudest;
        if (top < -40.0f) top = -40.0f;

        char text[64] = "a=";
        for (uint32_t g = 0; g < 4; g++) {
            uint32_t levels = 0;
            for (int i = 0; i < 4; i++) {
                float v = (db[g * 4 + i] - top) / SHOW_DB + 1.0f;
                v = v < 0.0f ? 0.0f : v > 1.0f ? 1.0f : v;
                levels = levels << 4 | (uint32_t)(v * 15.0f + 0.5f);
            }
            const size_t n = strlen(text);
            snprintf(text + n, sizeof text - n, "%s%.8f", g ? "," : "",
                     lane_value((tick & 15) << 2 | g, levels));
        }
        char msg[256];
        size_t n = put_string(msg, 0, "/lanes");
        n = put_string(msg, n, ",ss");
        n = put_string(msg, n, ip);
        n = put_string(msg, n, text);
        sendto(sock, msg, n, 0, (struct sockaddr *)&relay, sizeof relay);

        tick++;
        next.tv_nsec += 1000000000L / RATE;
        if (next.tv_nsec >= 1000000000L) { next.tv_nsec -= 1000000000L; next.tv_sec++; }
        clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &next, NULL);
    }
    if (quit) report("audio stopped");  // JACK went away, or we were killed
    jack_client_close(client);
    printf("spectrum stopped\n");
    return 0;
}
