;;; backpack-sync.el --- Package synchronisation (build/activate) for Backpack  -*- lexical-binding: t; -*-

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

;; Elpaca install/build/ensure, mode-based setup, sync-mode form
;; filtering, and gc-mode advice.  `backpack ensure' and `backpack gc'
;; both depend on this module.

;;; Code:

;;; Variables defined in backpack.el (declared here for byte-compiler)

(defvar backpack-mode 'normal
  "Current operating mode for Backpack.  Set before this file is loaded.")

(defvar backpack-emacs-dir nil
  "The path of the currently loaded Emacs configuration.")

(defvar backpack-nonessential-dir nil
  "Location where Backpack stores nonessential files.")

(defvar backpack-user-dir nil
  "Location of the user's private configuration.")

(defvar backpack--package-ref-state-file nil
  "Single `.eld' state file containing refs for all Elpaca packages.")

(defvar backpack--build-version-file nil
  "`.eld' state file recording the Emacs version that built the packages.")

(defvar backpack--elpaca-source-stamp-file nil
  "`.eld' state file recording the vendored Elpaca sources in the cache.")

(defvar backpack--native-module-builders nil
  "Alist of (PACKAGE . BUILDER) declarations from `:native-module'.")

(defvar leaf-keywords)

(declare-function leaf-insert-list-before "leaf-keywords")

