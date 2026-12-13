# bfetchmilo

I used Milo 0.3.0, release commit `9cf648a`. Run `make MILO=/path/to/milo` and `../.blbs/bfetchmilo/bfetchmilo`. The build uses `--release` or `--debug` depending on the profile.

I could do the package and GPU work with Milo's file and directory APIs and render the result into one pre-sized string. The release passed my live and deterministic comparisons. I left allocations and reference counts with the standard library.

I wanted to know how much of that cost came with using strings. My ownership test builds a pre-sized `Vec<u8>` in one case and creates a string with a second handle in another. The sample measures the whole operation in each case, including setup and cleanup. [Ownership microbenchmark](../blbs/micro/ownership.milo) · [Milo upstream](https://github.com/milo-language/milo)
