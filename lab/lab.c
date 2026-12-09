// Test bench for Texel's AArch64 interpreter (Tools/switch-core). It loads one or more builds of the interpreter
// library side by side and either
//
//   lab diff  --lib BASE --lib NEW [--programs N] [--seed S]
//       runs random instruction sequences on Unicorn (the reference, through BASE's classic engine) and on every
//       build's direct engine, and compares registers, flags and memory. Exit status 1 if a build other than the
//       first differs from both the first build and Unicorn on any program: a change may fix an old difference,
//       never add one.
//
//   lab bench --lib BASE --lib NEW --kernels kernels.bin [--reps R] [--ms T] [--only NAME]
//       runs the guest benchmark kernels (lab/kernels) on every build, alternating builds between passes, and
//       reports each build's best time per kernel and the geometric mean of the speedups over the first build.
//
// No games, keys or firmware are involved: the guest code is either random or the kernels in lab/kernels.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <inttypes.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// ---- The interpreter library's C interface (Tools/switch-core/interpreter.c) ----
typedef bool (*track_fn)(void *, uint64_t, int);
typedef uint64_t (*counter_fn)(void *, int);
typedef int (*create_fn)(void **, int, void *, uint64_t, const uint64_t *, int, int, int, void *, track_fn, counter_fn);
typedef void (*destroy_fn)(void *);
typedef int (*flush_fn)(void *, int);
typedef int (*run_fn)(void *, uint64_t, uint32_t, uint32_t *, uint64_t *);
typedef int (*reg_fn)(void *, unsigned, void *, int);
typedef uint64_t (*count_fn)(void);

enum { REG_SP = 31, REG_PC = 32, REG_STATE, REG_FPCR, REG_FPSR, REG_TLS, REG_TLS_RO, REG_VECTOR = 64 };
enum { ERR_INSN_INVALID = 10, ERR_RAN_TOO_LONG = 1000 };

typedef struct {
    const char *path;
    const char *name;
    void *handle;
    create_fn create;
    destroy_fn destroy;
    flush_fn flush;
    run_fn run;
    reg_fn reg;
    count_fn native_insns;
} Lib;

#define MAX_LIBS 8
static Lib g_libs[MAX_LIBS];
static int g_lib_count;

static void *need(void *handle, const char *path, const char *symbol) {
    void *p = dlsym(handle, symbol);
    if (!p) { fprintf(stderr, "%s: missing %s\n", path, symbol); exit(2); }
    return p;
}

static void lib_open(Lib *lib, const char *path) {
    lib->path = path;
    const char *slash = strrchr(path, '/');
    lib->name = slash ? slash + 1 : path;
    lib->handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!lib->handle) { fprintf(stderr, "dlopen %s: %s\n", path, dlerror()); exit(2); }
    lib->create = (create_fn)need(lib->handle, path, "nx_cpu_create");
    lib->destroy = (destroy_fn)need(lib->handle, path, "nx_cpu_destroy");
    lib->flush = (flush_fn)need(lib->handle, path, "nx_cpu_flush");
    lib->run = (run_fn)need(lib->handle, path, "nx_cpu_run");
    lib->reg = (reg_fn)need(lib->handle, path, "nx_cpu_reg");
    lib->native_insns = (count_fn)need(lib->handle, path, "nx_cpu_native_insns");
}

// ---- A guest machine: 64 MiB of RAM at guest address 0, identity mapped ----
#define RAM_BITS 26
#define RAM_SIZE (UINT64_C(1) << RAM_BITS)
#define PAGE_COUNT (RAM_SIZE >> 12)
#define CODE_BASE UINT64_C(0x10000)
#define STACK_TOP UINT64_C(0x3ff0000)

typedef struct {
    Lib *lib;
    bool classic;
    uint8_t *ram;
    uint64_t *table;
    void *cpu;
} Machine;

static uint64_t g_scatter; // --scatter: pages per contiguous block of the guest-to-host mapping (0 = identity)

static uint64_t g_track_calls;
static bool track_page(void *owner, uint64_t va, int write) { (void)owner; (void)va; (void)write; g_track_calls++; return true; }
static uint64_t counter_ticks;
static uint64_t read_counter(void *owner, int virt) { (void)owner; (void)virt; return counter_ticks += 1000; }

