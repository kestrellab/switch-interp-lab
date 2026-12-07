// Kestrel Lab's time sampler, included by interpreter.c. Dormant unless TEXEL_SAMPLE=<file> is set when the first
// guest thread starts (the app's "sample" build sets it). Then a background thread looks at every thread of the
// process 500 times a second: whether it is running or waiting, and where a running one is (its program counter,
// read while it is briefly suspended). Every 5 s it rewrites a text report at that path: threads by running time,
// then where the running time went. Addresses in the engine's own image are written as fn+0x<offset> for
// Tools' symbol script; other images by library and symbol name. No game code or data is read.
#if defined(__APPLE__)
#include <dlfcn.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>

#define HS_GUESTS 64
#define HS_THREADS 256
#define HS_PCS (1u << 16)

typedef struct {
    uint64_t tid;
    char name[64];
    int guest;
    uint64_t seen, running;
} HsThread;

typedef struct {
    uint64_t pc;
    uint64_t guest, other; // samples on guest threads and on other threads
} HsPc;

static thread_t g_hs_guest[HS_GUESTS];
static int g_hs_guest_n;
static HsThread g_hs_thr[HS_THREADS];
static int g_hs_thr_n;
static HsPc g_hs_pc[HS_PCS];
static uint64_t g_hs_ticks, g_hs_dropped;
static const char *g_hs_path;
static pthread_once_t g_hs_once = PTHREAD_ONCE_INIT;

static void hs_add_pc(uint64_t pc, int guest) {
    uint32_t h = (uint32_t)((pc >> 2) * UINT64_C(0x9E3779B97F4A7C15) >> 48) & (HS_PCS - 1u);
    for (uint32_t i = 0; i < 64u; i++) {
        HsPc *e = &g_hs_pc[(h + i) & (HS_PCS - 1u)];
        if (e->pc == pc || e->pc == 0) {
            e->pc = pc;
            if (guest) e->guest++; else e->other++;
            return;
        }
    }
    g_hs_dropped++;
}

static HsThread *hs_thread(uint64_t tid) {
    for (int i = 0; i < g_hs_thr_n; i++)
        if (g_hs_thr[i].tid == tid) return &g_hs_thr[i];
    if (g_hs_thr_n >= HS_THREADS) return NULL;
    HsThread *t = &g_hs_thr[g_hs_thr_n++];
    memset(t, 0, sizeof(*t));
    t->tid = tid;
    return t;
}

typedef struct { uint64_t count; uint32_t index; } HsRow;

static int hs_row_cmp(const void *x, const void *y) {
    uint64_t a = ((const HsRow *)x)->count, b = ((const HsRow *)y)->count;
    return a < b ? 1 : a > b ? -1 : 0;
}

static void hs_dump(void) {
    char tmp[1100];
    snprintf(tmp, sizeof(tmp), "%s.tmp", g_hs_path);
    FILE *f = fopen(tmp, "w");
    if (!f) return;
    Dl_info self;
    uintptr_t base = dladdr((const void *)&nx_cpu_run, &self) ? (uintptr_t)self.dli_fbase : 0;
    fprintf(f, "# Kestrel Lab time samples: %llu ticks at 500 per second (%.1f s); %llu addresses dropped\n",
            (unsigned long long)g_hs_ticks, (double)g_hs_ticks / 500.0, (unsigned long long)g_hs_dropped);
    {
        char line[1600];
        a64_cache_format_counts(line, (int)sizeof(line));
        fprintf(f, "# block cache: %s\n", line);
        fprintf(f, "# single-instruction steps: %llu\n", (unsigned long long)a64_single_steps());
        a64_format_stats(line, (int)sizeof(line));
        fprintf(f, "# %s\n", line);
        task_vm_info_data_t vm;
        mach_msg_type_number_t vn = TASK_VM_INFO_COUNT;
        if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &vn) == KERN_SUCCESS) {
            // iOS closes the app when the footprint reaches its limit; peak and limit come with iOS 16's info.
            fprintf(f, "# app memory: footprint %llu MiB, peak %llu MiB, limit %llu MiB\n",
                    (unsigned long long)(vm.phys_footprint >> 20), (unsigned long long)(vm.ledger_phys_footprint_peak >> 20),
                    (unsigned long long)((vm.phys_footprint + (uint64_t)vm.limit_bytes_remaining) >> 20));
        }
    }
    fprintf(f, "\n[threads by running time: %% of the ticks it existed, guest = runs Switch code]\n");
    HsRow *rows = malloc(sizeof(HsRow) * (HS_PCS > HS_THREADS ? HS_PCS : HS_THREADS));
    if (!rows) { fclose(f); return; }
    int n = 0;
    for (int i = 0; i < g_hs_thr_n; i++)
        if (g_hs_thr[i].running) { rows[n].count = g_hs_thr[i].running; rows[n].index = (uint32_t)i; n++; }
    qsort(rows, (size_t)n, sizeof(HsRow), hs_row_cmp);
    for (int i = 0; i < n && i < 40; i++) {
        const HsThread *t = &g_hs_thr[rows[i].index];
        fprintf(f, "  %6.1f%% %s %-40s %llu of %llu\n", 100.0 * (double)t->running / (double)(t->seen ? t->seen : 1u),
                t->guest ? "guest" : "     ", t->name[0] ? t->name : "(no name)",
                (unsigned long long)t->running, (unsigned long long)t->seen);
    }
    uint64_t total_guest = 0, total_other = 0;
    n = 0;
    for (uint32_t i = 0; i < HS_PCS; i++) {
        if (!g_hs_pc[i].pc) continue;
        total_guest += g_hs_pc[i].guest;
        total_other += g_hs_pc[i].other;
        rows[n].count = g_hs_pc[i].guest + g_hs_pc[i].other;
        rows[n].index = i;
        n++;
    }
    qsort(rows, (size_t)n, sizeof(HsRow), hs_row_cmp);
    fprintf(f, "\n[running samples by address: guest-thread samples, other-thread samples, where] totals %llu guest, %llu other\n",
            (unsigned long long)total_guest, (unsigned long long)total_other);
    for (int i = 0; i < n && i < 4000; i++) {
        const HsPc *e = &g_hs_pc[rows[i].index];
        Dl_info info;
        char where[256];
        if (dladdr((const void *)(uintptr_t)e->pc, &info) && info.dli_fbase) {
            if ((uintptr_t)info.dli_fbase == base) {
                snprintf(where, sizeof(where), "fn+0x%llx", (unsigned long long)(e->pc - base));
            } else {
                const char *lib = info.dli_fname ? strrchr(info.dli_fname, '/') : NULL;
                lib = lib ? lib + 1 : (info.dli_fname ? info.dli_fname : "?");
                snprintf(where, sizeof(where), "%s`%s", lib, info.dli_sname ? info.dli_sname : "?");
            }
        } else {
            snprintf(where, sizeof(where), "?");
        }
        fprintf(f, "  %8llu %8llu %s\n", (unsigned long long)e->guest, (unsigned long long)e->other, where);
    }
    free(rows);
    fclose(f);
    rename(tmp, g_hs_path);
}

