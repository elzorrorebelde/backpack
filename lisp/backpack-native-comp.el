;;; backpack-native-comp.el --- Native compilation support for Backpack -*- lexical-binding: t; -*-

;; Copyright (C) 2025 Jorge Javier Araya Navarro and Backpack contributors

;; Author: Jorge Javier Araya Navarro <jorge@esavara.cr>
;; URL: https://github.com/shackra/backpack

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Backpack's native compilation policy lives here:
;;
;; - `backpack-native-compile-usable-p' answers "can this Emacs compile
;;   natively, right now?".  Emacs only distinguishes *available* (built with
;;   `--with-native-compilation') from *usable* (`libgccjit' can be loaded,
;;   which is the check `comp-ensure-native-compiler' performs), while a
;;   usable Emacs also needs a known ABI directory and a writable output
;;   directory; without the latter every compilation is skipped with a
;;   warning.
;; - `backpack-native-compile-deny-list' is the single exclusion list.  It
;;   extends `native-comp-jit-compilation-deny-list' (deferred compilation)
;;   and also filters `backpack ensure --aot', because Emacs honours its own
;;   deny list only when the compilation is deferred (`LOAD' is `late').
;; - `backpack-native-compile-aot' is the ahead-of-time pass behind
;;   `backpack ensure --aot'.
;;
;; The async machinery moved between Emacs 29 and 30: 29 keeps it in
;; `comp.el' with `comp-async-runnings' and `comp-run-async-workers', 30+
;; moves it to `comp-run.el' with `comp--async-runnings' and
;; `comp--run-async-workers'.  The shims below are the only places that care.

;;; Code:

(require 'subr-x)

(declare-function backpack--clear-native-compile-cache "backpack-sync" (&optional include-current))

(defvar backpack-cache-dir
  "Location of Backpack's runtime cache.")

;; Declared value-less on purpose: `backpack-sync' defines it (and this module
;; is loaded first), so binding it here would win the `defvar' race and leave
;; the AOT pass looking at nil.
(defvar elpaca-builds-directory)

(defvar comp-async-compilations)
(defvar comp-files-queue)
(defvar comp-native-version-dir)
(defvar native-comp-async-all-done-hook)
(defvar native-comp-async-jobs-number)
(defvar native-comp-async-on-battery-power)
(defvar native-comp-async-report-warnings-errors)
(defvar native-comp-eln-load-path)
(defvar native-comp-jit-compilation)
(defvar native-comp-jit-compilation-deny-list)

;;; Availability and usability

(defun backpack--eln-abi-dir ()
  "Return the native compilation ABI directory of this Emacs, or nil.
Emacs only looks for `.eln' units under `comp-native-version-dir' inside each
entry of `native-comp-eln-load-path', so a unit outside that directory is
never even considered.  The name cannot be derived from `emacs-version' plus
`system-configuration-features': three builds of Emacs 31.1 share that feature
string and still hash to three different ABI directories (31.1-0c082fbc,
31.1-5112e9f7 and 31.1-61dc0820).  Emacs dumps the value, so reading it needs
no `require'."
  (let ((abi (and (boundp 'native-comp-eln-load-path)
                  (bound-and-true-p comp-native-version-dir))))
    (and (stringp abi)
         (not (string-empty-p abi))
         abi)))

(defun backpack-native-compile-available-p ()
  "Return non-nil when this Emacs was built with native compilation.
Availability says nothing about usability; see
`backpack-native-compile-usable-p'."
  (and (featurep 'native-compile) t))

(defun backpack--native-comp-compiler-available-p ()
  "Return non-nil when the native compiler can be loaded right now.
This is `libgccjit' being loadable, which is exactly what
`comp-ensure-native-compiler' tests before every compilation."
  (and (fboundp 'native-comp-available-p)
       (native-comp-available-p)
       t))

(defun backpack--native-comp-writable-eln-dir ()
  "Return an output directory native compilation can write to, or nil.
Mirrors `comp-eln-load-path-eff' (each entry with the ABI directory appended)
without requiring `comp'.  Emacs creates the ABI subdirectory itself, so a
missing directory under a writable parent counts, which is what
`file-writable-p' already reports."
  (let ((abi (backpack--eln-abi-dir)))
    (when abi
      (seq-find (lambda (entry)
                  (and (stringp entry)
                       (file-writable-p (expand-file-name abi entry))))
                (bound-and-true-p native-comp-eln-load-path)))))

