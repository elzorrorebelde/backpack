;;; backpack.el --- Backpack Emacs: A self-documenting GNU Emacs starter kit  -*- lexical-binding: t; -*-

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

;; Backpack is a self-documenting GNU Emacs starter kit inspired by
;; Bedrock and Doom Emacs.  Users declare features via the `gear!'
;; macro; Backpack loads only what is requested and auto-enables
;; sensible defaults that can be opted out of.

;;; Code:

(eval-and-compile
  (when (version< emacs-version "29.1")
    (error "Backpack is only compatible with Emacs version 29.1 and up")))

(let ((old-version (eval-when-compile emacs-version)))
  (unless (string= emacs-version old-version)
    (user-error (format "Backpack was compiled with Emacs %s, but was loaded with %s" emacs-version old-version))))

;; Copy the consistency imposed by Doom Emacs
(when (bound-and-true-p module-file-suffix)
  (push 'dynamic-modules features))

(when (fboundp #'json-parse-string)
  (push 'jansson features))

(when (string-match-p "HARFBUZZ" system-configuration-features)
  (push 'harfbuzz features))

;; don't bother with native compilation if it's not functional
(when (and (featurep 'native-compile)
           (not (native-comp-available-p)))
  (delq 'native-compile features))

;; don't worry the user about obsolete macros
(put 'if-let 'byte-obsolete-info nil)

(put 'when-let 'byte-obsolete-info nil)

;; backpack standard library
(add-to-list 'load-path (expand-file-name "base-packages/leaf.el" user-emacs-directory))

(add-to-list 'load-path (expand-file-name "base-packages/leaf-keywords.el" user-emacs-directory))

(add-to-list 'load-path (file-name-directory load-file-name))

(require 'leaf)

(require 'leaf-keywords)

(require 'backpack-platform)

(require 'backpack-pouch)

(require 'backpack-email-utils)

(require 'backpack-inventory)

(require 'backpack-treesit)

(define-key help-map (kbd "I") #'backpack-inventory)

(leaf-keywords-init)

;; Backpack's extra Leaf keywords are installed by
;; `backpack--register-leaf-keywords' further down (after the idle queue is
;; defined), because `leaf-keywords-init' rebuilds `leaf-keywords' from
;; scratch and would otherwise drop them on a second call.

