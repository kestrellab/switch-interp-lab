// A kernel returns here (the harness puts this address in X30); the SVC ends the run.
    .text
    .globl lab_return_stub
    .p2align 2
lab_return_stub:
    svc #0
    b lab_return_stub
