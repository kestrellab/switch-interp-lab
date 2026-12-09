# MK8 step 1: longer fusion / fewer dispatches (branch perf/mk8-fusion) — PAUSED

Paused on 2026-12-09 at the owner's request (usage limit). The code is finished and has passed the lab checks. **No app
build yet**: the app.yml dispatch was waiting behind other builds and was cancelled before it started.

## Design: 16-byte record pairs (no JIT)
- `A64_P16_FIRST` × `A64_P16_SECOND` (a64_internal.h) is the full cross product, not a hand-picked list. 31 frequent
  kinds come first: loads/stores uimm, ldp/stp, movi, add/sub/and/orr imm, mov, add/sub/and reg, madd, sbfm/ubfm,
  csel and subs32 imm. Any of those 31, plus ret/br and 14 branches (cbz/cbnz/tbz/tbnz, cmp+b.cond, b.cond, bl,
  blr), can come second. The result is 1,457 handlers `a64_op_p16_<a>__<b>`.
- `A64_W16_FIRST`: a conditional branch, then (when the branch is not taken) one of the 33 16-byte kinds. That is 297
  handlers `a64_op_w16_*`.
- Both records keep their e14 16-byte layout, so record density is the same as before. Branches keep their 32-byte
  records. The second record keeps its own handler, so a slow path (TLB miss) in the first instruction continues
  correctly. One dispatch now runs two instructions.
- In decode (`a64_fuse_pairs`), the order at each record is: the old triple first, then a 16-byte pair
  (`a64_p16_match`: a hash keyed on both ordinary handlers, and both records must fit 16 bytes), then the old pair
  list. `a64_compact_block` writes the pair handler into the head record.
- The change is in Tools/switch-core/a64 only (Switch interpreter); no other core uses this code. lab/lab.c bench now
  warms every build before choosing the pass length. Before this, bigcode was sometimes timed on passes of about
  1.5 ms.
- From the MK8 build-16 profile: of the listed adjacent pairs (53% of instructions), 37% fit these lists.

## Lab (base = app 6d4604e)
- lab diff: 0 regressions on every run (20k programs Linux, 10k x2 Apple, scatter 0/1), lab remap ok.
- Apple Silicon (best of 15), geomean contiguous / 16-page / 1-page:
  - v1 (840a645, 23 kinds, before the warm fix): 1.014 / 1.024 / 1.036; bigcode 1.103 / 1.091 / 1.207
  - v3 (a784ce6 + warm fix = 067626e, current tip): 1.039 / 1.054 / 1.033; bigcode 0.968 / 1.193 / 1.186;
    strings +13-19%, intmath +12%, sort +4-10%; no kernel consistently below 0.98
  - v2 (20829a5, + w16): noisy (bigcode 1.059 / 0.848 / 1.045)
- Linux ARM (indicative): v1 and v3 both around 1.01 geomean; warm bigcode around 1.00 (bigcode's instruction mix
  differs from MK8's: eor/ldr reg/ands).
- macOS runners are scarce. The v1-with-warm-fix Apple timing (branch perf/mk8-fusion-v1, run 48319692094) was
  cancelled.

## Next
1. Build the app from 067626e: `gh workflow run app.yml --ref perf/mk8-fusion -f engine=new`, one at a time. The
   owner then measures MK8 at the start/finish straight, on the open track and on the results screen, and compares
   with build 75/85 (43 fps / 339 MIPS, 49-56 fps, 34-41 fps, top thread 85-93%).
2. If MK8 gains: run an engine=profile build to check how many records pair up, then add triples for the hottest
   kinds.
3. If MK8 doesn't gain: compare v1 (fewer handlers, less i-cache) on device.