static void machine_init(Machine *m, Lib *lib, bool classic) {
    m->lib = lib;
    m->classic = classic;
    if (posix_memalign((void **)&m->ram, 16384, RAM_SIZE) != 0) { perror("ram"); exit(2); }
    memset(m->ram, 0, RAM_SIZE);
    m->table = calloc(PAGE_COUNT, sizeof(uint64_t));
    // Guest pages go to host pages in shuffled blocks of g_scatter pages (0: guest address = host offset). A game's
    // memory isn't one contiguous host range either, and a change that only works with identity mapping must not
    // look good here.
    uint64_t block = g_scatter ? g_scatter : PAGE_COUNT, blocks = PAGE_COUNT / block;
    uint64_t *order = malloc(blocks * sizeof(uint64_t));
    for (uint64_t b = 0; b < blocks; b++) order[b] = b;
    uint64_t r = 0x5DEECE66Dull;
    for (uint64_t b = blocks; b > 1; b--) {
        r ^= r << 13; r ^= r >> 7; r ^= r << 17;
        uint64_t j = r % b, t = order[b - 1];
        order[b - 1] = order[j];
        order[j] = t;
    }
    for (uint64_t p = 0; p < PAGE_COUNT; p++)
        m->table[p] = (uint64_t)(uintptr_t)(m->ram + ((order[p / block] * block + p % block) << 12));
    free(order);
    if (classic) setenv("TEXEL_SWITCH_INTERP", "classic", 1);
    int err = lib->create(&m->cpu, 1, m->ram, RAM_SIZE, m->table, RAM_BITS, 0, 16, m, track_page, read_counter);
    if (classic) unsetenv("TEXEL_SWITCH_INTERP");
    if (err) { fprintf(stderr, "%s: nx_cpu_create failed (%d)\n", lib->name, err); exit(2); }
}

static uint8_t *guest_host(const Machine *m, uint64_t va) {
    return (uint8_t *)(uintptr_t)m->table[va >> 12] + (va & 4095u);
}
static void guest_write(Machine *m, uint64_t va, const void *src, size_t n) {
    const uint8_t *from = src;
    while (n) {
        size_t chunk = 4096u - (va & 4095u);
        if (chunk > n) chunk = n;
        memcpy(guest_host(m, va), from, chunk);
        va += chunk; from += chunk; n -= chunk;
    }
}
static void guest_read(const Machine *m, uint64_t va, void *dst, size_t n) {
    uint8_t *to = dst;
    while (n) {
        size_t chunk = 4096u - (va & 4095u);
        if (chunk > n) chunk = n;
        memcpy(to, guest_host(m, va), chunk);
        va += chunk; to += chunk; n -= chunk;
    }
}

static void set_x(Machine *m, unsigned index, uint64_t value) { m->lib->reg(m->cpu, index, &value, 1); }
static uint64_t get_x(Machine *m, unsigned index) { uint64_t v = 0; m->lib->reg(m->cpu, index, &v, 0); return v; }

typedef struct { int err; uint32_t trap; uint64_t fault; uint64_t pc; } RunResult;

// Slices a run may take (lab diff lowers it: a random program that loops forever must not stop the check).
static uint64_t g_max_slices = UINT64_C(1) << 32;

// Runs from pc until a trap (the SVC that ends every program and kernel) or an error.
static RunResult run_to_trap(Machine *m, uint64_t pc) {
    RunResult r = { 0, 0, 0, pc };
    for (uint64_t slices = 0; slices < g_max_slices; slices++) {
        r.err = m->lib->run(m->cpu, r.pc, 0, &r.trap, &r.fault);
        r.pc = get_x(m, REG_PC);
        if (r.err || r.trap) return r;
    }
    r.err = ERR_RAN_TOO_LONG; // a program that never ends: every build must agree that it doesn't
    return r;
}

// ---- Random numbers ----
static uint64_t g_rng;
static uint64_t rnd(void) {
    g_rng ^= g_rng << 13; g_rng ^= g_rng >> 7; g_rng ^= g_rng << 17;
    return g_rng;
}
static uint32_t rnd_below(uint32_t n) { return (uint32_t)(rnd() % n); }

// ---- diff: random programs ----
#define DATA_BASE UINT64_C(0x1000000)
#define DATA_WINDOW (UINT64_C(256) << 10) // compared and reset around X28
#define BODY_MAX 96
#define GOT_BASE (DATA_BASE + DATA_WINDOW + UINT64_C(0x1000)) // GOT entries of import stubs, out of the loads' reach

enum { CLASS_DP_IMM, CLASS_DP_REG, CLASS_LDST, CLASS_SIMD, CLASS_BRANCH, CLASS_COUNT };
static const char *const class_names[CLASS_COUNT] = { "dp-imm", "dp-reg", "load/store", "simd/fp", "branch" };

// Registers the program keeps for itself: X26 counts loop passes, X27 is a small register offset, X28 is the base
// of every memory access.
static bool reserved(uint32_t r) { return r == 26 || r == 27 || r == 28; }

static uint32_t gen_branch(uint32_t index, uint32_t end) {
    // Forward only, to an instruction after this one and at most the loop's closing SUB (index `end`).
    uint32_t k = 1 + rnd_below(end - index);
    uint32_t rt = rnd_below(31);
    while (reserved(rt)) rt = rnd_below(31);
    switch (rnd_below(5)) {
    case 0: return 0x14000000u | k;
    case 1: return 0x94000000u | k; // BL: writes X30
    case 2: return 0x54000000u | (k << 5) | rnd_below(15);
    case 3: return ((uint32_t)rnd_below(2) << 31) | 0x34000000u | ((uint32_t)rnd_below(2) << 24) | (k << 5) | rt;
    default: {
        uint32_t bit = rnd_below(64);
        return ((bit >> 5) << 31) | 0x36000000u | ((uint32_t)rnd_below(2) << 24) | ((bit & 31) << 19) |
               ((k & 0x3fff) << 5) | rt;
    }
    }
}

