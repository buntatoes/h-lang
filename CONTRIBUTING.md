# Contributing to H

The language is **H**. This repository is `h-lang`.

[SPEC.md](SPEC.md) is the blueprint. Do not edit it unless the task is a spec change that has already been agreed. When the compiler and the spec disagree, fix the compiler and add a test.

## Build

H is developed on Linux x86_64. You need GCC or Clang, and optionally LLVM 19 or newer. Boehm GC is not required.

```bash
make bootstrap
make test
```

`make bootstrap` builds `hlc` from `bootstrap/hlc_seed.c` and checks that the compiler reproduces itself. `make test` runs the H tests, the examples, and the interop programs that this machine can build.

## Contributor License Agreement

All contributions to **H** (`buntatoes/h-lang`) are governed by the [Contributor License Agreement (CLA)](CLA.md). Before a pull request can be merged, you must confirm in the pull request checklist that you have read and agree to [CLA.md](CLA.md) (and name your organization if contributing on behalf of an employer).

## Pull requests

Say what changed and which of those commands you ran. Keep the change to the files that task needs. Do not add personal names, home paths, email addresses, or machine names.

Commit messages should say why the change was made, in a sentence or two.

Be nice and respectful. See [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
