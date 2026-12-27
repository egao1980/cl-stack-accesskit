# cl-stack-accesskit

[AccessKit](https://github.com/AccessKit/accesskit), accessibility trees for user
interfaces that draw themselves, through its C interface (`accesskit.h`): the
shared library as [cl-repository](https://github.com/egao1980/cl-repository)
platform overlays, a CFFI binding generated from the header, and a small Lisp
layer that takes trees as Lisp data. It gives `ui-backend-impeller`, the
self-drawn backend of `ui-protocol`, a voice for screen readers. Applications do
not call it: they use `ui-protocol`. It is for people who write or debug a UI
backend.

**Status:** Windows x86-64, macOS arm64 and Linux x86-64, with SBCL. The published
overlays are `windows-amd64` and `linux-amd64`. **There is none for macOS**: the licence
texts of some Rust crates in that library are not settled
([#4](https://github.com/egao1980/cl-stack-accesskit/issues/4)), so the package may not
ship it. On macOS and on Linux arm64 the package loads without a library and says that it
has no adapter.

The Lisp code is MIT. The bundled library is AccessKit (Apache-2.0 or MIT, parts
derived from Chromium under BSD 3-clause) with other Rust crates and the Rust
standard library compiled in: see [NOTICE](NOTICE) and [LICENSES/](LICENSES/ORIGIN).

| | |
|--|--|
| ASDF | `cl-stack-accesskit` (and `cl-stack-accesskit/generator`, a development tool, and `cl-stack-accesskit/desktop`, for tests with a UI Automation client) |
| Version | `0.24.0.1`: AccessKit's C bindings 0.24.0 plus the package revision |
| GHCR | `ghcr.io/egao1980/cl-systems/cl-stack-accesskit:0.24.0.1` |
| Tracks | [egao1980/cl-stack#1240](https://github.com/egao1980/cl-stack/issues/1240) (slice UI5, Windows), [#1241](https://github.com/egao1980/cl-stack/issues/1241) (slice UI6, macOS and Linux) |
| Contract | [ui.md, "Self-drawn backend on Impeller (UI)"](https://github.com/egao1980/cl-stack/blob/main/docs/capabilities/ui.md#self-drawn-backend-on-impeller-ui) |

## Platforms

| OS | Arch | Interface of the system | State |
|----|------|------|-------|
| windows | amd64 | UI Automation | library linked by `scripts/build-accesskit.ps1` |
| linux | amd64 | AT-SPI, over D-Bus | library linked by `scripts/build-accesskit.sh`; the published one needs glibc 2.34 or newer |
| darwin | arm64 | NSAccessibility | works with a library you link with `scripts/build-accesskit.sh`; none is published ([#4](https://github.com/egao1980/cl-stack-accesskit/issues/4)) |
| linux | arm64 | none | not in the archive |
| windows | arm64 | none | in the archive; its files are pinned in the script, nothing builds or ships them |
| darwin | amd64 | none | the same |

**Without a library** the package loads on macOS and Linux without a warning, and
`make-accesskit-adapter` signals `accesskit-adapter-error`; its restart `continue` returns
`NIL`. The reason says what can be done:

- `:library-missing`: AccessKit has a library for this platform and none is loaded. Link it
  in a checkout with `scripts/build-accesskit.sh`, then set `CL_STACK_ACCESSKIT_NATIVE` to
  its directory before the package is loaded, or call `(load-accesskit-library :directory …)` later.
- `:unsupported-platform`: AccessKit has none.

On Windows the library belongs to the package: loading without it signals
`accesskit-library-not-found`.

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

On macOS and Linux `scripts/build-accesskit.sh` does the same with the system's C
compiler, from the static library for that system: `lib/darwin-arm64/libaccesskit.dylib`
and `lib/linux-amd64/libaccesskit.so`. It checks the exports and what the library needs:
only the system's own on macOS, `libc.so.6` and `libgcc_s.so.1` on Linux. With
`LINKED_CRATES=1` it prints the Rust crates that are linked in, for `LICENSES/`.

## Use

```lisp
(asdf:load-system "cl-stack-accesskit")   ; loads the library, when there is one, and checks its version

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

### What differs between the systems

The functions are the same everywhere.

| | Windows | macOS | Linux |
|--|--|--|--|
| The window | HWND as an integer; never visible yet | pointer to an NSWindow as an integer, with a content view | any 64-bit number, or `NIL`: AccessKit asks for none |
| The adapter's thread | the window's | the main thread | the one that made it |
| `:tree` is called | when the first client comes, on the adapter's thread | the same | inside `update-accesskit-adapter`, on the adapter's thread |
| `:wanted` is called | never | never | when a client comes, on a thread of AccessKit |
| `:action` is called | on a thread of Windows | on the main thread, inside the client's question: the adapter cannot be used there (`:busy`) | on a thread of AccessKit |
| `update-accesskit-window-focus` | `NIL`: Windows knows | `T`: call it when the window gets or loses the keyboard | `T`: the same |
| `update-accesskit-window-bounds` | `NIL` | `NIL` | `T`: call it when the window moves, under X11. Wayland does not tell a program where its window is |
| `accesskit-active-p` | stays true | stays true | false again when the last client goes |

- **Linux: give `:wanted`.** It says that a client waits. Wake the adapter's thread, for
  example with an event, and have it call `update-accesskit-adapter`: that sends the whole
  tree first, whatever the function you give it. Without this a client sees nothing until
  the next update of the program.
- **Linux: without the focus of the window no element has the focus** for a client.
- **macOS: AccessKit adds a method to the class of the window**, once for each class. It
  hands the question for the focused element on to the content view, because SDL leaves the
  keyboard focus on the window. The method stays until the process ends. A window of the
  class without an adapter answers as before. AppKit's own classes are left alone.
- **Linux: the threads of AccessKit get no signal of the process.** SBCL leaves `SIGSEGV`
  blocked in a foreign thread that got one, and the next callback there would end the
  process. `make-accesskit-adapter` blocks the signals while AccessKit starts its threads.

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

macOS and Linux run in GitHub Actions, by hand:

```
gh workflow run platforms.yml -f 'legs=["linux-amd64-x11","darwin-arm64-hosted"]'
```

- On Linux the client is a second process, `tests/atspi-client.py`, which asks over AT-SPI
  under a virtual display. It needs `at-spi2-core`, `python3-gi` and `gir1.2-atspi-2.0`.
- On macOS the tests ask the view of their own window, in their own process. A client in
  another process needs a permission of the person, so none has run.
- `cl-stack-accesskit/sdl-tests` does it with a window of `cl-stack-sdl3`,
  `cl-stack-accesskit/unsupported-tests` is for a system without the library (Linux arm64,
  or `-f library=false` elsewhere), and
  `cl-stack-accesskit/stress-tests` has clients come and go for minutes on Linux.
- No screen reader has been tried on any system.

On Windows they need a desktop session, PowerShell 7 (`pwsh`) for the UI Automation client in a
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
