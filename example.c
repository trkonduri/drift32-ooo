// Separate functions make the instruction sequences easy to inspect.
__attribute__((noinline)) unsigned plus7(unsigned x) { return x + 7; }
__attribute__((noinline)) unsigned times5(unsigned x) { return x * 5; }
void play(void) {
    volatile unsigned *out = (volatile unsigned *)0x1000;
    out[0] = plus7(35);
    out[1] = times5(9);
}
