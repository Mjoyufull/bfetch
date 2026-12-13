# bfetchzig

I used Zig 0.17.1. Run `make` and `../.blbs/bfetchzig/bfetchzig`. Release uses `ReleaseSafe`, and debug uses `Debug`. I kept the buffer and integer checks on for the comparison.

I wrote this in TigerStyle where it made sense for me. I set capacities up front, used `defer` for cleanup, and put assertions where the buffer invariants matter. Parsing uses slices over stack scratch space. The file probes and final write use Zig's native Linux I/O through the single-threaded backend. I'm still responsible for which code owns the buffers and how long pointers to them stay valid. [TigerStyle](https://github.com/tigerbeetle/tigerbeetle/blob/main/docs/TIGER_STYLE.md)

overall i love zig just wish it had faster compile times and a built in static memory safety mechanisms hmm hmm (kyokai) das a lie kyokai is nothing like zig.
