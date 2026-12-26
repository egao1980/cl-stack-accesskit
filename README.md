# cl-stack-accesskit

[AccessKit](https://github.com/AccessKit/accesskit), accessibility trees for user
interfaces that draw themselves, through its C interface (`accesskit.h`): the
shared library as [cl-repository](https://github.com/egao1980/cl-repository)
platform overlays, a CFFI binding generated from the header, and a small Lisp
layer that takes trees as Lisp data. It gives `ui-backend-impeller`, the
self-drawn backend of `ui-protocol`, a voice for screen readers. Applications do
not call it: they use `ui-protocol`. It is for people who write or debug a UI
backend.

**Status:** Windows x86-64 with SBCL. The only overlay built and published is `windows-amd64`; Linux and macOS are not built.

The Lisp code is MIT. The bundled library is AccessKit (Apache-2.0 or MIT, parts
derived from Chromium under BSD 3-clause) with other Rust crates and the Rust
standard library compiled in: see [NOTICE](NOTICE) and [LICENSES/](LICENSES/ORIGIN).

| | |
|--|--|
| ASDF | `cl-stack-accesskit` (and `cl-stack-accesskit/generator`, a development tool) |
| Version | `0.24.0.0`: AccessKit's C bindings 0.24.0 plus the package revision |
| GHCR | `ghcr.io/egao1980/cl-systems/cl-stack-accesskit:0.24.0.0` |
| Tracks | [egao1980/cl-stack#1240](https://github.com/egao1980/cl-stack/issues/1240) (slice UI5) |
| Contract | [ui.md, "Self-drawn backend on Impeller (UI)"](https://github.com/egao1980/cl-stack/blob/main/docs/capabilities/ui.md#self-drawn-backend-on-impeller-ui) |

## Platforms

| OS | Arch | State |
|----|------|-------|
| windows | amd64 | library linked by `scripts/build-accesskit.ps1` |
| windows | arm64 | in the archive; its files are pinned in the script, nothing builds or ships them |
| linux | amd64 | the same |
| darwin | arm64, amd64 | the same |
| linux | arm64 | not in the archive |

The binding declares the functions of the header for macOS and Unix too. Nothing
calls them yet.

## How the library is made

`accesskit.dll` is not the DLL of AccessKit's release: that one needs
`VCRUNTIME140.dll`, which a clean Windows does not have. The script links a DLL
from the static library of the same release archive, with the C runtime inside.

| | |
|--|--|
| Archive | `https://github.com/AccessKit/accesskit-c/releases/download/0.24.0/accesskit-c-0.24.0.zip`, 71763891 bytes, SHA-256 `648da01c966ad94aef91d15b3af3ffb1f988c137368608b441e3ca4e949cc186` |
| Taken from it | the static library `lib/windows/x86_64/msvc/static/accesskit.lib` (9834342 bytes, SHA-256 `3b15dca16e9c497a77aeb72a08b5deddff3d6d12b086ae6c6fe983a85afb319a`), `accesskit.h`, the licence files |
| Exports | the header's 448 functions for Windows, and `cl_stack_accesskit_version`, which answers `"0.24.0"`: AccessKit has no version function |
| Imports | libraries of Windows only; the script refuses anything else |

```powershell
.\scripts\build-accesskit.ps1            # -> lib\windows-amd64\accesskit.dll
.\scripts\build-accesskit.ps1 -Vendor    # also refreshes vendor\ and AccessKit's texts in LICENSES\
```

It needs the C++ build tools of Visual Studio. `scripts/fetch-accesskit.ps1`, which
it calls, is the only thing that downloads.

## Use

```lisp
(asdf:load-system "cl-stack-accesskit")   ; loads the library and checks its version

(cl-stack-accesskit:with-accesskit-adapter
    (adapter hwnd                         ; an integer; the window was never visible
     :tree (lambda ()                     ; called when the first client comes
             '(:root 1 :focus 2
               :nodes ((:id 1 :role :window :label "Notes" :children (2))
                       (:id 2 :role :button :label "Save" :bounds (10 20 110 50)
                        :actions (:click :focus)))))
     :action #'queue-request)             ; gets (:action :click :node 2), on a thread of Windows
  ;; When something changed:
  (cl-stack-accesskit:update-accesskit-adapter
   adapter (lambda () '(:nodes ((:id 2 :role :button :label "Saved"))))))
```

- AccessKit ends the process for a tree that is not one. This layer checks first and
  signals an `accesskit-error`.
- The adapter belongs to the window's thread. The `:action` function does not: it is
  called on threads Windows made. Queue the request and return.
- **The `:tree` function must not dispatch messages**: no message loop, no dialog, no
  `SendMessage` to a window. AccessKit ends the process when a question arrives
  while it waits for the tree, and nothing here can catch that.

The tables of the format, the conditions and the rules of ownership are in the
contract named above.

## Re-run the generator

After a pin change, refresh `vendor/` with the script, then:

```lisp
(asdf:load-system "cl-stack-accesskit/generator")
(cl-stack-accesskit.generator:write-bindings-file)   ; replaces src/bindings.lisp
```

Commit the header and `src/bindings.lisp` together. A test fails when the committed
file is not the generator's output.

## Tests

```powershell
cl-repo.cmd test
```

They need a desktop session, PowerShell 7 (`pwsh`) for the UI Automation client in a
second process, and the staged library. The windows of the tests are never shown,
but two that become visible far outside every screen, without activation. The client
looks at those windows only. Some cases start Lisp images that are meant to die.