(require 'backpack-platform)

(require 'backpack-native-comp)

(require 'subr-x)

(declare-function backpack-sync-mode-p "backpack")

(declare-function backpack-normal-mode-p "backpack")

(declare-function backpack-gc-mode-p "backpack-gc")

(declare-function backpack--gc-collect-package "backpack-gc")

(declare-function backpack-load-gear-files "backpack")

;;; Packages that should be activated even in sync mode

(defvar backpack--enable-on-sync-packages nil
  "List of package symbols that should be activated even in sync mode.
This is useful for packages like treesit-auto that need to be active
during sync to install tree-sitter grammars.")

(defmacro backpack-enable-on-sync! (&rest packages)
  "Mark PACKAGES to be activated even in sync mode.
Call this macro BEFORE the leaf declaration for packages that need
to be active during sync (e.g., for installing tree-sitter grammars).

Example:
\(backpack-enable-on-sync! treesit-auto)
\(leaf treesit-auto
:ensure t
:config ...)"
  (declare (debug (&rest sexp)))
  `(dolist (pkg ',packages)
     (cl-pushnew pkg backpack--enable-on-sync-packages)))

(defun backpack--activate-package (package-name)
  "Manually activate PACKAGE-NAME by loading its autoloads.
This is used in sync mode for packages marked with `backpack-enable-on-sync!'."
  (let* ((build-dir (expand-file-name (symbol-name package-name) elpaca-builds-directory))
         (autoloads-file (expand-file-name
                          (format "%s-autoloads.el" package-name)
                          build-dir)))
    (if (not (file-exists-p build-dir))
        (message "Backpack: WARNING - build dir for %s does not exist" package-name)
      (add-to-list 'load-path build-dir)
      (if (not (file-exists-p autoloads-file))
          (message "Backpack: WARNING - autoloads for %s not found" package-name)
        (load autoloads-file nil t)
        (condition-case err
            (require package-name)
          (error
           (message "Backpack: Failed to require %s: %S" package-name err)))))))

(defun backpack--activate-enable-on-sync-packages ()
  "Activate all packages marked with `backpack-enable-on-sync!'.
This should be called after packages are built but before their config runs."
  (dolist (pkg backpack--enable-on-sync-packages)
    (message "Backpack: Activating package for sync: %s" pkg)
    (backpack--activate-package pkg)))

;;; Build steps for each mode

(defun backpack--elpaca-skip-activate-in-sync (orig-fn e)
  "Advice to skip `elpaca-activate' during sync mode (`backpack ensure').
Packages are built but not activated in sync mode; activation happens
in normal mode.  Replaces the old `backpack--sync-build-steps' list, which
excluded `elpaca--activate-package' in the pre-generic elpaca API.
ORIG-FN is called with E outside sync mode."
  (if (backpack-sync-mode-p)
      (elpaca-continue e)
    (funcall orig-fn e)))

;;; Elpaca installation from base-packages

(defvar elpaca-installer-version 0.12)
(defvar elpaca-directory (expand-file-name "elpaca/" backpack-nonessential-dir))
(defvar elpaca-builds-directory (expand-file-name "builds/" elpaca-directory))
(defvar elpaca-sources-directory (expand-file-name "sources" elpaca-directory))

;; Location of elpaca in base-packages (bundled with Backpack)
(defvar backpack--elpaca-source-dir
  (expand-file-name "base-packages/elpaca/" backpack-emacs-dir)
  "Location of the bundled elpaca source in base-packages.")

(defun backpack--copy-directory-recursively (source dest)
  "Copy SOURCE directory recursively to DEST using pure Emacs Lisp.
This is platform-agnostic and doesn't rely on external tools."
  (unless (file-exists-p dest)
    (make-directory dest t))
  (dolist (file (directory-files source t "^[^.]"))
    (let ((dest-file (expand-file-name (file-name-nondirectory file) dest)))
      (cond
       ((file-directory-p file)
        (backpack--copy-directory-recursively file dest-file))
       (t
        (copy-file file dest-file t))))))

(defun backpack--elpaca-repo-dir ()
  "Return the elpaca source checkout directory path."
  (expand-file-name "elpaca/" elpaca-sources-directory))

(defun backpack--elpaca-build-dir ()
  "Return the elpaca build directory path."
  (expand-file-name "elpaca/" elpaca-builds-directory))

(defun backpack--org-build-elpaca-dir ()
  "Return a usable Elpaca source directory for Org's build helper."
  (let* ((entry (and (featurep 'elpaca) (elpaca-get 'elpaca)))
         (entry-dir (when entry
                      (condition-case nil
                          (elpaca<-source-dir entry)
                        (error nil))))
         (fallback-dir (backpack--elpaca-repo-dir)))
    (or (and entry-dir
             (file-readable-p (expand-file-name "elpaca-process.el" entry-dir))
             entry-dir)
        (and (file-readable-p (expand-file-name "elpaca-process.el" fallback-dir))
             fallback-dir)
        (error "Backpack: cannot locate Elpaca's elpaca-process.el for the Org build"))))

(defun backpack--elpaca-menu-org-build-around (orig-fn e)
  "Call ORIG-FN for E with a usable Elpaca source entry.
The Org menu build helper only reads `elpaca<-source-dir' from the
entry returned by `elpaca-get' for `elpaca'."
  (let* ((source-dir (backpack--org-build-elpaca-dir))
         (entry (elpaca<--create :id 'elpaca :package "elpaca"
                                 :source-dir source-dir))
         (original-get (symbol-function 'elpaca-get)))
    (cl-letf (((symbol-function 'elpaca-get)
               (lambda (id)
                 (if (eq id 'elpaca)
                     entry
                   (funcall original-get id)))))
             (funcall orig-fn e))))

(defun backpack--elpaca-installed-p ()
  "Return non-nil if elpaca is already installed in the expected location."
  (let ((repo-dir (backpack--elpaca-repo-dir)))
    (and (file-exists-p repo-dir)
         (file-exists-p (expand-file-name "elpaca.el" repo-dir)))))

(defun backpack--install-elpaca-from-base-packages ()
  "Copy elpaca from base-packages to elpaca-sources-directory.
This uses the bundled elpaca instead of cloning from the internet.
The vendored fingerprint is stamped afterwards so later runs can tell
whether the cached copy still matches the submodule."
  (let ((repo-dir (backpack--elpaca-repo-dir)))
    (message "Backpack: Installing elpaca from base-packages...")
    (make-directory elpaca-sources-directory t)
    (backpack--copy-directory-recursively backpack--elpaca-source-dir repo-dir)
    (backpack--elpaca-source-stamp-write (backpack--elpaca-vendored-fingerprint))
    (message "Backpack: Elpaca source copied to %s" repo-dir)))

(defun backpack--build-elpaca ()
  "Build elpaca: byte-compile and generate autoloads.
This replicates what the elpaca installer does but without cloning."
  (let* ((repo-dir (backpack--elpaca-repo-dir))
         (build-dir (backpack--elpaca-build-dir))
         (default-directory repo-dir))
    (message "Backpack: Building elpaca...")
    (let ((emacs-exe (concat invocation-directory invocation-name)))
      (call-process emacs-exe nil nil nil
                    "-Q" "-L" "." "--batch"
                    "--eval" "(byte-recompile-directory \".\" 0 'force)"))
    (add-to-list 'load-path repo-dir)
    (require 'elpaca)
    (elpaca-generate-autoloads "elpaca" repo-dir)
    (make-directory build-dir t)
    (dolist (file (directory-files repo-dir t "\\.elc?\\'"))
      (let ((dest (expand-file-name (file-name-nondirectory file) build-dir)))
        (unless (file-exists-p dest)
          (if backpack--system-windows-p
              (copy-file file dest t)
            (if (fboundp 'make-symbolic-link)
                (condition-case nil
                    (make-symbolic-link file dest)
                  (error (copy-file file dest t)))
              (copy-file file dest t))))))
    (message "Backpack: Elpaca built successfully")))

(defun backpack--elpaca-vendored-fingerprint (&optional directory)
  "Return a fingerprint of the vendored Elpaca sources in DIRECTORY.
DIRECTORY defaults to `backpack--elpaca-source-dir'.  The fingerprint is a
sorted list of (FILE SIZE MODIFICATION-TIME) triples, one per `.el' file, so
comparing it costs a handful of `file-attributes' calls instead of reading
every source file at startup.  Return nil when DIRECTORY is missing."
  (let ((directory (or directory backpack--elpaca-source-dir)))
    (when (file-directory-p directory)
      (sort (mapcar (lambda (file)
                      (let ((attributes (file-attributes file)))
                        (list (file-name-nondirectory file)
                              (file-attribute-size attributes)
                              (file-attribute-modification-time attributes))))
                    (directory-files directory t "\\.el\\'"))
            (lambda (a b) (string< (car a) (car b)))))))

(defun backpack--elpaca-source-stamp-read ()
  "Return the fingerprint recorded for the cached Elpaca copy.
Return nil when the stamp is absent or unreadable."
  (when (and backpack--elpaca-source-stamp-file
             (file-exists-p backpack--elpaca-source-stamp-file))
    (condition-case nil
        (with-temp-buffer
          (insert-file-contents backpack--elpaca-source-stamp-file)
          (let ((state (read (current-buffer))))
            (when (and (proper-list-p state)
                       (listp (plist-get state :fingerprint)))
              (plist-get state :fingerprint))))
      (error nil))))

(defun backpack--elpaca-source-stamp-write (&optional fingerprint)
  "Record FINGERPRINT, defaulting to the vendored sources' fingerprint."
  (unless backpack--elpaca-source-stamp-file
    (error "Backpack Elpaca source stamp file is not configured"))
  (let ((fingerprint (or fingerprint
                          (backpack--elpaca-vendored-fingerprint))))
    (make-directory (file-name-directory backpack--elpaca-source-stamp-file) t)
    (with-temp-file backpack--elpaca-source-stamp-file
      (insert ";; -*- lisp-data -*-\n")
      (insert ";; Vendored Elpaca sources copied into the cache.\n")
      (insert ";; Auto-generated -- do not edit.\n")
      (prin1 (list :fingerprint fingerprint
                   :recorded-at (format-time-string "%Y-%m-%d %H:%M:%S"))
             (current-buffer))
      (insert "\n"))
    fingerprint))

(defun backpack--elpaca-source-stale-p ()
  "Return non-nil when the cached Elpaca copy ignores the vendored sources.
A missing stamp counts as stale so the first `backpack ensure' after this
feature was added refreshes the copy once, mirroring how
`backpack--build-version-file' forces a single rebuild when absent."
  (let ((fingerprint (backpack--elpaca-vendored-fingerprint)))
    (and fingerprint
         (not (equal fingerprint (backpack--elpaca-source-stamp-read))))))

(defun backpack--refresh-elpaca-from-base-packages ()
  "Rebuild the cached Elpaca from the vendored `base-packages/elpaca'.
The cached source and build directories are deleted first so files that no
longer exist upstream cannot linger as stale features; the vendored copy is
then installed (which stamps its fingerprint) and byte-compiled."
  (let ((repo-dir (backpack--elpaca-repo-dir))
        (build-dir (backpack--elpaca-build-dir)))
    (message "Backpack: Elpaca changed in base-packages, refreshing the cached copy")
    (when (file-exists-p repo-dir)
      (delete-directory repo-dir t))
    (when (file-exists-p build-dir)
      (delete-directory build-dir t))
    (backpack--install-elpaca-from-base-packages)
    (backpack--build-elpaca)))

(defun backpack--ensure-elpaca ()
  "Ensure elpaca is installed and built from base-packages.
In sync mode, refresh the cached copy when the vendored submodule changed
and build it when needed.  In normal mode, just load the existing build and
warn when it is behind the vendored sources."
  (let* ((repo-dir (backpack--elpaca-repo-dir))
         (build-dir (backpack--elpaca-build-dir))
         (autoloads (expand-file-name "elpaca-autoloads.el" build-dir)))
    (cond
     ((backpack-sync-mode-p)
      (cond
       ((not (backpack--elpaca-installed-p))
        (backpack--install-elpaca-from-base-packages)
        (backpack--build-elpaca))
       ((backpack--elpaca-source-stale-p)
        (backpack--refresh-elpaca-from-base-packages))
       ((not (file-exists-p autoloads))
        (backpack--build-elpaca)))
      (add-to-list 'load-path build-dir)
      (require 'elpaca-autoloads nil t))
     ((file-exists-p autoloads)
      (when (backpack--elpaca-source-stale-p)
        (display-warning
         'backpack
         "Elpaca changed in base-packages but the cached copy is older.  Run 'backpack ensure' to refresh it."
         :warning))
      (add-to-list 'load-path build-dir)
      (require 'elpaca-autoloads nil t))
     ((file-exists-p repo-dir)
      (add-to-list 'load-path repo-dir)
      (when (file-exists-p (expand-file-name "elpaca-autoloads.el" repo-dir))
        (load (expand-file-name "elpaca-autoloads.el" repo-dir) nil t)))
     (t
      (when (backpack-normal-mode-p)
        (display-warning 'backpack
                         "Elpaca is not installed. Run 'backpack ensure' first."
                         :error))))))

;;; Native module builder declarations

(defun backpack--register-native-module-leaf-keyword ()
  "Register Backpack's `:native-module' Leaf keyword before `:elpaca'."
  (unless (plist-member leaf-keywords :native-module)
    (setq leaf-keywords
          (leaf-insert-list-before
           leaf-keywords :elpaca
           (list :native-module
                 '`((backpack--native-module-register ',leaf--name
                                                      ',leaf--value
                                                      ',leaf--raw)
                    ,@leaf--body))))))

(defun backpack--native-module-register (leaf-name callback-values leaf-raw)
  "Register the single CALLBACK-VALUES builder for LEAF-NAME.
LEAF-RAW is Leaf's normalized full keyword plist; it must contain exactly
one `:elpaca' recipe so the builder can be associated with its package.
This function only records the declaration; it never invokes the builder."
  (let* ((orders (plist-get leaf-raw :elpaca))
         (order (and (proper-list-p orders)
                     (= (length orders) 1)
                     (car orders)))
         (package (cond ((symbolp order) order)
                        ((consp order) (car-safe order))))
         (builder (and (proper-list-p callback-values)
                       (= (length callback-values) 1)
                       (car callback-values))))
    (unless (and package (symbolp package) (symbolp builder) builder)
      (error "Backpack :native-module in leaf %s requires one callback and exactly one :ensure package"
             leaf-name))
    (let ((registered (assq package backpack--native-module-builders)))
      (cond
       ((null registered)
        (push (cons package builder) backpack--native-module-builders))
       ((eq builder (cdr registered))
        nil)
       (t
        (error "Backpack :native-module has multiple builders for package %s"
               package))))))

;;; Installed package ref registry

(defun backpack--package-ref-read-state ()
  "Read the single package-ref state file, or return nil when absent/invalid."
  (when (and backpack--package-ref-state-file
             (file-exists-p backpack--package-ref-state-file))
    (condition-case nil
        (with-temp-buffer
          (insert-file-contents backpack--package-ref-state-file)
          (let ((state (read (current-buffer))))
            (when (and (proper-list-p state)
                       (cl-every (lambda (entry)
                                   (and (consp entry)
                                        (symbolp (car entry))
                                        (listp (cdr entry))))
                                 state))
              state)))
      (error nil))))

(defun backpack--package-ref-transition (elpaca)
  "Return installed and requested refs for ELPACA before queue commit.
The old ref comes from Backpack's state; the new ref comes from ELPACA's
current recipe.  This is read-only: the queue finish hook commits the new
ref only after the package succeeds."
  (let* ((package (elpaca<-id elpaca))
         (entry (assq package (backpack--package-ref-read-state)))
         (installed-ref (plist-get (cdr entry) :ref))
         (new-ref (plist-get (elpaca<-recipe elpaca) :ref)))
    (list :old-ref installed-ref :new-ref new-ref)))

(defun backpack--package-ref-pending-p (package requested-ref)
  "Return non-nil when PACKAGE's last successful build used another ref.
The state file only records refs of packages whose queue entry reached
`finished', so a run that failed -- its own build or a dependency's --
leaves the previous ref (or none) in place.  Without this check a package
whose checkout had already moved to REQUESTED-REF before the failure would
not be retried on the next `backpack ensure': the checkout matches, its
build directory is stale, and nothing forces it to be rebuilt."
  (when (and package requested-ref)
    (let* ((sym (if (symbolp package) package (intern package)))
           (record (assq sym (backpack--package-ref-read-state)))
           (installed-ref (plist-get (cdr record) :ref)))
      (and (stringp installed-ref)
           (not (string= installed-ref requested-ref))))))

(defun backpack--package-ref-write-state (state)
  "Write all package refs in STATE to Backpack's single state file."
  (unless backpack--package-ref-state-file
    (error "Backpack package ref state file is not configured"))
  (make-directory (file-name-directory backpack--package-ref-state-file) t)
  (with-temp-file backpack--package-ref-state-file
    (insert ";; -*- lisp-data -*-\n")
    (insert ";; Declared package refs tracked by Backpack.\n")
    (insert ";; Auto-generated -- do not edit.\n")
    (prin1 state (current-buffer))
    (insert "\n")))

(defun backpack--package-ref-record-queue (queue)
  "Record declared refs for successfully finished packages in QUEUE.
Update the shared state file once after processing the whole queue."
  (let ((state (backpack--package-ref-read-state))
        changed)
    (dolist (entry (elpaca-q<-elpacas queue))
      (let* ((elpaca (cdr entry))
             (package (elpaca<-id elpaca))
             (ref (plist-get (elpaca<-recipe elpaca) :ref)))
        (when (and (eq (elpaca<-status elpaca) 'finished)
                   (symbolp package)
                   (stringp ref)
                   (not (string-empty-p ref)))
          (let* ((record (assq package state))
                 (installed-ref (plist-get (cdr record) :ref)))
            (unless (equal ref installed-ref)
              (if record
                  (setcdr record (list :old-ref installed-ref :ref ref))
                (push (cons package (list :old-ref nil :ref ref)) state))
              (setq changed t))))))
    (when changed
      (backpack--package-ref-write-state state))))

;;; Build version registry

(defvar backpack--build-version-mismatch 'unset
  "Cached Emacs build check for the current package queue.
`unset' means the check has not run yet in this session.")

(defun backpack--build-identity ()
  "Return a plist identifying the Emacs build that compiled the packages.
`emacs-version' alone cannot tell two builds of the same version apart -- a
PGTK build and an X11 build of 31.1, for instance -- and their `.elc' and
`.eln' artifacts are not interchangeable.  `system-configuration-features'
records the configure-time feature list, which differs between such builds,
and `:eln-dir' (see `backpack--eln-abi-dir') records the native compilation
ABI directory, which differs even when the feature list does not."
  (list :emacs-version emacs-version
        :features system-configuration-features
        :eln-dir (backpack--eln-abi-dir)))

(defun backpack--build-identity-description (identity)
  "Return a short human-readable description of build IDENTITY.
IDENTITY is a plist as returned by `backpack--build-identity', or nil."
  (if (null (plist-get identity :emacs-version))
      "unknown"
    (format "Emacs %s, native ABI %s"
            (plist-get identity :emacs-version)
            (or (plist-get identity :eln-dir) "none"))))

(defun backpack--build-version-read ()
  "Return the build identity recorded in `backpack--build-version-file'.
Returns nil when the file is absent or unreadable, which callers treat as
a build mismatch.  State files written before a field was added (first
`:features', later `:eln-dir') come back without it, so they never match and
force exactly one rebuild."
  (when (and backpack--build-version-file
             (file-exists-p backpack--build-version-file))
    (condition-case nil
        (with-temp-buffer
          (insert-file-contents backpack--build-version-file)
          (let ((state (read (current-buffer))))
            (when (and (proper-list-p state)
                       (stringp (plist-get state :emacs-version)))
              (list :emacs-version (plist-get state :emacs-version)
                    :features (plist-get state :features)
                    :eln-dir (plist-get state :eln-dir)))))
      (error nil))))

(defun backpack--build-version-write ()
  "Record the current Emacs build identity in `backpack--build-version-file'."
  (unless backpack--build-version-file
    (error "Backpack build version file is not configured"))
  (make-directory (file-name-directory backpack--build-version-file) t)
  (with-temp-file backpack--build-version-file
    (insert ";; -*- lisp-data -*-\n")
    (insert ";; Emacs build that compiled the installed packages.\n")
    (insert ";; Auto-generated -- do not edit.\n")
    (prin1 (backpack--build-identity) (current-buffer))
    (insert "\n"))
  (setq backpack--build-version-mismatch 'unset))

(defun backpack--build-version-changed-p ()
  "Return non-nil when the packages were built by another Emacs build.
A missing state file counts as a change so the first `backpack ensure'
after this feature was added rebuilds everything once."
  (not (equal (backpack--build-version-read) (backpack--build-identity))))

(defun backpack--build-version-mismatch-p ()
  "Return non-nil when packages must be rebuilt for a new Emacs build.
The check is cached for the current queue and logs a single message."
  (when (eq backpack--build-version-mismatch 'unset)
    (setq backpack--build-version-mismatch (backpack--build-version-changed-p))
    (when backpack--build-version-mismatch
      (message "Backpack: packages were built by a different Emacs build (%s), rebuilding with %s"
               (backpack--build-identity-description (backpack--build-version-read))
               (backpack--build-identity-description (backpack--build-identity)))))
  backpack--build-version-mismatch)

(defun backpack--native-module-builder-for-recipe (recipe)
  "Return the registered native module builder for RECIPE, if any."
  (let ((package (plist-get recipe :package)))
    (when package
      (cdr (assq (if (symbolp package) package (intern package))
                 backpack--native-module-builders)))))

(defun backpack--native-module-build-step (elpaca)
  "Run ELPACA's registered native module builder as its final build step."
  (let* ((package (elpaca<-id elpaca))
         (builder (cdr (assq package backpack--native-module-builders))))
    (unless builder
      (error "No :native-module builder registered for package %s" package))
    (unless module-file-suffix
      (error "Package %s declares a native module, but this Emacs lacks dynamic module support"
             package))
    (unless (functionp builder)
      (error "Native module builder %S for package %s is not defined"
             builder package))
    (let ((context
           (append (list :package package
                         :source-dir (elpaca<-source-dir elpaca)
                         :build-dir (elpaca<-build-dir elpaca)
                         :module-file-suffix module-file-suffix
                         :emacs-version emacs-version
                         :system-type system-type)
                   (backpack--package-ref-transition elpaca))))
      (elpaca-note elpaca (format "Running native module builder %s" builder))
      (funcall builder context))
    (elpaca-continue elpaca)))

(defun backpack-process-call (directory program &rest args)
  "Run PROGRAM with ARGS in DIRECTORY and return a result plist.
The result has :status, :stdout, and :stderr keys.  This is Backpack's
process facade for package builders; gears should not call Elpaca's process
functions directly."
  (unless (and (stringp directory) (file-directory-p directory))
    (error "Backpack process directory does not exist: %s" directory))
  (let ((default-directory directory))
    (condition-case err
        (let* ((result (apply #'elpaca-process-call program args))
               (status (car-safe result)))
          (if (numberp status)
              (list :status status
                    :stdout (or (nth 1 result) "")
                    :stderr (or (nth 2 result) ""))
            (list :status nil :stdout "" :stderr (format "%S" result))))
      (error
       (list :status nil :stdout ""
             :stderr (error-message-string err))))))

;;; Package ref change detection

(defun backpack--package-repo-dir (recipe)
  "Return RECIPE's git checkout directory, or nil when it cannot be determined.
Elpaca names checkouts after the repository rather than the package, so
`elpaca-git-repo-dir' is authoritative.  That function lives in `elpaca-git',
which Elpaca only loads *after* normalizing recipes (see `elpaca<-create'),
hence the on-demand `require'."
  (when-let* ((package (plist-get recipe :package)))
    (require 'elpaca-git nil t)
    (or (and (fboundp 'elpaca-git-repo-dir)
             (condition-case nil
                 (elpaca-git-repo-dir recipe)
               (error nil)))
        (expand-file-name (if (symbolp package) (symbol-name package) package)
                          elpaca-sources-directory))))

(defun backpack--ref-needs-update-p (repo-dir requested-ref)
  "Return non-nil if REPO-DIR's HEAD doesn't match REQUESTED-REF.
REQUESTED-REF can be a commit hash, tag, or branch name.
Uses `elpaca-process-call' for cross-platform git invocation."
  (when (and repo-dir requested-ref (file-exists-p repo-dir))
    (let ((default-directory repo-dir))
      (condition-case nil
          (let ((current-rev (string-trim
                              (cadr (elpaca-process-call "git" "rev-parse" "HEAD")))))
            (not (or (string-prefix-p requested-ref current-rev)
                     (string-prefix-p current-rev requested-ref)
                     (let ((resolved (elpaca-process-call "git" "rev-parse" requested-ref)))
                       (and (eq (car resolved) 0)
                            (string= current-rev
                                     (string-trim (cadr resolved))))))))
        (error t)))))

(defun backpack--recipe-force-rebuild-on-ref-change (recipe)
  "Modify RECIPE for ref changes and its registered native builder.
In sync mode, force a source/build refresh when the requested :ref differs
from the checked out commit, and force a recompile when the packages were
built by another Emacs version (see `backpack--build-version-file').  If
RECIPE has a `:native-module' builder, append its runner as a `:last'
substitution so it runs for both new and pre-built packages.  Preserve
recipe-declared :build rules in either case."
  (when (backpack-sync-mode-p)
    (let* ((package (plist-get recipe :package))
           (requested-ref (plist-get recipe :ref))
           (declared-build (plist-get recipe :build))
           (native-builder (backpack--native-module-builder-for-recipe recipe))
           (repo-dir (backpack--package-repo-dir recipe))
           (ref-changed (and requested-ref
                             (or (backpack--ref-needs-update-p repo-dir requested-ref)
                                 ;; The checkout is already on REQUESTED-REF when
                                 ;; a previous run failed after fetching it, so
                                 ;; the state still holds the old ref.  Keep
                                 ;; such packages pending instead of leaving a
                                 ;; stale build directory behind.
                                 (backpack--package-ref-pending-p
                                  package requested-ref))))
           (version-changed (backpack--build-version-mismatch-p))
           rules)
      ;; A built package whose checkout was not found cannot be verified; say so
      ;; instead of silently keeping a stale ref (see `backpack--package-repo-dir').
      (when (and requested-ref
                 (not ref-changed)
                 (not (and repo-dir (file-exists-p repo-dir)))
                 (backpack--package-built-p package))
        (message "Backpack: cannot verify the ref of '%s', no checkout at %s"
                 package repo-dir))
      (when ref-changed
        (message "Backpack: Ref changed for '%s', will fetch and rebuild" package))
      (when (or ref-changed version-changed)
        ;; A version change only needs the compile steps: the checkout is
        ;; already at the pinned ref, so skip the git fetch/checkout steps.
        ;; `elpaca-source' must still run before `elpaca-queue-dependencies'
        ;; on a fresh install: that step is what prepends the clone steps when
        ;; the checkout does not exist yet, and dependency inspection reads the
        ;; package's source files.
        (setq rules (list '(:not elpaca-source elpaca-queue-dependencies elpaca-activate)
                          (if ref-changed
                              '(:first elpaca-source
                                       elpaca-git--fetch
                                       elpaca-git--checkout-ref
                                       elpaca-queue-dependencies
                                       elpaca-check-version
                                       elpaca-build-link
                                       elpaca-build-autoloads
                                       elpaca-build-compile
                                       elpaca-build-docs)
                            '(:first elpaca-source
                                     elpaca-queue-dependencies
                                     elpaca-check-version
                                     elpaca-build-link
                                     elpaca-build-autoloads
                                     elpaca-build-compile
                                     elpaca-build-docs)))))
      ;; If we modify :build, carry through the recipe's own rules, including
      ;; native/external build steps such as pdf-tools' epdfinfo compilation.
      (when (and declared-build (or ref-changed version-changed native-builder))
        (setq rules
              (append rules
                      (if (keywordp (car-safe declared-build))
                          (list declared-build)
                        declared-build))))
      (when native-builder
        (setq rules (append rules
                            '((:last backpack--native-module-build-step)))))
      (when rules `(:build ,rules)))))

(defun backpack--package-built-p (package)
  "Return non-nil when PACKAGE already has a build directory.
PACKAGE may be a symbol or a string, as `:package' reaches Backpack in both
shapes depending on the stage of the Elpaca pipeline."
  (when package
    (file-exists-p (expand-file-name (if (symbolp package)
                                         (symbol-name package)
                                       package)
                                     elpaca-builds-directory))))

(defun backpack--recipe-skip-unbuilt-in-normal-mode (recipe)
  "Modify RECIPE to skip building in normal mode if package isn't already built.
Returns a plist with :build set to activation-only steps for unbuilt packages."
  (when (backpack-normal-mode-p)
    (let ((package (plist-get recipe :package)))
      (unless (backpack--package-built-p package)
        (message "Backpack: Package '%s' is not installed. Run 'backpack ensure'." package)
        '(:build nil)))))

;;; Native compilation cache

(defconst backpack--native-comp-dir-regexp
  "\\`[0-9]+\\.[0-9.]*-[0-9a-f]+\\'"
  "Shape of a native compilation version directory, e.g. `31.1-61dc0820'.
Only names of this shape are candidates for deletion, so a cache directory
holding unrelated files is never touched wholesale.")

(defun backpack--native-comp-cache-dirs (&optional include-current)
  "Return native compilation cache directories this Emacs cannot read.
Only writable entries of `native-comp-eln-load-path' are inspected, so
system-wide read-only directories are left alone, and only directories shaped
like `backpack--native-comp-dir-regexp' are considered, so a cache directory
holding anything else is never touched wholesale.

A unit is looked up solely under `comp-native-version-dir', so a directory
named anything else -- another Emacs version, or another build of this same
version -- is dead weight.  With INCLUDE-CURRENT the current ABI directory is
returned as well; see `backpack--clear-native-compile-cache' for when that is
required."
  (let ((current (backpack--eln-abi-dir)))
    (cl-loop for dir in (and (boundp 'native-comp-eln-load-path)
                             (bound-and-true-p native-comp-eln-load-path))
             when (and (stringp dir)
                       (file-directory-p dir)
                       (file-writable-p dir))
             append (cl-loop
                     for sub in (directory-files
                                 dir t backpack--native-comp-dir-regexp)
                     when (and (file-directory-p sub)
                               (not (file-symlink-p sub))
                               (or include-current
                                   (null current)
                                   (not (string=
                                         (directory-file-name sub)
                                         (directory-file-name
                                          (expand-file-name current dir))))))
                     collect sub))))

(defun backpack--clear-native-compile-cache (&optional include-current)
  "Delete native compilation units this Emacs will never load.
The candidates are `backpack--native-comp-cache-dirs', so the safety rules live
there.  They are removed on every call, not only when the recorded build
changed: they accumulate one more unusable tree per rebuild and are never read
(see `backpack--eln-abi-dir').

With INCLUDE-CURRENT also delete the current ABI directory, which is required
when the packages themselves are recompiled: `comp-lookup-eln' resolves a unit
by name only, so the previous `.eln' of a freshly rebuilt `.elc' would still be
found and loaded."
  (dolist (sub (backpack--native-comp-cache-dirs include-current))
    (message "Backpack: removing unusable native compilation cache %s" sub)
    (condition-case err
        (delete-directory sub t)
      (error
       (message "Backpack: could not remove %s: %s"
                sub (error-message-string err))))))

(defun backpack--finalize-build-version (queue)
  "Record the Emacs build after QUEUE finishes and prune dead `.eln' trees.
Unusable native compilation caches are removed on every sync run, whether or
not the build changed, so repeated `backpack ensure' runs never leave a tree
that this Emacs cannot read behind.  When the build did change the current
cache goes too, because the packages are recompiled and a stale unit would
still be found by name; the new identity is recorded only when no queued
package failed, so a failed rebuild is retried on the next `backpack ensure'.
Called from `elpaca-queue-finish-functions' in sync mode."
  (when (backpack-sync-mode-p)
    (let ((changed (backpack--build-version-mismatch-p)))
      (backpack--clear-native-compile-cache (and changed t))
      (when (and changed
                 (not (cl-some (lambda (entry)
                                 (memq (elpaca<-status (cdr entry))
                                       '(failed error blocked)))
                               (elpaca-q<-elpacas queue))))
        (backpack--build-version-write)))))

;;; Elpaca mode configuration

(defun backpack--setup-elpaca-for-mode ()
  "Configure elpaca based on `backpack-mode'."
  (when (featurep 'elpaca)
    (cond
     ((backpack-sync-mode-p)
      (advice-add #'elpaca-activate :around #'backpack--elpaca-skip-activate-in-sync)
      (add-to-list 'elpaca-recipe-functions #'backpack--recipe-force-rebuild-on-ref-change)
      (add-hook 'elpaca-queue-finish-functions #'backpack--package-ref-record-queue)
      (add-hook 'elpaca-queue-finish-functions #'backpack--finalize-build-version))
     ((backpack-normal-mode-p)
      (add-to-list 'elpaca-recipe-functions #'backpack--recipe-skip-unbuilt-in-normal-mode)))))

(defun backpack--packages-need-sync-p ()
  "Return non-nil if packages need synchronization (installation/building).
This checks if the elpaca builds directory exists and has content."
  (not (and (file-exists-p elpaca-builds-directory)
            (directory-files elpaca-builds-directory nil "^[^.]" t))))

(defun backpack--check-packages-installed ()
  "Check if packages are installed, warn user if sync is needed."
  (when (backpack-normal-mode-p)
    (when (backpack--packages-need-sync-p)
      (display-warning
       'backpack
       "Packages are not installed. Run 'backpack ensure' to install them."
       :warning))
    (let ((built-with (backpack--build-version-read)))
      (when (and built-with
                 (not (equal built-with (backpack--build-identity))))
        (display-warning
         'backpack
         (format "Packages were built by a different Emacs build (%s) than the running one (%s). Run 'backpack ensure' to rebuild them."
                 (backpack--build-identity-description built-with)
                 (backpack--build-identity-description (backpack--build-identity)))
         :warning)))))

(defun backpack--activate-packages ()
  "Activate all queued packages without attempting installation.
Used in normal mode when packages are already built."
  (when (and (backpack-normal-mode-p) (featurep 'elpaca))
    (backpack--check-packages-installed)
    (elpaca-process-queues)))

(defun backpack--sync-packages ()
  "Install and build all queued packages without activation.
Used in sync mode (`backpack ensure')."
  (when (and (backpack-sync-mode-p) (featurep 'elpaca))
    (backpack--setup-elpaca-for-mode)
    (elpaca-process-queues)))

;;; Elpaca advice hooks (applied after elpaca loads)

(with-eval-after-load 'elpaca-menu-org
  (unless (advice-member-p #'backpack--elpaca-menu-org-build-around
                           'elpaca-menu-org--build)
    (advice-add #'elpaca-menu-org--build :around
                #'backpack--elpaca-menu-org-build-around)))

(with-eval-after-load 'elpaca
  (backpack--setup-elpaca-for-mode)
  (defun backpack--elpaca-gc-advice (orig-fn order &rest body)
    "Advice for `elpaca' macro to collect package names during gc mode.
In gc mode, just collect the package name without actually queuing."
    (let* ((order-val (if (and (consp order) (eq (car order) 'quote))
                          (cadr order)
                        order))
           (pkg-name (cond
                      ((symbolp order-val) order-val)
                      ((consp order-val) (car order-val))
                      (t nil))))
      (if (backpack-gc-mode-p)
          (when pkg-name
            (backpack--gc-collect-package pkg-name)
            nil)
        (apply orig-fn order body))))
  (advice-add #'elpaca--expand-declaration :around #'backpack--elpaca-gc-advice)
  (defun backpack--elpaca-skip-forms-in-sync-mode (orig-fn q)
    "Advice to skip running deferred forms in sync mode.
Packages in `backpack--enable-on-sync-packages' will still have their forms run."
    (if (backpack-sync-mode-p)
        (condition-case err
            (let ((filtered nil)
                  (original-forms (elpaca-q<-forms q)))
              (dolist (entry original-forms)
                (when (memq (car entry) backpack--enable-on-sync-packages)
                  (push entry filtered)))
              ;; The queue struct is (:type list); cl-defstruct does not
              ;; generate a setf for its accessors, so mutate the forms slot
              ;; directly.  Layout: (tag type id time autoloads forms elpacas),
              ;; hence forms is at index 5.
              (setcar (nthcdr 5 q) (nreverse filtered))
              (funcall orig-fn q))
          (error
           (message "Backpack: Error in forms filtering: %S" err)
           (funcall orig-fn q)))
      (funcall orig-fn q)))
  (advice-add #'elpaca--finalize-queue :around #'backpack--elpaca-skip-forms-in-sync-mode))

;;; Interactive ensure command

(defun backpack--reload-packages ()
  "Reload packages in-place after a successful ensure.
Resets elpaca queues, re-loads gear files so packages are re-declared,
then activates them (since they are now built on disk).
Inspired by Doom Emacs's `doom/reload'."
  (setq elpaca--queues (list (elpaca-q<-create)))
  (backpack--setup-elpaca-for-mode)
  (let ((init-file (expand-file-name "init.el" backpack-user-dir)))
    (when (file-exists-p init-file)
      (pcase-let ((`(,gear-form . ,_rest)
                   (backpack--extract-gear-form init-file)))
        (when gear-form
          (eval gear-form)))))
  (backpack-load-gear-files)
  (backpack--activate-packages)
  (message "Backpack: Packages reloaded successfully."))

(declare-function backpack--extract-gear-form "backpack")

;;;###autoload
(defun backpack/ensure ()
  "Run `backpack ensure' in a subprocess, then reload packages in-place.
Inspired by Doom Emacs's `doom/reload' command.  Spawns a batch
Emacs process that installs/builds all packages, then activates
them in the current session without requiring a restart."
  (interactive)
  (let* ((buf-name "*backpack ensure*")
         (emacs (concat invocation-directory invocation-name))
         (ensure-file (expand-file-name "ensure.el" backpack-emacs-dir))
         (default-directory backpack-emacs-dir))
    (with-current-buffer (get-buffer-create buf-name)
      (let ((inhibit-read-only t))
        (erase-buffer))
      (special-mode)
      (pop-to-buffer (current-buffer)))
    (message "Backpack: Running ensure...")
    (make-process
     :name "backpack-ensure"
     :buffer buf-name
     :command (list emacs
                    "--batch"
                    "--eval" (format "(setq user-emacs-directory %S)"
                                     backpack-emacs-dir)
                    "-l" ensure-file)
     :sentinel
     (lambda (proc _event)
       (when (memq (process-status proc) '(exit signal))
         (let ((exit-code (process-exit-status proc)))
           (if (zerop exit-code)
               (progn
                 (message "Backpack: ensure completed. Reloading packages...")
                 (backpack--reload-packages))
             (message "Backpack: ensure failed (exit %d). Check *backpack ensure* buffer."
                      exit-code)))))
     :filter
     (lambda (proc output)
       (when (buffer-live-p (process-buffer proc))
         (with-current-buffer (process-buffer proc)
           (let ((inhibit-read-only t)
                 (moving (= (point) (process-mark proc))))
             (save-excursion
               (goto-char (process-mark proc))
               (insert output)
               (set-marker (process-mark proc) (point)))
             (when moving
               (goto-char (process-mark proc))))))))))

(defun backpack--queued-package-count ()
  "Return the number of distinct packages sitting in `elpaca--queues'.
Called before elpaca resolves dependencies, this is the number of
packages Backpack's gears and the user actually asked for."
  (let (ids)
    (dolist (queue elpaca--queues)
      (dolist (entry (elpaca-q<-elpacas queue))
        (push (elpaca<-id (cdr entry)) ids)))
    (length (delete-dups ids))))

(defun backpack--format-final-progress (finished total &optional declared)
  "Format the closing progress line of `backpack ensure'.
FINISHED and TOTAL come from elpaca's queues.  DECLARED, when non-nil,
is how many packages were queued before elpaca added their
dependencies; it is reported so TOTAL is not mistaken for the number of
packages the user declared."
  (let ((deps (if declared (- total declared) 0)))
    (format "Installing packages... [%d/%d] Done!%s"
            finished total
            (if (> deps 0)
                (format " (%d declared, %d dependencies)" declared deps)
              ""))))

(provide 'backpack-sync)
;;; backpack-sync.el ends here
