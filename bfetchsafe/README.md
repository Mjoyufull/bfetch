# bfetchsafe

This is my SafeCC port of bfetch. Put SafeCC on PATH, run `make`, then run `../.blbs/bfetchsafe/bfetchsafe`. Set `SAFECC` if your compiler lives somewhere else. My release build uses `-O2 -fsafe-c`. Use `PROFILE=debug` for `-O0 -g -fsafe-c`. Both keep ownership, nullability, and bounds checks active.

I tied the pointer bounds to the buffer lengths, made the directory handles `_Owned`, and kept the fields and output fixed size. Nix manifests stream through a fixed buffer.

There's one explicit unsafe call to `readlink`. libc can defo write up to the length I pass it, so I pass the actual buffer capacity and check how many bytes it says it wrote before I use them. I still have to close the raw file descriptors myself. SafeCC 0.5.5 tripped an assertion on glibc's `strrchr` macro on my machine, so I walk a bounded byte view for the basename. [Minimal reproducer](../blbs/safety/safec_strrchr_reproducer.c) · [Safe C upstream](https://github.com/safe-c-project/safe-c)
