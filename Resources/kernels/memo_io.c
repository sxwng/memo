// Linked into every C and C++ block: shows output line by line, and shows a prompt before the program waits for input.
#include <stdio.h>
__attribute__((constructor)) static void memo_io(void) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    setvbuf(stdin, NULL, _IOLBF, 0);
}
