// Benchmark kernels for the AArch64 interpreter. They are built freestanding for the Switch's CPU (Cortex-A57,
// ARMv8.0-A: no LSE atomics) and run as guest code. Each kernel sets up its own data on every call and returns a
// checksum, so every build must return the same value: the benchmark doubles as a correctness check.
//
// The mix is meant to resemble game code: integer and pointer work, float physics, NEON vector math, virtual calls,
// a switch-dispatched state machine and memory copies.
#include <stdint.h>
#include <stddef.h>
#include <arm_neon.h>

typedef long (*kernel_fn)(long);

// The compiler may emit calls to these even in freestanding code.
void *memcpy(void *dst, const void *src, size_t n) {
    uint8_t *d = dst;
    const uint8_t *s = src;
    while (n >= 16) { uint64_t a, b; __builtin_memcpy(&a, s, 8); __builtin_memcpy(&b, s + 8, 8);
        __builtin_memcpy(d, &a, 8); __builtin_memcpy(d + 8, &b, 8); d += 16; s += 16; n -= 16; }
    while (n--) *d++ = *s++;
    return dst;
}
void *memset(void *dst, int c, size_t n) {
    uint8_t *d = dst;
    uint64_t v = (uint8_t)c * 0x0101010101010101ull;
    while (n >= 8) { __builtin_memcpy(d, &v, 8); d += 8; n -= 8; }
    while (n--) *d++ = (uint8_t)c;
    return dst;
}
void *memmove(void *dst, const void *src, size_t n) {
    uint8_t *d = dst;
    const uint8_t *s = src;
    if (d < s) while (n--) *d++ = *s++;
    else { d += n; s += n; while (n--) *--d = *--s; }
    return dst;
}

static uint32_t rng_state;
static inline uint32_t rng(void) {
    rng_state = rng_state * 1664525u + 1013904223u;
    return rng_state >> 8;
}

// ---- 1. CRC-32, table driven: byte loads, shifts, table lookups ----
static uint32_t crc_table[256];
static uint8_t crc_buf[16384];
static long k_crc(long n) {
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t c = i;
        for (int k = 0; k < 8; k++) c = (c & 1) ? 0xEDB88320u ^ (c >> 1) : c >> 1;
        crc_table[i] = c;
    }
    rng_state = 1;
    for (size_t i = 0; i < sizeof crc_buf; i++) crc_buf[i] = (uint8_t)rng();
    uint32_t crc = 0;
    for (long r = 0; r < n; r++) {
        uint32_t c = ~crc;
        for (size_t i = 0; i < sizeof crc_buf; i++) c = crc_table[(c ^ crc_buf[i]) & 0xff] ^ (c >> 8);
        crc = ~c;
    }
    return crc;
}

// ---- 2. Quicksort: compares, branches, loads/stores, recursion ----
static int32_t sort_buf[8192];
static void qsort_i32(int32_t *a, long lo, long hi) {
    while (lo < hi) {
        int32_t p = a[(lo + hi) >> 1];
        long i = lo, j = hi;
        while (i <= j) {
            while (a[i] < p) i++;
            while (a[j] > p) j--;
            if (i <= j) { int32_t t = a[i]; a[i] = a[j]; a[j] = t; i++; j--; }
        }
        if (j - lo < hi - i) { qsort_i32(a, lo, j); lo = i; }
        else { qsort_i32(a, i, hi); hi = j; }
    }
}
static long k_sort(long n) {
    uint64_t sum = 0;
    rng_state = 2;
    for (long r = 0; r < n; r++) {
        for (int i = 0; i < 8192; i++) sort_buf[i] = (int32_t)rng() - (1 << 23);
        qsort_i32(sort_buf, 0, 8191);
        for (int i = 0; i < 8192; i += 97) sum = sum * 31 + (uint32_t)sort_buf[i];
    }
    return (long)sum;
}

