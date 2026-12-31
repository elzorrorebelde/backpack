;;; backpack-native-comp.el --- Tests for Backpack native compilation  -*- lexical-binding: t; -*-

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

;; These tests never compile anything for real: `native-compile-async' is
;; stubbed and the `.eln' paths are mapped into a temporary directory, so the
;; suite stays fast and independent of the host's toolchain.

;;; Code:

(require 'ert)

(require 'cl-lib)

(add-to-list 'load-path (expand-file-name "lisp" backpack-emacs-dir))

(require 'comp nil t)

(require 'comp-run nil t)

(require 'backpack-native-comp)

;;; Fixtures

(defun backpack-native-comp-test--write (path content)
  "Write CONTENT to PATH, creating its parent directories."
  (make-directory (file-name-directory path) t)
  (with-temp-file path
    (insert content)))

(defun backpack-native-comp-test--package-tree ()
  "Return a temporary directory shaped like a package build tree.
It holds a compilable file, one without byte-code, a test file, a file under
`test/', an obsolete file, and a file denied by
`backpack-native-compile-deny-list'."
  (let ((root (make-temp-file "backpack-nc-builds-" t)))
    (dolist (file '("pkg/fake.el"
                    "pkg/no-elc.el"
                    "pkg/fake-tests.el"
                    "pkg/test/helper.el"
                    "pkg/obsolete/old.el"
                    "pkg/vterm.el"))
      (let ((path (expand-file-name file root)))
        (backpack-native-comp-test--write
         path
         ";;; fake.el --- test fixture -*- lexical-binding: t; -*-\n(provide 'fake)\n")
        (unless (equal file "pkg/no-elc.el")
          (backpack-native-comp-test--write (concat path "c") ""))))
    root))

;;; Availability and usability

(ert-deftest backpack-native-comp-unusable-reason-names-the-blocker ()
  "Each layer that makes native compilation unusable is reported."
  (cl-flet ((reason ()
              (let ((comp-native-version-dir
                     (and (boundp 'comp-native-version-dir) comp-native-version-dir)))
                (backpack--native-comp-unusable-reason))))
    (cl-letf (((symbol-function 'backpack-native-compile-available-p)
               (lambda () nil)))
      (should (string-match-p "built without native compilation" (reason))))
    (cl-letf (((symbol-function 'backpack-native-compile-available-p)
               (lambda () t))
              ((symbol-function 'backpack--native-comp-compiler-available-p)
               (lambda () nil)))
      (should (string-match-p "libgccjit" (reason))))
    (skip-unless (boundp 'comp-native-version-dir))
    (let ((comp-native-version-dir nil))
      (cl-letf (((symbol-function 'backpack-native-compile-available-p)
                 (lambda () t))
                ((symbol-function 'backpack--native-comp-compiler-available-p)
                 (lambda () t)))
        (should (string-match-p "ABI" (reason)))))
    (cl-letf (((symbol-function 'backpack-native-compile-available-p)
               (lambda () t))
              ((symbol-function 'backpack--native-comp-compiler-available-p)
               (lambda () t)))
      (let ((native-comp-eln-load-path (list "/proc/backpack-not-here/")))
        (should (string-match-p "writable" (reason)))))))

(ert-deftest backpack-native-comp-usable-p-tracks-the-reason ()
  "`backpack-native-compile-usable-p' is the negation of the reason."
  (cl-letf (((symbol-function 'backpack--native-comp-unusable-reason)
             (lambda () "nope")))
    (should-not (backpack-native-compile-usable-p)))
  (cl-letf (((symbol-function 'backpack--native-comp-unusable-reason)
             (lambda () nil)))
    (should (backpack-native-compile-usable-p))))

;;; Exclusion list

(ert-deftest backpack-native-comp-deny-list-matches-file-names ()
  "Entries are regexps matched against the absolute file name."
  (let ((backpack-native-compile-deny-list '("/vterm\\.el\\'" "/evil-pkg/")))
    (should (backpack-native-compile-denied-p "/b/vterm/vterm.el"))
    (should (backpack-native-compile-denied-p "/b/evil-pkg/any.el"))
    (should-not (backpack-native-compile-denied-p "/b/vertico/vertico.el"))))

(ert-deftest backpack-native-comp-deny-list-extends-emacs-jit-list ()
  "The one list feeds `native-comp-jit-compilation-deny-list', idempotently."
  (skip-unless (boundp 'native-comp-jit-compilation-deny-list))
  (let ((native-comp-jit-compilation-deny-list nil))
    (backpack-native-compile-install-deny-list)
    (should (= (length backpack-native-compile-deny-list)
               (length native-comp-jit-compilation-deny-list)))
    (backpack-native-compile-install-deny-list)
    (should (= (length backpack-native-compile-deny-list)
               (length native-comp-jit-compilation-deny-list)))))

;;; Deferred (JIT) compilation

(ert-deftest backpack-native-comp-configure-jit-follows-usability ()
  "The deferred switch is cleared when the feature is not usable."
  (skip-unless (boundp 'native-comp-jit-compilation))
  (let ((native-comp-jit-compilation t))
    (cl-letf (((symbol-function 'backpack-native-compile-usable-p)
               (lambda () nil)))
      (backpack-native-compile-configure-jit)
      (should-not native-comp-jit-compilation))
    (cl-letf (((symbol-function 'backpack-native-compile-usable-p)
               (lambda () t)))
      (backpack-native-compile-configure-jit)
      (should native-comp-jit-compilation))))

(ert-deftest backpack-native-comp-worker-advice-redirects-temp-files ()
  "The temp directory is redirected for whichever spawner this Emacs has."
  (let* ((cache (make-temp-file "backpack-nc-cache-" t))
         (backpack-cache-dir cache)
         (captured nil))
    (unwind-protect
        (cl-letf (((symbol-function 'backpack--native-comp-worker-symbols)
                   (lambda () '(backpack-test-worker))))
          (fset 'backpack-test-worker
                (lambda () (setq captured temporary-file-directory)))
          (backpack-native-compile-install-worker-advice)
          ;; Idempotent.
          (backpack-native-compile-install-worker-advice)
          (should (advice-member-p
                   #'backpack--native-comp-workers-dont-litter-tmpdir
                   'backpack-test-worker))
          (funcall 'backpack-test-worker)
          (should (equal captured (expand-file-name "comp/" cache)))
          (advice-remove 'backpack-test-worker
                         #'backpack--native-comp-workers-dont-litter-tmpdir))
      (fmakunbound 'backpack-test-worker)
      (delete-directory cache t))))

(ert-deftest backpack-native-comp-worker-symbols-cover-both-names ()
  "Both the Emacs 29 and the Emacs 30+ spawner names are shimmed."
  (should (memq 'comp-run-async-workers (backpack--native-comp-worker-symbols)))
  (should (memq 'comp--run-async-workers (backpack--native-comp-worker-symbols))))

(ert-deftest backpack-native-comp-async-runnings-picks-the-version-symbol ()
  "The running counter is read from whichever name this Emacs defines."
  (cl-letf (((symbol-function 'fboundp)
             (lambda (symbol) (eq symbol 'comp-async-runnings)))
            ((symbol-function 'comp-async-runnings) (lambda () 7)))
    (should (= 7 (backpack--comp-async-runnings))))
  (cl-letf (((symbol-function 'fboundp)
             (lambda (symbol) (eq symbol 'comp--async-runnings)))
            ((symbol-function 'comp--async-runnings) (lambda () 3)))
    (should (= 3 (backpack--comp-async-runnings))))
  (cl-letf (((symbol-function 'fboundp) (lambda (_symbol) nil)))
    (should (= 0 (backpack--comp-async-runnings)))))

;;; Ahead-of-time candidates

(ert-deftest backpack-native-comp-candidates-filter-the-package-tree ()
  "Only byte-compiled, non-denied, non-test files are candidates."
  (let ((root (backpack-native-comp-test--package-tree)))
    (unwind-protect
        (let ((candidates (backpack--native-comp-candidates
                           (list (expand-file-name "pkg" root)))))
          (should (equal (mapcar #'file-name-nondirectory candidates)
                         '("fake.el"))))
      (delete-directory root t))))

(ert-deftest backpack-native-comp-candidates-follow-symlinked-sources ()
  "Elpaca symlinks sources into the build dir; those files are candidates.
A symlinked *directory* is not descended, so a package cannot pull another
tree in by accident."
  (let* ((root (make-temp-file "backpack-nc-symlink-" t))
         (sources (expand-file-name "sources/pkg/" root))
         (builds (expand-file-name "builds/pkg/" root))
         (real (expand-file-name "real.el" sources))
         (linked (expand-file-name "linked.el" builds)))
    (unwind-protect
        (progn
          (backpack-native-comp-test--write real "(provide 'real)\n")
          (make-directory builds t)
          (make-symbolic-link real linked)
          (backpack-native-comp-test--write (concat linked "c") "")
          (make-symbolic-link sources (expand-file-name "loop" builds))
          (should (equal (backpack--native-comp-candidates (list builds))
                         (list linked))))
      (delete-directory root t))))

(ert-deftest backpack-native-comp-package-dirs-skip-failed-packages ()
  "Packages that failed during this run are left out of the AOT pass."
  (let ((root (backpack-native-comp-test--package-tree)))
    (unwind-protect
        (let ((elpaca-builds-directory root))
          (should (equal (mapcar (lambda (dir)
                                   (file-name-nondirectory (directory-file-name dir)))
                                 (backpack--native-comp-package-dirs))
                         '("pkg")))
          (should-not (backpack--native-comp-package-dirs '(pkg)))
          (should-not (backpack--native-comp-package-dirs '("pkg"))))
      (delete-directory root t))))

(ert-deftest backpack-native-comp-needs-unit-drops-stale-units ()
  "Missing, source-newer and bytecode-newer units are all rebuilt."
  (skip-unless (fboundp 'comp-el-to-eln-filename))
  (let* ((root (make-temp-file "backpack-nc-unit-" t))
         (el (expand-file-name "fake.el" root))
         (elc (concat el "c"))
         (eln (expand-file-name "fake.eln" root)))
    (unwind-protect
        (progn
          (backpack-native-comp-test--write el "(provide 'fake)\n")
          (backpack-native-comp-test--write elc "")
          (cl-letf (((symbol-function 'comp-el-to-eln-filename)
                     (lambda (_file) eln)))
            ;; No unit yet.
            (should (backpack--native-comp-needs-unit-p el))
            ;; A fresh unit is left alone.
            (backpack-native-comp-test--write eln "")
            (set-file-times eln (time-add nil 60))
            (should-not (backpack--native-comp-needs-unit-p el))
            ;; The source is newer: the unit is dropped so Emacs recompiles.
            (set-file-times el (time-add nil 120))
            (should (backpack--native-comp-needs-unit-p el))
            (should-not (file-exists-p eln))
            ;; The byte-code was rebuilt while the source stayed put.
            (backpack-native-comp-test--write eln "")
            (set-file-times el (time-add nil -600))
            (set-file-times elc (time-add nil 60))
            (should (backpack--native-comp-needs-unit-p el))
            (should-not (file-exists-p eln))))
      (delete-directory root t))))

;;; Ahead-of-time driver

(ert-deftest backpack-native-comp-aot-refuses-when-unusable ()
  "An unusable feature returns nil instead of queueing anything."
  (cl-letf (((symbol-function 'backpack--native-comp-unusable-reason)
             (lambda () "libgccjit could not be loaded")))
    (should-not (backpack-native-compile-aot))))

(ert-deftest backpack-native-comp-aot-queues-stale-files-and-reports-failures ()
  "Only stale files are queued, and units that never appear count as failures."
  (let* ((root (make-temp-file "backpack-nc-aot-" t))
         (backpack--native-comp-env-file (expand-file-name "env.eld" root))
         (builds (expand-file-name "builds/" root))
         (eln-dir (expand-file-name "eln/" root))
         (good (expand-file-name "pkg/good.el" builds))
         (bad (expand-file-name "pkg/bad.el" builds))
         (queued nil))
    (unwind-protect
        (progn
          (make-directory eln-dir t)
          (dolist (file (list good bad))
            (backpack-native-comp-test--write
             file ";;; x --- fixture -*- lexical-binding: t; -*-\n(provide 'x)\n")
            (backpack-native-comp-test--write (concat file "c") ""))
          (let ((elpaca-builds-directory builds)
                (native-comp-eln-load-path (list eln-dir)))
            (cl-letf (((symbol-function 'backpack--native-comp-unusable-reason)
                       (lambda () nil))
                      ((symbol-function 'backpack--native-comp-eln-file)
                       (lambda (file)
                         (expand-file-name
                          (concat (file-name-base file) ".eln") eln-dir)))
                      ((symbol-function 'native-compile-async)
                       (lambda (files)
                         (setq queued files)
                         ;; Simulate one unit failing to compile.
                         (with-temp-file (expand-file-name "good.eln" eln-dir)
                           (insert "")))))
              (let ((result (backpack-native-compile-aot 2)))
                (should (equal (mapcar #'file-name-nondirectory queued)
                               '("bad.el" "good.el")))
                (should (= 2 (plist-get result :queued)))
                (should (= 1 (plist-get result :compiled)))
                (should (= 0 (plist-get result :up-to-date)))
                (should (equal (mapcar #'file-name-nondirectory
                                       (plist-get result :failed))
                               '("bad.el")))
                (should (numberp (plist-get result :seconds)))))))
      (delete-directory root t))))

(ert-deftest backpack-native-comp-aot-skips-up-to-date-files ()
  "A second run with every unit present queues nothing."
  (let* ((root (make-temp-file "backpack-nc-aot2-" t))
         (backpack--native-comp-env-file (expand-file-name "env.eld" root))
         (builds (expand-file-name "builds/" root))
         (eln-dir (expand-file-name "eln/" root))
         (file (expand-file-name "pkg/fake.el" builds))
         (queued nil))
    (unwind-protect
        (progn
          (make-directory eln-dir t)
          (backpack-native-comp-test--write
           file ";;; x --- fixture -*- lexical-binding: t; -*-\n(provide 'x)\n")
          (backpack-native-comp-test--write (concat file "c") "")
          (let ((elpaca-builds-directory builds)
                (native-comp-eln-load-path (list eln-dir)))
            (cl-letf (((symbol-function 'backpack--native-comp-unusable-reason)
                       (lambda () nil))
                      ((symbol-function 'backpack--native-comp-eln-file)
                       (lambda (unit)
                         (expand-file-name
                          (concat (file-name-base unit) ".eln") eln-dir)))
                      ((symbol-function 'native-compile-async)
                       (lambda (files) (setq queued files))))
              (backpack-native-comp-test--write
               (expand-file-name "fake.eln" eln-dir) "")
              (let ((result (backpack-native-compile-aot)))
                (should-not queued)
                (should (= 0 (plist-get result :queued)))
                (should (= 1 (plist-get result :up-to-date)))
                (should-not (plist-get result :failed))))))
      (delete-directory root t))))

;;; Load order

(ert-deftest backpack-native-comp-does-not-shadow-elpaca-builds-directory ()
  "This module must not bind `elpaca-builds-directory' before sync defines it.
It is loaded before `backpack-sync', so a `defvar' with an initial value here
wins the race: sync's own `defvar' is then a no-op and the AOT pass walks nil."
  (skip-unless (boundp 'elpaca-builds-directory))
  (should (stringp elpaca-builds-directory)))

;;; Jobs

(ert-deftest backpack-native-comp-jobs-defaults-to-all-processors ()
  "An explicit job count wins; otherwise one worker per processor."
  (should (= 4 (backpack--native-comp-jobs 4)))
  (should (= 1 (backpack--native-comp-jobs 0.9)))
  (should (= (num-processors) (backpack--native-comp-jobs nil)))
  (should (= (num-processors) (backpack--native-comp-jobs 0))))


;;; Deferred flush and environment stamp

(ert-deftest backpack-native-comp-flush-log-honours-verbose ()
  "The compiler log reaches the console only in `--verbose' runs."
  (let* ((name (or (bound-and-true-p comp-async-buffer-name)
                   "*Native-compile-Log*"))
         (buffer (get-buffer-create name))
         (messages nil))
    (unwind-protect
        (progn
          (with-current-buffer buffer
            (erase-buffer)
            (insert "Compiling foo.el...\nError: boom\n"))
          (cl-letf (((symbol-function 'message)
                     (lambda (format-string &rest args)
                       (push (apply #'format format-string args) messages))))
            (let ((backpack-native-compile-verbose nil))
              (backpack--native-comp-flush-log))
            (should-not messages)
            (let ((backpack-native-compile-verbose t))
              (backpack--native-comp-flush-log)))
          (should (= 1 (length messages)))
          (should (string-match-p "Error: boom" (car messages))))
      (kill-buffer buffer))))

(ert-deftest backpack-native-comp-env-fingerprint-is-a-sorted-set ()
  "Directory order and duplication do not change the fingerprint."
  (should (equal (backpack--native-comp-env-fingerprint '("/b/" "/a" "/a/"))
                 (backpack--native-comp-env-fingerprint '("/a" "/b"))))
  (should (equal (plist-get (backpack--native-comp-env-fingerprint nil) :emacs-version)
                 emacs-version)))

(ert-deftest backpack-native-comp-env-invalidate-drops-units-on-change ()
  "A new or changed environment drops the current units exactly once."
  (let* ((dir (make-temp-file "backpack-nc-env-" t))
         (backpack--native-comp-env-file (expand-file-name "env.eld" dir))
         (clears 0)
         (first (backpack--native-comp-env-fingerprint '("/a")))
         (second (backpack--native-comp-env-fingerprint '("/b"))))
    (unwind-protect
        (cl-letf (((symbol-function 'backpack--clear-native-compile-cache)
                   (lambda (&optional _include-current) (cl-incf clears))))
          (should (backpack--native-comp-env-invalidate first))
          (should (= clears 1))
          (should (equal (backpack--native-comp-env-read) first))
          (should-not (backpack--native-comp-env-invalidate first))
          (should (= clears 1))
          (should (backpack--native-comp-env-invalidate second))
          (should (= clears 2))
          (should (equal (backpack--native-comp-env-read) second)))
      (delete-directory dir t))))

(ert-deftest backpack-native-comp-aot-stamps-the-environment ()
  "The first pass wipes the units and records the environment; the next one does not."
  (let* ((root (make-temp-file "backpack-nc-env-aot-" t))
         (builds (expand-file-name "builds/" root))
         (eln-dir (expand-file-name "eln/" root))
         (backpack--native-comp-env-file (expand-file-name "env.eld" root))
         (file (expand-file-name "pkg/fake.el" builds))
         (clears 0))
    (unwind-protect
        (progn
          (make-directory eln-dir t)
          (backpack-native-comp-test--write
           file ";;; x --- fixture -*- lexical-binding: t; -*-\n(provide 'x)\n")
          (backpack-native-comp-test--write (concat file "c") "")
          (let ((elpaca-builds-directory builds)
                (native-comp-eln-load-path (list eln-dir)))
            (cl-letf (((symbol-function 'backpack--native-comp-unusable-reason)
                       (lambda () nil))
                      ((symbol-function 'backpack--native-comp-eln-file)
                       (lambda (unit)
                         (expand-file-name
                          (concat (file-name-base unit) ".eln") eln-dir)))
                      ((symbol-function 'native-compile-async)
                       (lambda (_files) nil))
                      ((symbol-function 'backpack--clear-native-compile-cache)
                       (lambda (&optional _include-current) (cl-incf clears))))
              (backpack-native-compile-aot)
              (should (= clears 1))
              (should (backpack--native-comp-env-read))
              (backpack-native-compile-aot)
              (should (= clears 1)))))
      (delete-directory root t))))

(provide 'backpack-native-comp-test)
;;; backpack-native-comp.el ends here
