// Direct view of guest memory for loads ("fastmem"), included by a64_exec.c after a64_pred_read_hit.
//
// A load through the TLB checks its page on every access (a64_pred_read_hit). Here one reserved host range mirrors
// guest memory: guest address va is at fm_base + va, so a load reads it there with no check. Host pages are 16 KiB on
// Apple hardware and guest pages 4 KiB, so a 16 KiB block of the view is mapped only when its four guest pages sit
// in one aligned 16 KiB run of host memory and none of them wants to know about reads (read tracking). Everything
// else stays unmapped. A load that hits an unmapped part of the view faults; the signal handler finds the faulting
// instruction in a table each such load adds to (section __DATA,__kl_fastmem: fault address, resume address) and
// resumes at the load's fallback, which hands the access to its slow handler; that maps the area if it can (a64_fm_note).
// A load whose memory can't be mapped switches its guess slot to the TLB path, so it faults at most once.
//
// The view is filled lazily, 2 MiB of guest addresses at a time, on the first fault there. The memory manager reports
// every map, unmap and retag (a64_memory_changed, after it changed the page table); each mapped block in the range is
// checked again and unmapped unless it still qualifies with the same host memory. Mapping (a64_fm_note) and checking
// take one lock and read the page table under it, so a block is never mapped from a page table older than the last
// report. Only reads use the view, and the view is read-only; stores go through the TLB as before.
//
// Apple arm64 only. TEXEL_FASTMEM=0 turns it off. One page table (the running game's) owns the view at a time; it is
// dropped when the last thread using it ends.

#if defined(__APPLE__) && defined(__aarch64__) && !defined(A64_NO_FASTMEM)
#define A64_FASTMEM 1
#include <mach/mach.h>
#include <signal.h>
#include <sys/mman.h>

#define A64_FM_BLOCK 16384u
#define A64_FM_GRANULE_SHIFT 21u                                     // 2 MiB filled per fault
#define A64_FM_PER_GRANULE (1u << (A64_FM_GRANULE_SHIFT - 14u))      // 128 blocks
#define A64_FM_GUARD 65536u                                          // unmapped tail: a load running past the end faults

// Per block: 0 = not looked at, 1 = can't be mapped, otherwise the host address of its memory (mapped).
static uintptr_t **g_fm_dir;
static uint64_t g_fm_dir_len;
static uint8_t *g_fm_base;
static uint64_t g_fm_limit;
static const uint64_t *g_fm_table;
static uint64_t g_fm_pages;
static unsigned g_fm_leaf_bits;
static int g_fm_users;
static pthread_mutex_t g_fm_lock = PTHREAD_MUTEX_INITIALIZER;
static uint64_t g_fm_faults, g_fm_maps, g_fm_unmaps, g_fm_blocks, g_fm_demotions, g_fm_kept, g_fm_failed;

extern const uintptr_t g_fm_fixups_start[] __asm("section$start$__DATA$__kl_fastmem");
extern const uintptr_t g_fm_fixups_end[] __asm("section$end$__DATA$__kl_fastmem");
static struct sigaction g_fm_old_segv, g_fm_old_bus;

static void a64_fm_signal(int sig, siginfo_t *info, void *context) {
    ucontext_t *uc = (ucontext_t *)context;
    uintptr_t pc = (uintptr_t)__darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
    uintptr_t addr = (uintptr_t)info->si_addr;
    uint8_t *base = __atomic_load_n(&g_fm_base, __ATOMIC_ACQUIRE);
    if (base && addr - (uintptr_t)base < g_fm_limit + A64_FM_GUARD) {
        for (const uintptr_t *e = g_fm_fixups_start; e + 1 < g_fm_fixups_end; e += 2) {
            if (e[0] == pc) {
                __darwin_arm_thread_state64_set_pc_fptr(uc->uc_mcontext->__ss, (void *)e[1]);
                return;
            }
        }
    }
    const struct sigaction *old = sig == SIGBUS ? &g_fm_old_bus : &g_fm_old_segv;
    if (old->sa_flags & SA_SIGINFO) {
        if (old->sa_sigaction) { old->sa_sigaction(sig, info, context); return; }
    } else if (old->sa_handler == SIG_IGN) {
        return;
    } else if (old->sa_handler != SIG_DFL && old->sa_handler) {
        old->sa_handler(sig);
        return;
    }
    // Nobody else wants it: restore the default and return, so the access faults again and the process stops as it
    // would have without this handler.
    signal(sig, SIG_DFL);
}

