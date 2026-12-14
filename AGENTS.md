# AGENTS.md -- Backpack Emacs

## Project Overview

Backpack Emacs is a self-documenting GNU Emacs starter kit inspired by
[Bedrock](https://codeberg.org/ashton314/emacs-bedrock) and [Doom
Emacs](https://github.com/doomemacs/doomemacs). It requires **Emacs 29.1 or
newer**.

Users declare what features they want through a concise DSL (`gear!`) in their
private config file (`~/.backpack.d/init.el` or `$XDG_CONFIG_HOME/backpack/init.el`).
Backpack loads only what the user requests and auto-enables sensible defaults
that can be opted out of.

The configuration DSL is **leaf.el** (not `use-package`), and the package
manager is **elpaca**. Both are vendored as git submodules under
`base-packages/` so no network access is needed for bootstrap.

## Architecture

### Three-Tier Taxonomy

Backpack organises features into three levels:

| Concept   | Keyword style | Example           | Description                                |
|-----------|---------------|-------------------|--------------------------------------------|
| **Pouch** | `:keyword`    | `:editing`        | A category of related features             |
| **Gear**  | `symbol`      | `go`              | A feature module (one `.el` file)          |
| **Flag**  | `symbol`      | `lsp`, `-treesit` | An option that modifies a gear's behaviour |

Flags prefixed with `-` represent features that are **on by default** and can be
disabled by the user. Flags without `-` are **opt-in**.

Example user configuration:

```elisp
(gear!
  :ui
  (theme doom-one)
  :editing
  (go -treesit lsp)
  (python lsp)
  nix
  :config
  (default hide-menu-bar hide-tool-bar no-splash)
  :tools
  magit
  :checkers
  spellchecking)
```

### Core Library Files

All live under `lisp/`:

| File                      | Purpose                                                                                                            |
|---------------------------|--------------------------------------------------------------------------------------------------------------------|
| `backpack.el`             | Main module (~300 lines): bootstrap, startup optimisations, directory layout, gear loading, orchestration           |
| `backpack-pouch.el`       | The `gear!`/`gearp!`/`gear-with-any-flagp!` macro system; `backpack--extract-gear-form` for split init loading      |
| `backpack-platform.el`    | Platform and system detection (OS, WSL)                                                                             |
| `backpack-defaults.el`    | Sensible global defaults (native comp, security, file locations)                                                    |
| `backpack-sync.el`        | Package synchronisation (elpaca install/build/activate, sync-mode form filtering, gc-mode advice)                   |
| `backpack-native-comp.el` | Native compilation policy: available/usable predicates, exclusion list, `--aot` driver, 29/30 version shims         |
| `backpack-gc.el`          | Orphaned package cleanup (`backpack-gc` command)                                                                    |
| `backpack-treesit.el`     | Tree-sitter grammar declaration, installation, state tracking, and introspection                                   |
| `backpack-email-utils.el` | `backpack/mu4e-easy-context` helper macro                                                                          |
| `backpack-fonts.el`       | `backpack-font!` macro: one font per text role (`default`/`fixed`/`variable`)                                    |
| `backpack-inventory.el`   | Self-documenting inventory browser (`M-x backpack-inventory`)                                                      |
| `backpack-yaml-ls.el`     | yaml-language-server LSP protocol extensions for Eglot (schema selection, schema browsing)                         |
| `backpack-startup-profile.el` | Opt-in startup profiler: phase timeline, load/require tree, elpaca steps, init forms, CPU profile, first-buffer time |

### Gear Files

Each gear is a standalone `.el` file under `lisp/gears/<pouch>/<gear>.el`.
Gear files do **not** use `provide` -- they are loaded directly by
`backpack-load-gear-files` from the ordered manifest `backpack--gear-files`
(paths relative to `lisp/gears/`, without the `.el` extension). Every gear file
self-gates using `gearp!` checks so it is safe to load all of them
unconditionally.

## Directory Structure

```
emacs-backpack/
├── early-init.el                  # Emacs entry point; loads backpack.el, calls backpack-start
├── ensure.el                      # Batch-mode package sync (backpack ensure)
├── gc.el                          # Batch-mode orphan package cleanup (backpack gc)
├── bench.el                       # Batch-mode benchmark entry (backpack bench)
│
├── lisp/                          # Core Backpack Emacs Lisp library
│   ├── backpack.el                # Main module: bootstrap, startup optimisations, orchestration
│   ├── backpack-pouch.el          # gear!/gearp! configuration query system
│   ├── backpack-platform.el       # Platform and system detection (OS, WSL)
│   ├── backpack-defaults.el       # Sensible global defaults (native comp, security, file locations)
│   ├── backpack-sync.el           # Package synchronisation (elpaca install/build/activate)
│   ├── backpack-native-comp.el    # Native compilation policy, exclusion list, `--aot' driver
│   ├── backpack-gc.el             # Orphaned package cleanup
│   ├── backpack-email-utils.el    # mu4e context helper
│   ├── backpack-fonts.el          # `backpack-font!' macro (default/fixed/variable)
│   ├── backpack-inventory.el     # Self-documenting inventory browser
│   ├── backpack-treesit.el        # Tree-sitter grammar declaration, installation, and introspection
│   ├── backpack-yaml-ls.el        # yaml-language-server LSP protocol extensions
│   ├── backpack-startup-profile.el # Dev-only startup profiler (backpack profile)
│   └── gears/                     # All feature modules, organised by pouch
│       ├── config/
│       │   └── default.el
│       ├── ui/
│       │   ├── theme.el
│       │   └── treesit.el
│       ├── completion/
│       │   ├── corfu.el
│       │   ├── eglot.el
│       │   ├── marginalia.el
│       │   ├── nerd-icons-completion.el
│       │   ├── orderless.el
│       │   └── vertico.el
│       ├── tools/
│       │   ├── cool-motions.el
│       │   ├── eldoc.el
│       │   ├── envrc.el
│       │   ├── magit.el
│       │   └── whitespaces.el
│       ├── checkers/
│       │   └── spellchecking.el
│       ├── email/
│       │   └── mu4e.el
│       ├── term/
│       │   ├── eshell.el
│       │   └── vterm.el
│       ├── ai/
│       │   └── anvil.el
│       └── os/
│           └── windows.el
│       └── editing/
│           ├── c.el
│           ├── cmake.el
│           ├── cpp.el
│           ├── emacs-lisp.el
│           ├── go.el
│           ├── haskell.el
│           ├── hyprland.el
│           ├── json.el
│           ├── latex.el
│           ├── lua.el
│           ├── make.el
│           ├── markdown.el
│           ├── nix.el
│           ├── objc.el
│           ├── org.el
│           ├── python.el
│           ├── rst.el
│           ├── rust.el
│           ├── terraform.el
│           ├── toml.el
│           └── yaml.el
│
├── base-packages/                 # Vendored dependencies (git submodules)
│   ├── elpaca/                    # Package manager
│   ├── leaf.el/                   # Configuration DSL
│   └── leaf-keywords.el/          # Extended leaf keywords
│
├── bin/
│   ├── backpack                   # Shell CLI for Unix (ensure, gc, bench, profile)
│   └── backpack.cmd               # Batch CLI for Windows (ensure, gc, bench, profile)
│
├── test/
│   ├── all-tests.el               # Test runner
│   ├── startup-time.el            # Startup time benchmark
│   ├── pouch/
│   │   └── backpack-pouch.el      # Unit tests for gear!/gearp! and backpack--extract-gear-form
│   ├── treesit/
│   │   └── backpack-treesit.el    # Unit tests for tree-sitter grammar handling
│   ├── startup/
│   │   └── backpack-startup-profile.el  # Unit tests for the startup profiler
│   └── benchmark/                 # A/B performance benchmark suite (backpack bench)
│       ├── backpack-bench-harness.el  # Timing, stats, table & history output
│       ├── backpack-bench-defs.el     # Windows-focused A/B benchmark pairs
│       └── run.el                     # Batch entry point for `backpack bench'
│
├── etc/scripts/
│   ├── prepare-and-run.sh         # Test helper: copy config to tmpdir, run tests
│   └── for-each-emacs.sh          # Run tests against multiple Emacs versions
│
├── .cache/                        # Runtime cache (gitignored)
│   ├── etc/                       # Important data files (incl. startup profile runs)
│   └── nonessentials/             # Deletable cache (elpaca builds, tree-sitter grammars)
│
├── devenv.nix                     # Nix dev environment (Emacs 29.1 through rolling)
├── devenv.yaml                    # Nix inputs for multiple Emacs versions
├── .github/workflows/ci.yml       # CI: Nix + devenv across Emacs versions
├── .dir-locals.el                 # Per-project Emacs settings
├── .envrc                         # direnv integration
└── .gitmodules                    # Submodule declarations
```

## Boot Sequence

### Normal interactive startup

```
early-init.el
 └─ load lisp/backpack.el
     ├─ Checks Emacs >= 29.1
     ├─ Adds base-packages/ to load-path
     ├─ (require 'leaf), (require 'leaf-keywords)
     ├─ (require 'backpack-platform), (require 'backpack-defaults)
     ├─ (require 'backpack-pouch), (require 'backpack-email-utils), (require 'backpack-inventory), (require 'backpack-treesit)
     ├─ (require 'backpack-sync), (require 'backpack-gc)
     ├─ Sets up elpaca from base-packages/ (offline, no internet)
     └─ Defines backpack-start, backpack-finalize, backpack-load-gear-files
 └─ (backpack-start t)
     ├─ Creates required directories (.cache/etc, .cache/nonessentials, etc.)
     ├─ Parses user init ($backpack-user-dir/init.el) via backpack--extract-gear-form
     │   ├─ Splits into (GEAR-FORM . REST-FORMS)
     │   └─ The (gear! ...) form and everything else are separated
     ├─ Evaluates the gear! form (populates backpack--gear)
     ├─ Calls backpack-load-gear-files
     │   └─ Loads ALL gear files in explicit order (each self-gates with gearp!)
     │      Gear defaults are now set -- user overrides come next
     ├─ Evaluates REST-FORMS from init.el (user customizations override gear defaults)
     ├─ Loads custom.el
     ├─ Adds backpack-finalize as advice on command-line-1
     └─ On finalize: runs backpack-after-init-hook → activates packages via elpaca
             → runs backpack-user-after-init-hook (packages fully loaded)
```

This split-loading order ensures that user customizations (e.g. `setq`,
`set-face-attribute`, `with-eval-after-load`) always override defaults set by
gear files, since the user's non-`gear!` forms are evaluated **after** all gears
have loaded.

### Init Hooks

Backpack provides two hooks that run during startup, in this order:

| Hook | When it runs | Purpose |
|------|-------------|---------|
| `backpack-after-init-hook` | After `command-line-1`, before GC restore | Package activation (`elpaca-process-queues`). Internal use only — do not add gear functions here. |
| `backpack-user-after-init-hook` | After `backpack-after-init-hook` completes | Packages fully loaded and configured. Safe for gear setup code that depends on packages being ready. |

**Why two hooks?** Elpaca defers leaf body forms (including `add-hook`) until
after package activation. If a gear registers a function on
`backpack-after-init-hook` via leaf's `:hook` keyword, that `add-hook` happens
*inside* `backpack-after-init-hook` (during `elpaca-process-queues`). By the
time the function is added, `run-hooks` has already started iterating — the new
function may be missed. `backpack-user-after-init-hook` runs *after*
`backpack-after-init-hook` completes, so any functions added during package
activation are guaranteed to run.

**When to use which hook:**
- `backpack-user-after-init-hook`: Gear setup that needs packages loaded
  (e.g. `(anvil-enable)`, `(anvil-server-start)`). Use this in leaf `:hook`.
- `backpack-after-init-hook`: Internal Backpack machinery only
  (`backpack--activate-packages`).

### Batch sync mode (`backpack ensure`)

```
bin/backpack ensure [--verbose] [--aot] [-j N]        # Unix
bin\backpack.cmd ensure [--verbose] [--aot] [-j N]    # Windows
 → emacs --batch -l ensure.el
    ├─ Sets backpack-mode to 'sync
    ├─ Loads backpack.el, user init.el
    ├─ Calls backpack-load-gear-files (queues packages for install/build)
    ├─ Waits for elpaca to install/build all packages
    ├─ Activates enable-on-sync packages (e.g., treesit-auto)
    ├─ Installs tree-sitter grammars
    ├─ (--aot) Natively compiles the installed packages ahead of time
    ├─ Writes the full run to .cache/etc/ensure-YYYYMMDD-HHMMSS.log
    └─ Exits (status 1 when --aot was requested and did not fully succeed)
```

Console output is terse: gear loading is silenced with `load`'s `NOMESSAGE`
argument (not `inhibit-message`, which would also hide warnings) and
up-to-date grammars are only counted, not listed.  `--verbose` restores one
line per file and per grammar; the log file always has the rest.

Sync mode records the Emacs *build* that compiled the packages in
`.cache/state/build-version.eld` (alongside `package-refs.eld`): the identity is
`emacs-version`, `system-configuration-features` and the native compilation ABI
directory (`comp-native-version-dir`, e.g. `31.1-61dc0820`).  The first two
because two builds of the same version — a PGTK build and an X11 build of 31.1,
say — do not produce interchangeable `.elc`/`.eln` artifacts; the ABI directory
because it decides which `.eln` the running Emacs will even look at, and it
differs between builds *with an identical feature list* (three Emacs 31.1
builds here share the feature string and hash to `31.1-0c082fbc`,
`31.1-5112e9f7` and `31.1-61dc0820`), so without it a rebuild silently stacks
one more unusable cache tree per build.

When the identity differs — or when the file is missing, so the first run
after a field was added rebuilds once — every recipe is forced through the
compile steps (`backpack--recipe-force-rebuild-on-ref-change`) and every native
compilation tree, the current ABI directory included, is deleted
(`backpack--clear-native-compile-cache` with INCLUDE-CURRENT).  This matters
because `.elc`/`.eln` artifacts are tied to the building Emacs: a package
byte-compiled by an older Emacs can inline `compat--*` helpers that the newer
Emacs never defines (see the `compat` gear, which is declared unconditionally
for this reason).  The ABI directory matters for the same reason from the
other side: `comp-lookup-eln` finds a unit by *name*, so a stale unit survives
a recompiled `.elc` unless the tree is removed.

Pruning is not limited to a build change.  Every `ensure` (and every
`backpack gc`) also removes native compilation trees whose directory name is
anything but the current ABI directory — leftovers from other Emacs versions
and from other builds of this one — because nothing ever reads them.  Only
writable entries of `native-comp-eln-load-path` are touched (system-wide
`/nix/store` or `/usr/share` trees are left alone) and only directories shaped
like `31.1-61dc0820` are candidates, so a cache directory holding unrelated
files is safe.  `backpack gc --dry-run` reports the trees and their size
without deleting.  Normal startup only warns when the recorded build differs;
it never rebuilds and never deletes.

`bin/backpack` resolves the Emacs to run from the *running daemon* when one is
up (`emacsclient --eval '(expand-file-name invocation-name
invocation-directory)'`), so `ensure` compiles with the same build that will
load the artifacts; it falls back to `emacs` on `$PATH` when no daemon is
running.  Set `EMACS=/path/to/emacs` to override.

