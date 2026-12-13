# Backpack Emacs

![Only compatible with GNU Emacs 29.1 and up](https://img.shields.io/badge/compatible-29.1%20and%20up-grey?style=for-the-badge&logo=gnuemacs&logoColor=white&logoSize=auto&label=GNU%20Emacs&labelColor=%237F5AB6) [![Radicle](https://img.shields.io/badge/Radicle-rad%3AzecRiY...haCzJh-purple?style=for-the-badge)](https://radicle.network/nodes/jardin.jorgearaya.dev/rad:zecRiYjpjFnZWFhygfVM7shaCzJh)
[![Backup on GitHub](https://img.shields.io/badge/Backup-GitHub-black?style=for-the-badge&logo=github)](https://github.com/shackra/backpack) [![AI:W WRITE](https://img.shields.io/badge/AI-WRITE-grey?style=flat&logoSize=auto&labelColor=13171f)](https://0rwx.com)

A self-documenting GNU Emacs starter kit inspired by [Bedrock](https://codeberg.org/ashton314/emacs-bedrock) and [Doom](https://github.com/doomemacs/doomemacs).

> [!IMPORTANT]
> **This GitHub repository is only a backup mirror.**  
> The **canonical repository** is on **Radicle**: `rad:zecRiYjpjFnZWFhygfVM7shaCzJh`
>
> Please submit **[issues](https://radicle.network/nodes/oak.radicle.garden/rad:zecRiYjpjFnZWFhygfVM7shaCzJh/issues) and [patches](https://radicle.network/nodes/oak.radicle.garden/rad:zecRiYjpjFnZWFhygfVM7shaCzJh/patches)** exclusively to the repository
> on the Radicle network.

> [!WARNING]  
> This starter kit is bare bones and in rapid development, things may not work, be missing or break in following releases.

This starter kit uses [leaf.el](https://github.com/conao3/leaf.el) as the DSL for the configuration and [elpaca](https://github.com/progfolio/elpaca) as package manager. There are macros and functions that help users defining what they want to use from the starter kit (much like in Doom; except I took some liberty to auto-turn on some features).

## Getting started

### Installing Backpack Emacs

Make a backup of your old Emacs configuration. Then, clone this repository either in your `$HOME` or in your `$XDG_CONFIG_HOME`. Regardless of where you decide to clone, please be sure to add the `bin/` directory to your PATH, otherwise your shell won't know where the `backpack` command is.

#### From Radicle

In case you didn't know, Radicle is a self-described *open source*, peer-to-peer code collaboration stack built on Git. Is a really cool project and I encourage you to check it out! You **don't need to have** a radicle node to clone Backpack from mine.

```sh
git clone --recurse-submodules https://oak.radicle.garden/rad%3AzecRiYjpjFnZWFhygfVM7shaCzJh ~/.emacs.d
```

#### From GitHub

```sh
git clone --recurse-submodules https://github.com/shackra/backpack.git ~/.emacs.d
```

### Writing your initial configuration

> [!IMPORTANT]
> You can learn what's available in Backpack with `backpack-inventory` (bound to `C-h I`).

Now that you have the starter kit cloned with its corresponding sub-modules (right?), you need to write your configuration. It has to go in either `$HOME/.backpack.d` or `$XDG_CONFIG_HOME/backpack`, in any of those two directories make a file called `init.el`:

```elisp
;; -*- no-byte-compile: t; -*-

(gear!
  :ui
  (theme modus-vivendi)
  :editing
  (go -treesit lsp)
  :config
  default)
```

This will tell Backpack Emacs what stuff you want to use. There are *pouches* (or categories, `:ui` for example) that store different *gear* (or modules, `theme` is gear). Gear can have extra features you may want to turn on (or off), Backpack Emacs expresses the existence of such additional features as *flags* (the *flag* of `theme` is `modus-vivendi`, the theme we want to use in the example above).

Some features are turned on by default if some gear is activated. To turn them off, simply put a dash in front of the flag (`-treesit` in the go gear, for example). Putting a dash in front of a flag that is activated only when explicitly used by the user does nothing.

### Please, run `backpack ensure` on a terminal every time you change your configuration

Please do the above. It helps speed up the initialization of Emacs and run functions that won't be called in a normal execution of Emacs. When running `backpack ensure` you are supposed to see the elpaca logging its progress, among many other things, and then Emacs exiting.

You should also run `backpack ensure` after upgrading Emacs. Byte-compiled and natively-compiled artifacts are tied to the Emacs that produced them: a package compiled by an older Emacs can end up calling compatibility helpers that the newer Emacs no longer defines. Backpack records the Emacs build that compiled your packages in `.cache/state/build-version.eld` (the version, the configure-time feature list and the native compilation ABI directory, so two builds of the same version are told apart); when it differs from the running Emacs, `backpack ensure` rebuilds the packages and drops the native compilation cache, so a single `backpack ensure` is enough. `bin/backpack` picks the Emacs the running daemon uses, so the packages are compiled by the same build that loads them.

Every `backpack ensure` (and every `backpack gc`) also deletes native compilation trees this Emacs will never read: leftovers from other Emacs versions and from other builds of the same version, which otherwise pile up under `.cache/eln/` and `eln-cache/`. Use `bin/backpack gc --dry-run` to see what would be removed.

### Native compilation

When your Emacs was built with native compilation (`--with-native-compilation`) *and* `libgccjit` can be loaded, Backpack leaves Emacs' deferred (just-in-time) native compilation on, so a package is compiled the first time it is loaded. When either piece is missing, Backpack turns it off instead of letting Emacs warn once per file.

To compile everything up front — the trade-off Doom describes as paying 20-50 minutes at install time to avoid the compilation storm in your first session — run:

```sh
bin/backpack ensure --aot            # compile what is stale, after installing
bin/backpack ensure --aot -j 4       # with four parallel workers (default: all)
```

`--aot` is per-invocation and incremental: a second run only compiles the files whose unit is missing or older than their source, and it exits with status 1 if it was requested but could not fully succeed (including "this Emacs cannot compile natively"). The junk file list lives in one place, `backpack-native-compile-deny-list`, a list of regexps matched against the file name that Backpack applies to both deferred and ahead-of-time compilation, since Emacs honours its own deny list only for deferred compilation:

```elisp
;; in ~/.backpack.d/init.el, after the gear! declaration
(setq backpack-native-compile-deny-list
      (append backpack-native-compile-deny-list
              '("/my-flaky-package/")))   ; whole package
```

### Native modules in gear callbacks

A gear can declare a `:native-module` callback on a Leaf block that has exactly one `:ensure` package. The callback must be a function symbol defined by the gear and accepts one argument, `context`:

```elisp
(defun my-package-build-native-module (context)
  ;; Package-specific build logic belongs here, in the gear.
  ...)

(leaf my-package
  :ensure (my-package :ref "pinned-commit")
  :native-module my-package-build-native-module)
```

During `backpack ensure`, Backpack invokes that callback as the final Elpaca build step, including for already-built packages. The callback receives a plist with `:package` (package symbol), `:source-dir`, `:build-dir`, `:module-file-suffix`, `:emacs-version`, `:system-type`, `:old-ref` and `:new-ref`. `:old-ref` and `:new-ref` describe Backpack's recorded and requested package refs. The module suffix is nil when the running Emacs lacks dynamic-module support, in which case the build fails before calling the callback.

Callbacks should inspect the package source and use the supplied context to perform package-specific work. They can use `backpack-process-call` to run a program in a directory; it returns `:status`, `:stdout` and `:stderr` in a plist. All package-specific build logic stays in the gear; Backpack does not activate packages during ensure or implement special handling for individual packages. A callback error fails its Elpaca build entry. Callbacks are trusted Elisp and must not explicitly load or activate the package they are building.

Package-specific setup instructions and implementation belong in the corresponding gear. Three gears declare callbacks today: `term/vterm` (vterm's C module, built with `cmake`), `editing/mermaid` (Pele's module, built with `make`) and `checkers/spellchecking` (jinx's module).

The jinx callback is worth knowing about: jinx builds `jinx-mod.c` **lazily**, the first time it needs the module, and only when `locate-library` cannot already find a `jinx-mod.so`. Compiling there means running a C compiler in the middle of a buffer edit, so the gear precompiles it during `ensure` instead. It skips when the module is already built (and the package did not change) and when the system already provides one (a distribution package, Nix's `emacsWithPackages`, a site-lisp tree), because in both cases jinx never compiles anything at runtime. It needs `cc` and `pkg-config` with enchant's development headers.

### Finding out what is available in your Backpack

Press `C-h I` or run `M-x backpack-inventory` to browse all available pouches, gears and flags interactively. The inventory shows what's enabled in your configuration, what's available, and how to configure each feature -- including flags, external tools, required fonts, and pinned package versions.

### Profiling startup time (development)

Run `backpack profile` to launch a real (non-daemon) Emacs, measure every step of its startup, and print a report. Add `--tty` to force a terminal Emacs, `--keep-open` to leave the report open in the GUI, or `--json` to print the same report as machine-readable JSON for LLMs and other tools.

The report covers the phase timeline, core and gear file loads, elpaca package activation (including per-step timings), deferred forms from your init file, startup hooks, GC, the hottest functions from a CPU profile, and the time until the first buffer is actually displayed. Results are also saved under `.cache/etc/startup/` as `.eld` (readable data), `.txt` (human report), `.json` (structured report) and a raw CPU profile.

The profiler is strictly opt-in: `backpack profile` launches a separate Emacs with an internal child signal, so normal startups pay nothing for it and there is no user-facing environment variable to set. It never runs in `--batch` or `--daemon` sessions. See `AGENTS.md` for the full list of measurements and caveats.

## What's in the Backpack?

Backpack is self-documenting. Rather than maintaining a static list of features here, run `M-x backpack-inventory` (or `C-h I`) inside Emacs to see everything that's available. The inventory browser lets you navigate pouches, drill into gears, and inspect flags, external tool requirements, fonts, example `gear!` snippets, and pinned package refs -- all extracted automatically from the source code.

## Tips

### Email contexts with mu4e

If you enable the `:email mu4e` gear, you can use `backpack/mu4e-easy-context` to easily create your email account contexts in your configuration:

```elisp
(with-eval-after-load 'mu4e
  (setq mu4e-contexts `(,(backpack/mu4e-easy-context
                          :c-name "example"
                          :maildir "example-dir"
                          :mail "user@example.com"
                          :sig "Example signature"))))
```
