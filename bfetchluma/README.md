# bfetchluma

I tested with Luma 0.3.8. Run `make` and `../.blbs/bfetchluma/bfetchluma`. Set `LUMA_STD` to the directory with `io.lx` and `libc.lx` if you installed them somewhere else. My release build uses `-O2`. Debug uses `-O0 -debug`.

I wrote the CLI, probes, and renderer in Luma, using stack buffers and explicit lengths. The POSIX shim gives me directory entries, symlink targets, and stdout writes. I bounds-check the raw pointer and array accesses and build the display in one buffer classic atp.

I checked the C that the compiler generated for the fixed-array bounds test. Both profiles emitted an unchecked array access lol. [Bounds case](../blbs/safety/luma_oob.lx) · [Luma upstream](https://github.com/Luma-Programming-Language/Luma)