Elpaca itself is vendored in `base-packages/elpaca` but *runs* from a cached
copy under `.cache/nonessentials/elpaca/sources/elpaca`, so updating the
submodule alone changes nothing.  Sync mode therefore fingerprints the vendored
`.el` files (name, size and modification time) and records them in
`.cache/state/elpaca-vendored.eld` (`backpack--elpaca-vendored-fingerprint` /
`backpack--elpaca-source-stamp-write`).  When the fingerprint stops matching —
or when the stamp is missing, so the first `backpack ensure` after this feature
was added refreshes once — `backpack--refresh-elpaca-from-base-packages` deletes
the cached source and build directories (so files removed upstream cannot
linger), copies `base-packages/elpaca` again, and byte-compiles it
(`backpack--build-elpaca`).  Normal startup never refreshes; it only warns when
the cached copy is behind the vendored sources.

### Native compilation

Backpack's native compilation policy lives in `lisp/backpack-native-comp.el`.
Three things there are worth knowing before touching it.

**Available vs usable.** Emacs only distinguishes the two in
`comp-ensure-native-compiler` (every compiler entry point calls it):
*available* is `(featurep 'native-compile)` (built with
`--with-native-compilation`), *usable* is `(native-comp-available-p)`
(libgccjit can be loaded at runtime).  A native-comp build on a host without
libgccjit is available and useless.  Backpack adds the two conditions Emacs
only reports later, as a warning per file: a known ABI directory
(`comp-native-version-dir`, read without loading `comp`) and a writable
`native-comp-eln-load-path` entry.  `backpack--native-comp-unusable-reason`
returns the first blocker, `backpack-native-compile-usable-p` is its negation.