static void a64_fm_install_handler(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = a64_fm_signal;
    sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGSEGV, &sa, &g_fm_old_segv);
    sigaction(SIGBUS, &sa, &g_fm_old_bus);
}

static uint64_t a64_fm_pte(uint64_t page) {
    const uint64_t *table = g_fm_table;
    if (g_fm_leaf_bits) {
        uintptr_t leaf = __atomic_load_n((const uintptr_t *)table + (page >> g_fm_leaf_bits), __ATOMIC_ACQUIRE);
        if (!leaf) return 0;
        table = (const uint64_t *)leaf;
        page &= (UINT64_C(1) << g_fm_leaf_bits) - 1u;
    }
    return __atomic_load_n(table + page, __ATOMIC_ACQUIRE);
}

extern uint64_t g_a64_watch_va, g_a64_watch_size;

// Host address of the 16 KiB of memory behind the block at guest address va, or 0 when the block can't be mapped.
static uintptr_t a64_fm_block_host(uint64_t va) {
    uint64_t page = va >> 12;
    if (va >= g_fm_limit || page + 4u > g_fm_pages) return 0;
    if (g_a64_watch_size && va < g_a64_watch_va + g_a64_watch_size && g_a64_watch_va < va + A64_FM_BLOCK) return 0;
    uintptr_t first = 0;
    for (unsigned i = 0; i < 4u; i++) {
        uint64_t pte = a64_fm_pte(page + i);
        uintptr_t host = (uintptr_t)(pte & UINT64_C(0x0000ffffffffffff));
        if (!host || ((pte >> 62) & 1u)) return 0; // unmapped, or reads are tracked
        if (i == 0) {
            if (host & (A64_FM_BLOCK - 1u)) return 0;
            first = host;
        } else if (host != first + 4096u * i) {
            return 0;
        }
    }
    return first;
}

static uintptr_t *a64_fm_leaf(uint64_t va, bool create) {
    uint64_t g = va >> A64_FM_GRANULE_SHIFT;
    if (g >= g_fm_dir_len) return NULL;
    if (!g_fm_dir[g] && create) g_fm_dir[g] = calloc(A64_FM_PER_GRANULE, sizeof(uintptr_t));
    return g_fm_dir[g];
}

static bool a64_fm_map_run(uint64_t va, uintptr_t host, uint64_t len) {
    vm_address_t target = (vm_address_t)(g_fm_base + va);
    vm_prot_t cur = 0, max = 0;
    kern_return_t kr = vm_remap(mach_task_self(), &target, (vm_size_t)len, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE,
                                mach_task_self(), (vm_address_t)host, FALSE, &cur, &max, VM_INHERIT_NONE);
    if (kr != KERN_SUCCESS || target != (vm_address_t)(g_fm_base + va)) {
        g_fm_failed++;
        return false;
    }
    if (vm_protect(mach_task_self(), target, (vm_size_t)len, FALSE, VM_PROT_READ) != KERN_SUCCESS || !(cur & VM_PROT_READ)) {
        mmap(g_fm_base + va, (size_t)len, PROT_NONE, MAP_FIXED | MAP_PRIVATE | MAP_ANON, -1, 0);
        g_fm_failed++;
        return false;
    }
    g_fm_maps++;
    g_fm_blocks += len / A64_FM_BLOCK;
    return true;
}

static void a64_fm_unmap_run(uint64_t va, uint64_t len) {
    mmap(g_fm_base + va, (size_t)len, PROT_NONE, MAP_FIXED | MAP_PRIVATE | MAP_ANON, -1, 0);
    g_fm_unmaps++;
    g_fm_blocks -= len / A64_FM_BLOCK;
}

