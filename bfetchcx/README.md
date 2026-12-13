# bfetchcx

I used cx at commit `b8a9f36bd215a53102d59e15ab173ea2d02331ae`. Ran `make CX="$HOME/.cx/cx"`, then `../.blbs/bfetchcx/bfetchcx`. I use LLVM and `--release-safe` for release. Use `PROFILE=debug` for the debug build or `CX_BACKEND=c` for the C backend.

I kept the actual probes and the one-buffer renderer in cx. The standard library's directory listing shells out, so I went through the POSIX shim for directories, symlinks, and writes. I used private libc stdio bindings for file reads. You'll see warnings about those in the build.

I hit a cleanup bug where both backends skipped freeing an owned string on `continue`. Giving each GPU card its own probe function also got me past the LLVM verifier assertion. The port now passes my debug tests with leak checking on. [Cleanup reproducer](../blbs/safety/cx_continue_reproducer.cx) · [cx upstream](https://github.com/cx-language/cx)