**Deferred (JIT) compilation** is enabled when the feature is usable and
disabled (`native-comp-jit-compilation` nil) when it is not, so an unusable
Emacs does not emit one warning per loaded file.  This runs from
`backpack-defaults.el` before the user's init file, which can still override
it.  The job count is **not** touched: Emacs' default (zero, meaning half the
processors) applies, which is also Doom's policy; `--aot` has its own `-j`.

**The exclusion list** is `backpack-native-compile-deny-list`, a `defcustom`
of regexps matched against the absolute file name (the shape of Emacs'
`native-comp-jit-compilation-deny-list`, seeded with the same five entries
Doom hardcodes).  It is appended to Emacs' deferred deny list *and* filters
the AOT pass, because Emacs consults its own list only for deferred
compilation (`native--compile-async-skip-p` checks it when `LOAD` is `late`).
Match a directory (`"/vterm/"`) to exclude a whole package.

**`backpack ensure --aot`** runs `backpack-native-compile-aot` as the last
step, after Elpaca installed and built everything and after the treesit
grammars.  It is incremental: it walks the elpaca builds directory, keeps
files that have a `.elc` and are not denied/`test`/`obsolete`/`examples`,
drops a unit that is missing, older than its `.el`, **or older than its
`.elc`** (`comp--run-async-workers` only compares the `.el`, and the unit name
does not change when the `.elc` is rebuilt, so a recompiled package would keep
loading the previous unit forever), then queues the rest with
`native-compile-async` and waits on `native-comp-async-all-done-hook` with the
running counter as progress and a stall guard that drops dead workers.
Failures are detected by re-checking each unit's existence afterwards, not by
scraping logs, and they make the run exit with status 1.  Packages whose
recipe failed in the same run are skipped.  `-j N` (or `--jobs N`) sets the
worker count; the default is one per processor, Doom-style.

**Version matrix.**  The async machinery moved between 29 and 30, and the two
shims in the module are the only places that care:

| Thing | 29.1 | 30.1+ |
|---|---|---|
| async runtime lives in | `comp.el` | `comp-run.el` |
| running counter | `comp-async-runnings` | `comp--async-runnings` |
| worker spawner | `comp-run-async-workers` | `comp--run-async-workers` |

Advising only the 29 names (which is what Backpack used to do for the temp-file
redirect) has no effect on 30+, and `native-compile-async` writes one temp file
per unit, which a full AOT run can exhaust on tmpfs.  Both spawner names are
advised after whichever library defines them loads.

**Units inline their dependencies.**  A native compilation unit is built from
the source while the workers are running, so every `defsubst' it uses is
expanded with whatever definition was loaded *then* (this is why an Org 9.8.7
`org-headline-re` inlined into `org-element`'s unit produced
`rx '**' range error`: the form it generated, `(** 1 nil "*")`, has no valid
range).  The unit's name and timestamp say nothing about that environment, so
the freshness check (`backpack--native-comp-needs-unit-p`) cannot see it.  The
pass therefore records a fingerprint of the directories it puts on `load-path`
plus `emacs-version` and the ABI in `.cache/state/native-comp-env.eld`
(`backpack--native-comp-env-*`); when it changes — or when the file is missing,
so the first pass compiles from scratch — it drops every unit of the current
ABI before queueing.  The price is one full recompile after a change in the
package layout (`backpack--clear-native-compile-cache` with
INCLUDE-CURRENT); incremental runs are unaffected.  A poisoned unit is
otherwise impossible to notice: it loads (or fails) long after it was
compiled, and only the files that *require* its library fail, which is why the
symptom looked like 47 unrelated packages.

### Garbage collection (`backpack gc`)

```
bin/backpack gc [--dry-run]        # Unix
bin\backpack.cmd gc [--dry-run]    # Windows
 → emacs --batch -l gc.el
    ├─ Collects declared packages from gear files
    ├─ Compares against installed packages
    └─ Deletes orphaned packages (or reports in dry-run)
```

### Benchmarks (`backpack bench`)

```
bin/backpack bench                 # Unix
bin\backpack.cmd bench             # Windows
 → emacs --batch -l bench.el
    ├─ Captures the real repo root before backpack-defaults rebinds user-emacs-directory
    ├─ Loads lisp/backpack.el (elpaca warnings suppressed -- bench runs without packages)
    ├─ Loads test/benchmark/run.el which registers specs and runs the suite
    ├─ Prints a human-readable A/B table to stdout
    └─ Appends a timestamped .eld history file under .cache/etc/benchmarks/
```

## Gear File Conventions

### Structure of a gear file

A typical gear file looks like this:

```elisp
;; Declare tree-sitter languages (if applicable)
(when (and (gearp! :editing go)
           (not (gearp! :editing go -treesit)))
  (backpack-treesit-langs! go gomod)
  (add-to-list 'major-mode-remap-alist '(go-mode . go-ts-mode)))

;; Main leaf block
(leaf go-mode
  :doc "Support for Go programming language in Emacs"
  :when (gearp! :editing go)
  :ensure (go-mode :ref "0ed3c5227e7f622589f1411b4939c3ee34711ebd")
  :hook
  ((go-mode-hook go-ts-mode-hook) . electric-pair-local-mode)
  :config
  ;; Nested leaf for an opt-in sub-feature
  (leaf eglot
    :doc "Language Server Protocol support for go-mode"
    :when (gearp! :editing go lsp)
    :doctor ("gopls" . "the official LSP implementation provided by the Go team")
    :hook ((go-mode-hook go-ts-mode-hook) . eglot-ensure)))
