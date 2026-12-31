;;; -*- lexical-binding: t; -*-

(defconst backpack-gear--jinx-module-basename "jinx-mod"
  "Base name of jinx's dynamic module.
Jinx compiles `<basename>.c' itself on first use, so this module mirrors that
name and its default compile flags.")

(defconst backpack-gear--jinx-compile-flags '("-I." "-O2" "-Wall" "-Wextra" "-fPIC" "-shared")
  "Flags jinx passes to the C compiler, mirrored here.
Kept as a constant instead of reading `jinx--compile-flags' because the package
is not loaded (and must not be loaded) during `backpack ensure'.")

(defun backpack-gear--jinx-module-name (context)
  "Return the file name of jinx's dynamic module for CONTEXT."
  (concat backpack-gear--jinx-module-basename
          (plist-get context :module-file-suffix)))

(defun backpack-gear--jinx-module-available-p (module-name destination)
  "Return non-nil when MODULE-NAME resolves to a module other than DESTINATION.
Jinx only compiles its module when `locate-library' finds none, so a module
already provided by the system (a distribution package, Nix's
`emacsWithPackages', a site-lisp tree) already keeps the feature working in
normal runs and there is nothing for `backpack ensure' to build."
  (let ((found (locate-library module-name t)))
    (and found
         (not (equal (file-truename found)
                     (file-truename destination))))))

(defun backpack-gear--jinx-pkg-config-flags (source-dir)
  "Return the enchant-2 compiler and linker flags, resolved in SOURCE-DIR.
Signals an error when `pkg-config' cannot answer, because linking against
enchant without them is not possible."
  (unless (executable-find "pkg-config")
    (error "Jinx: `pkg-config' is required to link its module against enchant-2"))
  (let ((result (backpack-process-call source-dir "pkg-config" "--cflags" "--libs" "enchant-2")))
    (unless (eql (plist-get result :status) 0)
      (error "Jinx: `pkg-config --cflags --libs enchant-2' failed; install enchant's development headers\nstdout:\n%s\nstderr:\n%s"
             (plist-get result :stdout)
             (plist-get result :stderr)))
    (split-string-and-unquote (string-trim (plist-get result :stdout)))))

(defun backpack-gear--jinx-notice (format-string &rest args)
  "Report FORMAT-STRING ARGS only in a verbose `backpack ensure' run.
Skipping a module that is already there is not an action worth a console line:
`bin/backpack ensure' is terse and only says what it changed (same rule as
vterm's and pele's builders).  `--verbose' restores the detail."
  (when (bound-and-true-p backpack-ensure-verbose)
    (apply #'message format-string args)))

(defun backpack-gear--compile-jinx-native-module (context)
  "Build jinx's dynamic module from CONTEXT during `backpack ensure'.
Compiling here is what keeps the first interactive session from spawning a C
compiler: jinx compiles `jinx-mod.c' lazily whenever `locate-library' cannot
find a module, and that build runs in the middle of a buffer edit.
CONTEXT is Backpack's `:native-module' plist."
  (let* ((source-dir (plist-get context :source-dir))
         (build-dir (plist-get context :build-dir))
         (module-name (backpack-gear--jinx-module-name context))
         (destination (expand-file-name module-name build-dir))
         (source-file (expand-file-name (concat backpack-gear--jinx-module-basename ".c")
                                        source-dir))
         (old-ref (plist-get context :old-ref))
         (new-ref (plist-get context :new-ref))
         (ref-changed (not (equal old-ref new-ref))))
    (cond
     ((and (not ref-changed) (file-exists-p destination))
      (backpack-gear--jinx-notice "Backpack: jinx module is already built at %s"
                                  destination))
     ((and (not ref-changed)
           (backpack-gear--jinx-module-available-p module-name destination))
      (backpack-gear--jinx-notice "Backpack: jinx module provided by the system at %s"
                                  (locate-library module-name t)))
     ((not (file-exists-p source-file))
      (error "Jinx: %s not found; the package checkout looks incomplete"
             source-file))
     (t
      (unless (file-directory-p build-dir)
        (make-directory build-dir t))
      (let* ((cc (or (getenv "CC")
                     (seq-find #'executable-find '("cc" "gcc" "clang"))
                     (error "Jinx: no C compiler found; install `cc' so `backpack ensure' can build its module")))
             (args (append backpack-gear--jinx-compile-flags
                           (list "-o" module-name
                                 (concat backpack-gear--jinx-module-basename ".c"))
                           ;; `pkg-config' also supplies the `-L' dirs, which the
                           ;; Nix compiler wrapper turns into a RUNPATH, so the
                           ;; module loads without `LD_LIBRARY_PATH'.
                           (backpack-gear--jinx-pkg-config-flags source-dir)))
             (result (apply #'backpack-process-call source-dir cc args)))
        (unless (eql (plist-get result :status) 0)
          (error "Building jinx's native module failed (status %s)\nstdout:\n%s\nstderr:\n%s"
                 (plist-get result :status)
                 (plist-get result :stdout)
                 (plist-get result :stderr)))
        (copy-file (expand-file-name module-name source-dir) destination t)
        (message "Built jinx native module at %s" destination))))))

(leaf jinx
  :doc "a fast just-in-time spell-checker"
  :ensure (jinx :ref "bccb08062a3372629015bcd2c197490b7d005f37")
  :native-module backpack-gear--compile-jinx-native-module
  :doctor ("cc" . ("C compiler used to build jinx's dynamic module" required))
  :doctor ("pkg-config" . ("used to link jinx's module against enchant-2" required))
  :when (gearp! :checkers spellchecking)
  :hook ((text-mode-hook prog-mode-hook) . jinx-mode)
  :bind ("C-c ." . jinx-correct)
  :custom
  (jinx-camel-modes . '(prog-mode))
  (jinx-delay . 0.01)
  :config
  ;; Bindings to enter `jinx-repeat-map' without relying on the overlay map.
  (keymap-set jinx-mode-map "M-n" #'jinx-next)
  (keymap-set jinx-mode-map "M-p" #'jinx-previous))
