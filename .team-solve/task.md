---
system: cl-stack-accesskit
test-system: cl-stack-accesskit/tests
brief: ../lane-ledger-ui-impeller-ui5-7a9c/contract-accesskit.md
---

# cl-stack-accesskit: AccessKit for the self-drawn ui backend (slice UI5, cl-stack#1240)

Implement the section "cl-stack-accesskit contract" of the brief. Read all of it first, then `D:\work\cl-workspace\lane-ledger-ui-impeller-ui5-7a9c\step-rules.md`: its rules bind every step. Where the brief and a sealed test differ, the test is the contract: follow it and note the difference in the ledger's `notes.md`.

## What is finished

`scripts/`, `lib/windows-amd64/accesskit.dll` (staged, not in git; `scripts/build-accesskit.ps1` makes it again), `vendor/`, `LICENSE`, `LICENSES/`, `NOTICE`, `README.md`, the workflow, the `.asd`, `src/package.lisp`, `src/conditions.lisp`, the macros `with-accesskit-float-traps` and `with-accesskit-adapter`, and `tests/`. Change one of them only with a reason written to `notes.md`; tests not at all.

## What to build, in this order

1. **The generator** (`generator/`): `header.lisp` reads, `resolve.lisp` decides types and layouts, `emit.lisp` writes. Then write `src/bindings.lisp` with `write-bindings-file`; it replaces the stub. Cases: the `generator-*` ones, `committed-bindings-…`, then all of `bindings-test`.
2. **The library** (`src/traps.lisp`, `src/library.lisp`, `src/version.lisp`), after `cl-stack-impeller`'s. The last form of `library.lisp` loads the library, the last form of `version.lisp` checks it when one is loaded. `library-test`.
3. **The words** (`src/vocabulary.lisp`), from the constants of the binding.
4. **The checks** (`src/tree.lisp`): one node, then nodes against the tree the adapter has. It makes nothing native and knows no adapter. `refusal-test`.
5. **Native objects** (`src/native.lisp`): checked data to an update, a request to a plist, the counts. `tree-test`.
6. **The adapter** (`src/adapter.lisp`). `adapter-test`, then `client-test` and `abort-test`.

Not in this run: macOS and Linux, arm64, the bridge from `ui-protocol`, a demo, more than one tree in a window.

## Rules for every step

- **Lisp source (`.lisp`, `.asd`) is read and edited only through the `lisp-code` MCP tools**, paths relative to `D:\work\cl-workspace`. `src/bindings.lisp` is written by the generator only.
- **Public API only, tests included.** No `pkg::internal`, no `find-symbol`. A gap in another library goes to `notes.md` with a minimal reproduction.
- **Dependencies** are those in the `.asd`: cffi, bordeaux-threads, float-features, asdf-native. No libffi.
- **Every shell command through `pwsh D:\work\cl-workspace\scripts\run_cmd.ps1 -- …`**, PowerShell only. The whole suite: `cl-repo.cmd test --system cl-stack-accesskit`, in a fresh process, with per call `$env:Path = "$HOME\.roswell\bin;$env:Path"; $env:CL_REPOSITORY_DEST = "$HOME\.cl-repository-client"`.
- **One named `lisp-image` connection per step**, its name starting `ui5-7a9c-`. Work that may end the process runs in a child (`run-child` of the tests), never in that image. Everything about a window, its adapter and its messages goes into one evaluation: a window belongs to the thread that made it.
- **The person's desktop.** Windows stay hidden. A UI Automation client looks at a window of our own process only: never the root element, never a global handler, never the focused element. No screen reader is started.
- **Tests are sealed.** Do not edit any file under `tests/`, this file or the brief. A sealed test you believe cannot pass: stop that part, write file, case and proposed fix into `notes.md`, and say so. Tests of your own go into new files.
- **Conditions per CLHS 9**: no `ignore-errors` in `src/`. The only handlers for every `error` are at the three places where Lisp is called from C. No text of a field in a condition, a log or a printed object.
- **No downloads and no installs**; `cl-repo.cmd test` fetching published packages is the one exception.
- **Do not commit, push, seal or open PRs** unless the step says so.