;; alias :ensure to :elpaca
(setq leaf-alias-keyword-alist '((:ensure . :elpaca)))

;;; Idle scheduling (`:idle' keyword)
;;
;; `:idle' keeps a heavy leaf body off the startup critical path without
;; leaving startup: `:elpaca' expands before the rest of the leaf, so the
;; package is still queued and installed (`backpack ensure' is unaffected),
;; but the body itself runs from a timer once Emacs has been idle.
;;
;; Because the template expands *inside* the `elpaca' body, the timer can
;; only be created once elpaca has finished installing and activating the
;; package: `elpaca--expand-declaration' stores the body forms in
;; `elpaca-q<-forms' and `elpaca--finalize-queue' runs them afterwards.  That
;; makes "timer fires against a half-installed package" impossible by
;; construction.
;;
;; A single shared queue drains one entry per firing, so several gears never
;; land in the same idle window and add up to one visible pause.

(defconst backpack--idle-min-delay 0.1
  "Lower bound, in seconds, for the delay of `:idle' work.")

(defconst backpack--idle-max-delay 0.5
  "Upper bound, in seconds, for the delay of `:idle' work.")

(defvar backpack--idle-queue nil
  "Pending `:idle' work, as entries (LABEL FUNCTION DELAY).
DELAY is an explicit number of seconds, or nil for a random delay.")

(defvar backpack--idle-timer nil
  "Timer arming `backpack--idle-drain', or nil when nothing is pending.")

(defun backpack--idle-delay ()
  "Return a fresh random delay between the `:idle' bounds."
  (let ((steps (round (* 1000 (- backpack--idle-max-delay
                                 backpack--idle-min-delay)))))
    (+ backpack--idle-min-delay (/ (float (random (1+ steps))) 1000.0))))

(defun backpack--idle-next-delay ()
  "Return the delay to arm the idle timer with.
The smallest explicit delay still pending wins; otherwise a fresh random
one is used, so consecutive firings never share the same timing."
  (let ((best nil))
    (dolist (entry backpack--idle-queue)
      (let ((delay (nth 2 entry)))
        (when (and delay (or (null best) (< delay best)))
          (setq best delay))))
    (or best (backpack--idle-delay))))

(defun backpack--idle-run (entry)
  "Run one idle queue ENTRY, reporting but not propagating errors.
The entry runs with `inhibit-message' bound: it is work that happens
after startup, so it should not flash the echo area.  The output still
lands in *Messages*, keeping the setup inspectable afterwards."
  (condition-case err
      (progn
        (let ((inhibit-message t))
          (funcall (nth 1 entry)))
        nil)
    (error
     ;; Warnings stay visible: only echoed progress is suppressed.
     (display-warning
      'backpack
      (format "Idle setup for %s failed: %s"
              (nth 0 entry) (error-message-string err)))
     nil)))

(defun backpack--idle-drain ()
  "Run one queued idle function, then re-arm if work remains."
  (setq backpack--idle-timer nil)
  (when backpack--idle-queue
    (backpack--idle-run (pop backpack--idle-queue)))
  (when backpack--idle-queue
    (setq backpack--idle-timer
          (run-with-idle-timer (backpack--idle-next-delay)
                               nil #'backpack--idle-drain))))

(defun backpack-idle-schedule (function &optional label delay)
  "Run FUNCTION from Backpack's shared idle queue.
LABEL, a string, identifies the work in warnings.  DELAY, when a number,
overrides the random 0.1-0.5 s delay of that entry.

Batch sessions never go idle, and `:idle' describes runtime setup (start
a server, load Org, define pens).  A batch run -- `ensure', `gc',
`bench' -- must not do any of that, so nothing is scheduled there;
`backpack-idle-run-all' is the explicit way to force the work."
  (unless noninteractive
    (setq backpack--idle-queue
          (append backpack--idle-queue
                  (list (list (or label "background work") function delay))))
    (unless backpack--idle-timer
      (setq backpack--idle-timer
            (run-with-idle-timer (backpack--idle-next-delay)
                                 nil #'backpack--idle-drain)))))

(defun backpack-idle-run-all ()
  "Run all pending idle work now, in order, and stop the timer.
Useful in tests, from `M-x', and whenever a command depends on setup
that was scheduled with `:idle'."
  (interactive)
  (when (timerp backpack--idle-timer)
    (cancel-timer backpack--idle-timer))
  (setq backpack--idle-timer nil)
  (let (entry)
    (while (setq entry (pop backpack--idle-queue))
      (backpack--idle-run entry)))
  (when (called-interactively-p 'interactive)
    (message "Backpack: ran all pending idle work")))

(defconst backpack--idle-leaf-template
  '(let ((label (symbol-name leaf--name))
         ;; `:idle t' -- the documented form -- means "use the random
         ;; delay".  `:idle <number>' pins that many seconds instead.
         ;; A keyword with a nil value would be dropped silently by
         ;; `leaf-sort-values-plist' if registration ever went missing,
         ;; so the explicit `t' also fails loudly in that case.
         (delay (car leaf--value)))
     (when leaf--body
       ;; Emit the call; never run the body here.  leaf `eval's this
       ;; template at macro-expansion time, so any side effect would leak
       ;; into the generated code.  Return a one-element *list of forms*:
       ;; leaf splices it into the body, so a bare form would be flattened
       ;; into its parts.
       `((backpack-idle-schedule
          (lambda () ,@leaf--body)
          ,label
          ,(and (numberp delay) delay)))))
  "Template installed as the `:idle' keyword in `leaf-keywords'.
Usage is `:idle t' (random 0.1-0.5 s delay) or `:idle <seconds>' to pin
the delay.  It is a form, not code: leaf evaluates it with `leaf--body',
`leaf--value' and `leaf--name' bound, and it must return the form to
emit.")

(defun backpack--register-idle-keyword ()
  "Install `:idle' into `leaf-keywords', immediately before `:require'.
Leaf expands keywords from the right of the plist inwards, so whatever
sits *after* `:idle' in the plist -- `:require', `:global-minor-mode',
`:setq', `:config', `:defer-config' -- ends up inside the idle timer,
while `:bind', `:hook', `:mode', `:commands' and `:custom' stay on the
startup path.  That split is what makes `:idle' safe: key bindings and
mode hooks are registered immediately, only the load-forcing part waits."
  (unless (plist-member leaf-keywords :idle)
    (let ((rest leaf-keywords)
          (out nil)
          (done nil))
      (while rest
        (cond
         ((and (not done) (eq (car rest) :require))
          (setq out (append out (list :idle backpack--idle-leaf-template))
                done t))
         ((setq out (append out (list (car rest) (cadr rest)))
                rest (cddr rest)))))
      (unless done
        (display-warning 'backpack
                         "`:idle' installed in fallback position: leaf's keyword order changed")
        (setq out (append out (list :idle backpack--idle-leaf-template))))
      (setq leaf-keywords out))))

(defun backpack--register-leaf-keywords ()
  "Install Backpack's additions into `leaf-keywords'.
Idempotent, and re-run after every `leaf-keywords-init' (see the advice
below): that function restores `leaf-keywords' from its raw value, which
drops anything installed on top of it.

`:doctor' and `:fonts' are metadata-only: their templates pass the body
through untouched.  Registering them exists so leaf accepts the keywords
and `backpack-inventory' can read them."
  ;; `:doctor' defines binaries to check on the user's system.
  ;; `:fonts' declares the fonts a feature needs.
  (unless (plist-member leaf-keywords :doctor)
    (plist-put leaf-keywords :doctor '`(,@leaf--body)))
  (unless (plist-member leaf-keywords :fonts)
    (plist-put leaf-keywords :fonts '`(,@leaf--body)))
  (backpack--register-idle-keyword))

(advice-add 'leaf-keywords-init :after #'backpack--register-leaf-keywords)

(backpack--register-leaf-keywords)

;;; Backpack mode management
;; NOTE: This must be defined BEFORE the leaf advice below
(defvar backpack-mode 'normal
  "Current operating mode for Backpack.

Possible values:
- `normal': Standard Emacs startup - only activate pre-built packages
- `sync': Synchronization mode - install/build packages but skip activation")

(defun backpack-sync-mode-p ()
  "Return non-nil if Backpack is in synchronization mode."
  (eq backpack-mode 'sync))

(defun backpack-normal-mode-p ()
  "Return non-nil if Backpack is in normal mode."
  (eq backpack-mode 'normal))

;; NOTE: We previously tried to advise the `leaf` macro to filter keywords in sync mode,
;; but `leaf` is a macro, not a function, so `:around` advice doesn't work properly.
;; Instead, we rely on the elpaca advice (backpack--elpaca-skip-forms-in-sync-mode)
;; to prevent configuration forms from running during sync mode.

;;; Globals

(defvar backpack-init-time nil
  "The time it took to initialize Backpack.")

;;; Startup profiler integration

(defun backpack--profile-mark (name)
  "Record a startup profiler checkpoint called NAME.
No-op unless `backpack-startup-profile' is loaded and active."
  (when (fboundp 'backpack-startup-profile-mark)
    (backpack-startup-profile-mark name)))

(defun backpack--profile-eval (form)
  "Evaluate FORM, letting the startup profiler time it when active."
  (if (fboundp 'backpack-startup-profile-eval)
      (backpack-startup-profile-eval form)
    (eval form)))

(defgroup backpack nil
  "A self-documenting GNU Emacs starter kit inspired after Bedrock and Doom."
  :link '(url-link "https://github.com/shackra/backpack"))

(defvar backpack-emacs-dir user-emacs-directory
  "The path of the currently loaded Emacs configuration.")

(defconst backpack-core-dir (file-name-directory load-file-name)
  "The directory of Backpack files.")

(defvar backpack-user-dir
  (let ((from-env (getenv-internal "BACKPACK_USER_DIR"))
        (in-xdg-config (expand-file-name "backpack/" (getenv-internal "XDG_CONFIG_HOME")))
        (in-user-home "~/.backpack.d/"))
    (cond
     (from-env from-env)
     ((file-exists-p in-user-home) in-user-home)
     (t in-xdg-config)))
  "Location of the user's private configuration.

Either ~/.config/backpack or ~/.backpack.d/.  Can be overridden
by the BACKPACK_USER_DIR environment variable.")

(defvar backpack-cache-dir (expand-file-name ".cache/" backpack-emacs-dir)
  "Location for local storage.")

(defvar backpack-data-dir
  (expand-file-name "etc" backpack-cache-dir)
  "Location use by Backpack to store important files.

Delete this directory entails user intervention to make things work
again.")

(defvar backpack-nonessential-dir
  (expand-file-name "nonessentials" backpack-cache-dir)
  "Location where Backpack stores nonessential files.

If anything is missing here, Backpack Emacs will work as normal.")

(defvar backpack-state-dir
  (expand-file-name "state" backpack-cache-dir)
  "Location for files that carry state for some functionalities or packages.")

(defvar backpack-tree-sitter-installation-dir
  (expand-file-name "tree-sitter" backpack-nonessential-dir)
  "Location for treesit to install compiled grammar.")

(defvar backpack--treesit-state-file
  (expand-file-name "treesit-grammars.eld" backpack-state-dir)
  "File tracking compiled tree-sitter grammar revisions.
Each entry maps a language symbol to the git commit hash that was
used to compile its grammar.  This allows `backpack ensure' to
skip recompilation when the upstream grammar has not changed.")

(defvar backpack--package-ref-state-file
  (expand-file-name "package-refs.eld" backpack-state-dir)
  "Single state file tracking declared refs for all Elpaca packages.
Each entry maps a package symbol to a plist with :old-ref and :ref.")

(defvar backpack--build-version-file
  (expand-file-name "build-version.eld" backpack-state-dir)
  "File recording the Emacs version that built the installed packages.
Byte and native compilation artifacts are tied to the building Emacs,
so `backpack ensure' forces a rebuild when the recorded version differs
from the variable `emacs-version'.")

(defvar backpack--elpaca-source-stamp-file
  (expand-file-name "elpaca-vendored.eld" backpack-state-dir)
  "File recording the vendored Elpaca sources copied into the cache.
The cached copy under `.cache/nonessentials/elpaca/sources/elpaca' is a
snapshot of `base-packages/elpaca', so a submodule update only takes
effect once the stamp stops matching and `backpack ensure' refreshes it.")

;; These modules depend on directory variables defined above
(require 'backpack-defaults)

(require 'backpack-buffers)

(require 'backpack-sync)

(backpack--register-native-module-leaf-keyword)

(require 'backpack-gc)

(backpack--profile-mark "backpack-core")

;;
;;; Startup optimizations
;;; copied straight from Doom Emacs 👀

(unless (daemonp)
  ;; PERF: `file-name-handler-alist' is consulted on each call to `require',
  ;;   `load', or various file/io functions (like `expand-file-name' or
  ;;   `file-remote-p'). You get a noteable boost to startup time by unsetting
  ;;   or simplifying its value.
  (let ((old-value (default-toplevel-value 'file-name-handler-alist)))
    (set-default-toplevel-value
     'file-name-handler-alist
     (if (eval-when-compile
           (locate-file-internal "calc-loaddefs.el" load-path))
         nil
       (list (rassq 'jka-compr-handler old-value))))
    (put 'file-name-handler-alist 'initial-value old-value)
    (define-advice command-line-1 (:around (fn args-left) respect-file-handlers)
      (let ((file-name-handler-alist (if args-left old-value file-name-handler-alist)))
        (funcall fn args-left)))
    (add-hook 'emacs-startup-hook
              (defun backpack--reset-file-handler-alist-h ()
                (set-default-toplevel-value
                 'file-name-handler-alist
                 (delete-dups (append file-name-handler-alist old-value))))
              100))
  (unless noninteractive
    (setq frame-inhibit-implied-resize t)
    (setq initial-major-mode 'fundamental-mode
          initial-scratch-message nil)
    (unless initial-window-system
      (define-advice tty-run-terminal-initialization (:override (&rest _) defer)
        (advice-remove #'tty-run-terminal-initialization #'tty-run-terminal-initialization@defer)
        (add-hook 'window-setup-hook
                  (apply-partially #'tty-run-terminal-initialization
                                   (selected-frame) nil t))))
    (unless init-file-debug
      (put 'mode-line-format 'initial-value (default-toplevel-value 'mode-line-format))
      (setq-default mode-line-format nil)
      (dolist (buf (buffer-list))
        (with-current-buffer buf (setq mode-line-format nil)))
      (setq-default inhibit-message t)
      ;; Keep the normal first redisplay while profiling so "time to first
      ;; buffer shown" reflects reality instead of the first keystroke.
      (unless (and (fboundp 'backpack-startup-profile-active-p)
                   (backpack-startup-profile-active-p))
        (setq-default inhibit-redisplay t))
      (defun backpack--reset-inhibited-vars-h ()
        (setq-default inhibit-redisplay nil
                      inhibit-message nil)
        (remove-hook 'post-command-hook #'backpack--reset-inhibited-vars-h))
      (add-hook 'post-command-hook #'backpack--reset-inhibited-vars-h -100))
    (put 'site-run-file 'initial-value site-run-file)
    (setq site-run-file nil)
    (define-advice startup--load-user-init-file (:around (fn &rest args) undo-hacks 95)
      "Undo Doom's startup optimizations to prep for the user's session."
      (unwind-protect (apply fn args)
        (setq-default inhibit-message nil)
        (unless (default-toplevel-value 'mode-line-format)
          (setq-default mode-line-format (get 'mode-line-format 'initial-value)))))
    (unless backpack--system-macos-p
      (setq command-line-ns-option-alist nil))
    (unless (memq initial-window-system '(x pgtk))
      (setq command-line-x-option-alist nil))))

;; Some Emacs builds (notably Nix) leave `emacs-build-time' nil.
;; Elpaca uses it as a fallback when computing `elpaca-core-date' for
;; Emacs versions newer than its hardcoded release table; when both are
;; unavailable it emits "Unable to determine elpaca-core-date" and
;; miscalculates date-based dependency version checks.  Provide a fallback
;; so elpaca never hits that path, for any future Emacs version.
(unless emacs-build-time
  (setq emacs-build-time (current-time)))

;; Initialize elpaca
(backpack--ensure-elpaca)

;; On Windows symlinks require elevated privileges or Developer Mode.
;; Force elpaca to copy build files instead.
(when backpack--system-windows-p
  (elpaca-no-symlink-mode 1))

(defvar backpack-after-init-hook nil
  "Abnormal hook for functions to be run after Backpack was initialized.
This hook fires before packages are activated.  Packages registered via
elpaca add their body forms during this phase.  Use
`backpack-user-after-init-hook' for setup code that depends on packages
being fully loaded.")

(defvar backpack-user-after-init-hook nil
  "Abnormal hook run after all packages have been activated and configured.
This hook fires after `backpack-after-init-hook' has completed (including
elpaca package activation and elpaca-after-init-hook).  Packages can
safely add functions to this hook during their elpaca body evaluation,
since the hook has not yet run at that point.  Use this hook for setup
code that requires packages to be fully loaded and configured.")

(defvar backpack--user-init-forms nil
  "Forms from the user's init file, evaluated after package activation.")

(defun backpack--eval-user-init-forms-h ()
  "Evaluate the user's init forms registered by `backpack-start'."
  (dolist (form backpack--user-init-forms)
    (backpack--profile-eval form)))

(defun backpack--daemon-exit-message-h ()
  "Announce in the messages buffer that a daemon session is exiting."
  (message "Killing Emacs. ¡Adiós!"))

(defun backpack-start (&optional interactive?)
  "Start the Backpack session.
When INTERACTIVE? is non-nil, we're in a normal interactive Emacs session.
The behavior depends on `backpack-mode':
- In `normal' mode: only activate pre-built packages
- In `sync' mode: install/build packages without activation"
  (when (daemonp)
    (message "Starting in daemon mode...")
    (add-hook 'kill-emacs-hook #'backpack--daemon-exit-message-h 100))
  ;; Ensure required directories exist
  (with-file-modes 448
    (dolist (dir (list backpack-cache-dir
                       backpack-nonessential-dir
                       backpack-state-dir
                       backpack-data-dir
                       backpack-tree-sitter-installation-dir))
      (make-directory dir t)))
  (backpack--profile-mark "start-directories")
  (when interactive?
    ;; Configure appropriate hook based on mode
    (cond
     ((backpack-normal-mode-p)
      ;; Normal mode: activate packages after init
      (add-hook 'backpack-after-init-hook #'backpack--activate-packages))
     ((backpack-sync-mode-p)
      ;; Sync mode: build packages (without activation)
      (add-hook 'backpack-after-init-hook #'backpack--sync-packages)))
    ;; last hook to run in Emacs' startup process.
    (advice-add #'command-line-1 :after #'backpack-finalize)
    (backpack--profile-mark "start-mode")
    ;; load user's private configuration
    (let ((init-file (expand-file-name "init.el" backpack-user-dir)))
      (if (file-exists-p init-file)
          (pcase-let ((`(,gear-form . ,rest-forms)
                       (backpack--extract-gear-form init-file)))
            (backpack--profile-mark "user-config-read")
            ;; Evaluate the gear! declaration first so backpack--gear
            ;; is populated before gears load
            (when gear-form
              (eval gear-form))
            (backpack--profile-mark "gear-declaration")
            ;; Load gears -- their defaults are set based on backpack--gear
            (backpack-load-gear-files)
            (backpack--profile-mark "gear-files")
            ;; Defer user customizations until AFTER package activation
            ;; (backpack-user-after-init-hook runs after
            ;; backpack-after-init-hook, which activates packages via
            ;; elpaca).  This lets setq/with-eval-after-load in init.el
            ;; override defaults that gears set in deferred leaf bodies
            ;; (:custom/:setq/:config), which only run at activation.
            ;; NOTE: package declarations (leaf ... :ensure) belong in
            ;; ~/.backpack.d/packages.el (loaded before activation).
            (setq backpack--user-init-forms rest-forms)
            (add-hook 'backpack-user-after-init-hook
                      #'backpack--eval-user-init-forms-h)
            (backpack--profile-mark "user-forms-registered"))
        ;; No init file: load gears with empty configuration
        (backpack-load-gear-files)
        (backpack--profile-mark "gear-files")))
    ;; load custom file
    (load custom-file t)
    (backpack--profile-mark "custom-file"))
  ;; load site files
  (let ((site-loader
         (lambda ()
           (unless site-run-file
             (when-let* ((site-file (get 'site-run-file 'initial-value)))
               (let ((inhibit-startup-screen inhibit-startup-screen))
                 (setq site-run-file site-file)
                 (load site-file t)))))))
    (if interactive?
        (define-advice startup--load-user-init-file (:before (&rest _) load-site-files 100)
          (funcall site-loader))
      (funcall site-loader)))
  (backpack--profile-mark "backpack-start-done")
  t)

(defun backpack-finalize (&rest _)
  "After the startup process finalizes."
  (backpack--profile-mark "finalize")
  (setq backpack-init-time (float-time (time-subtract (current-time) before-init-time)))
  ;; Run backpack hooks which will trigger package processing
  (run-hooks 'backpack-after-init-hook)
  (backpack--profile-mark "package-activation")
  ;; Run user-facing hook after packages are fully activated and configured.
  ;; Packages can add functions to this hook during their elpaca body
  ;; evaluation (which happens inside backpack-after-init-hook), and
  ;; those functions will run here, after all packages are ready.
  (run-hooks 'backpack-user-after-init-hook)
  (backpack--profile-mark "user-after-init")
  (when (eq (default-value 'gc-cons-threshold) most-positive-fixnum)
    (setq-default gc-cons-threshold (* 16 1024 1024)))
  (backpack--profile-mark "finalize-done")
  (when (backpack-normal-mode-p)
    (message "Backpack initialized in %.2fs" backpack-init-time))
  t)

(defun backpack-load-gear-files ()
  "Load all gears available."
  (backpack--profile-mark "gear-files-start")
  (setq backpack--native-module-builders nil)
  (load (expand-file-name "gears/config/default" backpack-core-dir))
  (load (expand-file-name "gears/ui/theme" backpack-core-dir))
  (load (expand-file-name "gears/ui/treesit" backpack-core-dir))
  (load (expand-file-name "gears/ui/diff-hl" backpack-core-dir))
  (load (expand-file-name "gears/completion/compat" backpack-core-dir))
  (load (expand-file-name "gears/completion/consult" backpack-core-dir))
  (load (expand-file-name "gears/completion/corfu" backpack-core-dir))
  (load (expand-file-name "gears/completion/cape" backpack-core-dir))
  (load (expand-file-name "gears/completion/eglot" backpack-core-dir))
  (load (expand-file-name "gears/completion/embark" backpack-core-dir))
  (load (expand-file-name "gears/completion/marginalia" backpack-core-dir))
  (load (expand-file-name "gears/completion/nerd-icons-completion" backpack-core-dir))
  (load (expand-file-name "gears/completion/orderless" backpack-core-dir))
  (load (expand-file-name "gears/completion/vertico" backpack-core-dir))
  (load (expand-file-name "gears/completion/wgrep" backpack-core-dir))
  (load (expand-file-name "gears/completion/templates" backpack-core-dir))
  (load (expand-file-name "gears/tools/activities" backpack-core-dir))
  (load (expand-file-name "gears/tools/dape" backpack-core-dir))
  (load (expand-file-name "gears/tools/devenv" backpack-core-dir))
  (load (expand-file-name "gears/tools/eldoc" backpack-core-dir))
  (load (expand-file-name "gears/tools/envrc" backpack-core-dir))
  (load (expand-file-name "gears/tools/magit" backpack-core-dir))
  (load (expand-file-name "gears/tools/org-remark" backpack-core-dir))
  (load (expand-file-name "gears/tools/pdf" backpack-core-dir))
  (load (expand-file-name "gears/tools/puni" backpack-core-dir))
  (load (expand-file-name "gears/tools/cool-motions" backpack-core-dir))
  (load (expand-file-name "gears/tools/dired" backpack-core-dir))
  (load (expand-file-name "gears/tools/treemacs" backpack-core-dir))
  (load (expand-file-name "gears/tools/whitespaces" backpack-core-dir))
  (load (expand-file-name "gears/checkers/spellchecking" backpack-core-dir))
  (load (expand-file-name "gears/email/mu4e" backpack-core-dir))
  (load (expand-file-name "gears/term/vterm" backpack-core-dir))
  (load (expand-file-name "gears/term/eshell" backpack-core-dir))
  (load (expand-file-name "gears/term/powershell" backpack-core-dir))
  (load (expand-file-name "gears/ai/anvil" backpack-core-dir))
  (load (expand-file-name "gears/ai/eca" backpack-core-dir))
  (load (expand-file-name "gears/editing/assembler" backpack-core-dir))
  (load (expand-file-name "gears/os/windows" backpack-core-dir))
  (load (expand-file-name "gears/editing/c" backpack-core-dir))
  (load (expand-file-name "gears/editing/cmake" backpack-core-dir))
  (load (expand-file-name "gears/editing/clojure" backpack-core-dir))
  (load (expand-file-name "gears/editing/cpp" backpack-core-dir))
  (load (expand-file-name "gears/editing/css" backpack-core-dir))
  (load (expand-file-name "gears/editing/dart" backpack-core-dir))
  (load (expand-file-name "gears/editing/emacs-lisp" backpack-core-dir))
  (load (expand-file-name "gears/editing/go" backpack-core-dir))
  (load (expand-file-name "gears/editing/haskell" backpack-core-dir))
  (load (expand-file-name "gears/editing/html" backpack-core-dir))
  (load (expand-file-name "gears/editing/hyprland" backpack-core-dir))
  (load (expand-file-name "gears/editing/java" backpack-core-dir))
  (load (expand-file-name "gears/editing/javascript" backpack-core-dir))
  (load (expand-file-name "gears/editing/json" backpack-core-dir))
  (load (expand-file-name "gears/editing/kdl" backpack-core-dir))
  (load (expand-file-name "gears/editing/kotlin" backpack-core-dir))
  (load (expand-file-name "gears/editing/latex" backpack-core-dir))
  (load (expand-file-name "gears/editing/less" backpack-core-dir))
  (load (expand-file-name "gears/editing/lua" backpack-core-dir))
  (load (expand-file-name "gears/editing/make" backpack-core-dir))
  (load (expand-file-name "gears/editing/markdown" backpack-core-dir))
  (load (expand-file-name "gears/editing/mermaid" backpack-core-dir))
  (load (expand-file-name "gears/editing/nix" backpack-core-dir))
  (load (expand-file-name "gears/editing/objc" backpack-core-dir))
  (load (expand-file-name "gears/editing/org" backpack-core-dir))
  (load (expand-file-name "gears/editing/powershell" backpack-core-dir))
  (load (expand-file-name "gears/editing/python" backpack-core-dir))
  (load (expand-file-name "gears/editing/qml" backpack-core-dir))
  (load (expand-file-name "gears/editing/rst" backpack-core-dir))
  (load (expand-file-name "gears/editing/rust" backpack-core-dir))
  (load (expand-file-name "gears/editing/sass" backpack-core-dir))
  (load (expand-file-name "gears/editing/scss" backpack-core-dir))
  (load (expand-file-name "gears/editing/svelte" backpack-core-dir))
  (load (expand-file-name "gears/editing/terraform" backpack-core-dir))
  (load (expand-file-name "gears/editing/toml" backpack-core-dir))
  (load (expand-file-name "gears/editing/typescript" backpack-core-dir))
  (load (expand-file-name "gears/editing/typst" backpack-core-dir))
  (load (expand-file-name "gears/editing/yaml" backpack-core-dir))
;;; User defined leaf blocks
  ;; any variable set here will be overridden by the user's
  ;; configuration on `backpack-user-dir'/init.el. Packages here will
  ;; load unconditionally unless the user place guards and activate
  ;; them in `gear!'
  (when (file-exists-p (expand-file-name "packages.el" backpack-user-dir))
    (load (expand-file-name "packages.el" backpack-user-dir))))

(provide 'backpack)
;;; backpack.el ends here