// ---- 3. Linked lists and a hash map: pointer chasing ----
typedef struct Node { struct Node *next; uint32_t key; uint32_t value; } Node;
static Node pool[4096];
static Node *buckets[512];
static long k_hash(long n) {
    uint64_t sum = 0;
    for (long r = 0; r < n; r++) {
        for (int i = 0; i < 512; i++) buckets[i] = 0;
        rng_state = 3 + (uint32_t)r;
        for (int i = 0; i < 4096; i++) {
            Node *e = &pool[i];
            e->key = rng();
            e->value = (uint32_t)i;
            uint32_t b = (e->key * 2654435761u) >> 23;
            e->next = buckets[b];
            buckets[b] = e;
        }
        rng_state = 3 + (uint32_t)r;
        for (int i = 0; i < 4096; i++) {
            uint32_t key = rng();
            for (Node *e = buckets[(key * 2654435761u) >> 23]; e; e = e->next)
                if (e->key == key) { sum += e->value; break; }
        }
    }
    return (long)sum;
}

// ---- 4. Scalar float physics: fmadd, fsqrt, compares, fcsel ----
typedef struct { float x, y, z, vx, vy, vz; } Particle;
static Particle parts[2048];
static long k_physics(long n) {
    rng_state = 4;
    for (int i = 0; i < 2048; i++) {
        Particle *p = &parts[i];
        p->x = (float)(rng() & 1023) * 0.01f; p->y = (float)(rng() & 1023) * 0.01f; p->z = (float)(rng() & 1023) * 0.01f;
        p->vx = (float)((int)(rng() & 255) - 128) * 0.001f; p->vy = 0; p->vz = (float)((int)(rng() & 255) - 128) * 0.001f;
    }
    const float dt = 1.0f / 60.0f, g = -9.8f;
    for (long r = 0; r < n; r++) {
        for (int i = 0; i < 2048; i++) {
            Particle *p = &parts[i];
            p->vy += g * dt;
            p->x += p->vx * dt; p->y += p->vy * dt; p->z += p->vz * dt;
            if (p->y < 0) { p->y = -p->y; p->vy = -p->vy * 0.8f; }
            float d = __builtin_sqrtf(p->x * p->x + p->z * p->z);
            if (d > 10.0f) { float s = 10.0f / d; p->x *= s; p->z *= s; p->vx = -p->vx; p->vz = -p->vz; }
        }
    }
    uint32_t h = 0;
    for (int i = 0; i < 2048; i++) { uint32_t b; __builtin_memcpy(&b, &parts[i].y, 4); h = h * 33 ^ b; }
    return h;
}

// ---- 5. NEON: 4x4 matrix times vectors (vertex transform) ----
static float32x4_t verts[4096];
static float32x4_t outv[4096];
static long k_neon(long n) {
    rng_state = 5;
    for (int i = 0; i < 4096; i++) {
        float v[4] = { (float)(rng() & 255), (float)(rng() & 255), (float)(rng() & 255), 1.0f };
        verts[i] = vld1q_f32(v);
    }
    float32x4_t c0 = { 0.9f, 0.1f, 0.0f, 0.0f }, c1 = { -0.1f, 0.9f, 0.0f, 0.0f };
    float32x4_t c2 = { 0.0f, 0.0f, 1.0f, 0.0f }, c3 = { 1.0f, 2.0f, 3.0f, 1.0f };
    float32x4_t acc = vdupq_n_f32(0);
    for (long r = 0; r < n; r++) {
        for (int i = 0; i < 4096; i++) {
            float32x4_t v = verts[i];
            float32x4_t o = vmulq_laneq_f32(c0, v, 0);
            o = vfmaq_laneq_f32(o, c1, v, 1);
            o = vfmaq_laneq_f32(o, c2, v, 2);
            o = vfmaq_laneq_f32(o, c3, v, 3);
            outv[i] = o;
            acc = vaddq_f32(acc, vmulq_n_f32(o, 0.001f));
        }
        c3 = vaddq_f32(c3, vdupq_n_f32(0.5f));
    }
    uint32x4_t bits = vreinterpretq_u32_f32(acc);
    return (long)(vgetq_lane_u32(bits, 0) ^ vgetq_lane_u32(bits, 1) * 3 ^ vgetq_lane_u32(bits, 2) * 7 ^ vgetq_lane_u32(bits, 3));
}

