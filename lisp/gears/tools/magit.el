;;; -*- lexical-binding: t; -*-
(leaf transient
  :doc "Transient command dispatching (needed by Magit and diff-hl menu)"
  :when (or (gearp! :tools magit)
            (gearp! :ui diff-hl))
  :ensure (transient :ref "08d85042ced662a73da813a143785f135f66a769"))

(leaf magit
  :when (gearp! :tools magit)
  :doc "an interface to the version control system Git"
  :bind ("C-x g" . magit-status)
  :ensure (magit :ref "602760478f6d4a67e7064f5bcd2e294aa3f38f8e")
  :custom
  ;; Show magit-status in the entire frame; other magit buffers use
  ;; the traditional split behaviour.  The pre-display-buffer-hook
  ;; already contains `magit-save-window-configuration' by default,
  ;; so the previous layout is recorded automatically.
  (magit-display-buffer-function . #'magit-display-buffer-fullframe-status-v1)
  ;; Restore the saved window configuration when quitting magit (default).
  (magit-bury-buffer-function . #'magit-restore-window-configuration))

(leaf forge
  :when (gearp! :tools magit forge)
  :doc "work with Git forges from Magit"
  :ensure (forge :ref "7dc4855437315cb932cbc1d6a903f7d2de03ec5f")
  :config
  (setq forge-database-file (expand-file-name "forge-database.sqlite" backpack-cache-dir)))

(leaf magit-difftastic
  :when (gearp! :tools magit difftastic)
  :doc "difftastic integration for Magit"
  :ensure (magit-difftastic :host github :repo "rschmukler/magit-difftastic" :ref "e66a26ef0793058d528c2af87386f727d475e628")
  :doctor (executable-find "difft")
  ;; `:after' because magit-difftastic requires magit at load time
  ;; (magit-difftastic.el:151): enabling the global mode at activation
  ;; pulled the whole Magit stack into startup (~460 ms).  The package is
  ;; still queued eagerly (`:elpaca' expands before `:after'), only the
  ;; mode switch waits.
  :after magit
  :global-minor-mode magit-difftastic-mode)

(leaf diff-review
  :after magit
  :unless (gearp! :tools magit -review)
  :doc "Review a git diff the way a pull request page does"
  :ensure (diff-review :host github :repo "xiaoxinghu/diff-review" :ref "11d991fb150259f1cbf937860c95a77468c7cf70")
  :hook
  ((diff-review-mode diff-review-sidebar-mode) . hl-line-mode)
  (diff-review-magit-mode . magit-mode-hook))

;; Register magit-project-status in project-switch-commands eagerly
;; so it appears in C-x p p dispatch before magit is loaded.
;; magit-extras.el does this after loading, but we want it available
;; immediately.  Its guard clause prevents duplication when magit
;; later loads.
(when (gearp! :tools magit)
  (autoload 'magit-project-status "magit-extras"
    "Run `magit-status' in the current project's root." t)
  (with-eval-after-load 'project
    (keymap-set project-prefix-map "m" #'magit-project-status)
    (add-to-list 'project-switch-commands '(magit-project-status "Magit") t)))
