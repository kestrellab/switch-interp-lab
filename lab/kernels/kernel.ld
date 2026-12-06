/* The kernels run at guest address 0x10000. The header comes first so the harness can find everything else. */
ENTRY(lab_return_stub)
SECTIONS
{
    . = 0x10000;
    .header : { KEEP(*(.header)) }
    .text : { *(.text .text.*) }
    .rodata : { *(.rodata .rodata.*) }
    .data : { *(.data .data.*) }
    .bss (NOLOAD) : { *(.bss .bss.* COMMON) }
    __bss_end = .;
    /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) }
}
