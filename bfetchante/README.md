# bfetchante

I tested with Ante 0.1.0. I Put Ante on PATH, ran `make`, then run `../.blbs/bfetchante/bfetchante`. The LLVM backend panicked with `No incoming for block b24` on this port, so my default build uses the C backend. You can reproduce the compiler panic with `ANTE_BACKEND=llvm` in a separate build directory if you want.

I kept the CLI, package counts, GPU scan, and one-buffer renderer in Ante. The C calls handle files, directories, environment strings, and output. Ante gives strings and substrings explicit lengths, so I copy paths into checked NUL-terminated buffers before passing them to libc. Your installed standard library still handles the string and vector allocations.

The alias test was weird to see. I passed a shared reference and a mutable reference to the same scalar and the shared reference saw the write. I got `-33` with the alias and `0` with two separate values in both profiles. That's the shared mutability I observed. [Alias case](../blbs/safety/ante_alias.an) · [Ante language tour](https://antelang.org/docs/language/) · [Ante upstream](https://github.com/jfecher/ante)
