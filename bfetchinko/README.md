# bfetchinko

I used Inko 0.22.0 for this. Run `make` and `../.blbs/bfetchinko/bfetchinko`. Use `PROFILE=debug` for the debug build. I kept Inko's usual process runtime and its managed objects and strings because I wanted to see what they cost in a tiny CLI ofc, This is bfetch after all.

I used `ReadOnlyFile`, `Path.list`, and `Stdout` for I/O and a pre-sized `ByteArray` for the renderer. The port walks package directories, streams Nix manifests and GPU databases, and renders all four themes. It checks the DRM driver, PCI subsystem, and AMD revision for GPU names. For the terminal fallback I call `readlink` with a fixed bound to get the executable name. String conversion replaces invalid UTF-8. The procfs fixtures with garbage bytes after the memory fields passed.

I also tried byte arrays, slices, and strings separately. DHAT worked on my box with `--num-callers=2`. Massif with stack tracking fell over during a process stack switch. I measured PSS and virtual size separately so those numbers are still in the live report. [Inko runtime design](https://docs.inko-lang.org/manual/main/design/runtime/)
