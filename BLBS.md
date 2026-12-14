# bfetch Language Benchmark Suite

Rust's syntax, compiler,developer and async/ package ecosystem get on my nerves, and I wanted to see what else I could actually reach for instead. I already had bfetch sitting here and It's small enough for me to read the whole thing and it still has to do all the annoying Linux stuff I care about, so i thought it to be a good lang bench.

I kept the rules from the C and Austral versions. Every invocation starts fresh, reads `/proc` and `/sys`, counts real packages, and tries to give me the actual GPU name. I kept the probes inside the process and built the output in one buffer wherever I could. If the port needs a Linux call the language doesn't expose, I want to see that call in the code obviously.

## What I ran

| Port | Source lines | What I used |
| --- | ---: | --- |
| [SafeCC](bfetchsafe/) | 607 | Checked buffers, owned directory handles, and one explicit unsafe libc call. |
| [SPARK](bfetchspark/) | 814 | Contracts and proofs for the deterministic core. The Ada driver owns Linux I/O. |
| [Rust](bfetchrust/) | 661 | Just the standard library and `#![forbid(unsafe_code)]`. |
| [Zig](bfetchzig/) | 487 | Fixed buffers, `defer` for cleanup, and `ReleaseSafe`. I'm still responsible for lifetimes. |
| [cx](bfetchcx/) | 511 | A small POSIX shim. I split up the GPU probe after debug found a leak around `continue`. |
| [Carp](bfetchcarp/) | 530 | Owned strings and arrays. The POSIX shim handles the directory streams, symlinks, and writes. |
| [Luma](bfetchluma/) | 731 | Fixed stack buffers with explicit bounds checks in the application. |
| [Ante](bfetchante/) | 571 | The C backend. My LLVM build panicked on this port. |
| [Milo](bfetchmilo/) | 429 | Native file and directory APIs. I measured its string costs separately too. |
| [Inko](bfetchinko/) | 705 | The stock process runtime and managed strings, plus a bounded `readlink` call. |

I counted comments and blank lines and left generated art, build files, and the shared 40-line POSIX shim out of the source totals. I used the [original C implementation](fetch.c) for comparison and kept the older [Austral](bfetchaust/), [assembly](Bfetchasm/), and [micro C](bfetchmicro/) runs labeled with their own workloads.

I also use bfetch as a workload for Kyokai. I'm keeping that port private.

## What passed

I got all ten ports through **15 live CLI comparisons and 47 deterministic release cases each**, plus 15 live and 23 deterministic debug cases. I wanted to see what happens with missing files, bad kernel data, and a Nix match split across two reads as much as I wanted the pretty output. The fixtures also cover the four themes, all CLI options, permission failures, long inputs, PCI vendor and subsystem matches, AMD revisions, fallback GPU databases, system and user package counts, and a process whose command name differs from its executable. [Recorded runs](blbs/results/verification.txt), this was all mostly for making sure parity.

I ran eleven fixtures against C in a mount namespace too. C ends the release-file string when it extracts `PRETTY_NAME`, so it can miss a distro identifier further down the file. I forced the theme where needed for those comparisons and normalized the CPU and kernel fields that C gets from the host. The malformed-input fixtures have their own expected output, including zero-clamped memory subtraction and bounded fields.

GNATprove discharged **180 of 180 obligations** in the SPARK core. The proof covers its analyzed parsing, formatting, and buffer operations under their contracts. The Ada driver, Linux calls, and external resource behavior sit in the trust boundary. [Proof scope](bfetchspark/README.md) · [GNATprove report](blbs/results/spark-proof.txt)

The separate safety suite gave me 38 classified observations across debug and release. SafeCC caught the tested free and leak cases at compile time. Rust caught the use-after-move, stack borrow, and thread-sharing cases I tried. It also rejected an uninitialized local and a conflicting borrow. Rust and Zig caught integer overflow in both checked builds. SafeCC, Rust, Zig, Milo, and cx rejected the test index at runtime. Carp and Inko returned a missing value or error through their checked APIs. I inspected Luma's generated C and ran the in-range control. Both builds generated unchecked indexing, which is why I put explicit bounds checks in that port. Ante let a shared reference observe mutation through a second reference. [Case sources](blbs/safety/) · [Classifications](blbs/results/safety.json)

## Where the time and memory went

I ran each executable 31 times on my x86-64 Linux box and shuffled the order with a fixed seed. Wall time includes starting the process and doing the live probes. I measured peak RSS with `wait4` in separate runs, took PSS at process exit, and used DHAT for intercepted heap allocations. [CSV samples](blbs/results/live.csv) · [Full measurements](blbs/results/live.json)