static uint32_t gen_insn(int cls, uint32_t index, uint32_t end) {
    for (;;) {
        uint32_t w = (uint32_t)rnd();
        switch (cls) {
        case CLASS_DP_IMM: w = (w & ~(7u << 26)) | (4u << 26); break;
        case CLASS_DP_REG: w = (w & ~(7u << 25)) | (5u << 25); break;
        case CLASS_SIMD: w = (w & ~(7u << 25)) | (7u << 25); break;
        case CLASS_BRANCH: return gen_branch(index, end);
        case CLASS_LDST: {
            w = (w & ~(1u << 27 | 1u << 25)) | (1u << 27); // op0 = x1x0
            w = (w & ~(31u << 5)) | (28u << 5);             // Rn = X28
            uint32_t op = (w >> 24) & 0x3f;                 // bits 29:24
            if (((w >> 27) & 7) == 7 && !((w >> 24) & 1) && ((w >> 21) & 1) && ((w >> 10) & 3) == 2)
                w = (w & ~(31u << 16)) | (27u << 16);       // register offset: Rm = X27
            if (op == 0x0c || op == 0x0d)                   // SIMD structure loads/stores: Rm is the post-index
                w = (w & ~(31u << 16)) | ((rnd_below(2) ? 27u : 31u) << 16);
            if (op == 0x08) {                               // exclusives: Rs is a status destination
                uint32_t rs = rnd_below(26);
                w = (w & ~(31u << 16)) | (rs << 16);
            }
            if (reserved((w >> 10) & 31) && ((w >> 27) & 7) == 5) continue; // pairs: Rt2
            break;
        }
        }
        if (reserved(w & 31)) continue;
        return w;
    }
}

typedef struct {
    uint32_t words[BODY_MAX + 4];
    uint32_t count;
    int classes[BODY_MAX + 4];
    uint64_t x[31], sp;
    uint64_t v[32][2];
    uint64_t nzcv, fpcr;
    uint32_t stubs;                  // import stubs in the program, each with its GOT entry
    uint64_t got_va[BODY_MAX / 4], got_value[BODY_MAX / 4];
} Program;

static uint64_t interesting_value(void) {
    switch (rnd_below(8)) {
    case 0: return 0;
    case 1: return rnd_below(16);
    case 2: return UINT64_MAX - rnd_below(4);
    case 3: return UINT64_C(1) << rnd_below(64);
    case 4: return (uint64_t)(uint32_t)rnd();
    case 5: return UINT64_C(0x8000000000000000) + rnd_below(4) - 2;
    default: return rnd();
    }
}

static uint64_t interesting_float_bits(void) {
    static const uint64_t specials[] = {
        0x7ff8000000000000ull, 0x7ff0000000000001ull, 0x7ff0000000000000ull, 0xfff0000000000000ull,
        0x0000000000000001ull, 0x8000000000000000ull, 0x3ff0000000000000ull, 0x7fc000007fc00000ull,
        0x7f8000017f800001ull, 0x0000000100000001ull, 0x3f8000003f800000ull, 0xff800000ff800000ull,
    };
    if (rnd_below(4) == 0) return specials[rnd_below(sizeof specials / sizeof specials[0])];
    return rnd_below(2) ? rnd() : interesting_value();
}