// ---- 6. Bytecode VM: switch dispatch through a jump table (BR) ----
enum { OP_PUSH, OP_ADD, OP_SUB, OP_MUL, OP_DUP, OP_SWAP, OP_JNZ, OP_DEC, OP_XOR, OP_SHL, OP_HALT };
static long k_vm(long n) {
    // acc = 1; for (i = n * 2000; i; i--) acc = (acc * 3 + i) ^ (acc << 1);
    static const int32_t prog[] = {
        OP_PUSH, 1,             // acc
        OP_PUSH, 0,             // counter (patched)
        // loop (pc 4): stack = acc, i
        OP_SWAP,                // i, acc
        OP_DUP,                 // i, acc, acc
        OP_PUSH, 3, OP_MUL,     // i, acc, acc*3
        OP_SWAP,                // i, acc*3, acc
        OP_PUSH, 1, OP_SHL,     // i, acc*3, acc<<1
        OP_XOR,                 // i, x
        OP_SWAP,                // x, i
        OP_DEC,                 // x, i-1
        OP_DUP, OP_JNZ, 4,      // x, i-1
        OP_HALT,
    };
    int64_t stack[16];
    int sp = 0;
    int pc = 0;
    for (;;) {
        int32_t op = prog[pc++];
        switch (op) {
        case OP_PUSH: stack[sp++] = (pc == 3) ? n * 2000 : prog[pc]; pc++; break;
        case OP_ADD: sp--; stack[sp - 1] += stack[sp]; break;
        case OP_SUB: sp--; stack[sp - 1] -= stack[sp]; break;
        case OP_MUL: sp--; stack[sp - 1] *= stack[sp]; break;
        case OP_DUP: stack[sp] = stack[sp - 1]; sp++; break;
        case OP_SWAP: { int64_t t = stack[sp - 1]; stack[sp - 1] = stack[sp - 2]; stack[sp - 2] = t; break; }
        case OP_JNZ: sp--; if (stack[sp]) pc = prog[pc]; else pc++; break;
        case OP_DEC: stack[sp - 1]--; break;
        case OP_XOR: sp--; stack[sp - 1] ^= stack[sp]; break;
        case OP_SHL: sp--; stack[sp - 1] <<= stack[sp]; break;
        case OP_HALT: return stack[0]; // x (the counter above it is 0)
        default: return -1;
        }
    }
}

// ---- 7. Virtual calls: function pointers in objects (BLR/RET, stack frames) ----
typedef struct Obj Obj;
typedef struct { int32_t (*update)(Obj *, int32_t); int32_t (*score)(const Obj *); } VTable;
struct Obj { const VTable *vt; int32_t a, b; };
__attribute__((noinline)) static int32_t up_a(Obj *o, int32_t t) { o->a += t; return o->a & 7; }
__attribute__((noinline)) static int32_t up_b(Obj *o, int32_t t) { o->b ^= t * 3; return o->b & 3; }
__attribute__((noinline)) static int32_t up_c(Obj *o, int32_t t) { o->a -= o->b; o->b += t; return 1; }
__attribute__((noinline)) static int32_t sc_a(const Obj *o) { return o->a; }
__attribute__((noinline)) static int32_t sc_b(const Obj *o) { return o->b * 2; }
static const VTable vts[3] = { { up_a, sc_a }, { up_b, sc_b }, { up_c, sc_a } };
static Obj objs[1024];
static long k_vcall(long n) {
    rng_state = 7;
    for (int i = 0; i < 1024; i++) { objs[i].vt = &vts[rng() % 3]; objs[i].a = (int32_t)(rng() & 255); objs[i].b = (int32_t)(rng() & 255); }
    int64_t total = 0;
    for (long r = 0; r < n; r++)
        for (int i = 0; i < 1024; i++) {
            Obj *o = &objs[i];
            total += o->vt->update(o, (int32_t)i);
            total += o->vt->score(o);
        }
    return (long)total;
}

// ---- 8. Memory copies and fills (LDP/STP, Q registers) ----
static uint8_t mem_a[65536], mem_b[65536];
__attribute__((noinline)) static void copy_q(uint8_t *d, const uint8_t *s, size_t n) {
    for (size_t i = 0; i < n; i += 32) {
        uint8x16_t a = vld1q_u8(s + i), b = vld1q_u8(s + i + 16);
        vst1q_u8(d + i, a); vst1q_u8(d + i + 16, b);
    }
}
static long k_memops(long n) {
    for (size_t i = 0; i < sizeof mem_a; i++) mem_a[i] = (uint8_t)(i * 7);
    uint64_t sum = 0;
    for (long r = 0; r < n; r++) {
        copy_q(mem_b, mem_a, sizeof mem_a);
        memset(mem_a + (r & 1023), (int)r, 4096);
        memcpy(mem_a + 8192, mem_b + (r & 255), 16384);
        for (size_t i = 0; i < sizeof mem_b; i += 4096) { uint64_t v; __builtin_memcpy(&v, mem_b + i, 8); sum += v; }
    }
    return (long)sum;
}

