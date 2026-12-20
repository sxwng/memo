// Linked into every C++ block: shows output line by line, and shows a prompt before the program waits for input.
#include <cstdio>
__attribute__((constructor)) static void memo_io() {
    setvbuf(stdout, nullptr, _IOLBF, 0);
    setvbuf(stdin, nullptr, _IOLBF, 0);
}
