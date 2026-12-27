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
| ASDF | `cl-stack-accesskit` (and `cl-stack-accesskit/generator`, a development tool, and `cl-stack-accesskit/desktop`, for tests with a UI Automation client) |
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
- **The `:tree` function must not dispatch messages nor move the window's focus**: no
  message loop, no dialog, no `SetFocus`, no `SendMessage` to a window. AccessKit ends the
  process when the window gets a question or a focus message while it waits for the tree,
  and nothing here can catch that.
- **Free the adapter before the window is destroyed.** In the other order a client that
  asks for the place of an element between the two ends the process.
- **Run the window's message loop inside `with-accesskit-float-traps`.** AccessKit computes
  with your numbers when a message arrives; a float trap there leaves its state broken.
- No exit from your two functions goes further than to AccessKit: a `throw`, a restart
  outside of them, `sb-ext:exit`. The adapter's last error and the `:error-function` tell
  of it. To leave the program, leave the message loop.
- Text: a field (a text input, a label, a document…) has `:text-run`s below it, each at
  most 255 characters, and only the last may be empty. A longer line is several runs that
  name each other as `:next-on-line` and `:previous-on-line`. **A run's id belongs to its
  field for good**: a client may keep a range, and ends the process with it when the id
  comes back in another field. Within one update this is refused; an id that was gone in
  between is not noticed.
- At most 200 levels. Each changed node costs time by about the third power of its depth:
  0.5 ms at 25 levels, 18 ms at 100, 130 ms at 200 for `:group`s.
- `:position-in-set` and `:level` count from 0: 0 is announced as 1. The words of a
  `:label` node are its `:value`; with only a `:label` it has no name for a client.
- One fault of AccessKit cannot be guarded here: a client that sets a text with half a
  surrogate pair in it ends the process.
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
but two that become visible far outside every screen, without activation. Some
cases start Lisp images that are meant to die.

**The cases with a client run on a private Windows desktop.** UI Automation can bring
the window it acts on to the front, a hidden one too, and so take the focus from the
person at the machine. The client turns `AutoSetFocus` off, but that is not enough: the
focus was once taken with it off, and the cause is not known. So:

- These cases are a system of their own, `cl-stack-accesskit/client-tests`. The last case
  of the suite starts a second Lisp on a new private desktop, which loads and runs them.
  It passes when all of them passed, and says how many ran.
- While it runs, and five seconds after, the suite watches the desktop it was started
  from. If a window of the run comes to the front there, the run is ended and the case
  fails.
- On any other desktop the cases and `tests/uia-client.ps1` refuse to start, in a REPL too.
- One case, `a-client-sets-the-focus`, asks for the focus itself. It is skipped unless
  `CL_STACK_ACCESSKIT_FOCUS_TEST` is `1`. It runs on the private desktop too.

`cl-stack-accesskit/desktop` does this for any test (Windows, SBCL):

```lisp
(cl-stack-accesskit.desktop:run-on-private-desktop '("pwsh" "-NoProfile" "-File" "x.ps1")) ; => exit code
(cl-stack-accesskit.desktop:private-desktop-value "(run-my-cases)" :systems '("my/client-tests")
                                                  :package "MY/TESTS")                      ; => the value
(cl-stack-accesskit.desktop:require-private-desktop) ; an error on any other desktop: call it before a client
```

Do not call `SwitchDesktop`: it takes the person's whole screen.