static void *hs_main(void *arg) {
    (void)arg;
    pthread_setname_np("kestrel sampler");
    thread_t me = mach_thread_self();
    uint64_t next_dump = 2500;
    for (;;) {
        usleep(2000);
        thread_act_array_t list;
        mach_msg_type_number_t count;
        if (task_threads(mach_task_self(), &list, &count) != KERN_SUCCESS) continue;
        g_hs_ticks++;
        int guests = __atomic_load_n(&g_hs_guest_n, __ATOMIC_ACQUIRE);
        for (mach_msg_type_number_t i = 0; i < count; i++) {
            thread_t th = list[i];
            if (th != me) {
                thread_identifier_info_data_t id;
                mach_msg_type_number_t n = THREAD_IDENTIFIER_INFO_COUNT;
                thread_extended_info_data_t ext;
                mach_msg_type_number_t en = THREAD_EXTENDED_INFO_COUNT;
                if (thread_info(th, THREAD_IDENTIFIER_INFO, (thread_info_t)&id, &n) == KERN_SUCCESS &&
                    thread_info(th, THREAD_EXTENDED_INFO, (thread_info_t)&ext, &en) == KERN_SUCCESS) {
                    HsThread *t = hs_thread(id.thread_id);
                    int guest = 0;
                    for (int g = 0; g < guests; g++)
                        if (g_hs_guest[g] == th) { guest = 1; break; }
                    if (t) {
                        t->seen++;
                        t->guest |= guest;
                        if (ext.pth_name[0]) {
                            strncpy(t->name, ext.pth_name, sizeof(t->name) - 1);
                            t->name[sizeof(t->name) - 1] = 0;
                        }
                    }
                    if (ext.pth_run_state == TH_STATE_RUNNING && thread_suspend(th) == KERN_SUCCESS) {
                        arm_thread_state64_t st;
                        mach_msg_type_number_t sn = ARM_THREAD_STATE64_COUNT;
                        kern_return_t got = thread_get_state(th, ARM_THREAD_STATE64, (thread_state_t)&st, &sn);
                        thread_resume(th);
                        if (got == KERN_SUCCESS) {
                            if (t) t->running++;
                            hs_add_pc((uint64_t)arm_thread_state64_get_pc(st), guest);
                        }
                    }
                }
            }
            mach_port_deallocate(mach_task_self(), th);
        }
        vm_deallocate(mach_task_self(), (vm_address_t)list, sizeof(thread_t) * count);
        if (g_hs_ticks >= next_dump) {
            next_dump = g_hs_ticks + 2500;
            hs_dump();
        }
    }
    return NULL;
}

static void hs_start(void) {
    g_hs_path = getenv("TEXEL_SAMPLE");
    if (!g_hs_path || !g_hs_path[0]) return;
    pthread_t thread;
    if (pthread_create(&thread, NULL, hs_main, NULL) == 0) pthread_detach(thread);
}

// Called once by each guest thread, from its first slice.
static void host_sampler_register_thread(void) {
    pthread_once(&g_hs_once, hs_start);
    if (!g_hs_path || !g_hs_path[0]) return;
    int i = __atomic_load_n(&g_hs_guest_n, __ATOMIC_RELAXED);
    while (i < HS_GUESTS) {
        if (__atomic_compare_exchange_n(&g_hs_guest_n, &i, i + 1, false, __ATOMIC_ACQ_REL, __ATOMIC_RELAXED)) {
            g_hs_guest[i] = pthread_mach_thread_np(pthread_self());
            return;
        }
    }
}
#else
static void host_sampler_register_thread(void) {}
#endif