static void gen_program(Program *p) {
    uint32_t body = 8 + rnd_below(BODY_MAX - 8);
    uint32_t iters = 1 + rnd_below(4);
    p->count = body + 4;
    p->words[0] = 0xD2800000u | (iters << 5) | 26u; // MOVZ X26, #iters
    p->classes[0] = -1;
    uint32_t end = body + 1;                         // index of the SUB that closes the loop
    p->stubs = 0;
    for (uint32_t i = 1; i <= body; i++) {
        // Now and then an import stub (ADRP; LDR; ADD; BR through a GOT entry, which the interpreter may run as one
        // record) to a later instruction, or a near miss that must not be taken for one.
        if (i + 4u <= end && rnd_below(40) == 0) {
            uint32_t a = rnd_below(26), b = rnd_below(26);
            while (b == a) b = rnd_below(26);
            uint64_t got = GOT_BASE + ((uint64_t)rnd_below(4) << 12) + 8u * rnd_below(512);
            uint64_t page_delta = (got >> 12) - ((CODE_BASE + 4u * i) >> 12);
            uint32_t off = (uint32_t)(got & 4095u), add_off = off, br_reg = b;
            switch (rnd_below(6)) { // near misses
            case 0: add_off = (off + 8u) & 4095u; break;
            case 1: br_reg = a; break;
            default: break;
            }
            p->words[i] = 0x90000000u | (uint32_t)((page_delta & 3u) << 29) | (uint32_t)(((page_delta >> 2) & 0x7FFFFu) << 5) | a;
            p->words[i + 1] = 0xF9400000u | ((off / 8u) << 10) | (a << 5) | b;
            p->words[i + 2] = 0x91000000u | (add_off << 10) | (a << 5) | a;
            p->words[i + 3] = 0xD61F0000u | (br_reg << 5);
            p->classes[i] = p->classes[i + 1] = p->classes[i + 2] = p->classes[i + 3] = CLASS_BRANCH;
            p->got_va[p->stubs] = got;
            // Every stub goes to the loop's closing SUB. A branch can land in the middle of a stub, and its BR then
            // jumps through whatever the register holds: if that could be an earlier stub's target, behind this one,
            // the program could loop without ever counting down X26. Code addresses in registers are all the SUB's.
            p->got_value[p->stubs] = CODE_BASE + 4u * end;
            p->stubs++;
            i += 3u;
            continue;
        }
        uint32_t r = rnd_below(100);
        int cls = r < 20 ? CLASS_DP_IMM : r < 45 ? CLASS_DP_REG : r < 70 ? CLASS_LDST : r < 90 ? CLASS_SIMD : CLASS_BRANCH;
        p->words[i] = gen_insn(cls, i, end);
        p->classes[i] = cls;
    }
    p->words[end] = 0xD1000400u | (26u << 5) | 26u;                              // SUB X26, X26, #1
    p->words[end + 1] = 0xB5000000u | ((uint32_t)(-(int32_t)end & 0x7ffff) << 5) | 26u; // CBNZ X26, body start
    p->words[end + 2] = 0xD4000001u;                                              // SVC #0
    p->classes[end] = p->classes[end + 1] = p->classes[end + 2] = -1;
    for (int i = 0; i < 31; i++) {
        p->x[i] = interesting_value();
        // No register starts out pointing into the program (1 << 16 is CODE_BASE): a stub's BR, entered halfway, jumps
        // through its register, and back to the start the loop would never end.
        while (p->x[i] - CODE_BASE < 4u * (uint64_t)p->count) p->x[i] = rnd();
    }
    p->x[27] = rnd_below(256);
    p->x[28] = DATA_BASE;
    p->sp = (DATA_BASE + DATA_WINDOW) & ~UINT64_C(15);
    for (int i = 0; i < 32; i++) { p->v[i][0] = interesting_float_bits(); p->v[i][1] = interesting_float_bits(); }
    p->nzcv = (rnd() & 0xF) << 28;
    p->fpcr = rnd_below(5) == 0 ? ((rnd_below(4) << 22) | (rnd_below(2) << 24) | (rnd_below(2) << 25)) : 0;
}

static uint8_t *g_window_template;

static void load_program(Machine *m, const Program *p) {
    guest_write(m, CODE_BASE, p->words, p->count * 4u);
    guest_write(m, DATA_BASE - DATA_WINDOW / 2, g_window_template, DATA_WINDOW);
    for (uint32_t k = 0; k < p->stubs; k++) guest_write(m, p->got_va[k], &p->got_value[k], 8);
    m->lib->flush(m->cpu, 1);
    for (unsigned i = 0; i < 31; i++) set_x(m, i, p->x[i]);
    set_x(m, REG_SP, p->sp);
    set_x(m, REG_STATE, p->nzcv);
    set_x(m, REG_FPCR, p->fpcr);
    set_x(m, REG_FPSR, 0);
    for (unsigned i = 0; i < 32; i++) m->lib->reg(m->cpu, REG_VECTOR + i, (void *)p->v[i], 1);
}

typedef struct {
    RunResult run;
    uint64_t x[31], sp, nzcv, fpsr;
    uint64_t v[32][2];
} Outcome;

static void capture(Machine *m, RunResult r, Outcome *o) {
    o->run = r;
    for (unsigned i = 0; i < 31; i++) o->x[i] = get_x(m, i);
    o->sp = get_x(m, REG_SP);
    o->nzcv = get_x(m, REG_STATE) & 0xF0000000u;
    o->fpsr = get_x(m, REG_FPSR) & 0xF800009Fu;
    for (unsigned i = 0; i < 32; i++) m->lib->reg(m->cpu, REG_VECTOR + i, o->v[i], 0);
}