| Workload | Median wall ms | Median peak RSS KiB | Exit PSS KiB | DHAT allocated bytes | DHAT blocks |
| --- | ---: | ---: | ---: | ---: | ---: |
| Canonical C | 3.82 | 3,476 | 453 | 65,632 | 2 |
| SafeCC | 7.99 | 1,992 | 489 | 65,632 | 2 |
| SPARK | 13.75 | 2,840 | 1,354 | 703,040 | 3,247 |
| Rust | 5.62 | 2,384 | 839 | 147,784 | 3,267 |
| Zig | 3.07 | 856 | 868 | 0 | 0 |
| cx | 17.94 | 2,164 | 475 | 183,023 | 268 |
| Carp | 18.07 | 2,492 | 556 | 5,458,019 | 263,872 |
| Luma | 10.36 | 2,152 | 449 | 70,200 | 4 |
| Ante | 11.02 | 2,108 | 464 | 144,763 | 217 |
| Milo | 10.90 | 2,476 | 742 | 6,857,155 | 107,828 |
| Inko | 23.80 | 3,092 | 1,825 | 651,399 | 12,488 |

The original C row uses my tuned recipe. The other rows include each port's choices about I/O, linking, and buffers. Zig had zero intercepted heap allocations on this run. It still uses stack space and static mappings.

Ante was weird asf my first PCI scanner left 158,487,083 bytes live at exit, mostly from line buffers. I reused a bounded buffer and median peak RSS dropped from 158,520 KiB to 2,208 KiB. In the latest run DHAT had 11,329 bytes live at exit on the C-backend build.

I was practically curious about what Inko costs before it does much of anything. The version-only run already used 2,832 KiB median peak RSS. A full fetch used 3,092 KiB. The traced process had 1.77 GiB of virtual address space at exit. DHAT ran with two stack frames and Massif failed on a runtime stack switch.

I also tracked file descriptors through the live runs. Inko still had an epoll descriptor open at exit, created by the runtime. Every other measured executable had just the three inherited descriptors at that point. That's a snapshot of cleanup at exit.

### small buffer

I checked the same checksum across borrowed traversal, an owned buffer that grows and moves, pre-sized bytes, and a string with a second handle or clone. These numbers include process startup and the library work for each payload. [Source](blbs/micro/) · [20,000-iteration results](blbs/results/micro.json)

| Language | Pre-sized bytes, DHAT allocated | Text plus a second handle, DHAT allocated |
| --- | ---: | ---: |
| Rust | 333,805 B | 663,804 B |
| Inko | 1,201,567 B | 1,851,565 B |
| Milo | 330,330 B | 1,340,325 B |

Milo's byte vector is a lot cheaper than its string case here. The Inko numbers are for the whole sequence, including managed references and strings. I read those as workload costs because each sample bundles alias accounting with everything else the process does. [Inko runtime design](https://docs.inko-lang.org/manual/main/design/runtime/) · [Milo source](https://github.com/milo-language/milo)

## Next

For another small Linux tool I'd reach for Zig first, anything else id still go rust. It was the smallest in memory here at 856 KiB peak RSS, and I could do the Linux work directly. I'd use SPARK if I wanted proof evidence for the deterministic part of the program and SafeCC if I wanted to keep writing something shaped like C but i rarely write C nowadays bc look at how clean the Rust version is.

I wanted to know if Carp could take Rust's place for me. It got through the same tests and I like what the ownership model lets me write. It also allocated about 5.46 MB across 263,872 allocations on this run, which I'd want to dig into before picking it for another tool this small. I'm still interested in Inko for something with enough concurrent work to actually use its process model but this is me speaking in optimism i feel like theirs nothing still in the space that covers how safe rust is and how peformant.

## Run it yourself

Each port has a Makefile. Put the compilers you want to use on PATH and set `CARP_DIR` to the Carp checkout. For the historical Austral build, set `AUST_TREE` to a built Austral checkout. The C fixtures use Bubblewrap when it's available on x86-64. I used `perf`, `strace`, and Valgrind for runtime measurements.

```sh
python3 blbs/suite.py test --fuzz 32
python3 blbs/suite.py test --profile debug --fuzz 8
python3 blbs/suite.py safety
make -C bfetchspark prove
python3 blbs/suite.py build-profile
python3 blbs/suite.py bench --runs 31 --instrument
python3 blbs/microbench.py --iterations 20000
```

I measured a fresh build directory, an unchanged rebuild, a version edit I verified by running the new binary, and a dependency edit. Global compiler caches can still be warm. The build files and measurements show the compiler versions, timings, stripped and unstripped sizes, and linked libraries. The safety matrix marks each case I actually exercised. [Build measurements](blbs/results/build.json) · [Safety matrix](blbs/results/safety.json)

I would have tested more safety stuff but look at the states of these compilers bro.
