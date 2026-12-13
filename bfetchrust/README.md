# bfetchrust

Finally a Rust version ik. I wanted it in the comparison because it's what I'd normally use when I want the compiler to take care of ownership, hense it being all over my profile. 
Run `make` with a Rust 2024 toolchain, then run `../.blbs/bfetchrust/bfetchrust`. Use `PROFILE=debug` for an unoptimized build. I left overflow checks and debug assertions on in both profiles.

I used the standard library with `#![forbid(unsafe_code)]`. The port reads procfs, sysfs, and package directories directly and keeps environment and path data as raw Unix bytes. I gave the GPU and Nix scans bounded scratch buffers. Display fields and the final output stay on the stack, and the standard library closes the files and directory readers when their owners go out of scope.