// Returns NULL when equal, else a description of the first difference.
static const char *compare(const Outcome *a, const Machine *ma, const Outcome *b, const Machine *mb, char *buf, size_t cap) {
    if ((a->run.err != 0) != (b->run.err != 0) || a->run.trap != b->run.trap) {
        snprintf(buf, cap, "stop: err %d trap %u pc %" PRIx64 " vs err %d trap %u pc %" PRIx64, a->run.err, a->run.trap,
                 a->run.pc, b->run.err, b->run.trap, b->run.pc);
        return buf;
    }
    if (a->run.err) return NULL; // both stopped with an error; the state at a fault isn't compared
    if (a->run.pc != b->run.pc) { snprintf(buf, cap, "pc %" PRIx64 " vs %" PRIx64, a->run.pc, b->run.pc); return buf; }
    for (int i = 0; i < 31; i++)
        if (a->x[i] != b->x[i]) {
            snprintf(buf, cap, "x%d %016" PRIx64 " vs %016" PRIx64, i, a->x[i], b->x[i]);
            return buf;
        }
    if (a->sp != b->sp) { snprintf(buf, cap, "sp %" PRIx64 " vs %" PRIx64, a->sp, b->sp); return buf; }
    if (a->nzcv != b->nzcv) { snprintf(buf, cap, "nzcv %" PRIx64 " vs %" PRIx64, a->nzcv, b->nzcv); return buf; }
    for (int i = 0; i < 32; i++)
        if (a->v[i][0] != b->v[i][0] || a->v[i][1] != b->v[i][1]) {
            snprintf(buf, cap, "v%d %016" PRIx64 "%016" PRIx64 " vs %016" PRIx64 "%016" PRIx64, i, a->v[i][1],
                     a->v[i][0], b->v[i][1], b->v[i][0]);
            return buf;
        }
    if (a->fpsr != b->fpsr) { snprintf(buf, cap, "fpsr %" PRIx64 " vs %" PRIx64, a->fpsr, b->fpsr); return buf; }
    static uint8_t *wa, *wb;
    if (!wa) { wa = malloc(DATA_WINDOW); wb = malloc(DATA_WINDOW); }
    guest_read(ma, DATA_BASE - DATA_WINDOW / 2, wa, DATA_WINDOW);
    guest_read(mb, DATA_BASE - DATA_WINDOW / 2, wb, DATA_WINDOW);
    if (memcmp(wa, wb, DATA_WINDOW) != 0) {
        size_t i = 0;
        while (wa[i] == wb[i]) i++;
        snprintf(buf, cap, "memory at %" PRIx64 ": %02x vs %02x", DATA_BASE - DATA_WINDOW / 2 + i, wa[i], wb[i]);
        return buf;
    }
    return NULL;
}

static void print_program(const Program *p) {
    for (uint32_t i = 0; i < p->count; i++)
        fprintf(stderr, "    %05" PRIx64 ": %08x  %s\n", CODE_BASE + i * 4u, p->words[i],
                p->classes[i] >= 0 ? class_names[p->classes[i]] : "frame");
}

static int cmd_diff(long programs, uint64_t seed) {
    g_max_slices = 65536;
    Machine ref, direct[MAX_LIBS];
    machine_init(&ref, &g_libs[0], true);
    for (int i = 0; i < g_lib_count; i++) machine_init(&direct[i], &g_libs[i], false);
    g_window_template = malloc(DATA_WINDOW);

    long unicorn_diff[MAX_LIBS] = { 0 }, base_diff[MAX_LIBS] = { 0 }, fixed[MAX_LIBS] = { 0 }, regressions[MAX_LIBS] = { 0 };
    long skipped = 0, faulted = 0;
    long base_class_diff[CLASS_COUNT] = { 0 };
    char buf[256], buf2[256];
    Program p;
    Outcome want, got[MAX_LIBS];
    for (long n = 0; n < programs; n++) {
        g_rng = seed * 0x9E3779B97F4A7C15ull + (uint64_t)n * 0xD1B54A32D192ED03ull + 1;
        for (int k = 0; k < 4; k++) rnd();
        gen_program(&p);
        for (uint64_t i = 0; i < DATA_WINDOW; i += 8) { uint64_t v = rnd(); memcpy(g_window_template + i, &v, 8); }

        // Unicorn decides what is a valid instruction: an encoding it rejects becomes a NOP.
        RunResult r;
        int tries = 0;
        for (;;) {
            load_program(&ref, &p);
            r = run_to_trap(&ref, CODE_BASE);
            if (r.err != ERR_INSN_INVALID || tries++ > 64) break;
            uint64_t at = (r.pc - CODE_BASE) / 4u;
            if (r.pc < CODE_BASE || at >= p.count || p.classes[at] < 0) break;
            p.words[at] = 0xD503201Fu;
        }
        if (r.err == ERR_INSN_INVALID) { skipped++; continue; }
        if (r.err) faulted++;
        capture(&ref, r, &want);

        for (int i = 0; i < g_lib_count; i++) {
            load_program(&direct[i], &p);
            capture(&direct[i], run_to_trap(&direct[i], CODE_BASE), &got[i]);
        }
        for (int i = 0; i < g_lib_count; i++) {
            const char *vs_ref = compare(&got[i], &direct[i], &want, &ref, buf, sizeof buf);
            if (vs_ref) unicorn_diff[i]++;
            if (i == 0) {
                if (vs_ref) {
                    // Find the class of the first instruction to blame, roughly: the classes present.
                    bool seen[CLASS_COUNT] = { false };
                    for (uint32_t k = 0; k < p.count; k++) if (p.classes[k] >= 0) seen[p.classes[k]] = true;
                    for (int c = 0; c < CLASS_COUNT; c++) if (seen[c]) base_class_diff[c]++;
                }
                continue;
            }
            const char *vs_base = compare(&got[i], &direct[i], &got[0], &direct[0], buf2, sizeof buf2);
            if (!vs_base) continue;
            base_diff[i]++;
            if (!vs_ref) { fixed[i]++; continue; }
            if (regressions[i]++ < 5) {
                fprintf(stderr, "REGRESSION in %s, program %ld (seed %" PRIu64 "):\n  vs %s: %s\n  vs Unicorn: %s\n",
                        g_libs[i].name, n, seed, g_libs[0].name, vs_base, vs_ref);
                print_program(&p);
            }
        }
    }
    long ran = programs - skipped;
    printf("| build | programs | differ from Unicorn | differ from %s | of those, now match Unicorn | regressions |\n",
           g_libs[0].name);
    printf("|---|---:|---:|---:|---:|---:|\n");
    for (int i = 0; i < g_lib_count; i++)
        printf("| %s | %ld | %ld | %ld | %ld | %ld |\n", g_libs[i].name, ran, unicorn_diff[i], i ? base_diff[i] : 0,
               i ? fixed[i] : 0, i ? regressions[i] : 0);
    printf("\n%ld programs stopped with a fault on Unicorn; %ld skipped (no valid encoding found).\n", faulted, skipped);
    printf("Programs where %s differs from Unicorn, by instruction classes present:", g_libs[0].name);
    for (int c = 0; c < CLASS_COUNT; c++) printf(" %s %ld;", class_names[c], base_class_diff[c]);
    printf("\n");
    for (int i = 1; i < g_lib_count; i++) if (regressions[i]) return 1;
    return 0;
}

