# bfetchspark

The SPARK reference for the bfetch Language Benchmark Suite. The Ada driver gathers live Linux data and passes display fields to the SPARK core. The core uses fixed-size objects, integer rounding for GiB, bounded substring searches, and a 16 KiB output buffer. The driver makes one stdout write when the OS accepts the full block and handles short writes.

```sh
make
../.blbs/bfetchspark/bfetchspark
make prove
```

Put GNAT, GPRbuild, and GNATprove on PATH. The suite also discovers Alire-managed GNAT and GPRbuild under the standard user data directory. AdaCore publishes these tools through Alire i think. [GNATprove crate](https://alire.ada.dev/crates/gnatprove)

`PROFILE=debug` selects `-O0`. Release uses `-O2`. Both use Ada 2022, overflow checking, and assertion checking. `BUILD` can identify separate output directories. The proof target exits nonzero for failed checks.

## Verification scope

GNATprove FSF 16.2.0 discharged 180 obligations in my report, with zero unproved and zero justified by annotations. That covers initialization, runtime checks, assertions, stated functional contracts, and termination obligations for `Core`. The contracts cover matching bounds and contents for a successful substring search, text bounds, decimal representation length, and output append length. Full semantic specifications for all numeric parsing, GPU resolution, package accounting, and byte-for-byte theme rendering remain outside those contracts. The differential suite checks representative behavior.

| Area | Trusted implementation or outstanding obligation |
| --- | --- |
| CLI and environment | `Ada.Command_Line` and `Ada.Environment_Variables`. Argument ordering and late failures are tested at the driver level. |
| Native files and output | `GNAT.OS_Lib.Open_Read`, `Read`, `Close`, and `Write`. The driver checks returned lengths. The run-time library and kernel receive addresses into Ada buffers. |
| Process links | Imported libc `readlink` and the `Interfaces.C` calling convention. The driver checks the signed return before slicing the buffer. |
| Package and GPU discovery | `Ada.Directories` and `Ada.Text_IO` iteration, their internal allocations, input-dependent scan termination, and cleanup after OS errors require driver-level analysis. |
| Artwork | A Python build step translates constant artwork from the C source. The proof treats those compiled values as constants. Tests compare their rendered bytes against C. |
| Platform | Linux procfs and sysfs, the GNAT runtime, linker, kernel, and libc. The port prefers procfs CPU and kernel data so deterministic fixtures can cover both fields. |

The full coverage breakdown is in the [GNATprove report](../blbs/results/spark-proof.txt). Build and comparison commands are in the [BLBS write-up](../BLBS.md).
