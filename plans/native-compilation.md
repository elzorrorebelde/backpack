# Native compilation in Backpack

## Context

Backpack relies entirely on Emacs' *JIT (deferred)* native compilation:
`backpack-defaults.el` adds `.cache/eln/` to `native-comp-eln-load-path`, tunes
`native-comp-async-*`, and appends five hardcoded regexps to
`native-comp-jit-compilation-deny-list`. Nothing verifies that the feature is
actually usable, the deny list cannot be extended without editing Backpack, and
`backpack ensure` only byte-compiles (the `.eln` units appear later, on first
load, as worker subprocesses competing with the user's first session).

Goal, three parts:

1. **JIT always on when the feature is available *and* usable** — and silently
   off (no per-file warnings) when it is not.
2. **`backpack ensure --aot`** — optional ahead-of-time native compilation as
   the last step, after Elpaca installed/built everything.
3. **A `defcustom` exclusion list** for problematic packages/files, feeding
   both the AOT pass and the JIT deny list from one source of truth.

## Research findings

### What Emacs means by "available" vs "usable"

`comp-ensure-native-compiler` (`comp-common.el`, called by every compiler entry
point) is the authoritative check:

```elisp
(cond ((null (featurep 'native-compile))
       (error "Emacs was not compiled with native compiler support (--with-native-compilation)"))
      ((null (native-comp-available-p))
       (error "Cannot find libgccjit library")))
```

- **available** = built with `--with-native-compilation`
  (`(featurep 'native-compile)`).
- **usable** = `native-comp-available-p` non-nil, i.e. libgccjit can actually be
  loaded at runtime. A native-comp build on a host without libgccjit is
  available and useless.

Backpack already half-handles this (`lisp/backpack.el:53` deletes the feature
when `native-comp-available-p` is nil). Layers we add on top:

| Check | Why | Cost |
|---|---|---|
| `(featurep 'native-compile)` | built without native comp | µs |
| `(native-comp-available-p)` | libgccjit missing | measured 0.3 µs |
| `comp-native-version-dir` non-nil | ABI dir unknown ⇒ nothing can be found (dumped value; `backpack--eln-abi-dir` already reads it) | µs |
| writable entry in `comp-eln-load-path-eff` | else `native--compile-async` warns per file "Cannot write …; skipping" | µs |
| `comp-no-spawn` nil | asserted by `comp--run-async-workers`; we never set it | — |
| `native-comp-async-on-battery-power` (31.1+) | `comp--run-async-workers` calls `native--compile-skip-on-battery-p` and silently starts no workers on battery | — |

### Version matrix (verified against the 29.1/30.1/31.1 binaries in `/nix/store`)

| Thing | 29.1 | 30.1 | 31.1 |
|---|---|---|---|
| async machinery in | `comp.el` | `comp-run.el` | `comp-run.el` |
| running counter | `comp-async-runnings` | `comp--async-runnings` | `comp--async-runnings` |
| max jobs | `comp-effective-async-max-jobs` | `comp--effective-async-max-jobs` | idem |
| worker spawner | `comp-run-async-workers` | `comp--run-async-workers` | idem |
| `native-comp-jit-compilation` | t | t | t |
| `native-comp-jit-compilation-deny-list` | bound | bound | bound |
| `native-comp-async-all-done-hook` / `-cu-done-functions` | ✔ | ✔ | ✔ |
| `native-comp-async-on-battery-power` | — | — | ✔ |
| `(require 'comp)` enough | ✔ | ✔ (`native-compile-async` autoloaded) | ✘ `comp-files-queue` needs `(require 'comp-run nil t)` |

Two of Backpack's existing advices in `lisp/backpack-defaults.el` are therefore
**dead code since Emacs 30**: `comp-run-async-workers` (temp-dir redirect — so
AOT here would litter `/tmp` with 958 units' temp files) and
`comp-effective-async-max-jobs` (interactive job cap). Doom explicitly works
around both (see below).

Other verified behaviours:

- `add-to-list` on the unbound `native-comp-jit-compilation-deny-list` signals
  `void-variable`; the current code is safe only because it does
  `(require 'comp-run nil t)` first inside `with-eval-after-load 'comp`.
- A value assigned to a `defcustom` **before** its file loads survives
  (tested), so Backpack may `setq` the jobs number / deny list without
  ordering games.
- `native-compile-async FILES &optional RECURSIVELY LOAD SELECTOR` accepts
  files, directories and a **selector function**; it only queues
  `comp-valid-source-re` files (`.el`, `.el.gz`), so elc-only packages are
  skipped by Emacs.
- The deny list is consulted **only when `LOAD` is `late`**
  (`native--compile-async-skip-p`), i.e. only for JIT. An explicit pass must
  filter itself — Doom solves this with an advice, we use a selector.
- Emacs skips a unit when the `.eln` is **newer than the `.el`**
  (`comp--run-async-workers`). Measured: re-running over a compiled package
  costs ~0.2 s.
- Because the `.eln` name derives from the source path only, a **stale `.eln`
  survives a rebuilt `.elc`** (verified: `touch embark.elc` + re-run compiled
  nothing). Stale units older than their `.elc` must be deleted before queueing
  (same reason `backpack--clear-native-compile-cache` exists).
- `native-comp-async-all-done-hook` fires in `--batch` on 29.1/30.1/31.1
  (verified) — no polling required, though `comp-files-queue` + the running
  counter give progress.
- `.eln` land in `<entry of native-comp-eln-load-path>/<abi-dir>/`, so AOT and
  runtime share the cache tree; `backpack--eln-abi-dir` and the existing
  pruning apply unchanged.

### What Doom actually does (verified against `doomemacs` master)

- **`doom sync --aot`** re-enables straight's build-time native compilation for
  the run (`(setq straight--native-comp-available t)`); otherwise Doom sets it
  to nil, because *"Doom relies on deferred compilation, which spares the user
  20-50min of compilation at install time, but subjects them to ~50% CPU
  activity when starting Emacs for the first time"*. Its help text: `--aot`
  "will only perform AOT native-compilation for packages updated/installed
  during the execution of this command. Use --rebuild as well to do so for all
  packages."
- **`-j/--jobs`** sets `native-comp-async-jobs-number` (default: max threads).
  JIT itself is left at Emacs' defaults at startup; Doom does **not** advise
  the job function.
- **Deny list**: hardcoded five regexps — the exact same list Backpack copied
  (`/seq-tests\.el\'`, `/emacs-jupyter.*\.el\'`,
  `/evil-collection-vterm\.el\'`, `/vterm\.el\'`, `/with-editor\.el\'`). No
  defcustom. Doom *advises `native-compile-async`* to filter those regexps out
  of explicit compilations too, because "native-comp only respects
  `native-comp-jit-compilation-deny-list` when native-compiling packages in
  interactive sessions".
- **Staleness helpers** we can mirror: `doom-packages--eln-file-name` (ABI dir
  + `comp-el-to-eln-filename` basename), `doom-packages--find-eln-file`,
  `doom-packages--eln-file-outdated-p` (`.el` newer than found `.eln`),
  `doom-packages--native-compile-done-h` (on
  `native-comp-async-cu-done-functions`, logs "No .eln produced for %s").
- **Waiting**: `doom-packages--wait-for-native-compile-jobs` loops on
  `(+ (length comp-files-queue) (comp--async-runnings))` with the version shim
  `(if (functionp 'comp--async-runnings) … (comp-async-runnings))`, prints
  "Natively compiling N files…", and kills a worker that stalled 30×0.1 s.
- **Temp-dir advice** installed for both `comp-run-async-workers` (29) and
  `comp--run-async-workers` (30+), redirecting compilation temp files into its
  own cache.

### Measured scope and cost

- 113 packages, **962 `.el`** under `.cache/nonessentials/elpaca/builds`
  (958 after excluding `test/`, `tests/`, `*-tests.el`, `obsolete/`).
- `embark` (3 units) took **4.6 s** with 8 workers on 12 cores; a 6-file mixed
  set 8.5 s. A cold full run is therefore **minutes (10–30)**, matching Doom's
  "20-50 min at install time" estimate. The pass must be incremental and report
  progress.
- `num-processors` costs ~2 ms (only relevant if computed at startup).

## Decisions (from review)

1. **Deny list = a `defcustom`** of entries in Doom's shape: regexps matched
   against the absolute file name. This is a deliberate, documented exception
   to the project's "no `defcustom`" rule (see AGENTS.md update below).
2. **AOT scope** = all installed packages in `builds/`, but *incrementally*:
   only files whose `.eln` is missing or older than their `.el`/`.elc`. After a
   sync that reproduces Doom's "only what changed this run" semantics for free
   (and it self-heals after a cache prune). Skips `test/`, `tests/`,
   `*-tests.el`, `obsolete/`, packages that failed this run, and files without a
   byte-compiled `.elc` (Doom's `--compile-site-files` heuristic).
3. **Exit code**: if `--aot` was requested and anything fails — including the
   feature being unusable — `ensure` exits **1** (after writing its log).
4. **`--aot` is per-invocation only**: no environment variable, no persistence.
5. **JIT policy = Doom's**: leave JIT on, never touch job count at startup
   (delete the dead `comp-effective-async-max-jobs` advice rather than revive a
   fragile private-function advice), and expose `-j/--jobs` on `--aot`
   (default: all threads, Doom-style). Keep Backpack's temp-dir advice but
   install it for the *version-correct* function name.

## Approach

New module `lisp/backpack-native-comp.el` (definitions only; required by
`backpack.el` next to the other core modules, so no startup work):

1. **Predicates** — `backpack-native-compile-available-p` (feature) and
   `backpack--native-compile-usable-p` (feature + libgccjit + ABI dir +
   writable eln dir), plus `backpack--native-compile-unusable-reason` for
   messages. Cheap enough to run once at startup (measured above).
2. **`defcustom backpack-native-compile-deny-list`** — `:type '(repeat regexp)`,
   `:group 'backpack`, seeded with Doom's five entries. Fed to
   `native-comp-jit-compilation-deny-list` (after `(require 'comp-run nil t)`)
   and used to filter AOT candidates, so one list governs both.
3. **JIT wiring** in `backpack-defaults.el`: `native-comp-jit-compilation` set
   from the usability result; deny list appended from the defcustom; temp-dir
   advice installed for `comp-run-async-workers` *and*
   `comp--run-async-workers` (the 30+ rename); delete the dead
   `comp-effective-async-max-jobs` advice.
4. **AOT driver** `backpack-native-compile-aot`:
   - `(require 'comp nil t)` + `(require 'comp-run nil t)`;
   - collect candidates: `.el` under each build dir (recursive), not symlinked,
     with an existing `.elc`, not matching the deny list, not in
     `test/`/`tests/`/`obsolete/`, not from a package that failed this run
     (`backpack--get-package-status-summary`);
   - per candidate: delete the `.eln` when it is older than the `.elc`
     (staleness), then queue only if the `.eln` is missing or older than the
     `.el`;
   - bind `native-comp-async-report-warnings-errors` nil (the ensure log keeps
     everything via `*Messages*`), `native-comp-async-on-battery-power` t (an
     explicit `--aot` is an explicit request), and
     `native-comp-async-jobs-number` from `--jobs` (default all threads);
   - `native-compile-async FILES nil nil #'selector`, then wait on
     `native-comp-async-all-done-hook` with Doom's stall guard (queue + running
     counter, kill a worker stuck > 3 s);
   - report `compiled / up-to-date / failed`; failures detected
     deterministically by re-checking `(comp-el-to-eln-filename FILE)`
     existence (no log scraping); `--verbose` prints one line per unit.
5. **CLI**: `bin/backpack ensure [--verbose] [--aot] [-j N|--jobs N]` with real
   multi-flag parsing (replacing `FLAG="${2:-}"`), passing
   `backpack-ensure-aot` / `backpack-ensure-jobs` through `--eval` exactly like
   `backpack-ensure-verbose`; `bin/backpack.cmd` mirrors it; usage text updated.
6. **`ensure.el`**: after `backpack--wait-with-progress` and after
   `backpack--install-treesit-grammars`, run the AOT pass, record the exit code,
   then write the log and `(kill-emacs exit-code)` (0, or 1 when `--aot` was
   requested and failed).

## Files to modify

| File | Change |
|---|---|
| `lisp/backpack-native-comp.el` | **new**: predicates, defcustom, deny-list plumbing, AOT driver, version shims |
| `lisp/backpack.el` | `(require 'backpack-native-comp)`; module list docs |
| `lisp/backpack-defaults.el` | deny list from the defcustom; `native-comp-jit-compilation` from usability; temp-dir advice for both worker names; delete dead jobs advice |
| `ensure.el` | `backpack-ensure-aot` / `backpack-ensure-jobs`, AOT call, exit code |
| `bin/backpack`, `bin/backpack.cmd` | `ensure` multi-flag parsing (`--aot`, `-j/--jobs`), usage text |
| `test/all-tests.el`, `test/native-comp/backpack-native-comp.el` | new suite registration + tests |
| `AGENTS.md` | new "Native compilation" section; note the single `defcustom` exception |
| `README.md` | `backpack ensure --aot` / `--jobs`, deny-list customisation |

## Reuse

- `backpack--eln-abi-dir`, `backpack--native-comp-dir-regexp`,
  `backpack--native-comp-cache-dirs`, `backpack--clear-native-compile-cache`
  (`lisp/backpack-sync.el`) — ABI resolution, pruning, dir shape.
- `backpack--get-package-status-summary`, `backpack--format-final-progress`,
  `backpack--wait-with-progress`, `backpack--ensure-log-file` (`ensure.el`) —
  progress, failure detection and log conventions.
- `backpack-ensure-verbose` — flag-passing pattern for the CLI.
- `defgroup backpack` (`lisp/backpack.el:315`) — group for the new defcustom.

## Steps

- [x] `lisp/backpack-native-comp.el`: predicates, `backpack-native-compile-deny-list`
      defcustom, deny-list plumbing, version shims
      (`comp-async-runnings`/`comp--async-runnings`,
      `comp-run-async-workers`/`comp--run-async-workers`).
- [x] `backpack-defaults.el`: replace the five inline regexps with the
      defcustom; set `native-comp-jit-compilation` from usability; fix the
      temp-dir advice for 30+; delete the dead `comp-effective-async-max-jobs`
      advice.
- [x] `backpack-native-compile-aot`: candidate collection, staleness pruning,
      queueing, wait loop with stall guard, summary, jobs option.
- [x] `ensure.el`: `backpack-ensure-aot` / `backpack-ensure-jobs`, call after
      grammars, exit code 1 on `--aot` failure.
- [x] `bin/backpack` + `bin/backpack.cmd`: argument parsing, usage, flag passing.
- [x] Tests in `test/native-comp/backpack-native-comp.el` (+ registration):
      availability/usability predicates with stubs; deny-list → JIT regexps and
      AOT filter; candidate collection, `.elc`-staleness pruning, `.el`-newer
      logic; AOT driver with stubbed `native-compile-async` (files handed over,
      summary and failure count, unusable-feature error path); exit-code helper.
- [x] Docs: AGENTS.md (availability vs usability, version matrix, JIT policy,
      `--aot` semantics, deny list, the defcustom exception) and README.md.
- [x] Measure and record: `bin/backpack profile --json --tty` before/after the
      defaults change; a full `bin/backpack ensure --aot` run (wall time, units,
      failures) appended to this plan's "Measured" notes.

## Verification

1. `emacs --batch -l test/all-tests.el -f ert-run-tests-batch-and-exit` — all
   suites green, including the new `native-comp` suite.
2. Cross-version: `etc/scripts/for-each-emacs.sh` / `devenv test` over 29.1–31.1
   (29.1 has the runtime in `comp.el` and the old symbol names).
3. `bin/backpack ensure --aot` on 31.1: `.cache/eln/31.1-61dc0820/*.eln` grows,
   summary reports compiled/up-to-date/failed, `.cache/etc/ensure-*.log` has the
   detail, a second `--aot` run is fast, `ensure` without `--aot` behaves as
   today, and `echo $?` is 0.
4. Failure path: force a broken unit (temp copy of a package with a syntax
   error) or run with `--aot` on a build without libgccjit → exit code **1**
   and a summary naming the failures.
5. Staleness: `touch` a package `.elc`, run `--aot`, confirm exactly that unit
   is recompiled; `touch` a `.el`, same.
6. Temp files: run `--aot` and confirm no `comp-*` litter in `/tmp`
   (the temp-dir advice works for 30+ now).
7. Startup: `bin/backpack profile --json --tty` before/after — no measurable
   change (nothing new runs at load; predicates run once).

## Measured (2026-12-13, Emacs 31.1, 12 cores)

`bin/backpack` resolves Emacs from the running daemon, so everything below ran
with `/nix/store/05vkx…-emacs-pgtk-with-packages-31.1` (native ABI
`31.1-705e8017`), not with `emacs` on `$PATH` (ABI `31.1-61dc0820`).  That is
the build whose units the user's sessions actually read.

| Run | Result |
|---|---|
| `bin/backpack profile --json` (3 runs, after the change) | total to first buffer 0.70–0.79 s, `gear-files` 0.276–0.291 s, `backpack-core` 0.035 s |
| `bin/backpack ensure` (full rebuild, identity gained `:eln-dir`) | 112 packages, ~9 min |
| `bin/backpack ensure --aot`, first pass | 750 candidates, **703 units in ~160 s** (12 workers), 47 failed |
| second pass | 703 up to date, 47 queued, 3.3 s |
| `ensure --aot` without `--verbose` | exit **1**, summary + "re-run with --verbose" |

Startup: no regression signal.  The archived pre-change profile (2026-12-11)
measured 1.279 s total with `gear-files` 260 ms; the difference is machine and
session variance, not this change — `backpack-core` (where the new predicates
run, once) stays at ~35 ms.

The 47 remaining failures are one upstream root cause, not 47 bugs:

```
".../builds/org-roam/org-roam.el": Error rx ‘**’ range error
```

(`org`, `org-roam`, `citeproc`, `citar`, `pdf-tools`, `anvil-org`, `hydra-ox`,
`lispy`, `treemap`/`treemacs-mu4e`, `terraform-doc`, `consult-org`,
`embark-org`, `ob-test`.)  They are reported, listed and counted, and make
`--aot` exit 1 by design; adding regexps for them to
`backpack-native-compile-deny-list` turns the run green.

### Bugs the real run caught (fixed)

1. `(defvar elpaca-builds-directory nil)` in the new module won the `defvar`
   race against `backpack-sync` (loaded later), so the AOT pass walked nil and
   reported "0 files".  Declarations are value-less now, with a regression test.
2. Elpaca symlinks every `.el` from `sources/` into the build dir; the first
   filter dropped symlinked files and found nothing.  The walker follows
   symlinked *files*, skips symlinked *directories*.
3. Native compilation runs in a child Emacs that inherits `load-path`, and sync
   mode never activates packages, so files requiring a sibling of their own
   package failed with "Cannot open load file: magit-git" **and produced no
   unit, with exit status 0** (silent).  The driver now adds every compiled
   file's directory and every package root to `load-path` before queueing:
   416 failures became 47.
4. `native-comp-async-report-warnings-errors` is now bound to
   `backpack-native-compile-verbose` (not nil), and `--verbose` copies the
   compiler's own log buffer into `*Messages*`, which is what the ensure log
   stores; otherwise a failed unit explains itself nowhere.