// ---- bench: guest kernels ----
typedef struct { uint64_t magic, count, entries, stub, bss_end; } KernelHeader;

static double now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static uint8_t *read_file(const char *path, size_t *size) {
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); exit(2); }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *data = malloc((size_t)n);
    if (fread(data, 1, (size_t)n, f) != (size_t)n) { perror(path); exit(2); }
    fclose(f);
    *size = (size_t)n;
    return data;
}

typedef struct { uint64_t result; double ms; uint64_t insns; int err; } KernelRun;

static KernelRun run_kernel(Machine *m, uint64_t fn, uint64_t stub, long n) {
    KernelRun k = { 0 };
    set_x(m, 0, (uint64_t)n);
    set_x(m, 30, stub);
    set_x(m, REG_SP, STACK_TOP);
    set_x(m, REG_STATE, 0);
    set_x(m, REG_FPCR, 0);
    uint64_t before = m->lib->native_insns();
    double t0 = now_ms();
    RunResult r = run_to_trap(m, fn);
    k.ms = now_ms() - t0;
    k.insns = m->lib->native_insns() - before;
    k.err = r.err || r.trap != 2 || r.pc != stub + 4;
    k.result = get_x(m, 0);
    return k;
}

static int cmd_bench(const char *kernels_path, int reps, double target_ms, const char *only) {
    size_t blob_size;
    uint8_t *blob = read_file(kernels_path, &blob_size);
    Machine m[MAX_LIBS];
    for (int i = 0; i < g_lib_count; i++) {
        machine_init(&m[i], &g_libs[i], false);
        guest_write(&m[i], CODE_BASE, blob, blob_size);
    }
    KernelHeader h;
    memcpy(&h, blob, sizeof h);
    if (h.magic != 0x4c41424b45524e31ull) { fprintf(stderr, "%s: not a kernel image\n", kernels_path); return 2; }

    printf("| kernel | guest instructions | %s ms", g_libs[0].name);
    for (int i = 1; i < g_lib_count; i++) printf(" | %s ms | speedup", g_libs[i].name);
    printf(" | %s MIPS |\n|---|---:|---:", g_libs[0].name);
    for (int i = 1; i < g_lib_count; i++) printf("|---:|---:");
    printf("|---:|\n");

    double log_sum[MAX_LIBS] = { 0 };
    int counted = 0, failures = 0;
    for (uint64_t e = 0; e < h.count; e++) {
        uint64_t entry[2];
        guest_read(&m[0], h.entries + e * 16u, entry, 16);
        char name[32] = { 0 };
        for (size_t c = 0; c + 1 < sizeof name; c++) {
            name[c] = (char)*guest_host(&m[0], entry[0] + c);
            if (!name[c]) break;
        }
        if (only && strcmp(only, name) != 0) continue;
        // Pick n so the first build takes at least target_ms, warm: one run of every build first, so the
        // decoding of a big kernel's code (bigcode) doesn't count towards the calibration and leave n at 1.
        long n = 1;
        KernelRun k;
        for (int i = 0; i < g_lib_count; i++) (void)run_kernel(&m[i], entry[1], h.stub, 1);
        for (;;) {
            k = run_kernel(&m[0], entry[1], h.stub, n);
            if (k.err) { fprintf(stderr, "%s: %s stopped early\n", g_libs[0].name, name); return 2; }
            if (k.ms >= target_ms || n >= (1L << 24)) break;
            n *= 2;
        }
        uint64_t expect = k.result, insns = k.insns;
        double best[MAX_LIBS];
        for (int i = 0; i < g_lib_count; i++) best[i] = 1e300;
        for (int r = 0; r < reps; r++)
            for (int j = 0; j < g_lib_count; j++) {
                int i = (j + r) % g_lib_count; // rotate the order between passes
                k = run_kernel(&m[i], entry[1], h.stub, n);
                if (k.err || k.result != expect) {
                    fprintf(stderr, "WRONG RESULT: %s on %s: %016" PRIx64 " (expected %016" PRIx64 ")%s\n", name,
                            g_libs[i].name, k.result, expect, k.err ? ", stopped early" : "");
                    failures++;
                }
                if (k.ms < best[i]) best[i] = k.ms;
            }
        printf("| %s | %" PRIu64 " | %.2f", name, insns, best[0]);
        for (int i = 1; i < g_lib_count; i++) {
            printf(" | %.2f | %.3fx", best[i], best[0] / best[i]);
            log_sum[i] += log(best[0] / best[i]);
        }
        printf(" | %.0f |\n", (double)insns / best[0] / 1e3);
        counted++;
    }
    for (int i = 1; i < g_lib_count; i++)
        printf("\n**%s: geometric mean speedup %.3fx over %s**\n", g_libs[i].name, exp(log_sum[i] / counted), g_libs[0].name);
    return failures ? 1 : 0;
}

