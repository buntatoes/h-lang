# Contributing to H

The language is **H**. This repository is `h-lang`.

[SPEC.md](SPEC.md) is the blueprint. Do not edit it unless the task is a spec change that has already been agreed. When the compiler and the spec disagree, fix the compiler and add a test.

## Build

H is developed on Linux x86_64. You need Zig 0.17.1 (once, if you do not already have `hlc`), LLVM 19 or newer, GCC, and Boehm GC (`libgc`).

```bash
zig build self-host
zig build tools
zig build test
zig build fixed-point
zig build htest
```

`zig build test` builds the bootstrap compiler, checks that `hlc` can rebuild itself, and runs the example and interop programs. `zig build fixed-point` checks that a second compile of the compiler matches the first byte for byte. `zig build htest` runs the tests written in H.

## Pull requests

Say what changed and which of those commands you ran. Keep the change to the files that task needs. Do not add personal names, home paths, email addresses, or machine names.

Commit messages should say why the change was made, in a sentence or two.