(defun backpack--native-comp-unusable-reason ()
  "Return why native compilation cannot be used here, or nil when it can.
The checks mirror Emacs' own entry-point guard
\(`comp-ensure-native-compiler') plus the two conditions that only show up as
per-file warnings once compilation has already been queued."
  (cond
   ((not (backpack-native-compile-available-p))
    "this Emacs was built without native compilation (--with-native-compilation)")
   ((not (backpack--native-comp-compiler-available-p))
    "libgccjit could not be loaded")
   ((null (backpack--eln-abi-dir))
    "the native compilation ABI directory is unknown")
   ((null (backpack--native-comp-writable-eln-dir))
    "no writable directory in `native-comp-eln-load-path'")))

(defun backpack-native-compile-usable-p ()
  "Return non-nil when native compilation is available and usable here."
  (null (backpack--native-comp-unusable-reason)))

;;; Exclusion list

(defcustom backpack-native-compile-deny-list
  '("/seq-tests\\.el\\'"
    "/emacs-jupyter.*\\.el\\'"
    "/evil-collection-vterm\\.el\\'"
    "/vterm\\.el\\'"
    "/with-editor\\.el\\'")
  "Files that are never natively compiled, matched by absolute file name.
Each entry is a regexp, exactly like Emacs'
`native-comp-jit-compilation-deny-list', which this list extends: entries are
appended to that variable for deferred compilation and are also applied to
`backpack ensure --aot', since Emacs honours the built-in deny list only when
a compilation is deferred.  To exclude every file of a package, match its
directory instead, e.g. \"/vterm/\".

This is the project's only `defcustom': native compilation is the one feature
whose broken files are an upstream property rather than a user preference."
  :type '(repeat regexp)
  :group 'backpack)

(defun backpack-native-compile-denied-p (file)
  "Return non-nil when FILE is excluded by `backpack-native-compile-deny-list'."
  (seq-some (lambda (regexp) (string-match-p regexp file))
            backpack-native-compile-deny-list))

(defun backpack-native-compile-install-deny-list ()
  "Append `backpack-native-compile-deny-list' to Emacs' deferred deny list.
Idempotent, and a no-op until the async runtime has been loaded, because the
variable does not exist before `comp' (29) or `comp-run' (30+) is loaded."
  (when (boundp 'native-comp-jit-compilation-deny-list)
    (dolist (regexp backpack-native-compile-deny-list)
      (add-to-list 'native-comp-jit-compilation-deny-list regexp))))

;;; Version shims

(defun backpack--comp-async-runnings ()
  "Return the number of async native compilation workers still running."
  (cond ((fboundp 'comp--async-runnings) (comp--async-runnings)) ; 30+
        ((fboundp 'comp-async-runnings) (comp-async-runnings))   ; 29
        (t 0)))

(defun backpack--native-comp-worker-symbols ()
  "Return the worker spawner symbols this Emacs version may define."
  '(comp-run-async-workers comp--run-async-workers))

(defun backpack--native-comp-workers-dont-litter-tmpdir (fn &rest args)
  "Run FN with ARGS, compiling with temp files inside Backpack's cache.
`native-compile-async' writes one temporary file per compilation unit into
`temporary-file-directory', which a full AOT run can exhaust on tmpfs."
  (let ((temporary-file-directory (expand-file-name "comp/" backpack-cache-dir)))
    (make-directory temporary-file-directory t)
    (apply fn args)))

(defun backpack-native-compile-install-worker-advice ()
  "Redirect native compilation temp files for the running Emacs version.
Emacs 29 spawns workers with `comp-run-async-workers'; 30+ renamed it to
`comp--run-async-workers', so advising only the old name has no effect there.
Idempotent; safe to call before either is defined."
  (dolist (symbol (backpack--native-comp-worker-symbols))
    (when (and (fboundp symbol)
               (not (advice-member-p
                     #'backpack--native-comp-workers-dont-litter-tmpdir symbol)))
      (advice-add symbol :around
                  #'backpack--native-comp-workers-dont-litter-tmpdir))))

;;; Deferred (JIT) compilation

(defun backpack-native-compile-configure-jit ()
  "Enable or disable deferred native compilation according to usability.
Emacs queues a compilation for every `.elc' loaded without a matching `.eln';
when `libgccjit' cannot be loaded that only produces a warning per file, so
the switch is turned off instead.  Runs before the user's init file, which can
still override it."
  (when (boundp 'native-comp-jit-compilation)
    (setq native-comp-jit-compilation (backpack-native-compile-usable-p)))
  (backpack-native-compile-install-deny-list)
  (backpack-native-compile-install-worker-advice))

;;; Ahead-of-time compilation

(defvar backpack-native-compile-verbose nil
  "When non-nil, print one line per file queued for native compilation.
`bin/backpack ensure --aot --verbose' sets this.")

(defvar backpack--native-comp-env-file nil
  "File recording the environment the `.eln' units were compiled in.
Set by `backpack.el' next to the other state files, once the directory
variables exist.")

(defconst backpack--native-comp-skip-file-regexp
  "\\(?:/\\(?:tests?\\|obsolete\\|examples?\\)/\\|[-_]tests?\\.el\\'\\)"
  "Files excluded from ahead-of-time native compilation.
Upstream test suites, obsolete copies and examples are the bulk of the noise
and none of the startup cost.")

(defun backpack--native-comp-package-dirs (&optional skip-packages)
  "Return the build directories of installed packages, minus SKIP-PACKAGES.
SKIP-PACKAGES is a list of package names (symbols or strings) to leave out,
typically the recipes that failed during this run."
  (let ((root (and (boundp 'elpaca-builds-directory) elpaca-builds-directory)))
    (when (and root (file-directory-p root))
      (let ((skip (mapcar (lambda (package)
                            (if (symbolp package)
                                (symbol-name package)
                              package))
                          skip-packages)))
        (seq-remove (lambda (dir)
                      (member (file-name-nondirectory (directory-file-name dir))
                              skip))
                    (seq-filter #'file-directory-p
                                (directory-files root t "\\`[^.]")))))))

(defun backpack--native-comp-source-files (directory)
  "Return the `.el' files under DIRECTORY, without following directory links.
Elpaca does not copy sources into the build directory: it symlinks every file
from `sources/' and writes only the `.elc' next to them, so symlinked *files*
are the normal layout and must be compiled through the build path (the runtime
looks up a unit by the path it loads).  Symlinked *directories* are skipped, so
a package pointing at another package's tree cannot duplicate its work."
  (let (files)
    (dolist (entry (directory-files directory t "\\`[^.]"))
      (cond
       ((and (file-symlink-p entry) (file-directory-p entry))
        nil)
       ((file-directory-p entry)
        (setq files (nconc (backpack--native-comp-source-files entry) files)))
       ((and (string-match-p "\\.el\\'" entry)
             (file-exists-p entry))
        (push entry files))))
    (nreverse files)))

(defun backpack--native-comp-candidates (directories)
  "Return the files under DIRECTORIES that belong in an AOT run.
A file counts when it is a plain `.el', lives outside the directories matched
by `backpack--native-comp-skip-file-regexp', is not excluded by
`backpack-native-compile-deny-list', and has a byte-compiled `.elc' next to
it -- the package build actually processed it, so it is part of what gets
loaded (this is the same heuristic Doom uses for site files)."
  (let (files)
    (dolist (directory directories)
      (dolist (file (backpack--native-comp-source-files directory))
        (when (and (not (backpack-native-compile-denied-p file))
                   (not (string-match-p backpack--native-comp-skip-file-regexp file))
                   (file-exists-p (concat file "c")))
          (push file files))))
    (nreverse files)))

(defun backpack--native-comp-eln-file (file)
  "Return the `.eln' unit that FILE would be compiled to, or nil."
  (when (fboundp 'comp-el-to-eln-filename)
    (with-demoted-errors "Backpack: %S"
      (comp-el-to-eln-filename file))))

(defun backpack--native-comp-needs-unit-p (file)
  "Return non-nil when FILE has no up-to-date native compilation unit.
The existing unit is deleted when it is stale, because Emacs only compares
the `.el' with the unit (`comp--run-async-workers') and the unit name does not
change when the `.elc' is rebuilt -- without this, a recompiled package keeps
loading the previous unit forever."
  (let* ((eln (backpack--native-comp-eln-file file))
         (elc (concat file "c")))
    (cond
     ((null eln) nil)
     ((not (file-exists-p eln)) t)
     ((file-newer-than-file-p file eln)
      (ignore-errors (delete-file eln))
      t)
     ((and (file-exists-p elc)
           (file-newer-than-file-p elc eln))
      (ignore-errors (delete-file eln))
      t))))

(defun backpack--native-comp-missing-unit-p (file)
  "Return non-nil when FILE has no native compilation unit after a run."
  (let ((eln (backpack--native-comp-eln-file file)))
    (or (null eln)
        (not (file-exists-p eln)))))

(defun backpack--native-comp-jobs (jobs)
  "Return how many async compilation jobs to use.
JOBS, when a positive number, is what the user asked for; otherwise one job
per processor, which is Doom's default for its own `--aot'."
  (if (and (numberp jobs) (> jobs 0))
      (max 1 (truncate jobs))
    (max 1 (num-processors))))

(defmacro backpack--native-comp-forced (&rest body)
  "Evaluate BODY with battery-powered deferral disabled around it.
`native-comp-async-on-battery-power' only exists since Emacs 31: when it is
nil, `comp--run-async-workers' starts no worker at all on battery, which would
silently make `--aot' a no-op.  An explicit request wins over the heuristic."
  (declare (indent 0) (debug t))
  `(if (boundp 'native-comp-async-on-battery-power)
       (let ((native-comp-async-on-battery-power t))
         ,@body)
     (progn ,@body)))

(defun backpack--native-comp-kill-finished-workers ()
  "Drop queue entries whose worker process is already gone.
A worker that died without draining its entry would otherwise keep the wait
loop spinning forever (Doom does the same thing with a 3s stall timer)."
  (let ((table (bound-and-true-p comp-async-compilations)))
    (when (hash-table-p table)
      (let (dead)
        (maphash (lambda (file process)
                   (unless (process-live-p process)
                     (push (cons file process) dead)))
                 table)
        (dolist (entry dead)
          (message "Backpack: native compilation of %s stalled, dropping it"
                   (car entry))
          (ignore-errors (kill-process (cdr entry)))
          (remhash (car entry) table))))))

(defun backpack--native-comp-wait (finished total)
  "Wait until async native compilation ends, or FINISHED becomes non-nil.
FINISHED is a function returning non-nil once
`native-comp-async-all-done-hook' has run.  TOTAL is the number of queued
files, used for the progress line."
  (let ((last-pending nil)
        (stall 0.0))
    (while (and (not (funcall finished))
                (> (+ (length (bound-and-true-p comp-files-queue))
                      (backpack--comp-async-runnings))
                   0))
      (let ((pending (+ (length (bound-and-true-p comp-files-queue))
                        (backpack--comp-async-runnings))))
        (if (equal pending last-pending)
            (progn
              (setq stall (+ stall 0.1))
              (when (> stall 3.0)
                (backpack--native-comp-kill-finished-workers)
                (setq stall 0.0)))
          (setq last-pending pending
                stall 0.0)
          (message "Natively compiling... %d/%d" (- total pending) total)))
      (sit-for 0.1))))

(defun backpack--native-comp-log-buffer ()
  "Return the buffer holding the native compiler's worker output, or nil.
The name is a variable since Emacs 30 and a literal before that."
  (get-buffer (or (bound-and-true-p comp-async-buffer-name)
                  "*Native-compile-Log*")))

(defun backpack--native-comp-flush-log ()
  "Copy the compiler's worker output into `*Messages*' when verbose.
Worker output lives in the compiler's own buffer, which disappears with the
process, so `--verbose' copies it over: that is what makes the ensure log
self-contained (a failed unit usually explains itself there, not in a warning).
Without `--verbose' the console stays terse; the buffer is dropped with the
process, which is why failures are reported by name instead."
  (when backpack-native-compile-verbose
    (when-let ((buffer (backpack--native-comp-log-buffer)))
      (with-current-buffer buffer
        (let ((text (string-trim
                     (buffer-substring-no-properties (point-min) (point-max)))))
          (unless (string-empty-p text)
            (message "%s" text)))))))

(defconst backpack--native-comp-report-limit 10
  "How many failed files the summary prints; the rest stay in the log.")

(defun backpack--native-comp-report (result)
  "Print a summary of the AOT RESULT plist."
  (message "")
  (message "Backpack: natively compiled %d file(s) in %.1fs (%d up to date, %d failed)"
           (plist-get result :compiled)
           (plist-get result :seconds)
           (plist-get result :up-to-date)
           (length (plist-get result :failed)))
  (when-let ((failed (plist-get result :failed)))
    (message "Backpack: files without a native compilation unit:")
    (dolist (file (seq-take failed backpack--native-comp-report-limit))
      (message "  - %s" file))
    (when (> (length failed) backpack--native-comp-report-limit)
      (message "  ... and %d more (see the ensure log)"
               (- (length failed) backpack--native-comp-report-limit)))
    (unless backpack-native-compile-verbose
      (message "Backpack: re-run with --verbose to see the compiler output"))))

(defun backpack--native-comp-env-fingerprint (directories)
  "Return the fingerprint for compiling with DIRECTORIES on `load-path'.
The set of directories is what decides which definition of a macro gets
inlined, and is therefore what a unit is keyed to beyond its own timestamp."
  (list :emacs-version emacs-version
        :eln-dir (backpack--eln-abi-dir)
        :directories (sort (delete-dups (mapcar #'directory-file-name directories))
                           #'string<)))

(defun backpack--native-comp-env-read ()
  "Return the fingerprint recorded in `backpack--native-comp-env-file', or nil.
A missing or unreadable file counts as a change, so the first pass on a machine
compiles from scratch rather than trusting units of unknown provenance."
  (when (and backpack--native-comp-env-file
             (file-exists-p backpack--native-comp-env-file))
    (condition-case nil
        (with-temp-buffer
          (insert-file-contents backpack--native-comp-env-file)
          (let ((state (read (current-buffer))))
            (when (and (proper-list-p state)
                       (plist-get state :emacs-version))
              state)))
      (error nil))))

(defun backpack--native-comp-env-write (fingerprint)
  "Record FINGERPRINT as the environment the units were compiled in."
  (unless backpack--native-comp-env-file
    (error "Backpack native compilation environment file is not configured"))
  (make-directory (file-name-directory backpack--native-comp-env-file) t)
  (with-temp-file backpack--native-comp-env-file
    (insert ";; -*- lisp-data -*-\n")
    (insert ";; Environment the native compilation units were built in.\n")
    (insert ";; Auto-generated -- do not edit.\n")
    (prin1 fingerprint (current-buffer))
    (insert "\n")))

(defun backpack--native-comp-env-invalidate (fingerprint)
  "Drop the current ABI units when FINGERPRINT differs from the recorded one.
A unit compiled while a different definition of a dependency was loaded inlines
that definition, and `backpack--native-comp-needs-unit-p' cannot see it (the
unit is newer than its source and keeps its name).  Returns non-nil when units
were dropped and FINGERPRINT was written."
  (unless (equal (backpack--native-comp-env-read) fingerprint)
    (backpack--clear-native-compile-cache t)
    (backpack--native-comp-env-write fingerprint)
    t))

(defun backpack-native-compile-aot (&optional jobs skip-packages)
  "Natively compile the installed packages ahead of time.
Only files whose unit is missing or older than their sources are queued, so
repeated runs are cheap.  JOBS overrides the number of parallel workers
\(default: one per processor).  SKIP-PACKAGES lists package names to leave
out, typically the recipes that failed earlier in this run.

Returns nil when native compilation is not usable here (the reason is
printed, and `ensure' turns it into a failure), otherwise a plist with
`:queued', `:compiled', `:up-to-date', `:failed' (a list of files) and
`:seconds'."
  (if-let ((reason (backpack--native-comp-unusable-reason)))
      (progn
        (message "Backpack: cannot natively compile: %s" reason)
        nil)
    (require 'comp nil t)
    (require 'comp-run nil t)
    (backpack-native-compile-install-deny-list)
    (backpack-native-compile-install-worker-advice)
    (let* ((start (float-time))
           (directories (backpack--native-comp-package-dirs skip-packages))
           (candidates (backpack--native-comp-candidates directories))
           ;; Units inline the macro definitions that were loaded when they were
           ;; compiled, so a change in which directories the workers see makes
           ;; every existing unit suspect.  Check (and drop) before deciding
           ;; what is stale, otherwise a dropped unit would be skipped.
           (dropped
            (backpack--native-comp-env-invalidate
             (backpack--native-comp-env-fingerprint
              (append (mapcar #'file-name-directory candidates) directories))))
           (stale (seq-filter #'backpack--native-comp-needs-unit-p candidates))
           (up-to-date (- (length candidates) (length stale)))
           (finished nil)
           (total (length stale)))
      (when dropped
        (message "Backpack: native compilation environment changed, rebuilding every unit"))
      (message "Backpack: %d file(s) to natively compile, %d already up to date"
               total up-to-date)
      (when stale
        ;; Native compilation runs in a child Emacs that inherits
        ;; `load-path' from here, and sync mode never activates the packages,
        ;; so a file requiring a sibling of its own package (`magit-git', for
        ;; instance) would fail with "Cannot open load file" and produce no
        ;; unit at all.  Give every compiled file's directory, and every
        ;; package root, to the workers.
        (dolist (dir (delete-dups (append (mapcar #'file-name-directory stale)
                                          directories)))
          (add-to-list 'load-path dir))
        (when backpack-native-compile-verbose
          (dolist (file stale)
            (message "Backpack: compiling %s" file)))
        (let ((done-fn (lambda () (setq finished t))))
          (add-hook 'native-comp-async-all-done-hook done-fn)
          (unwind-protect
              (backpack--native-comp-forced
                (let ((native-comp-async-report-warnings-errors
                       backpack-native-compile-verbose)
                      (native-comp-async-jobs-number (backpack--native-comp-jobs jobs)))
                  (native-compile-async stale)
                  (backpack--native-comp-wait (lambda () finished) total)))
            (remove-hook 'native-comp-async-all-done-hook done-fn)))
        (backpack--native-comp-flush-log))
      (let* ((failed (seq-filter #'backpack--native-comp-missing-unit-p stale))
             (result (list :queued total
                           :compiled (- total (length failed))
                           :up-to-date up-to-date
                           :failed failed
                           :seconds (- (float-time) start))))
        (backpack--native-comp-report result)
        result))))

(provide 'backpack-native-comp)
;;; backpack-native-comp.el ends here
