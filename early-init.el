;; -*- lexical-binding: t; no-byte-compile: t; -*-

(let (file-name-handler-alist)
  (if noninteractive
      (setq gc-cons-threshold (* 128 1024 1024)
            gc-cons-percentage 1.0)
    (setq gc-cons-threshold most-positive-fixnum))
  (setq load-prefer-newer t)
  (let ((load-suffixes '(".elc" ".el"))
        (backpack (expand-file-name "lisp/backpack" user-emacs-directory)))
    ;; Development-only startup profiler.  It must load before backpack.el so
    ;; its `load'/`require' advice sees the whole boot sequence.
    (let* ((profile-value (getenv "BACKPACK_INTERNAL_PROFILE_STARTUP"))
           (profile-requested
            (and profile-value
                 (not (member (downcase profile-value)
                              '("" "0" "nil" "false" "no" "off"))))))
      (when (and profile-requested
                 (not noninteractive)
                 (not (and (fboundp 'daemonp) (daemonp))))
        (let ((profile (expand-file-name "lisp/backpack-startup-profile"
                                         user-emacs-directory)))
          (when (file-exists-p (concat profile ".el"))
            (condition-case err
                (progn
                  (load profile nil t)
                  (when (fboundp 'backpack-startup-profile-mark)
                    (backpack-startup-profile-mark "early-init")))
              (error
               (message "Backpack startup profiler: %s"
                        (error-message-string err))))))))
    (when (file-exists-p (concat backpack ".el"))
      ;; load backpack
      (load backpack nil nil nil t))
    (setq user-init-file (expand-file-name "early-init" user-emacs-directory))
    (setq load-prefer-newer t)
    ;; ─── Garbage collection ───
    ;; Startup runs with `most-positive-fixnum' (set above): collecting the
    ;; gear files and package activation used to cost ~160 ms in seven
    ;; pauses.  `backpack-finalize' restores the steady-state threshold
    ;; (16 MiB, or 64 MiB on Windows for its larger pipe buffers; see
    ;; https://emacs-lsp.github.io/lsp-mode/page/performance/.)
    ))

(backpack-start (not noninteractive))

(when (fboundp 'backpack-startup-profile-mark)
  (backpack-startup-profile-mark "early-init-done"))
