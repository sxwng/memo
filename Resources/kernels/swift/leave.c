// Part of every Swift block. An error nobody catches, or exit(), would end the whole session with its variables;
// here they end only the block. The program's own copies of these two names win over the system's.
void memo_uncaught(void *error) __attribute__((noreturn));
void memo_end(_Bool ok) __attribute__((noreturn));
__attribute__((visibility("hidden"), noreturn)) void swift_errorInMain(void *error) { memo_uncaught(error); }
__attribute__((visibility("hidden"), noreturn)) void exit(int code) { memo_end(code == 0); }
