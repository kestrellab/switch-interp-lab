// A kernel returns here (the harness puts this address in X30); the SVC ends the run.
    .text
    .globl lab_return_stub
    .p2align 2
lab_return_stub:
    svc #0
    b lab_return_stub

// Import stubs, as a game module calls a function of another module (the SDK, the engine) through its GOT.
    .macro import_stub name, slot
    .globl \name
    .p2align 4
\name:
    adrp x16, lab_got + \slot * 8
    ldr x17, [x16, #:lo12:lab_got + \slot * 8]
    add x16, x16, #:lo12:lab_got + \slot * 8
    br x17
    .endm
    import_stub lab_import_add, 0
    import_stub lab_import_mix, 1
    import_stub lab_import_pick, 2

    .data
    .p2align 3
lab_got:
    .quad imp_add, imp_mix, imp_pick
