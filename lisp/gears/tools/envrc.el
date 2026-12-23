;;; -*- lexical-binding: t; -*-
(leaf envrc
  :doc "Emacs support for direnv which operates buffer-locally"
  :when (gearp! :tools direnv)
  :ensure (envrc :ref "af7e0a699060c8128fdd8318d28a7401b82bb3fd")
  ;; Prevent envrc from activating in backpack-emacs-dir.
  ;; Backpack itself is a devenv project, but we do not want its
  ;; .envrc to kick in when Emacs is installed there.
  :init
  (define-advice envrc-mode (:before-while (&optional arg) backpack--skip-emacs-dir)
    "Do not enable envrc-mode inside `backpack-emacs-dir'."
    (or (and (numberp arg) (< arg 1))  ; always allow disabling
        (not (file-in-directory-p default-directory backpack-emacs-dir))))
  :global-minor-mode envrc-global-mode
  :bind-keymap
  ("C-c e" . envrc-command-map))