```

### Gating Patterns

There are four patterns for controlling when a gear or sub-feature loads:

**Pattern A -- Opt-in gear** (user must list it):

```elisp
(leaf magit
  :when (gearp! :tools magit)
  ...)
```

**Pattern B -- Default-on gear** (user must negate to disable):

```elisp
(leaf ws-butler
  :unless (gearp! :tools -whitespaces)
  ...)
```

**Pattern C -- Opt-in flag** within a gear:

```elisp
(leaf eglot
  :when (gearp! :editing go lsp)
  ...)
```

**Pattern D -- Default-on flag** (on unless user negates):

```elisp
(unless (gearp! :editing go -display-line-numbers)
  (display-line-numbers-mode +1))
```

### Startup Cost Rules

Startup is measured; do not add eager work on a hunch:

```sh
bin/backpack profile --json         # graphical (the expensive case)
bin/backpack profile --json --tty   # terminal
```

Measured cost model (Emacs 31.1, 76 gears, graphical frame): core modules
~30 ms, gear files ~250 ms, Emacs' own frame/init ~280 ms, package
activation ~550 ms, `backpack-user-after-init-hook` ~250 ms (of which part
is the user's own `~/.backpack.d/*.el`).

Rules that follow from the profile:

- **`:global-minor-mode` loads the package at activation.** It evaluates
  `(mode 1)`, which resolves the autoload and loads the library. The fix is
  leaf's own **`:after FEAT`**, not a hand-rolled `with-eval-after-load`:

  ```elisp
  (leaf magit-difftastic
    :ensure (magit-difftastic ...)
    :after magit                     ; keeps :elpaca eager, defers the rest
    :global-minor-mode magit-difftastic-mode)
  ```

  `:after` wraps the leaf body in `eval-after-load`, and `:elpaca` is
  expanded *before* `:after` (keyword order: `:elpaca` … `:after` …
  `:global-minor-mode`), so the package is still queued and installed while
  the mode switch waits. This one keyword accounted for most of the
  historical startup cost: `global-org-modern-mode` pulled all of Org
  (~240 ms), `magit-difftastic-mode` pulled Magit (~460 ms),
  `dape-breakpoint-*` pulled dape plus `tramp`, `gdb-mi`, `comint` and
  `hexl` (~240 ms).
- **Use `:defer-config` instead of `with-eval-after-load` on the leaf's own
  package.** `:defer-config (require 'citar-latex nil t)` expands to
  `(eval-after-load 'citar '(progn (require 'citar-latex nil t)))`. That is
  how `citar-latex` (AUCTeX `tex` + `dbus`, ~380 ms) stays out of startup.
- **Use `:idle` for work that must happen after startup but is not tied to
  a feature loading.** It queues the leaf body on Backpack's shared idle
  queue (`backpack-idle-schedule`, one entry per firing, random 0.1-0.5 s
  delay) instead of running it at package activation:

  ```elisp
  (leaf anvil
    :ensure (anvil ...)
    :idle t                      ; body runs from the idle queue
    :config (anvil-enable))
  ```

  The keyword is registered immediately before `:require` in
  `leaf-keywords`, which is what makes it safe: `:bind`, `:hook`, `:mode`,
  `:commands` and `:custom` stay on the startup path, while `:require`,
  `:global-minor-mode`, `:setq`, `:config` and `:defer-config` wait.  Since
  the template expands *inside* the `elpaca` form, the timer cannot be
  created before the package is installed and active.  In batch (`ensure`,
  `gc`, `bench`) nothing is scheduled: `:idle` is runtime setup, and a
  batch run must not start servers or load Org.  `M-x
  backpack-idle-run-all` (or `(backpack-idle-run-all)`) forces pending work
  now.  Bodies run with `inhibit-message' bound, so they never flash the
  echo area, but everything still lands in `*Messages*`.  Anything the
  package defers with its own timer (e.g. anvil's `run-at-time 1
  #'anvil-worker-spawn') escapes that binding and needs its own advice in
  the gear.  Do **not** hand-roll `run-with-idle-timer` in a gear, and do
  not wrap the body in a `*-start-on-idle` helper: `:idle` already provides
  the deferral, the error isolation and the post-activation ordering.

  To load the leaf's own library from the deferred body use `:require t`
  (leaf normalises `t` to the leaf name, and keyword ordering keeps the
  `require` inside the idle lambda).  `:defer-config` anchors on the leaf's
  own name, so on its own it only runs if something *else* loads the
  package; use it when such a wake-up path exists, as `org-remark` does.
- **Prefer `:defer-config` when the package already has a wake-up path.**
  `org-remark` is the model: its `:bind`ings autoload the commands, and
  `org-remark-global-tracking-mode` installs a `find-file-hook` that loads
  the library (and Org) the first time a file with a notes file is visited.
  The pens then live in `:defer-config`, which fires whenever the library
  loads, whoever loads it.  Result: nothing of org-remark on the startup
  path, and passive highlighting still works.
- **Bind with full key sequences, never with a Backpack-owned keymap.**
  `:bind-keymap` passes the leaf name as the package and therefore emits
  `(require <leaf-name>)` at activation (that loaded org-remark and Org,
  ~240 ms).  The keymap form of `:bind` -- `(:my-map "m" . cmd)` -- injects
  `:package <leaf-name>` and wraps the keys in `eval-after-load`, so they
  stay dead until the library loads, which is exactly what the keys should
  be triggering.  Plain entries with the whole sequence bind immediately,
  register the autoloads, and remain visible to `backpack-inventory`:

  ```elisp
  :bind
  ("C-c m m" . org-remark-mark)
  ("C-c m o" . org-remark-open)
  ```

  One binding per `:bind` keyword -- the inventory parser expects that
  shape.
- **`:global-minor-mode` escapes the automatic deferral; `:config` does
  not.** Any of `:bind`/`:hook`/`:mode`/`:commands` makes leaf wrap the
  accumulated body in `eval-after-load <leaf-name>`.  Keywords expanded
  *after* `:leaf-defer` in the plist -- `:global-minor-mode` among them --
  are emitted outside that wrap, which is why `org-remark` can enable its
  tracking mode at activation while its `:config` waits for the library.
  Everything else that must run at activation needs `:leaf-defer nil`.
- **`:custom' loads the library that defines the option.** leaf expands it
  to `customize-set-variable', which calls `custom-load-symbol' and loads
  the defining file to read its custom type.  Setting `send-mail-function'
  in the `mu4e` gear alone pulled `sendmail` + `rfc2047` + `mm-util` into
  every startup (~130 ms), for a variable that is only needed when you send
  mail.  Use `:init` with a plain `(setq ...)` (or `:custom` only for
  options of packages that are already loaded at that point).
- **`:init` is the escape hatch from `:leaf-defer`.** `:bind`/`:hook`
  make leaf wrap the body in `eval-after-load <leaf-name>`, and that
  includes `:config`.  `:init`, `:preface`, `:custom` and
  `:global-minor-mode` are emitted outside the wrap.  Note also that leaf's
  `:setq` takes `(var . value)` pairs and cannot express a list-valued form
  (`(var . (f x))` reads as three elements); use `:init` with `setq` for
  those.
- **Backpack's leaf keywords must survive `leaf-keywords-init`.** That
  function rebuilds `leaf-keywords` from its raw value, so
  `backpack--register-leaf-keywords` is re-run by an `:after` advice; keep
  new keyword registrations inside it rather than calling `plist-put` at
  top level.
- **leaf has no `:defer` or `:demand` keyword** (check the real list with
  `(leaf-plist-keys leaf-keywords)`; leaf-keywords.el adds
  `:elpaca`/`:straight`, Backpack adds `:doctor`/`:fonts`/`:idle`).
- **Avoid `:require t` and `:require <pkg>` on the startup path.** They
  are aliases for "load this at activation".  `terraform-ts-mode` requires
  `eglot` at load time, and on a graphical frame that costs ~2 s of
  `internal-char-font`.  Inside a deferred body (`:idle t`, `:after`) the
  keyword ordering moves the `require` off the startup path, which is where
  it is useful.
- **`(require 'heavy-pkg)` in a leaf `:config` body is eager too.** Use
  `with-eval-after-load` or the library's own mode hook instead.
- **Heavy helpers belong on an idle timer**, not on
  `backpack-user-after-init-hook`: the anvil server, org-remark's global
  tracking and the annotation pens all use
  `(run-with-idle-timer 0.5 nil #'fn)`. Functionality is unchanged, but the
  work lands after the first buffer instead of before it.
- **Recipes need `:main` when the upstream repo is not a plain elisp
  package.** `cmake-mode` points at the CMake source tree; without
  `:main "Auxiliary/cmake-mode.el"` elpaca recursively scans the whole
  checkout (Tests/, RunCMake/) on every start: ~690 ms.
- **Do not byte-compile the gear files.** Verified 2026-12: a compiled gear
  does not queue/activate its packages (with compiled gears nothing was
  activated at all), because `leaf`'s `:ensure' has to expand through
  elpaca at load time. Byte-compiling only `lisp/*.el` is safe but is worth
  ~40 ms and surfaces pre-existing compiler warnings under
  `--debug-init`, so it is not done.
- `load-prefer-newer` is `t` in `early-init.el` (and in `ensure.el`), so a
  stale `.elc` can never shadow a newer source file.

### Custom leaf Keywords

Backpack extends leaf.el with three custom keywords:

- **`:doctor`** -- Declares external binaries used by a feature.
- **`:fonts`** -- Declares fonts required by a feature. Takes cons pairs of
  `("font-name" . "description")`.
- **`:idle`** -- `:idle t` (or `:idle <seconds>`) runs the leaf body
  (everything from `:require` on) from
  Backpack's shared idle queue instead of at package activation. Use the
  explicit `t`: a nil-valued unknown keyword is dropped silently, so
  `:idle` alone would hide a broken registration. See
  "Startup Cost Rules" for the exact split and for the batch behaviour.

These keywords are metadata-only during normal load. They are parsed by
`backpack-inventory.el` for the self-documenting help system.

#### `:doctor` Format

The `:doctor` keyword supports two formats. The old (simpler) format uses a cons
pair and is treated as an optional dependency:

```elisp
;; Old format -- backward compatible, treated as optional
:doctor ("gopls" . "the official LSP implementation")
```

The new format extends the cdr to a list, adding a requirement level:

```elisp
;; Required -- gear won't work properly without this binary
:doctor ("gopls" . ("the official LSP implementation" required))

;; Optional -- nice to have (same as old format semantically)
:doctor ("impl" . ("generates method stubs" optional))

;; Conflicts -- this binary conflicts with another; user should have
;; one or the other, but not both
:doctor ("nil" . ("an incremental analysis assistant" (conflicts "nixd")))
```

Requirement levels:

| Level                      | Meaning                                             |
|----------------------------|-----------------------------------------------------|
| `required`                 | The gear needs this binary to function correctly    |
| `optional` (or omitted)    | Nice to have, not necessary for the gear to work    |
| `(conflicts "other-name")` | Conflicts with another binary; user should pick one |

Both formats can be mixed freely in the same `:doctor` declaration. Omitting
the level entirely (old cons-pair format) is equivalent to `optional`.

The inventory browser groups tools by level when a gear uses mixed levels:
"Required tools:", "Optional tools:", and "Conflicting tools:" sections. When all
tools share the same level (the common case), a single "External tools:" header
is used instead.

### Package Pinning

All packages use pinned git refs via `:ensure`:

```elisp
:ensure (go-mode :ref "0ed3c5227e7f622589f1411b4939c3ee34711ebd")
```

The `:ensure` keyword is aliased to `:elpaca` internally.

Multiple `:ensure` entries can appear in a single leaf block -- leaf merges
duplicate keyword values by appending. The `:config` body is attached to the
**last** `:ensure` package's elpaca form; all preceding packages are installed
as standalone `(elpaca pkg-spec)` calls. When each package needs its own config,
use separate leaf blocks.

### Gear-Specific Details

#### eglot (completion)

The eglot gear adds a `-hover` flag (default-on). When active, the LSP
`textDocument/hover` results display via eldoc in the echo area or childframe.
Users can opt out with `(gearp! :completion eglot -hover)` to remove
`eglot-hover-eldoc-function` from `eldoc-documentation-functions`.

The gear also sets `eldoc-documentation-strategy` to
`eldoc-documentation-compose-eagerly` in eglot-managed buffers so that
signature help, hover, and highlight results display as they arrive.

#### corfu (completion)

On Emacs < 31 running in a terminal, the corfu gear loads `corfu-terminal`
(and its dependency `popon`) to provide overlay-based completion popups as a
fallback for childframes (which don't work in TTY). Emacs 31+ supports
childframes in terminals natively, so `corfu-terminal` is gated behind
`:emacs< 31`.

#### eldoc (tools)

The eldoc gear provides a `box` flag for rich documentation display:

- **GUI frames**: `eldoc-box-hover-at-point-mode` shows docs in a childframe
  at point (via the `eldoc-box` package).
- **TTY frames**: childframes are unavailable; instead, the echo area shows
  a concise single-line summary (`eldoc-echo-area-use-multiline-p` nil,
  `eldoc-echo-area-prefer-doc-buffer` `maybe`, truncation hint enabled).
- **Daemon mode**: both paths work per-frame -- the `eldoc-mode-hook` lambda
  checks `(display-graphic-p)` at runtime to decide per-buffer.

`C-h .` (remapped by eglot to `eldoc-doc-buffer`) shows full documentation in
a right-side window. `C-u C-h .` dismisses it. In GUI frames, `C-h .` also
turns off `eldoc-box-hover-at-point-mode` (saving its state), and `C-u C-h .`
restores it.

The side window routing uses `backpack--display-eldoc-side-window`, registered
in `display-buffer-alist` for the `*eldoc*` buffer.

#### spellchecking (checkers)

`jinx` compiles `jinx-mod.c` **lazily**: its `jinx--load-module` runs the C
compiler the first time the module is needed, and only when `locate-library`
cannot find a `jinx-mod.so`.  That build would otherwise run in the middle of a
buffer edit, so the gear declares a `:native-module` callback
(`backpack-gear--compile-jinx-native-module`) that precompiles it during
`backpack ensure`, mirroring jinx's own flags (`-I. -O2 -Wall -Wextra -fPIC
-shared`) plus `pkg-config --cflags --libs enchant-2`.  The callback skips when
the unit already exists and the ref did not change, and when the system already
provides a module (distribution package, Nix `emacsWithPackages`, site-lisp):
in both cases jinx never compiles anything at runtime, and both skips stay
silent: `bin/backpack ensure` only reports what it actually built, while
`--verbose` prints the skip (same rule as the vterm and pele builders).  It needs `cc` and
`pkg-config` with enchant's development headers, both declared with `:doctor`.
The `-L` directories pkg-config supplies also become the module's RUNPATH
through the Nix compiler wrapper, so it loads without `LD_LIBRARY_PATH`.

#### windows (os)

The windows gear applies performance optimizations for GNU Emacs running natively
on Windows. It is opt-in — users add `(gear! :os windows)` to their configuration.
Settings applied (grouped by category):

- **Process/subprocess**: `w32-pipe-read-delay` → 0, `w32-pipe-buffer-size` → 64KB,
  `w32-quote-process-args` → t, `process-connection-type` → nil (pipes, not ptys),
  `read-process-output-max` → 64KB
- **File I/O**: `w32-get-true-file-attributes` → nil, `w32-get-true-file-link-count` → nil
- **Display**: `inhibit-compacting-font-caches` → t, `fast-but-imprecise-scrolling` → t,
  `cursor-in-non-selected-windows` → nil, `highlight-nonselected-windows` → nil,
  `auto-mode-case-fold` → nil
- **Bidi**: suppressed by default (`left-to-right`), opt out with the `bidi` flag
- **Native comp**: `native-comp-defer-time` → 1.0
- **Network**: `url-http-attempt-keepalives` → t
- **Shell**: auto-detects bash (Git for Windows / MSYS2) and sets `shell-file-name`

The `bidi` flag is **opt-in** (bidi is suppressed by default on Windows for performance).
Users who need RTL text support add `(gear! :os (windows bidi))`.

#### anvil (ai)

The anvil gear exposes Emacs as an MCP (Model Context Protocol) server so AI
agents can call Emacs capabilities directly. It uses `backpack-user-after-init-hook`
for startup (not `backpack-after-init-hook`) because elpaca defers leaf body
forms until after package activation — any `add-hook` on
`backpack-after-init-hook` during elpaca finalization would be too late.

Core modules are always loaded when the gear is active. Optional modules are
controlled by opt-in flags:

| Flag   | Modules enabled                  | Notes                              |
|--------|----------------------------------|-------------------------------------|
| `ide`  | `ide`                            | xref, diagnostics, imenu            |
| `state`| `sqlite`, `org-index`            | Persistent KV store                 |
| `cron` | `cron`                           | Scheduled task runner               |
| `http` | `http`, `sqlite`, `org-index`    | HTTP with ETag cache (needs state)  |
| `browser` | `browser`                    | Web capture via agent-browser CLI   |

Example user configuration:

```elisp
(gear! :ai anvil)                        ;; core only
(gear! :ai (anvil ide state))            ;; core + selective optional
(gear! :ai (anvil ide state http browser)) ;; everything
```

#### mu4e (email)

Pressing `RET` on an `application/pdf` attachment opens it with **pdf-tools**
when the `:tools pdf` gear is active and `epdfinfo` was built, and falls back to
the external viewer otherwise (`mu4e--view-open-file`, i.e. `xdg-open` by
default — the same path mu4e's own `open` MIME-part action takes). No flag is
involved: the choice is `backpack--pdf-tools-ready`, the readiness flag the pdf
gear sets in its `:config` (a `(fboundp 'pdf-view-mode)` guard would be wrong —
pdf-tools does not autoload `pdf-view-mode`, so it is only `fboundp` after the
first PDF has been opened).

This is implemented by an advice on `gnus-mm-display-part` (the `gnus-callback`
of every MIME button), active only for PDF parts in a `mu4e-view-mode` buffer
and only while the part is not displayed. Relying on the mailcap instead does
not work: `mailcap-mime-data` lists `doc-view-mode` before `pdf-view-mode`, and
since Lisp viewers are preferred over shell commands and the alist order is
kept, `doc-view-mode` wins. `mm-display-external` then calls it in a `*mm*`
buffer that holds the raw part and has no `buffer-file-name`, so nothing is
rendered and the raw PDF bytes are what the user sees.

The part is written to `backpack-nonessential-dir/mu4e/attachments/<name>.pdf`
(not mu4e's own `mu4e--temp-dir`, which is deleted when mu4e quits and whose
per-view temporaries go when the view buffer is killed — a `pdf-view` buffer
needs its file to stay). The name is stable, so pressing `RET` twice reuses the
same file; a buffer already visiting it is reverted first. The gear mu4e never
`require`s pdf-tools: the visit goes through `auto-mode-alist`, so the pdf
gear's lazy dispatcher (`backpack--pdf-view-dispatch`) does the loading.

## Naming Conventions

| Pattern         | Example                                     | Usage                                      |
|-----------------|---------------------------------------------|--------------------------------------------|
| `backpack-*`    | `backpack-emacs-dir`, `backpack-start`      | Public API / variables                     |
| `backpack--*`   | `backpack--gear`, `backpack--treesit-langs` | Internal/private symbols (double hyphen)   |
| `backpack/*`    | `backpack/mu4e-easy-context`                | User-facing utility functions              |
| `gear!`         | `gear!`                                     | Declarative macro (bang = side-effectful)  |
| `gearp!`        | `gearp!`                                    | Predicate macro (p = predicate)            |
| `*-p`           | `backpack-sync-mode-p`                      | Boolean predicate functions                |
| `backpack--*-h` | `backpack--reset-file-handler-alist-h`      | Hook functions (h suffix, Doom convention) |
| `-flag`         | `-treesit`, `-display-line-numbers`         | Negation/opt-out flags in gear!            |

Gear files do **not** use a `backpack-gear-` prefix. Leaf blocks are named after
the package they configure (e.g., `go-mode`, `corfu`, `jinx`).

## The `backpack-inventory` System

`M-x backpack-inventory` opens a hierarchical, navigable help buffer with three
levels:

1. **Pouch listing** -- all pouches with descriptions and gear counts
2. **Gear listing** -- all gears in a pouch with enabled/disabled/default-on status
3. **Gear detail** -- full info: description, flags, external tools, fonts, example `gear!` snippet

Navigation:

- `RET` -- drill into a pouch or gear
- `l` or `DEL` -- go back (browser-like history stack)
- `g` -- refresh (re-scan files)
- `q` -- quit

### Visual Design

The inventory uses a Doom Emacs-inspired visual style:

- **Header bar** (`header-line-format`) shows a clickable `<- Go back` link
  (when history exists), breadcrumb path, and context-appropriate key hints
  aligned to the right.
- **Icons** from `nerd-icons` (package icon for pouches, gear icon for gears)
  with graceful fallback to plain text when `nerd-icons` is not installed.
- **Custom faces** (`backpack-inventory-pouch`, `backpack-inventory-gear`,
  etc.) that inherit from standard `font-lock-*` faces so themes control colours.
- **Cursor/mouse highlight** using `cursor-face` and `mouse-face` properties
  with `:inverse-video t` -- when point or mouse hovers over an interactive
  item, the text colour becomes the background creating a "selected pill" effect.
  Requires `cursor-face-highlight-mode` (Emacs 29.1+, enabled automatically).
- **Tooltips** via `help-echo` replace the old `[*] = enabled` legend. Status
  indicators, flag names, and interactive items all show contextual help on
  hover or when point rests on them.

### How It Works

The system **parses gear source files on demand** using Emacs's `read` function.
It does **not** require annotations or metadata files. It discovers pouches by
scanning subdirectories of `lisp/gears/`, and gears by listing `.el` files in
each pouch directory.

For each file, it reads S-expressions and recursively walks them to extract:

- `gearp!` / `gear-with-any-flagp!` calls (determines gear names, flags, and
  default-on status)
- `:doc` strings from leaf blocks
- `:doctor` entries (external tool requirements)
- `:fonts` entries (font requirements)
- `:when` / `:unless` context (determines whether a feature is opt-in or
  default-on)

It handles all the edge cases in the codebase: `(not (gearp! ...))` context
flipping, `(or ...)` / `(and ...)` compound conditions, cross-gear references,
gear names that differ from filenames (e.g., `envrc.el` defines the `direnv`
gear), and the `gear-with-any-flagp!` macro used in the theme system.

Parsing adds zero startup cost since it only runs when the user invokes the
command.

## Testing

### Running Tests

Tests use ERT (Emacs Regression Testing). The test suite lives in `test/`.

With Nix/devenv available:

```sh
devenv test                # Runs tests across all Emacs versions (29.1 through rolling)
```

Manually:

```sh
emacs --batch -l test/all-tests.el -f ert-run-tests-batch-and-exit
```

### Multi-Version Testing

The `devenv.nix` environment provides Emacs versions 29.1, 29.2, 29.3, 29.4,
30.1, and rolling. CI runs `devenv test` which executes
`etc/scripts/for-each-emacs.sh` to test against all versions.

## Benchmarks

The benchmark suite is separate from the ERT unit tests.  It lives under
`test/benchmark/` and is invoked via the `bench` CLI subcommand.  Unlike
`devenv test`, the benchmark suite is **not** run automatically in CI; it
is a developer tool for validating that performance tweaks (in particular
those in the `:os windows` gear) actually earn their line of code.

### Running

```sh
bin/backpack bench                 # Unix
bin\backpack.cmd bench             # Windows
```

Useful environment variables (all optional):

| Variable                     | Effect                                                    |
|------------------------------|-----------------------------------------------------------|
| `BACKPACK_BENCH_FILTER`      | Substring match; only run benchmarks whose name contains it |
| `BACKPACK_BENCH_ITERATIONS`  | Override the iteration count of every registered bench    |
| `BACKPACK_BENCH_NO_SAVE`     | Non-empty string skips writing the `.eld` history file    |

A full run takes a few minutes on Windows (the subprocess benches dominate).
For iterative work, use `BACKPACK_BENCH_FILTER=subprocess` (or similar) and a
small `BACKPACK_BENCH_ITERATIONS=3`.

### What is measured

Every benchmark is an **A/B pair**: variant A runs with stock Emacs defaults,
variant B with the values installed by Backpack's `:os windows` gear.  The
harness reports the delta (both absolute milliseconds and percent) so you
can see at a glance whether a knob is helping, hurting, or merely noise.

The benches exercise the three dimensions the Windows gear targets:

| Benchmark                       | Primary knobs probed                                                                |
|---------------------------------|-------------------------------------------------------------------------------------|
| `bench-startup`                 | Cold startup cost of a child `emacs --batch -Q` loading early-init.el              |
| `bench-file-attributes`         | `w32-get-true-file-attributes`, `w32-get-true-file-link-count`                      |
| `bench-directory-scan`          | Same, at recursive-walk scale                                                       |
| `bench-load-path-probe`         | `file-name-handler-alist`, `auto-mode-case-fold`                                    |
| `bench-auto-mode-match`         | `auto-mode-case-fold` / `case-fold-search` during `auto-mode-alist` matching         |
| `bench-subprocess-echo`         | `process-connection-type`, `w32-pipe-read-delay`, `w32-pipe-buffer-size`             |
| `bench-subprocess-large-output` | `w32-pipe-buffer-size`, `read-process-output-max`, `process-adaptive-read-buffering` |

On non-Windows hosts the W32-specific variables are declared special via
stub `defvar`s so `let`-binding them compiles clean; the underlying C code
simply ignores them.  Those benches therefore report ~0 delta, which is a
cheap smoke check that the gear is not accidentally regressing other
platforms.

### Output

Two outputs are produced on every run:

1. A human-readable ASCII table printed to stdout.
2. A timestamped plist file under `.cache/etc/benchmarks/bench-YYYYMMDD-HHMMSS.eld`
   containing the full per-variant stats (min, max, median, mean, stddev, n)
   together with environment metadata (timestamp, system type, Emacs version,
   native-comp availability, host name).  These files are `read`-able Elisp
   so they can be diffed, plotted, or aggregated externally.

### Adding a new benchmark

Register via `backpack-bench-defbench` in `test/benchmark/backpack-bench-defs.el`:

```elisp
(backpack-bench-defbench bench-my-new-thing
  :doc "One-line description of what is measured."
  :iterations 15
  :warmup 2
  :available-p (lambda () (eq system-type 'windows-nt)) ; optional
  :setup       (lambda () ...)                           ; optional one-shot fixture
  :run-a       (lambda () ...)                           ; stock defaults variant
  :run-b       (lambda () ...))                          ; Windows-optimized variant
```

Guidelines:

- Keep per-iteration work in the single-digit-ms to low-hundred-ms range so
  noise does not dwarf the signal.  Very short bodies should loop internally.
- `let`-bind the variables the benchmark is measuring *inside* `:run-a` /
  `:run-b`, not in `:setup` -- this keeps the two variants symmetric and
  makes the bench source easy to read.
- Use `backpack-emacs-dir` (not `user-emacs-directory`) for any path that
  must resolve to the repo root; `backpack-defaults.el` rebinds
  `user-emacs-directory` to live inside `.cache/` early in startup.

## Startup profiling

Backpack ships an opt-in development profiler for real, non-daemon startups.
The only public entry point is `backpack profile`, which launches a separate
child Emacs to avoid contaminating the current session.  The child is signalled
through an internal environment variable; that variable is an implementation
detail, not a supported user-facing option.  Normal starts never load the
module.

```sh
bin/backpack profile                # profile a GUI startup and print the report
bin/backpack profile --tty          # force a terminal Emacs
bin/backpack profile --keep-open    # leave the report open in the GUI
bin/backpack profile --json         # print the structured JSON report
```

When the run finishes (first idle after `window-setup-hook`, i.e. after the
first redisplay), the profiler writes under `.cache/etc/startup/`:

- `startup-YYYYMMDD-HHMMSS.eld` -- full readable event log.
- `startup-YYYYMMDD-HHMMSS.txt` -- human report (what `backpack profile` prints).
- `startup-YYYYMMDD-HHMMSS.json` -- the same report as structured JSON, used by
  `backpack profile --json`.
- `startup-YYYYMMDD-HHMMSS-cpu.eld` -- raw `profiler.el` CPU profile.
- `last.eld` / `last.txt` / `last.json` -- copies of the latest run.

and opens `*Backpack Startup Profile*` in a right side window. In that buffer:
`q` closes, `t` toggles flat/tree views, `c` opens the standard
`*CPU-Profiler-Report*`, `w` writes another `.txt` copy.

What is measured (seconds from `before-init-time`):

- phase marks inserted in `early-init.el`, `backpack.el` and the gear loader;
- every `load` and (newly loaded) `require`, with total/self/GC time and a
  parent link, benchmark-init style;
- startup hook spans (`before-init-hook`, `after-init-hook`,
  `emacs-startup-hook`, `window-setup-hook`, Backpack and elpaca hooks);
- elpaca queues, packages and per-package build/activation steps, read from
  elpaca's own event log;
- every deferred form from the user's init file;
- a CPU profile with the hottest functions;
- the first buffer actually displayed and the first-idle timestamp.

Notes and limitations:

- Only interactive, non-daemon sessions are profiled.  `--batch`
  (`ensure`/`gc`/`bench`) and `--daemon` never load the module.
- While profiling, Backpack does **not** set `inhibit-redisplay` during
  startup, so "time to first buffer" is the real visible moment.  This is
  intentionally different from a normal start.
- Advice and CPU sampling add overhead; compare profiled runs with each
  other, not against the normal `Backpack initialized in Ns` message.
- A profiler error is swallowed and counted; after repeated errors collection
  stops, but the report is still written so startup is never blocked.
- `backpack profile` controls whether the report opens and whether the child
  exits after writing by setting private variables through `--eval`; there is
  no user-facing environment knob.
- `backpack profile --json` implies a one-shot run (it cannot be combined with
  `--keep-open`).  It prints only JSON to stdout: a top-level object with
  `schema_version`, `summary`, `phases`, `hooks`, `elpaca`, `loads`, `gears`,
  `user_forms` and `cpu`.  All `*_seconds` fields are seconds since
  `before-init-time`.

## Key Conventions and Rules

### General

- All Emacs Lisp files use `lexical-binding: t`.
- There is exactly **one `defcustom`** in the project:
  `backpack-native-compile-deny-list` (`lisp/backpack-native-comp.el`).
  Everything else is configured through the `gear!` / `gearp!` macro system; the
  exclusion list is a plain data list of file regexps whose broken entries are
  an upstream property rather than a user preference, so the `gear!` DSL would
  only add ceremony.
- The user's `gear!` declaration is the single source of truth for what features
  are active. It is stored in `backpack--gear` at runtime.

### First-Frame Colours (theme flash)

The initial frame is created by Emacs *before* packages activate, and the
theme only applies when its package does.  With nothing else in place the
frame is born in the default light colours and turns dark ~0.3 s later.

Backpack avoids that flash by remembering each theme's colours and painting
the frame in advance:

- `.cache/state/theme-colors.eld` holds
  `(:selected THEME :themes ((THEME :background BG :foreground FG) ...))`.
- `backpack--frame-colors-record` runs at the end of `backpack-finalize`
  (theme already applied) and updates the entry for the enabled theme, so
  every theme the user actually runs is remembered.
- `backpack--frame-colors-apply` runs at the end of `backpack-start`, before
  the frame exists, and pushes the colours into `default-frame-alist` for the
  theme the `gear!` declaration selects (`backpack--selected-theme` walks the
  gear plist looking for `(theme NAME)`).  Anything the user already set in
  `default-frame-alist` wins.
- `backpack ensure` also fills the entry for the selected theme, because a
  batch session cannot resolve face colours but *can* read them from the
  theme's face spec: `(get 'default 'theme-face)` exposes
  `(:background "#282c34" :foreground "#bbc2cf")` after `load-theme`.  That
  way the first startup after switching themes is already exact.

Fallbacks: an unknown theme falls back to the last applied one (a themed
frame rather than a white one), and the very first session has no state at
all, so it flashes once and records itself.

Do **not** try to load the theme before the frame instead: it works visually,
but elpaca warns "doom-themes loaded before Elpaca activation"
(`elpaca.el:1441`, unconditional), which breaks the zero-warnings rule.

### Font Configuration Helpers

Emacs renders text through three faces, and users usually want a different font
for each. `lisp/backpack-fonts.el` provides one macro with a role argument:

```elisp
(backpack-font! "Iosevka Nerd Font Mono" 16 'default)
(backpack-font! "Iosevka Nerd Font Mono" 16 'fixed)
(backpack-font! "Iosevka Comfy"          16 'variable)
```

| role | face | used for |
|---|---|---|
| `default` | `default` | ordinary text in every buffer |
| `fixed` (or `fixed-pitch`) | `fixed-pitch` | monospaced runs inside a `variable-pitch` buffer, e.g. code in Org |
| `variable` (or `variable-pitch`) | `variable-pitch` | prose, when a buffer asks for a proportional font |

The role is optional and defaults to `default`. The size is in **points**:
`:height` wants tenths of a point, so the macro converts 16 into 160 and 13.5
into 135; pass `nil` to keep the current size. Extra face attributes may follow
as keyword arguments:

```elisp
(backpack-font! "Iosevka Term" 14 'default :weight 'medium)
(backpack-font! "Iosevka Term" nil 'fixed)          ; family only
```

The size and role are resolved at **expansion** time, so the role must be a
literal symbol: an unknown role, or an Emacs older than 29.1, is an error while
the init file is macroexpanded rather than a silent no-op at run time.

Verification happens where it can be authoritative: the face is always set, and
when a graphical frame exists the family is looked up with `find-font'. A
missing family is still applied (Emacs falls back) but a warning names it, once
per session, because a typo there is otherwise silent.

There is deliberately **no check in `backpack ensure`**: a batch session has no
frame, and `find-font' answers nil for every family, installed or not -- so a
check there would report false negatives. The alternatives are all worse:
`fc-match' is Linux-only (macOS needs Homebrew fontconfig, Git for Windows does
not ship it), and `system_profiler' / `reg query' probes would be per-platform
code we cannot test. One code path, verified where verification is possible.

These macros are deliberately *not* a startup optimisation: applying the font
before the first frame exists (`default-frame-alist`) was measured to be ~220 ms
slower, because creating a frame with a concrete family resolves its fontset
there and then. Keep them in the init file, where they run after the frame.

## Adding a New Gear

To add a new gear:

1. Create `lisp/gears/<pouch>/<gear-name>.el`.
2. Use `gearp!` in `:when` / `:unless` to gate the gear's leaf blocks.
3. Include a `:doc` string on each leaf block for the inventory system.
4. If external tools are needed, use the `:doctor` keyword.
5. If fonts are needed, use the `:fonts` keyword.
6. **Add the gear to `backpack--gear-files`** in `lisp/backpack.el`
   (`"pouch/gear"`, no extension). Gear files are **not** auto-discovered for
   loading -- they must be listed explicitly. The inventory system discovers
   them from the filesystem, but the load order is explicit, and
   `test/gears/backpack-gears.el` fails if an entry does not resolve to a
   file.
7. If the gear supports tree-sitter, use `backpack-treesit-langs!` to declare
   the needed grammars, gated behind `(not (gearp! :pouch gear -treesit))`.

### Adding a New Pouch

To add a new pouch:

1. Create a directory `lisp/gears/<pouch-name>/`.
2. Add gear files inside it.
3. Add a description to `backpack-inventory--pouch-descriptions` in
   `lisp/backpack-inventory.el`.
4. Optionally add it to `backpack-inventory--pouch-order` if you want it to
   appear in a specific position in the inventory browser.

### Package References

All external packages must use pinned git refs. Never use `:ensure t` or
unpinned refs. This ensures reproducible builds.

### The `-flag` Convention

When a sub-feature should be **on by default** (like tree-sitter support or line
numbers), gate it with a negation check:

```elisp
(unless (gearp! :editing go -display-line-numbers)
  (display-line-numbers-mode +1))
```

This means the feature is active unless the user explicitly adds `-display-line-numbers`
to their gear declaration. For top-level gear defaults, use `:unless (gearp! :pouch -gearname)`.

### Cross-Gear References

Some gears reference other gears (e.g., `haskell.el` checking `(gearp! :editing org)`
for org-babel integration). These are dependency checks, not gear definitions.
The inventory parser handles these by preferring the gear entry from the file
whose name matches the gear.