// ---- remap: a mapping change keeps the decoded code only when it may (a64_code_note_change) ----
// Guest code runs, then (1) a data page is remapped: the code must still run, and engines that count it say the
// cache was kept; (2) the code page itself is pointed at other host memory holding other code, with only a mapping
// change (no code-generation change): the new code must run; (3) a data change again.
typedef void (*range_fn)(uint64_t, uint64_t);
typedef int (*flushgen_fn)(void *, int64_t, int64_t);

static int remap_run(Machine *m, uint64_t want, const char *step) {
    set_x(m, 0, 0);
    RunResult r = run_to_trap(m, CODE_BASE);
    uint64_t x0 = get_x(m, 0);
    printf("  %-44s x0=%llu %s\n", step, (unsigned long long)x0, x0 == want && !r.err ? "ok" : "WRONG");
    return x0 == want && !r.err ? 0 : 1;
}

// Runs the load at CODE_BASE + 8 (ldr x0, [x1]) with x1 = va.
static int read_run(Machine *m, uint64_t va, uint64_t want, const char *step) {
    set_x(m, 0, 0);
    set_x(m, 1, va);
    RunResult r = run_to_trap(m, CODE_BASE + 8);
    uint64_t x0 = get_x(m, 0);
    printf("  %-44s x0=%llu %s\n", step, (unsigned long long)x0, x0 == want && !r.err ? "ok" : "WRONG");
    return x0 == want && !r.err ? 0 : 1;
}