// Looks at every block of the 2 MiB around va not looked at yet and maps those that qualify, neighbours whose host
// memory is contiguous in one call. Lock held.
static void a64_fm_fill_granule_locked(uint64_t va) {
    uintptr_t *leaf = a64_fm_leaf(va, true);
    if (!leaf) return;
    uint64_t start = va & ~((UINT64_C(1) << A64_FM_GRANULE_SHIFT) - 1u);
    uint64_t run_va = 0, run_len = 0;
    uintptr_t run_host = 0;
    unsigned run_first = 0;
    for (unsigned i = 0; i <= A64_FM_PER_GRANULE; i++) {
        uintptr_t host = 0;
        uint64_t bva = start + (uint64_t)i * A64_FM_BLOCK;
        bool look = i < A64_FM_PER_GRANULE && leaf[i] == 0;
        if (look) host = a64_fm_block_host(bva);
        if (run_len && !(look && host && host == run_host + run_len)) {
            bool ok = a64_fm_map_run(run_va, run_host, run_len);
            for (unsigned j = run_first; j < run_first + run_len / A64_FM_BLOCK; j++)
                leaf[j] = ok ? run_host + (uintptr_t)(j - run_first) * A64_FM_BLOCK : 1u;
            run_len = 0;
        }
        if (!look) continue;
        if (!host) {
            leaf[i] = 1u;
            continue;
        }
        if (!run_len) {
            run_va = bva;
            run_host = host;
            run_first = i;
        }
        run_len += A64_FM_BLOCK;
    }
}

// A load faulted in the view (a64_read_hit): its record's guess slot already sends it to the TLB path, and it went to
// its slow handler, whose a64_read_slow calls this with the same address. Maps the area if it can and, when that
// made the access possible, lets the record use the view again. (Kept out of the load handlers, so their fast path
// makes no call and needs no stack frame.)
void a64_fm_note(A64State *s, uint64_t va, unsigned size) {
    const A64Op *op = s->fm_fault_op;
    s->fm_fault_op = NULL;
    if (va != s->fm_fault_va) return;
    bool mapped_now = false;
    pthread_mutex_lock(&g_fm_lock);
    g_fm_faults++;
    if (g_fm_base && va < g_fm_limit) {
        // The access may run into the next block; each block it touches must be mapped, and at least one of them
        // mapped by this call (a fault in a block mapped already means the view can't serve this load).
        bool progress = false, ok = true;
        uint64_t ends[2] = { va, va + size - 1u };
        for (unsigned k = 0; k < 2u && ok; k++) {
            if (k == 1u && (ends[1] >> 14) == (ends[0] >> 14)) break;
            uintptr_t *leaf = ends[k] < g_fm_limit ? a64_fm_leaf(ends[k], true) : NULL;
            unsigned i = (unsigned)(ends[k] >> 14) & (A64_FM_PER_GRANULE - 1u);
            if (!leaf) { ok = false; break; }
            if (leaf[i] == 0) {
                a64_fm_fill_granule_locked(ends[k]);
                progress = true;
            }
            if (leaf[i] <= 1u) ok = false;
        }
        mapped_now = ok && progress;
    }
    if (!mapped_now) g_fm_demotions++;
    pthread_mutex_unlock(&g_fm_lock);
    if (mapped_now) {
        s->pred[((uintptr_t)op >> 5) & A64_PRED_MASK] = 0;
    } else if (++s->fm_demoted >= 2048u) { // clear now and then, so slots shared with other records come back
        memset(s->pred, 0, sizeof(s->pred));
        s->fm_demoted = 0;
    }
}

// Pages [first_page, first_page + page_count) changed in the page table: blocks there that no longer qualify with
// the same memory are unmapped, and blocks marked as unmappable are looked at again on their next fault.
void a64_fm_changed(uint64_t first_page, uint64_t page_count) {
    if (!__atomic_load_n(&g_fm_base, __ATOMIC_ACQUIRE)) return;
    pthread_mutex_lock(&g_fm_lock);
    if (g_fm_base) {
        uint64_t lo = first_page >= (g_fm_limit >> 12) ? g_fm_limit : first_page << 12;
        uint64_t hi = (page_count >= (g_fm_limit >> 12) || first_page + page_count >= (g_fm_limit >> 12))
                          ? g_fm_limit : (first_page + page_count) << 12;
        lo &= ~(uint64_t)(A64_FM_BLOCK - 1u);
        uint64_t run_va = 0, run_len = 0;
        for (uint64_t g = lo >> A64_FM_GRANULE_SHIFT; lo < hi && g <= (hi - 1u) >> A64_FM_GRANULE_SHIFT && g < g_fm_dir_len; g++) {
            uintptr_t *leaf = g_fm_dir[g];
            if (!leaf) continue;
            uint64_t gstart = g << A64_FM_GRANULE_SHIFT;
            for (unsigned i = 0; i < A64_FM_PER_GRANULE; i++) {
                uint64_t bva = gstart + (uint64_t)i * A64_FM_BLOCK;
                if (bva + A64_FM_BLOCK <= lo || bva >= hi) continue;
                uintptr_t st = leaf[i];
                if (st == 1u) { leaf[i] = 0; continue; }
                if (st == 0u) continue;
                if (a64_fm_block_host(bva) == st) { g_fm_kept++; continue; }
                leaf[i] = 0;
                if (run_len && run_va + run_len == bva) {
                    run_len += A64_FM_BLOCK;
                } else {
                    if (run_len) a64_fm_unmap_run(run_va, run_len);
                    run_va = bva;
                    run_len = A64_FM_BLOCK;
                }
            }
        }
        if (run_len) a64_fm_unmap_run(run_va, run_len);
    }
    pthread_mutex_unlock(&g_fm_lock);
}

