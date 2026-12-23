;;; backpack-sync.el --- Tests for Backpack package synchronization  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)

(require 'cl-lib)

(add-to-list 'load-path (expand-file-name "lisp" backpack-emacs-dir))

(add-to-list 'load-path (expand-file-name "base-packages/leaf.el" backpack-emacs-dir))

(add-to-list 'load-path (expand-file-name "base-packages/leaf-keywords.el" backpack-emacs-dir))

(add-to-list 'load-path (expand-file-name "base-packages/elpaca" backpack-emacs-dir))

(require 'leaf)

(require 'leaf-keywords)

(leaf-keywords-init)

(plist-put leaf-keywords :doctor '`(,@leaf--body))

(plist-put leaf-keywords :fonts '`(,@leaf--body))

(setq leaf-alias-keyword-alist '((:ensure . :elpaca)))

(require 'backpack-pouch)

(require 'backpack-sync)

(backpack--register-native-module-leaf-keyword)

(require 'elpaca)

(defvar backpack-sync-test--native-contexts nil)

(defun backpack-sync-test--native-builder (context)
  "Record CONTEXT to prove Backpack invokes the registered builder."
  (push context backpack-sync-test--native-contexts))

(defun backpack-sync-test--native-builder-fails (context)
  "Signal a synthetic native build error for CONTEXT."
  (error "Synthetic native build failure for %s"
         (plist-get context :package)))

(defun backpack-sync-test--native-elpaca-entry (package source-dir build-dir ref)
  "Create a minimal Elpaca entry for PACKAGE and REF.
SOURCE-DIR and BUILD-DIR are the entry's source and build directories."
  (elpaca<--create :id package
                   :package (symbol-name package)
                   :source-dir source-dir
                   :build-dir build-dir
                   :recipe (list :package (symbol-name package) :ref ref)))

(defun backpack-sync-test--with-elpaca-process-file (directory)
  "Create the file used to validate Elpaca source DIRECTORY."
  (with-temp-file (expand-file-name "elpaca-process.el" directory)
    (insert ";;; test fixture\n")))

(ert-deftest backpack-sync-native-module-leaf-keyword-registers-before-elpaca ()
  "Expand the keyword into a declaration before Elpaca defers package forms."
  (let* ((backpack--native-module-builders nil)
         (backpack-sync-test--native-contexts nil)
         (expanded (macroexpand
                    '(leaf native-demo
                       :ensure (native-demo :ref "pin-a")
                       :native-module backpack-sync-test--native-builder)))
         (leaf-protect (nth 3 expanded))
         (registration (nth 2 leaf-protect))
         (elpaca-form (nth 3 leaf-protect))
         (expanded-string (prin1-to-string expanded)))
    (should (eq (car registration) 'backpack--native-module-register))
    (should (eq (car elpaca-form) 'elpaca))
    (should (< (string-match "backpack--native-module-register" expanded-string)
               (string-match "(elpaca (native-demo" expanded-string)))
    (eval registration)
    (should (equal '((native-demo . backpack-sync-test--native-builder))
                   backpack--native-module-builders))
    (should-not backpack-sync-test--native-contexts)))

(ert-deftest backpack-sync-org-build-dir-falls-back-without-queued-elpaca ()
  "Use Backpack's Elpaca checkout when no Elpaca queue entry exists."
  (let ((fallback-dir (make-temp-file "backpack-sync-elpaca-" t)))
    (unwind-protect
        (progn
          (backpack-sync-test--with-elpaca-process-file fallback-dir)
          (cl-letf (((symbol-function 'elpaca-get) (lambda (_id) nil))
                    ((symbol-function 'backpack--elpaca-repo-dir)
                     (lambda () fallback-dir)))
            (should (equal fallback-dir
                           (backpack--org-build-elpaca-dir)))))
      (delete-directory fallback-dir t))))

(ert-deftest backpack-sync-org-build-dir-prefers-valid-queued-elpaca ()
  "Prefer a valid Elpaca queue entry over Backpack's fallback directory."
  (let ((entry-dir (make-temp-file "backpack-sync-elpaca-entry-" t))
        (fallback-dir (make-temp-file "backpack-sync-elpaca-fallback-" t)))
    (unwind-protect
        (progn
          (backpack-sync-test--with-elpaca-process-file entry-dir)
          (backpack-sync-test--with-elpaca-process-file fallback-dir)
          (let ((entry (elpaca<--create :id 'elpaca :package "elpaca"
                                        :source-dir entry-dir)))
            (cl-letf (((symbol-function 'elpaca-get)
                       (lambda (_id) entry))
                      ((symbol-function 'backpack--elpaca-repo-dir)
                       (lambda () fallback-dir)))
              (should (equal entry-dir
                             (backpack--org-build-elpaca-dir))))))
      (delete-directory entry-dir t)
      (delete-directory fallback-dir t))))

(ert-deftest backpack-sync-org-build-around-delegates-with-fallback-entry ()
  "Delegate to Org's build helper with a temporary valid Elpaca entry."
  (let ((fallback-dir (make-temp-file "backpack-sync-elpaca-" t))
        observed-entry
        observed-package
        result)
    (unwind-protect
        (progn
          (backpack-sync-test--with-elpaca-process-file fallback-dir)
          (cl-letf (((symbol-function 'elpaca-get) (lambda (_id) nil))
                    ((symbol-function 'backpack--org-build-elpaca-dir)
                     (lambda () fallback-dir)))
            (setq result
                  (backpack--elpaca-menu-org-build-around
                   (lambda (package)
                     (setq observed-package package
                           observed-entry (elpaca-get 'elpaca))
                     :delegated)
                   'org-package)))
          (should (eq result :delegated))
          (should (eq observed-package 'org-package))
          (should (equal fallback-dir
                         (elpaca<-source-dir observed-entry))))
      (delete-directory fallback-dir t))))

(defun backpack-sync-test--with-package-ref-state (function)
  "Call FUNCTION with a temporary Backpack package-ref state file."
  (let* ((directory (make-temp-file "backpack-sync-refs-" t))
         (backpack--package-ref-state-file
          (expand-file-name "package-refs.eld" directory)))
    (unwind-protect
        (funcall function)
      (delete-directory directory t))))

(defun backpack-sync-test--ref-queue (&rest package-specs)
  "Return an Elpaca queue containing PACKAGE-SPECS.
Each spec has the form (ID RECIPE STATUS)."
  (elpaca-q<-create
   :elpacas
   (mapcar (lambda (spec)
             (let* ((id (nth 0 spec))
                    (recipe (nth 1 spec))
                    (status (nth 2 spec))
                    (entry (elpaca<--create :id id
                                            :package (symbol-name id)
                                            :recipe recipe
                                            :status status)))
               (cons id entry)))
           package-specs)))

(ert-deftest backpack-sync-native-module-runner-builds-context-and-continues-per-entry ()
  "Provide stable package context and run builders on each ensure pass."
  (backpack-sync-test--with-package-ref-state
   (lambda ()
     (let* ((source-dir (make-temp-file "backpack-native-source-" t))
            (build-dir (make-temp-file "backpack-native-build-" t))
            (backpack--native-module-builders
             '((native-demo . backpack-sync-test--native-builder)))
            (backpack-sync-test--native-contexts nil)
            (module-file-suffix ".so")
            (continue-count 0)
            (elpaca (backpack-sync-test--native-elpaca-entry
                     'native-demo source-dir build-dir "pin-b")))
       (unwind-protect
           (progn
             (backpack--package-ref-write-state
              '((native-demo :old-ref "pin-zero" :ref "pin-a")))
             (cl-letf (((symbol-function 'elpaca-note) (lambda (&rest _args) nil))
                       ((symbol-function 'elpaca-continue)
                        (lambda (_entry) (cl-incf continue-count))))
               (backpack--native-module-build-step elpaca)
               (backpack--native-module-build-step elpaca))
             (should (= continue-count 2))
             (should (= (length backpack-sync-test--native-contexts) 2))
             (let ((context (car backpack-sync-test--native-contexts)))
               (should (eq (plist-get context :package) 'native-demo))
               (should (equal (plist-get context :source-dir) source-dir))
               (should (equal (plist-get context :build-dir) build-dir))
               (should (equal (plist-get context :module-file-suffix) ".so"))
               (should (equal (plist-get context :emacs-version) emacs-version))
               (should (eq (plist-get context :system-type) system-type))
               (should (equal (plist-get context :old-ref) "pin-a"))
               (should (equal (plist-get context :new-ref) "pin-b"))))
         (delete-directory source-dir t)
         (delete-directory build-dir t))))))

(ert-deftest backpack-sync-native-module-builder-runs-while-activation-is-skipped ()
  "Skip package activation during sync and still run the native builder."
  (let* ((source-dir (make-temp-file "backpack-native-source-" t))
         (build-dir (make-temp-file "backpack-native-build-" t))
         (backpack--native-module-builders
          '((native-demo . backpack-sync-test--native-builder)))
         (backpack-sync-test--native-contexts nil)
         (module-file-suffix ".so")
         (continue-count 0)
         activation-called
         (elpaca (backpack-sync-test--native-elpaca-entry
                  'native-demo source-dir build-dir "pin-a")))
    (unwind-protect
        (cl-letf (((symbol-function 'backpack-sync-mode-p) (lambda () t))
                  ((symbol-function 'elpaca-note) (lambda (&rest _args) nil))
                  ((symbol-function 'elpaca-continue)
                   (lambda (_entry) (cl-incf continue-count))))
          (backpack--elpaca-skip-activate-in-sync
           (lambda (_entry) (setq activation-called t)) elpaca)
          (backpack--native-module-build-step elpaca)
          (should-not activation-called)
          (should (= continue-count 2))
          (should (= (length backpack-sync-test--native-contexts) 1))
          (should (eq (plist-get (car backpack-sync-test--native-contexts) :package)
                      'native-demo)))
      (delete-directory source-dir t)
      (delete-directory build-dir t))))

(ert-deftest backpack-sync-native-module-runner-fails-without-modules-or-on-builder-error ()
  "Reject missing module support and propagate builder errors without continuing."
  (backpack-sync-test--with-package-ref-state
   (lambda ()
     (let* ((source-dir (make-temp-file "backpack-native-source-" t))
            (build-dir (make-temp-file "backpack-native-build-" t))
            (backpack-sync-test--native-contexts nil)
            (continue-count 0)
            (elpaca (backpack-sync-test--native-elpaca-entry
                     'native-demo source-dir build-dir "pin-a")))
       (unwind-protect
           (progn
             (let ((backpack--native-module-builders
                    '((native-demo . backpack-sync-test--native-builder)))
                   (module-file-suffix nil))
               (cl-letf (((symbol-function 'elpaca-note) (lambda (&rest _args) nil))
                         ((symbol-function 'elpaca-continue)
                          (lambda (_entry) (cl-incf continue-count))))
                 (should-error (backpack--native-module-build-step elpaca)
                               :type 'error)
                 (should-not backpack-sync-test--native-contexts)
                 (should (= continue-count 0))))
             (let ((backpack--native-module-builders
                    '((native-demo . backpack-sync-test--native-builder-fails)))
                   (module-file-suffix ".so"))
               (cl-letf (((symbol-function 'elpaca-note) (lambda (&rest _args) nil))
                         ((symbol-function 'elpaca-continue)
                          (lambda (_entry) (cl-incf continue-count))))
                 (should-error (backpack--native-module-build-step elpaca)
                               :type 'error)
                 (should (= continue-count 0)))))
         (delete-directory source-dir t)
         (delete-directory build-dir t))))))

(ert-deftest backpack-sync-native-module-error-fails-owning-elpaca-entry ()
  "An error from the builder is reported against its package's Elpaca entry."
  (backpack-sync-test--with-package-ref-state
   (lambda ()
     (let* ((source-dir (make-temp-file "backpack-native-source-" t))
            (build-dir (make-temp-file "backpack-native-build-" t))
            (entry (elpaca<--create
                    :id 'native-demo :package "native-demo"
                    :source-dir source-dir :build-dir build-dir
                    :recipe '(:package "native-demo" :ref "pin-a")
                    :build-steps (list #'backpack--native-module-build-step)
                    :status 'queued))
            (queue (elpaca-q<-create :elpacas (list (cons 'native-demo entry))))
            (elpaca--queues (list queue))
            (elpaca--status-subscribers (make-hash-table :test #'eq))
            (backpack--native-module-builders
             '((native-demo . backpack-sync-test--native-builder-fails)))
            (module-file-suffix ".so")
            failed-entry)
       (unwind-protect
           (progn
             (cl-letf (((symbol-function 'elpaca-note) (lambda (&rest _args) nil))
                       ((symbol-function 'elpaca--fail)
                        (lambda (failed reason)
                          (setq failed-entry failed)
                          (setf (elpaca<-status failed) 'failed))))
               (elpaca--process entry))
             (should (eq failed-entry entry))
             (should (eq (elpaca<-status entry) 'failed)))
         (delete-directory source-dir t)
         (delete-directory build-dir t))))))

(ert-deftest backpack-process-call-wraps-elpaca-process-api ()
  "Expose a normalized Backpack process result without leaking Elpaca's API."
  (let ((directory (make-temp-file "backpack-process-call-" t))
        observed)
    (unwind-protect
        (progn
          (cl-letf (((symbol-function 'elpaca-process-call)
                     (lambda (program &rest args)
                       (setq observed (list default-directory program args))
                       (list 0 "stdout" "stderr"))))
            (should (equal '(:status 0 :stdout "stdout" :stderr "stderr")
                           (backpack-process-call directory "make" "target")))
            (should (equal (list directory "make" '("target")) observed)))
          (cl-letf (((symbol-function 'elpaca-process-call)
                     (lambda (&rest _args) (error "Synthetic process start failure"))))
            (let ((result (backpack-process-call directory "missing-tool")))
              (should-not (plist-get result :status))
              (should (string-match-p "synthetic process start failure"
                                      (plist-get result :stderr))))))
      (delete-directory directory t))))

(ert-deftest backpack-sync-native-module-step-preserves-build-rules-and-runs-last ()
  "Append the native runner after custom steps in normal and pre-built lists."
  (let ((backpack--native-module-builders
         '((native-demo . backpack-sync-test--native-builder)))
        (recipe '(:package "native-demo"
                  :ref "pin-native-demo"
                  :build (:before elpaca-build-link
                                  backpack-sync-test--existing-build-step))))
    (cl-letf (((symbol-function 'backpack-sync-mode-p) (lambda () t))
              ((symbol-function 'backpack--ref-needs-update-p)
               (lambda (&rest _args) nil)))
      (let* ((modified (backpack--recipe-force-rebuild-on-ref-change recipe))
             (rules (plist-get modified :build))
             (normal-steps (elpaca-substitute-build-steps
                            elpaca-default-build-steps rules))
             (pre-built-steps (elpaca-substitute-build-steps
                               elpaca--pre-built-steps rules)))
        (should (memq 'backpack-sync-test--existing-build-step normal-steps))
        (should (eq (car (last normal-steps))
                    'backpack--native-module-build-step))
        (should (eq (car (last pre-built-steps))
                    'backpack--native-module-build-step)))
      (cl-letf (((symbol-function 'backpack--ref-needs-update-p)
                 (lambda (&rest _args) t)))
        (let* ((modified (backpack--recipe-force-rebuild-on-ref-change recipe))
               (rules (plist-get modified :build))
               (steps (elpaca-substitute-build-steps
                       elpaca-default-build-steps rules)))
          (should (memq 'elpaca-git--fetch steps))
          (should (memq 'backpack-sync-test--existing-build-step steps))
          (should (eq (car (last steps))
                      'backpack--native-module-build-step))))
      (cl-letf (((symbol-function 'backpack-sync-mode-p) (lambda () nil)))
        (should-not (backpack--recipe-force-rebuild-on-ref-change recipe))))))

(ert-deftest backpack-sync-repo-dir-uses-elpaca-git-before-it-is-loaded ()
  "Resolve the checkout even though Elpaca loads `elpaca-git` after recipes."
  (let* ((recipe '(:package "doom-themes" :repo "doomemacs/themes" :fetcher github))
         (dir (backpack--package-repo-dir recipe)))
    (should (stringp dir))
    ;; Elpaca names the checkout after the repo (`themes'), never the package
    ;; (`doom-themes'); the package-name fallback pointed at a missing directory
    ;; and made every ref check for this kind of package a silent no-op.
    (should (string-prefix-p "themes" (file-name-nondirectory (directory-file-name dir))))
    (should-not (string= "doom-themes"
                         (file-name-nondirectory (directory-file-name dir))))))

(ert-deftest backpack-sync-ref-change-checks-repo-checkout-not-package-path ()
  "Feed the repo-named checkout to the ref comparison before forcing a rebuild."
  (let ((recipe '(:package "doom-themes" :repo "doomemacs/themes"
                  :fetcher github :ref "deadbeef"))
        seen)
    (cl-letf (((symbol-function 'backpack-sync-mode-p) (lambda () t))
              ((symbol-function 'backpack--package-built-p) (lambda (_package) t))
              ((symbol-function 'backpack--ref-needs-update-p)
               (lambda (dir _ref) (setq seen dir) t)))
      (let ((rules (plist-get (backpack--recipe-force-rebuild-on-ref-change recipe)
                              :build)))
        (should (stringp seen))
        (should (string-prefix-p "themes" (file-name-nondirectory (directory-file-name seen))))
        (should-not (string= "doom-themes"
                             (file-name-nondirectory (directory-file-name seen))))
        (should (memq 'elpaca-git--fetch
                      (elpaca-substitute-build-steps elpaca--pre-built-steps rules)))))))

(ert-deftest backpack-sync-package-ref-first-install-records-nil-old-ref ()
  "Record a package's declared pin on its first successful install."
  (backpack-sync-test--with-package-ref-state
   (lambda ()
     (backpack--package-ref-record-queue
      (backpack-sync-test--ref-queue
       '(test-package (:ref "pin-a") finished)))
     (should (equal '((test-package :old-ref nil :ref "pin-a"))
                    (backpack--package-ref-read-state))))))

(ert-deftest backpack-sync-package-ref-same-pin-does-not-rotate-history ()
  "Keep the old-ref history unchanged when the declared pin is unchanged."
  (backpack-sync-test--with-package-ref-state
   (lambda ()
     (backpack--package-ref-record-queue
      (backpack-sync-test--ref-queue
       '(test-package (:ref "pin-a") finished)))
     (backpack--package-ref-record-queue
      (backpack-sync-test--ref-queue
       '(test-package (:ref "pin-a") finished)))
     (should (equal '((test-package :old-ref nil :ref "pin-a"))
                    (backpack--package-ref-read-state))))))

(ert-deftest backpack-sync-package-ref-change-shifts-current-ref-to-old-ref ()
  "Move the installed pin to :old-ref when a new pin finishes installing."
  (backpack-sync-test--with-package-ref-state
   (lambda ()
     (backpack--package-ref-record-queue
      (backpack-sync-test--ref-queue
       '(test-package (:ref "pin-a") finished)))
     (backpack--package-ref-record-queue
      (backpack-sync-test--ref-queue
       '(test-package (:ref "pin-b") finished)))
     (should (equal '((test-package :old-ref "pin-a" :ref "pin-b"))
                    (backpack--package-ref-read-state))))))

(ert-deftest backpack-sync-package-ref-failed-build-keeps-previous-pin ()
  "Do not record a new pin when Elpaca reports the package as failed."
  (backpack-sync-test--with-package-ref-state
   (lambda ()
     (backpack--package-ref-record-queue
      (backpack-sync-test--ref-queue
       '(test-package (:ref "pin-a") finished)))
     (backpack--package-ref-record-queue
      (backpack-sync-test--ref-queue
       '(test-package (:ref "pin-b") failed)))
     (should (equal '((test-package :old-ref nil :ref "pin-a"))
                    (backpack--package-ref-read-state))))))

(ert-deftest backpack-sync-failed-ref-stays-pending-when-checkout-already-matches ()
  "Retry a package whose build failed after its checkout moved to the new ref."
  (backpack-sync-test--with-package-ref-state
   (lambda ()
     (backpack--package-ref-write-state
      '((test-package :old-ref "pin-zero" :ref "pin-a")))
     (let ((recipe '(:package "test-package" :ref "pin-b")))
       ;; The failed run already moved the checkout to pin-b, so the repo
       ;; comparison reports no change; the state still holds pin-a.
       (cl-letf (((symbol-function 'backpack-sync-mode-p) (lambda () t))
                 ((symbol-function 'backpack--ref-needs-update-p)
                  (lambda (&rest _args) nil)))
         (let ((rules (plist-get (backpack--recipe-force-rebuild-on-ref-change recipe)
                                 :build)))
           (should (memq 'elpaca-git--fetch
                         (elpaca-substitute-build-steps
                          elpaca-default-build-steps rules)))))
     ;; Once the install finished, the state carries pin-b and the package is
     ;; no longer pending.
     (backpack--package-ref-write-state
      '((test-package :old-ref "pin-a" :ref "pin-b")))
     (cl-letf (((symbol-function 'backpack-sync-mode-p) (lambda () t))
               ((symbol-function 'backpack--ref-needs-update-p)
                (lambda (&rest _args) nil)))
       (let ((rules (plist-get (backpack--recipe-force-rebuild-on-ref-change
                                '(:package "test-package" :ref "pin-b"))
                               :build)))
         (should-not (memq 'elpaca-git--fetch
                           (elpaca-substitute-build-steps
                            elpaca-default-build-steps rules)))
         (should-not (memq 'elpaca-git--checkout-ref
                           (elpaca-substitute-build-steps
                            elpaca-default-build-steps rules)))))))))

(ert-deftest backpack-sync-package-ref-missing-or-corrupt-file-is-recoverable ()
  "Treat a missing/corrupt state file as empty and rewrite it on success."
  (backpack-sync-test--with-package-ref-state
   (lambda ()
     (should-not (backpack--package-ref-read-state))
     (with-temp-file backpack--package-ref-state-file
       (insert "("))
     (should-not (backpack--package-ref-read-state))
     (backpack--package-ref-record-queue
      (backpack-sync-test--ref-queue
       '(test-package (:ref "pin-a") finished)))
     (should (equal '((test-package :old-ref nil :ref "pin-a"))
                    (backpack--package-ref-read-state))))))

(ert-deftest backpack-sync-package-ref-recorder-registers-on-sync-queue-finish ()
  "Register the shared ref recorder as an Elpaca queue finish function in sync mode."
  (let ((elpaca-recipe-functions nil)
        (elpaca-queue-finish-functions nil))
    (unwind-protect
        (cl-letf (((symbol-function 'backpack-sync-mode-p) (lambda () t))
                  ((symbol-function 'backpack-normal-mode-p) (lambda () nil)))
          (backpack--setup-elpaca-for-mode)
          (should (memq #'backpack--package-ref-record-queue
                        elpaca-queue-finish-functions)))
      (advice-remove #'elpaca-activate #'backpack--elpaca-skip-activate-in-sync))))

(ert-deftest backpack-sync-package-ref-transition-uses-installed-ref-before-queue-commit ()
  "Expose the installed pin and recipe pin without committing prematurely."
  (backpack-sync-test--with-package-ref-state
   (lambda ()
     (backpack--package-ref-write-state
      '((test-package :old-ref "pin-zero" :ref "pin-a")))
     (let ((elpaca (elpaca<--create :id 'test-package
                                    :package "test-package"
                                    :recipe '(:ref "pin-b"))))
       (should (equal '(:old-ref "pin-a" :new-ref "pin-b")
                      (backpack--package-ref-transition elpaca))))
     (should (equal '((test-package :old-ref "pin-zero" :ref "pin-a"))
                    (backpack--package-ref-read-state)))
     (backpack--package-ref-record-queue
      (backpack-sync-test--ref-queue
       '(test-package (:ref "pin-b") finished)))
     (should (equal '((test-package :old-ref "pin-a" :ref "pin-b"))
                    (backpack--package-ref-read-state))))))

;;; Elpaca vendored source refresh

(defun backpack-sync-test--write-vendored-elpaca (directory &rest files)
  "Write minimal Elpaca source FILES into DIRECTORY."
  (dolist (file (or files '("elpaca.el" "elpaca-git.el")))
    (with-temp-file (expand-file-name file directory)
      (insert (format ";;; %s --- fixture -*- lexical-binding: t -*-\n" file))
      (insert "(provide '" (file-name-sans-extension file) ")\n"))))

(defun backpack-sync-test--with-elpaca-fixture (function)
  "Call FUNCTION with a temporary vendored Elpaca copy and cache paths.
FUNCTION receives a plist with :vendored, :repo-dir, :build-dir, :stamp
and :build-count, a function returning how many times the Elpaca build
ran.  The cache paths are redirected so no real cache is touched."
  (let* ((root (make-temp-file "backpack-sync-elpaca-" t))
         (vendored (expand-file-name "vendored" root))
         (repo-dir (expand-file-name "sources/elpaca" root))
         (build-dir (expand-file-name "builds/elpaca" root))
         (stamp (expand-file-name "elpaca-vendored.eld" root))
         (builds 0))
    (unwind-protect
        (progn
          (make-directory vendored t)
          (backpack-sync-test--write-vendored-elpaca vendored)
          (let ((backpack--elpaca-source-dir vendored)
                (backpack--elpaca-source-stamp-file stamp)
                (elpaca-sources-directory (expand-file-name "sources" root)))
            (cl-letf (((symbol-function 'backpack--elpaca-repo-dir)
                       (lambda () repo-dir))
                      ((symbol-function 'backpack--elpaca-build-dir)
                       (lambda () build-dir))
                      ((symbol-function 'backpack--build-elpaca)
                       (lambda ()
                         (cl-incf builds)
                         (make-directory build-dir t)
                         (with-temp-file
                             (expand-file-name "elpaca-autoloads.el" build-dir)
                           (insert ";;; elpaca-autoloads.el --- fixture\n")
                           ;; A loaded autoloads file must provide its own
                           ;; feature or `require' signals an error.
                           (insert "(provide 'elpaca-autoloads)\n")))))
              (funcall function
                       (list :vendored vendored
                             :repo-dir repo-dir
                             :build-dir build-dir
                             :stamp stamp
                             :build-count (lambda () builds))))))
      (delete-directory root t))))

(ert-deftest backpack-sync-elpaca-fingerprint-tracks-vendored-files ()
  "Fingerprint the vendored sources by file name, size and modification time."
  (backpack-sync-test--with-elpaca-fixture
   (lambda (context)
     (let* ((vendored (plist-get context :vendored))
            (fingerprint (backpack--elpaca-vendored-fingerprint vendored)))
       (should (equal '("elpaca-git.el" "elpaca.el")
                      (mapcar #'car fingerprint)))
       (should (equal fingerprint (backpack--elpaca-vendored-fingerprint vendored)))
       (backpack-sync-test--write-vendored-elpaca vendored "elpaca-ui.el")
       (should-not (equal fingerprint (backpack--elpaca-vendored-fingerprint vendored)))
       (should-not (backpack--elpaca-vendored-fingerprint
                    (expand-file-name "missing" vendored)))))))

(ert-deftest backpack-sync-elpaca-source-stale-until-stamped ()
  "Treat a missing stamp as stale and track later changes to the sources."
  (backpack-sync-test--with-elpaca-fixture
   (lambda (context)
     (let ((vendored (plist-get context :vendored)))
       (should (backpack--elpaca-source-stale-p))
       (should-not (backpack--elpaca-source-stamp-read))
       (backpack--elpaca-source-stamp-write)
       (should-not (backpack--elpaca-source-stale-p))
       (should (listp (backpack--elpaca-source-stamp-read)))
       (backpack-sync-test--write-vendored-elpaca vendored "elpaca-ui.el")
       (should (backpack--elpaca-source-stale-p))
       (with-temp-file (plist-get context :stamp)
         (insert "("))
       (should-not (backpack--elpaca-source-stamp-read))
       (should (backpack--elpaca-source-stale-p))))))

(ert-deftest backpack-sync-refresh-elpaca-replaces-stale-cache ()
  "Delete cached files upstream no longer ships, then stamp the new copy."
  (backpack-sync-test--with-elpaca-fixture
   (lambda (context)
     (make-directory (plist-get context :repo-dir) t)
     (with-temp-file (expand-file-name "elpaca-removed.el"
                                      (plist-get context :repo-dir))
       (insert ";;; elpaca-removed.el --- stale fixture\n"))
     (backpack--refresh-elpaca-from-base-packages)
     (should (file-exists-p (expand-file-name "elpaca.el"
                                               (plist-get context :repo-dir))))
     (should-not (file-exists-p (expand-file-name "elpaca-removed.el"
                                                  (plist-get context :repo-dir))))
     (should (= 1 (funcall (plist-get context :build-count))))
     (should (file-exists-p (plist-get context :stamp)))
     (should-not (backpack--elpaca-source-stale-p)))))

(ert-deftest backpack-sync-ensure-elpaca-refreshes-only-when-stale ()
  "Refresh the cached Elpaca only when the vendored sources changed."
  (backpack-sync-test--with-elpaca-fixture
   (lambda (context)
     (let ((load-path load-path))
       ;; The fixture's autoloads stand in for the real library; drop the
       ;; feature afterwards so later tests see the real one.
       (unwind-protect
           (cl-letf (((symbol-function 'backpack-sync-mode-p) (lambda () t))
                     ((symbol-function 'backpack-normal-mode-p) (lambda () nil)))
             ;; First sync installs the vendored copy and builds it once.
             (backpack--ensure-elpaca)
             (should (= 1 (funcall (plist-get context :build-count))))
             (should-not (backpack--elpaca-source-stale-p))
             ;; A matching stamp means nothing to do on the next run.
             (backpack--ensure-elpaca)
             (should (= 1 (funcall (plist-get context :build-count))))
             ;; A submodule update trips the stamp and triggers one refresh.
             (backpack-sync-test--write-vendored-elpaca
              (plist-get context :vendored) "elpaca-ui.el")
             (backpack--ensure-elpaca)
             (should (= 2 (funcall (plist-get context :build-count))))
             (should (file-exists-p (expand-file-name "elpaca-ui.el"
                                                       (plist-get context :repo-dir))))
             (backpack--ensure-elpaca)
             (should (= 2 (funcall (plist-get context :build-count)))))
         (setq features (delq 'elpaca-autoloads features)))))))

(ert-deftest backpack-sync-queued-package-count-deduplicates ()
  "Count distinct package ids across every queue."
  (let ((elpaca--queues
         (list (backpack-sync-test--ref-queue '(foo nil finished)
                                              '(bar nil queued))
               (backpack-sync-test--ref-queue '(foo nil finished)))))
    (should (= 2 (backpack--queued-package-count)))))

(ert-deftest backpack-sync-format-final-progress-separates-dependencies ()
  "The closing line separates declared packages from dependencies."
  (should (equal (backpack--format-final-progress 112 112 78)
                 "Installing packages... [112/112] Done! (78 declared, 34 dependencies)"))
  (should (equal (backpack--format-final-progress 5 5 5)
                 "Installing packages... [5/5] Done!"))
  ;; Failures keep the split absent when nothing was pulled in.
  (should (equal (backpack--format-final-progress 3 4 4)
                 "Installing packages... [3/4] Done!")))

;;; Build identity and native compilation cache

(defun backpack-sync-test--eln-version-dir (root name)
  "Create a native compilation version directory NAME under cache ROOT.
It holds one dummy unit so existence of the tree can be asserted."
  (let ((dir (expand-file-name (concat name "/") root)))
    (make-directory dir t)
    (with-temp-file (expand-file-name "foo-0123abcd-0123abcd.eln" dir)
      (insert "not a real unit"))
    dir))

(defun backpack-sync-test--call-with-eln-cache (fn)
  "Call FN with ROOT bound to a throwaway `native-comp-eln-load-path'."
  (let* ((root (make-temp-file "backpack-eln-" t))
         (native-comp-eln-load-path (list root)))
    (unwind-protect
        (funcall fn root)
      (delete-directory root t))))

(ert-deftest backpack-sync-build-identity-records-native-abi-dir ()
  "The recorded build identity names the native compilation ABI directory.
`emacs-version' plus `system-configuration-features' cannot tell two builds of
the same version apart, and Emacs only reads units from the ABI directory."
  (skip-unless (backpack--eln-abi-dir))
  (let ((identity (backpack--build-identity))
        (description (backpack--build-identity-description
                      (backpack--build-identity))))
    (should (equal (plist-get identity :emacs-version) emacs-version))
    (should (equal (plist-get identity :eln-dir) (backpack--eln-abi-dir)))
    (should (string-match-p (regexp-quote (backpack--eln-abi-dir)) description))
    (should (string-match-p (regexp-quote emacs-version) description)))
  (should (equal "unknown" (backpack--build-identity-description nil))))

(ert-deftest backpack-sync-build-version-without-eln-dir-forces-one-rebuild ()
  "A state file written before `:eln-dir' existed never matches."
  (skip-unless (backpack--eln-abi-dir))
  (let* ((root (make-temp-file "backpack-state-" t))
         (backpack--build-version-file
          (expand-file-name "build-version.eld" root)))
    (unwind-protect
        (progn
          (with-temp-file backpack--build-version-file
            (insert ";; -*- lisp-data -*-\n")
            (prin1 (list :emacs-version emacs-version
                         :features system-configuration-features)
                   (current-buffer)))
          (should (backpack--build-version-changed-p))
          (backpack--build-version-write)
          (should-not (backpack--build-version-changed-p)))
      (delete-directory root t))))

(ert-deftest backpack-sync-clear-native-cache-keeps-only-current-abi-dir ()
  "Trees of another version or another build of this version are removed."
  (skip-unless (backpack--eln-abi-dir))
  (backpack-sync-test--call-with-eln-cache
   (lambda (root)
     (let ((current (backpack-sync-test--eln-version-dir
                     root (backpack--eln-abi-dir))))
       (backpack-sync-test--eln-version-dir root "31.1-deadbeef")
       (backpack-sync-test--eln-version-dir root "30.1-cafebabe")
       ;; Names that are not version directories are never candidates.
       (with-temp-file (expand-file-name "README" root)
         (insert "keep me"))
       (backpack--clear-native-compile-cache)
       (should (file-directory-p current))
       (should (file-exists-p
                (expand-file-name "foo-0123abcd-0123abcd.eln" current)))
       (should-not (file-exists-p (expand-file-name "31.1-deadbeef" root)))
       (should-not (file-exists-p (expand-file-name "30.1-cafebabe" root)))
       (should (file-exists-p (expand-file-name "README" root)))))))

(ert-deftest backpack-sync-clear-native-cache-include-current-drops-own-units ()
  "A forced rebuild also drops this ABI directory, because names persist."
  (skip-unless (backpack--eln-abi-dir))
  (backpack-sync-test--call-with-eln-cache
   (lambda (root)
     (let ((current (backpack-sync-test--eln-version-dir
                     root (backpack--eln-abi-dir))))
       (backpack--clear-native-compile-cache t)
       (should-not (file-exists-p current))))))

(ert-deftest backpack-sync-finalize-prunes-dead-caches-even-when-build-matches ()
  "Pruning is unconditional; the identity is written only on a change."
  (skip-unless (backpack--eln-abi-dir))
  (backpack-sync-test--call-with-eln-cache
   (lambda (root)
     (let ((current (backpack-sync-test--eln-version-dir
                     root (backpack--eln-abi-dir)))
           (wrote nil))
       (backpack-sync-test--eln-version-dir root "31.1-deadbeef")
       (cl-letf (((symbol-function 'backpack-sync-mode-p) (lambda () t))
                 ((symbol-function 'backpack--build-version-mismatch-p)
                  (lambda () nil))
                 ((symbol-function 'backpack--build-version-write)
                  (lambda () (setq wrote t))))
         (backpack--finalize-build-version nil))
       (should-not (file-exists-p (expand-file-name "31.1-deadbeef" root)))
       (should (file-directory-p current))
       (should-not wrote)))))

(ert-deftest backpack-sync-finalize-clears-current-units-on-build-change ()
  "A changed build clears this ABI directory and records the new identity."
  (skip-unless (backpack--eln-abi-dir))
  (backpack-sync-test--call-with-eln-cache
   (lambda (root)
     (let ((current (backpack-sync-test--eln-version-dir
                     root (backpack--eln-abi-dir)))
           (wrote nil))
       (cl-letf (((symbol-function 'backpack-sync-mode-p) (lambda () t))
                 ((symbol-function 'backpack--build-version-mismatch-p)
                  (lambda () t))
                 ((symbol-function 'backpack--build-version-write)
                  (lambda () (setq wrote t)))
                 ((symbol-function 'elpaca-q<-elpacas) (lambda (_) nil)))
         (backpack--finalize-build-version nil))
       (should-not (file-exists-p current))
       (should wrote)))))

(provide 'backpack-sync-test)
;;; backpack-sync.el ends here