// ---- 9. Strings: byte loops, compares ----
static char words[512][16];
static long k_strings(long n) {
    rng_state = 9;
    for (int i = 0; i < 512; i++) {
        int len = 3 + (int)(rng() % 12);
        for (int k = 0; k < len; k++) words[i][k] = (char)('a' + rng() % 6);
        words[i][len] = 0;
    }
    uint64_t h = 0;
    for (long r = 0; r < n; r++) {
        for (int i = 0; i < 512; i++) {
            const char *a = words[i], *b = words[(i * 37 + (int)r) & 511];
            while (*a && *a == *b) { a++; b++; }
            int cmp = (unsigned char)*a - (unsigned char)*b;
            size_t len = 0;
            while (words[i][len]) len++;
            uint32_t fnv = 2166136261u;
            for (size_t k = 0; k < len; k++) fnv = (fnv ^ (uint8_t)words[i][k]) * 16777619u;
            h = h * 131 + fnv + (uint64_t)(cmp > 0) + len;
        }
    }
    return (long)h;
}

// ---- 10. Integer math: 64-bit multiply, divide, bit fields, clz ----
static long k_intmath(long n) {
    uint64_t x = 0x9E3779B97F4A7C15ull, acc = 0;
    for (long i = 0; i < n * 20000; i++) {
        x ^= x << 13; x ^= x >> 7; x ^= x << 17;
        uint64_t q = x / ((uint64_t)(i | 1) + 3);
        uint32_t lo = (uint32_t)x, bits = (lo >> 5) & 0x3ff;
        acc += q + bits + (uint64_t)__builtin_clzll(x | 1) + (uint64_t)((int64_t)x >> 40) + (x % 1000003);
        acc = (acc << 3) | (acc >> 61);
    }
    return (long)acc;
}

// ---- 11. Calls into another module: small functions reached through import stubs (start.S) ----
__attribute__((noinline, used)) uint64_t imp_add(uint64_t a, uint64_t b) { return a + b * 3; }
__attribute__((noinline, used)) uint64_t imp_mix(uint64_t a, uint64_t b) { return (a ^ (b << 7)) + (a >> 11); }
__attribute__((noinline, used)) uint64_t imp_pick(uint64_t a, uint64_t b) { return (a & 1) ? a - b : a + (b >> 1); }
extern uint64_t lab_import_add(uint64_t, uint64_t), lab_import_mix(uint64_t, uint64_t), lab_import_pick(uint64_t, uint64_t);
static long k_imports(long n) {
    uint64_t acc = 1;
    for (long i = 0; i < n * 20000; i++) {
        acc = lab_import_add(acc, (uint64_t)i);
        acc = lab_import_mix(acc, (uint64_t)i);
        acc = lab_import_pick(acc, (uint64_t)i);
    }
    return (long)acc;
}

// ---- 12. A game-sized amount of code: thousands of functions in a random order (bigcode.c, gen_bigcode.py) ----
long k_bigcode(long n);

// ---- Table read by the harness ----
struct entry { const char *name; kernel_fn fn; };
static const struct entry entries[] = {
    { "crc32", k_crc }, { "sort", k_sort }, { "hashmap", k_hash }, { "physics", k_physics }, { "neon", k_neon },
    { "vm", k_vm }, { "vcall", k_vcall }, { "memops", k_memops }, { "strings", k_strings }, { "intmath", k_intmath },
    { "imports", k_imports }, { "bigcode", k_bigcode },
};
extern void lab_return_stub(void);
extern char __bss_end[];
struct header { uint64_t magic; uint64_t count; const struct entry *entries; void (*stub)(void); void *bss_end; };
__attribute__((section(".header"), used)) const struct header lab_header = {
    0x4c41424b45524e31ull /* "LABKERN1" */, sizeof entries / sizeof entries[0], entries, lab_return_stub, __bss_end,
};
