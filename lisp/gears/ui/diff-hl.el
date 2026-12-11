;;; -*- lexical-binding: t; -*-
(leaf diff-hl
  :doc "VCS change indicators in the fringe"
  :when (gearp! :ui diff-hl)
  :ensure (diff-hl :ref "6f1df2b83d1140a2938409b35de7f4c9c7b1defd")
  ;; Enabling the global modes at activation loaded diff-hl and, through vc,
  ;; `log-edit' + `diff-mode' + `vc-dir' (~45 ms).  The hook below stays
  ;; immediate; the fringe indicators just appear a moment later.
  :idle t
  :hook
  (dired-mode-hook . diff-hl-dired-mode)
  :global-minor-mode global-diff-hl-mode diff-hl-flydiff-mode
  :config
  ;; Magit integration: refresh fringe after magit operations
  (with-eval-after-load 'magit
    (add-hook 'magit-post-refresh-hook #'diff-hl-magit-post-refresh)))

(leaf diff-hl-amend
  :doc "Diff against the parent of HEAD instead of HEAD itself"
  :when (gearp! :ui diff-hl amend)
  :after diff-hl
  :global-minor-mode diff-hl-amend-mode)

(leaf diff-hl-margin
  :doc "Use margin indicators in terminal Emacs (no fringe available)"
  :when (and (gearp! :ui diff-hl)
             (not (display-graphic-p)))
  :after diff-hl
  :global-minor-mode diff-hl-margin-mode)

(when (gearp! :ui diff-hl)
  ;; Keep the `transient-define-prefix' call quoted.  Leaf-keywords autoloads
  ;; it as a macro and `load' macroexpands function bodies, so a literal call
  ;; would load Transient while the gear files load -- before Elpaca activates
  ;; it, which makes Elpaca warn "transient loaded before Elpaca activation".
  (defun backpack-diff-hl-menu ()
    "Diff-HL commands for the current project."
    (interactive)
    (require 'transient)
    (unless (fboundp 'backpack-diff-hl-prefix)
      (eval '(transient-define-prefix backpack-diff-hl-prefix ()
               "Diff-HL commands for the current project."
               ["Navigation"
                ("n" "Next hunk" diff-hl-next-hunk :transient t)
                ("p" "Previous hunk" diff-hl-previous-hunk :transient t)
                ("h" "Show hunk" diff-hl-show-hunk)]
               ["Reference revision"
                ("r" "Set revision" diff-hl-set-reference-rev-in-project)
                ("R" "Reset to HEAD" diff-hl-reset-reference-rev-in-project)]
               ["Amend"
                ("a" "Toggle amend mode" diff-hl-amend-mode)])
            t))
    (call-interactively #'backpack-diff-hl-prefix))
  (with-eval-after-load 'project
    (keymap-set project-prefix-map "R" #'backpack-diff-hl-menu)))