static int cmd_remap(void) {
    int failures = 0;
    for (int l = 0; l < g_lib_count; l++) {
        Lib *lib = &g_libs[l];
        range_fn changed = (range_fn)dlsym(lib->handle, "nx_cpu_memory_changed_range");
        flushgen_fn flushgen = (flushgen_fn)dlsym(lib->handle, "nx_cpu_flush_generation");
        count_fn kept = (count_fn)dlsym(lib->handle, "a64_cache_mapping_kept");
        if (!changed || !flushgen) { printf("%s: no mapping-change entry points, skipped\n", lib->name); continue; }
        printf("%s\n", lib->name);
        Machine m;
        machine_init(&m, lib, false);
        const uint32_t prog1[2] = { 0xD2800000u | (1u << 5), 0xD4000001u }; // mov x0, #1; svc #0
        const uint32_t prog2[2] = { 0xD2800000u | (2u << 5), 0xD4000001u }; // mov x0, #2; svc #0
        guest_write(&m, CODE_BASE, prog1, sizeof(prog1));
        lib->flush(m.cpu, 1);
        flushgen(m.cpu, 0, 0); // the engine starts below generation 0: the first flush always empties the cache
        set_x(&m, REG_SP, STACK_TOP);
        failures += remap_run(&m, 1, "first run");
        for (int pass = 0; pass < 3; pass++) failures += remap_run(&m, 1, "again (cached)");
        uint64_t kept0 = kept ? kept() : 0;
        // (1) a data page 16 MiB away moves to other host memory
        uint64_t data = UINT64_C(0x1000000);
        uint8_t *spare = NULL;
        if (posix_memalign((void **)&spare, 16384, 3 * 16384) != 0) return 2;
        memset(spare, 0, 3 * 16384);
        m.table[data >> 12] = (uint64_t)(uintptr_t)spare;
        changed(data, 4096);
        flushgen(m.cpu, 1, 0);
        failures += remap_run(&m, 1, "after a data page moved");
        if (kept) {
            bool ok = kept() > kept0;
            printf("  %-44s %s\n", "the block cache was kept", ok ? "ok" : "WRONG");
            failures += !ok;
        }
        // (2) the code page now maps other memory, with other code; only the mapping generation moves
        memcpy(spare + 16384, prog2, sizeof(prog2));
        m.table[CODE_BASE >> 12] = (uint64_t)(uintptr_t)(spare + 16384);
        changed(CODE_BASE, 4096);
        flushgen(m.cpu, 2, 0);
        failures += remap_run(&m, 2, "after the code page was remapped");
        // (3) a data change again: the new code stays
        m.table[data >> 12] = (uint64_t)(uintptr_t)(spare + 2 * 16384);
        changed(data, 4096);
        flushgen(m.cpu, 3, 0);
        failures += remap_run(&m, 2, "after another data change");
        // (4) loads of a 16 KiB block whose four pages sit in one aligned host block (the direct memory view maps
        // such blocks): the first read and later ones, a host write, a move of the block, a read-tracked page
        const uint32_t prog3[2] = { 0xF9400020u, 0xD4000001u }; // ldr x0, [x1]; svc #0
        memcpy(spare + 16384 + 8, prog3, sizeof(prog3));
        uint8_t *blocks = NULL;
        if (posix_memalign((void **)&blocks, 16384, 2 * 16384) != 0) return 2;
        memset(blocks, 0, 2 * 16384);
        uint64_t view = UINT64_C(0x1010000), seven = 7, nine = 9, eleven = 11;
        memcpy(blocks + 8, &seven, 8);
        for (unsigned i = 0; i < 4u; i++) m.table[(view >> 12) + i] = (uint64_t)(uintptr_t)(blocks + 4096u * i);
        changed(view, 16384);
        flushgen(m.cpu, 4, 0);
        failures += read_run(&m, view + 8, 7, "read of a whole host block");
        failures += read_run(&m, view + 8, 7, "the same read again");
        memcpy(blocks + 8, &nine, 8);
        failures += read_run(&m, view + 8, 9, "after the host memory changed");
        memcpy(blocks + 16384 + 8, &eleven, 8);
        for (unsigned i = 0; i < 4u; i++) m.table[(view >> 12) + i] = (uint64_t)(uintptr_t)(blocks + 16384 + 4096u * i);
        changed(view, 16384);
        flushgen(m.cpu, 5, 0);
        failures += read_run(&m, view + 8, 11, "after the block moved");
        failures += read_run(&m, view + 8, 11, "and again");
        m.table[view >> 12] |= UINT64_C(1) << 62; // reads of this page are tracked
        changed(view, 4096);
        flushgen(m.cpu, 6, 0);
        uint64_t tracked0 = g_track_calls;
        failures += read_run(&m, view + 8, 11, "after the page's reads became tracked");
        {
            bool ok = g_track_calls > tracked0;
            printf("  %-44s %s\n", "the tracked read was reported", ok ? "ok" : "WRONG");
            failures += !ok;
        }
        m.table[view >> 12] &= ~(UINT64_C(1) << 62);
        changed(view, 4096);
        flushgen(m.cpu, 7, 0);
        memcpy(blocks + 16384 + 8, &seven, 8);
        failures += read_run(&m, view + 8, 7, "after tracking ended");
        failures += read_run(&m, view + 8, 7, "and again");
        lib->destroy(m.cpu);
    }
    printf("remap: %s\n", failures ? "FAILED" : "all ok");
    return failures ? 1 : 0;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: lab diff|bench --lib PATH [--lib PATH ...] [options]\n");
        return 2;
    }
    const char *cmd = argv[1], *kernels = NULL, *only = NULL;
    long programs = 20000;
    uint64_t seed = 1;
    int reps = 7;
    double target_ms = 40;
    for (int i = 2; i < argc; i++) {
        const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : NULL;
        if (!v) { fprintf(stderr, "%s needs a value\n", a); return 2; }
        if (!strcmp(a, "--lib")) { if (g_lib_count == MAX_LIBS) return 2; lib_open(&g_libs[g_lib_count++], v); }
        else if (!strcmp(a, "--programs")) programs = atol(v);
        else if (!strcmp(a, "--seed")) seed = strtoull(v, NULL, 0);
        else if (!strcmp(a, "--kernels")) kernels = v;
        else if (!strcmp(a, "--reps")) reps = atoi(v);
        else if (!strcmp(a, "--ms")) target_ms = atof(v);
        else if (!strcmp(a, "--only")) only = v;
        else if (!strcmp(a, "--scatter")) g_scatter = strtoull(v, NULL, 0);
        else { fprintf(stderr, "unknown option %s\n", a); return 2; }
        i++;
    }
    if (!g_lib_count) { fprintf(stderr, "give at least one --lib\n"); return 2; }
    if (!strcmp(cmd, "remap")) return cmd_remap();
    if (!strcmp(cmd, "diff")) return cmd_diff(programs, seed);
    if (!strcmp(cmd, "bench")) {
        if (!kernels) { fprintf(stderr, "bench needs --kernels\n"); return 2; }
        return cmd_bench(kernels, reps, target_ms, only);
    }
    fprintf(stderr, "unknown command %s\n", cmd);
    return 2;
}
