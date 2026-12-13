;;; backpack-jinx.el --- Tests for the jinx native module builder  -*- lexical-binding: t; -*-

;;; Commentary:

;; The gear file is a `leaf' declaration, and evaluating it would queue a
;; package install, so only its definitions are loaded here.  The compile
;; itself is stubbed: the suite must stay fast and must not depend on a C
;; toolchain being present.

;;; Code:

(require 'ert)

(require 'cl-lib)

(add-to-list 'load-path (expand-file-name "lisp" backpack-emacs-dir))

(require 'backpack-sync)

;; Load the gear's definitions, skipping the `leaf' form.
(with-temp-buffer
  (insert-file-contents (expand-file-name "lisp/gears/checkers/spellchecking.el"
                                          backpack-emacs-dir))
  (goto-char (point-min))
  (let (form)
    (while (progn (setq form (ignore-errors (read (current-buffer)))) form)
      (when (memq (car-safe form) '(defun defconst defvar))
        (eval form t)))))

;;; Fixtures

(defvar backpack-ensure-verbose nil
  "Declared here because `ensure.el' (which defines it) is not loaded by the suite.")

(defvar backpack-jinx-test--calls nil
  "Processes requested through `backpack-process-call' during a test.")

(defun backpack-jinx-test--context (source-dir build-dir &optional old-ref new-ref)
  "Return a `:native-module' context for SOURCE-DIR and BUILD-DIR.
OLD-REF and NEW-REF default to the same value, meaning \"the package did not
change in this run\"."
  (list :package 'jinx
        :source-dir source-dir
        :build-dir build-dir
        :module-file-suffix ".so"
        :emacs-version emacs-version
        :system-type system-type
        :old-ref (or old-ref "pin")
        :new-ref (or new-ref "pin")))

(defun backpack-jinx-test--with-dirs (fn)
  "Call FN with a fresh source and build directory.
The source directory holds a placeholder `jinx-mod.c', like the real checkout."
  (let ((source (make-temp-file "backpack-jinx-source-" t))
        (build (make-temp-file "backpack-jinx-build-" t)))
    (unwind-protect
        (progn
          (with-temp-file (expand-file-name "jinx-mod.c" source)
            (insert "/* placeholder */\n"))
          (funcall fn source build))
      (delete-directory source t)
      (delete-directory build t))))

(defmacro backpack-jinx-test--caught (&rest body)
  "Return the error message signalled by BODY, or nil when it does not fail.
`should-error' in ERT 31 does not support matching the message, so the message
is captured and matched by hand."
  (declare (indent 0))
  `(condition-case err (progn ,@body nil) (error (error-message-string err))))

(defmacro backpack-jinx-test--with-stub-process (&rest body)
  "Run BODY with a fake `backpack-process-call'.
`pkg-config' answers with enchant flags and the C compiler writes an
eight-byte stand-in for the module, so BODY can assert on what the builder
asked for without running a real compilation."
  (declare (indent 0))
  `(cl-letf (((symbol-function 'backpack-process-call)
              (lambda (directory program &rest args)
                (push (cons program args) backpack-jinx-test--calls)
                (if (equal program "pkg-config")
                    (list :status 0
                          :stdout "-I/enchant/include -L/enchant/lib -lenchant-2"
                          :stderr "")
                  (with-temp-file (expand-file-name "jinx-mod.so" directory)
                    (insert "compiled"))
                  (list :status 0 :stdout "" :stderr "")))))
     ,@body))

;;; Tests

(ert-deftest backpack-jinx-module-name-uses-the-running-suffix ()
  "The module is named the way jinx itself names it."
  (should (equal (backpack-gear--jinx-module-name
                  (list :module-file-suffix ".so"))
                 "jinx-mod.so"))
  (should (equal (backpack-gear--jinx-module-name
                  (list :module-file-suffix ".dylib"))
                 "jinx-mod.dylib")))

(ert-deftest backpack-jinx-skips-a-module-that-is-already-built ()
  "An existing unit and an unchanged ref mean there is nothing to do."
  (backpack-jinx-test--with-dirs
   (lambda (source build)
     (let ((destination (expand-file-name "jinx-mod.so" build))
           (backpack-jinx-test--calls nil))
       (with-temp-file destination
         (insert "dummy"))
       (cl-letf (((symbol-function 'locate-library) (lambda (&rest _) nil)))
         (backpack-jinx-test--with-stub-process
           (backpack-gear--compile-jinx-native-module
            (backpack-jinx-test--context source build))))
       (should-not backpack-jinx-test--calls)
       (should (equal (file-attribute-size (file-attributes destination)) 5))))))

(ert-deftest backpack-jinx-skips-when-the-system-provides-the-module ()
  "A distribution module already keeps jinx from compiling at runtime."
  (backpack-jinx-test--with-dirs
   (lambda (source build)
     (let ((backpack-jinx-test--calls nil)
           (system-module (expand-file-name "system/jinx-mod.so" source)))
       (cl-letf (((symbol-function 'locate-library)
                  (lambda (name &optional _nosuffix)
                    (when (equal name "jinx-mod.so") system-module))))
         (backpack-jinx-test--with-stub-process
           (backpack-gear--compile-jinx-native-module
            (backpack-jinx-test--context source build))))
       (should-not backpack-jinx-test--calls)
       (should-not (file-exists-p (expand-file-name "jinx-mod.so" build)))))))

(ert-deftest backpack-jinx-builds-the-module-when-none-is-available ()
  "With no module anywhere, ensure compiles it with jinx's own flags."
  (backpack-jinx-test--with-dirs
   (lambda (source build)
     (let ((backpack-jinx-test--calls nil)
           (destination (expand-file-name "jinx-mod.so" build)))
       (cl-letf (((symbol-function 'locate-library) (lambda (&rest _) nil))
                 ((symbol-function 'getenv) (lambda (_variable) nil))
                 ((symbol-function 'executable-find)
                  (lambda (program)
                    (and (member program '("pkg-config" "cc"))
                         (concat "/bin/" program)))))
         (backpack-jinx-test--with-stub-process
           (backpack-gear--compile-jinx-native-module
            (backpack-jinx-test--context source build))))
       (should (file-exists-p destination))
       (should (equal (file-attribute-size (file-attributes destination)) 8))
       (let ((programs (mapcar #'car backpack-jinx-test--calls))
             (cc-args (cdr (assoc "cc" backpack-jinx-test--calls)))
             (pc-args (cdr (assoc "pkg-config" backpack-jinx-test--calls))))
         (should (member "cc" programs))
         (should (member "pkg-config" programs))
         (should (equal pc-args '("--cflags" "--libs" "enchant-2")))
         (should (member "-shared" cc-args))
         (should (member "-fPIC" cc-args))
         (should (member "jinx-mod.c" cc-args))
         (should (equal (cadr (member "-o" cc-args)) "jinx-mod.so"))
         ;; The pkg-config flags (with their `-L' dirs, which become a
         ;; RUNPATH) must reach the compiler.
         (should (member "-I/enchant/include" cc-args))
         (should (member "-lenchant-2" cc-args)))))))

(ert-deftest backpack-jinx-rebuilds-after-a-ref-change ()
  "An updated package invalidates even a module that is already built."
  (backpack-jinx-test--with-dirs
   (lambda (source build)
     (let ((backpack-jinx-test--calls nil)
           (destination (expand-file-name "jinx-mod.so" build)))
       (with-temp-file destination
         (insert "old"))
       (cl-letf (((symbol-function 'locate-library) (lambda (&rest _) nil))
                 ((symbol-function 'getenv) (lambda (_variable) nil))
                 ((symbol-function 'executable-find)
                  (lambda (program)
                    (and (member program '("pkg-config" "cc"))
                         (concat "/bin/" program)))))
         (backpack-jinx-test--with-stub-process
           (backpack-gear--compile-jinx-native-module
            (backpack-jinx-test--context source build "old-pin" "new-pin"))))
       (should (assoc "cc" backpack-jinx-test--calls))
       (should (equal (file-attribute-size (file-attributes destination)) 8))))))

(ert-deftest backpack-jinx-fails-without-pkg-config ()
  "Linking against enchant without pkg-config is not possible."
  (backpack-jinx-test--with-dirs
   (lambda (source build)
     (cl-letf (((symbol-function 'locate-library) (lambda (&rest _) nil))
               ((symbol-function 'getenv) (lambda (_variable) nil))
               ((symbol-function 'executable-find)
                (lambda (program) (and (equal program "cc") "/bin/cc"))))
       (should (string-match-p
                "pkg-config"
                (backpack-jinx-test--caught
                  (backpack-gear--compile-jinx-native-module
                   (backpack-jinx-test--context source build)))))))))

(ert-deftest backpack-jinx-fails-when-pkg-config-cannot-find-enchant ()
  "A failing pkg-config call surfaces its output."
  (backpack-jinx-test--with-dirs
   (lambda (source build)
     (cl-letf (((symbol-function 'locate-library) (lambda (&rest _) nil))
               ((symbol-function 'getenv) (lambda (_variable) nil))
               ((symbol-function 'executable-find)
                (lambda (program)
                  (and (member program '("pkg-config" "cc"))
                       (concat "/bin/" program))))
               ((symbol-function 'backpack-process-call)
                (lambda (_directory _program &rest _args)
                  (list :status 1 :stdout "" :stderr "No package 'enchant-2' found"))))
       (should (string-match-p
                "enchant"
                (backpack-jinx-test--caught
                  (backpack-gear--compile-jinx-native-module
                   (backpack-jinx-test--context source build)))))))))

(ert-deftest backpack-jinx-fails-without-a-c-compiler ()
  "No compiler means an actionable message, not a silent skip."
  (backpack-jinx-test--with-dirs
   (lambda (source build)
     (cl-letf (((symbol-function 'locate-library) (lambda (&rest _) nil))
               ((symbol-function 'getenv) (lambda (_variable) nil))
               ((symbol-function 'executable-find)
                (lambda (program) (and (equal program "pkg-config") "/bin/pkg-config")))
               ((symbol-function 'backpack-process-call)
                (lambda (_directory _program &rest _args)
                  (list :status 0 :stdout "-lenchant-2" :stderr ""))))
       (should (string-match-p
                "C compiler"
                (backpack-jinx-test--caught
                  (backpack-gear--compile-jinx-native-module
                   (backpack-jinx-test--context source build)))))))))

(ert-deftest backpack-jinx-fails-with-an-incomplete-checkout ()
  "A missing `jinx-mod.c' is reported instead of building nothing."
  (let ((source (make-temp-file "backpack-jinx-source-" t))
        (build (make-temp-file "backpack-jinx-build-" t)))
    (unwind-protect
        (cl-letf (((symbol-function 'locate-library) (lambda (&rest _) nil)))
          (should (string-match-p
                   "jinx-mod.c"
                   (backpack-jinx-test--caught
                     (backpack-gear--compile-jinx-native-module
                      (backpack-jinx-test--context source build))))))
      (delete-directory source t)
      (delete-directory build t))))

(ert-deftest backpack-jinx-skips-quietly-unless-verbose ()
  "A skip is not an action: the console stays quiet without `--verbose'."
  (backpack-jinx-test--with-dirs
   (lambda (source build)
     (let ((destination (expand-file-name "jinx-mod.so" build))
           (messages nil))
       (with-temp-file destination
         (insert "dummy"))
       (cl-letf (((symbol-function 'locate-library) (lambda (&rest _) nil))
                 ((symbol-function 'message)
                  (lambda (format-string &rest args)
                    (push (apply #'format format-string args) messages))))
         (let ((backpack-ensure-verbose nil))
           (backpack-gear--compile-jinx-native-module
            (backpack-jinx-test--context source build)))
         (should-not messages)
         (let ((backpack-ensure-verbose t))
           (backpack-gear--compile-jinx-native-module
            (backpack-jinx-test--context source build))))
       (should (= 1 (length messages)))
       (should (string-match-p "already built" (car messages)))))))

(provide 'backpack-jinx-test)
;;; backpack-jinx.el ends here