static void a64_fm_drop_locked(void) {
    if (g_fm_base) {
        __atomic_store_n(&g_fm_base, NULL, __ATOMIC_RELEASE);
        // Threads that could still read the view are gone (this runs when the last one detaches).
    }
    for (uint64_t g = 0; g_fm_dir && g < g_fm_dir_len; g++) free(g_fm_dir[g]);
    free(g_fm_dir);
    g_fm_dir = NULL;
    g_fm_dir_len = 0;
    g_fm_table = NULL;
    g_fm_blocks = 0;
}

void a64_fm_attach(A64State *s) {
    s->fm_base = NULL;
    s->fm_limit = 0;
    static int disabled = -1;
    if (disabled < 0) {
        const char *v = getenv("TEXEL_FASTMEM");
        disabled = v && v[0] == '0';
    }
    if (disabled || !s->page_table) return;
    pthread_mutex_lock(&g_fm_lock);
    if (!g_fm_table) {
        static bool handler_installed;
        uint64_t need = s->page_count << 12;
        if (need > (UINT64_C(1) << 40)) need = UINT64_C(1) << 40;
        need = (need + (UINT64_C(1) << A64_FM_GRANULE_SHIFT) - 1u) & ~((UINT64_C(1) << A64_FM_GRANULE_SHIFT) - 1u);
        void *base = MAP_FAILED;
        uint64_t size = need;
        while (size >= (UINT64_C(1) << A64_FM_GRANULE_SHIFT)) {
            base = mmap(NULL, (size_t)(size + A64_FM_GUARD), PROT_NONE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
            if (base != MAP_FAILED) break;
            if (size <= (UINT64_C(1) << 30)) break;
            size >>= 1;
        }
        if (base != MAP_FAILED && ((uintptr_t)base & (A64_FM_BLOCK - 1u)) == 0) {
            g_fm_dir_len = size >> A64_FM_GRANULE_SHIFT;
            g_fm_dir = calloc((size_t)g_fm_dir_len, sizeof(uintptr_t *));
            if (g_fm_dir) {
                if (!handler_installed) {
                    a64_fm_install_handler();
                    handler_installed = true;
                }
                g_fm_table = s->page_table;
                g_fm_pages = s->page_count;
                g_fm_leaf_bits = s->leaf_bits;
                g_fm_limit = size;
                __atomic_store_n(&g_fm_base, (uint8_t *)base, __ATOMIC_RELEASE);
            } else {
                munmap(base, (size_t)(size + A64_FM_GUARD));
            }
        } else if (base != MAP_FAILED) {
            munmap(base, (size_t)(size + A64_FM_GUARD));
        }
    }
    if (g_fm_table == s->page_table && g_fm_base) {
        g_fm_users++;
        s->fm_base = g_fm_base;
        s->fm_limit = g_fm_limit;
    }
    pthread_mutex_unlock(&g_fm_lock);
}

void a64_fm_detach(A64State *s) {
    if (!s->fm_limit) return;
    pthread_mutex_lock(&g_fm_lock);
    s->fm_limit = 0;
    if (--g_fm_users == 0) {
        uint8_t *base = g_fm_base;
        uint64_t limit = g_fm_limit;
        a64_fm_drop_locked();
        if (base) munmap(base, (size_t)(limit + A64_FM_GUARD));
    }
    pthread_mutex_unlock(&g_fm_lock);
}

int a64_fm_format(char *buf, int cap) {
    pthread_mutex_lock(&g_fm_lock);
    int n = snprintf(buf, (size_t)cap,
                     "direct memory view: %s, %llu GiB reserved; %llu MiB mapped now in %llu maps (%llu unmaps, "
                     "%llu failed); %llu faults, %llu loads sent back to the TLB; %llu blocks kept on a change",
                     g_fm_base ? "on" : (g_fm_table ? "lost" : "off"), (unsigned long long)(g_fm_limit >> 30),
                     (unsigned long long)(g_fm_blocks * A64_FM_BLOCK >> 20), (unsigned long long)g_fm_maps,
                     (unsigned long long)g_fm_unmaps, (unsigned long long)g_fm_failed, (unsigned long long)g_fm_faults,
                     (unsigned long long)g_fm_demotions, (unsigned long long)g_fm_kept);
    pthread_mutex_unlock(&g_fm_lock);
    return n;
}

#define A64_FM_FIXUP "\n\t.pushsection __DATA,__kl_fastmem,regular,no_dead_strip\n\t.p2align 3\n\t.quad 1b, %l[fault]\n\t.popsection"

// Reads size bytes at guest address va for load record op into dst. False: the access needs the slow path.
A64_INLINE bool a64_read_hit(A64State *s, const A64Op *op, uint64_t va, unsigned size, void *dst) {
    if (__builtin_expect((s->pred[((uintptr_t)op >> 5) & A64_PRED_MASK] == 0) & (va < s->fm_limit), 1)) {
        const uint8_t *p = s->fm_base + va;
        switch (size) {
        case 1: {
            uint32_t v;
            __asm__ goto("1: ldrb %w[v], [%[p]]" A64_FM_FIXUP
                         : [v] "=r"(v) : [p] "r"(p), "m"(*(const uint8_t(*)[1])p) : : fault);
            memcpy(dst, &v, 1);
            return true;
        }
        case 2: {
            uint32_t v;
            __asm__ goto("1: ldrh %w[v], [%[p]]" A64_FM_FIXUP
                         : [v] "=r"(v) : [p] "r"(p), "m"(*(const uint8_t(*)[2])p) : : fault);
            memcpy(dst, &v, 2);
            return true;
        }
        case 4: {
            uint32_t v;
            __asm__ goto("1: ldr %w[v], [%[p]]" A64_FM_FIXUP
                         : [v] "=r"(v) : [p] "r"(p), "m"(*(const uint8_t(*)[4])p) : : fault);
            memcpy(dst, &v, 4);
            return true;
        }
        case 8: {
            uint64_t v;
            __asm__ goto("1: ldr %x[v], [%[p]]" A64_FM_FIXUP
                         : [v] "=r"(v) : [p] "r"(p), "m"(*(const uint8_t(*)[8])p) : : fault);
            memcpy(dst, &v, 8);
            return true;
        }
        case 16: {
            uint64_t lo, hi;
            __asm__ goto("1: ldp %x[lo], %x[hi], [%[p]]" A64_FM_FIXUP
                         : [lo] "=&r"(lo), [hi] "=&r"(hi) : [p] "r"(p), "m"(*(const uint8_t(*)[16])p) : : fault);
            memcpy(dst, &lo, 8);
            memcpy((uint8_t *)dst + 8, &hi, 8);
            return true;
        }
        default:
            break;
        }
    }
    if (0) {
    fault:
        // Off the view from now on unless a64_fm_note maps the area; the slow handler takes this access.
        s->pred[((uintptr_t)op >> 5) & A64_PRED_MASK] = 3u; // any guess but 0: the TLB path corrects it
        s->fm_fault_op = op;
        s->fm_fault_va = va;
        return false;
    }
    const uint8_t *p;
    if (!a64_pred_read_hit(s, op, va, size, &p)) return false;
    memcpy(dst, p, size);
    return true;
}

#else // no direct view

void a64_fm_attach(A64State *s) { s->fm_base = NULL; s->fm_limit = 0; }
void a64_fm_detach(A64State *s) { (void)s; }
void a64_fm_note(A64State *s, uint64_t va, unsigned size) { (void)va; (void)size; s->fm_fault_op = NULL; }
void a64_fm_changed(uint64_t first_page, uint64_t page_count) { (void)first_page; (void)page_count; }
int a64_fm_format(char *buf, int cap) { return snprintf(buf, (size_t)cap, "direct memory view: not built"); }

A64_INLINE bool a64_read_hit(A64State *s, const A64Op *op, uint64_t va, unsigned size, void *dst) {
    const uint8_t *p;
    if (!a64_pred_read_hit(s, op, va, size, &p)) return false;
    memcpy(dst, p, size);
    return true;
}

#endif
