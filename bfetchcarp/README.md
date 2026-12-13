# bfetchcarp

I used Carp 0.6.0. Put the compiler on PATH, point `CARP_DIR` at the Carp checkout, and run `make` followed by `../.blbs/bfetchcarp/bfetchcarp`. Use `PROFILE=debug` for the unoptimized build. I kept the runtime's index checks on in both profiles.

I wanted to see if I could use Carp for the kind of Linux tools I'd usually write in Rust. Carp handles the CLI, parsing, package counts, GPU lookup, and rendering. I used its standard I/O for the file reads and the POSIX shim for directory streams, symlinks, and writes. I copy each directory entry name before advancing the stream and close the handles when I'm done.

Carp owns the intermediate strings and arrays. I use bounded byte copies for Linux metadata slices and assemble the final output in one pre-sized string. The bounds test uses `Array.nth`, which gave me `Maybe.Nothing` for the invalid index. [Carp upstream](https://github.com/carp-lang/Carp).

Overall strange ass language to read but kinda fun once in the editor kinda meh syntax do mess with it tho
