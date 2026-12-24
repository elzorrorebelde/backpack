;; -*- lexical-binding: t; -*-

(leaf org-remark
  :doc "highlight and annotate any text file (org-mode powered)"
  :url "https://github.com/nobiot/org-remark"
  :when (and (gearp! :tools org-remark) (gearp! :editing org))
  :ensure (org-remark :ref "ce00a4cda3aeaa02626b90b5d019fefb5490ef4d" :host github :repo "nobiot/org-remark")
  ;; No `:after org' and no `:idle': this gear sleeps until something wakes it,
  ;; and there are three wake-up paths, all of them cheap at startup:
  ;;   1. the `C-c m' keybindings below (leaf registers their autoloads here),
  ;;   2. `org-remark-global-tracking-mode' in `:global-minor-mode', which installs a
  ;;      `find-file-hook' costing ~0.5 ms and loads org-remark itself on the first file that has a notes file,
  ;;   3. anything else that requires the library.
  ;; Whoever wakes it, `:defer-config' defines the pens.
  :preface
  (defun backpack-org-remark-open-toggles-window (orig-fn &rest args)
    "Advice for `org-remark-open': close the notes window if visible.
Otherwise invoke ORIG-FN with ARGS unchanged so the upstream
behaviour (open + narrow + focus) still works."
    (let* ((ibuf (and (buffer-live-p org-remark-last-notes-buffer)
                      org-remark-last-notes-buffer))
           (win  (and ibuf (get-buffer-window ibuf))))
      (if win
          (quit-window nil win)
        (apply orig-fn args))))
  :advice
  (:around org-remark-open backpack-org-remark-open-toggles-window)
  :bind
  ("C-c m m" . org-remark-mark)
  ("C-c m o" . org-remark-open)
  ("C-c m ]" . org-remark-view-next)
  ("C-c m [" . org-remark-view-prev)
  ("C-c m r" . org-remark-remove)
  :init
  ;; Integrations: opt-in sub-flags on the :tools org-remark gear.
  ;; Each backend is required from inside its own mode hook: requiring
  ;; them here pulled `org', `eww', `gnus' and `info' into package
  ;; activation (several hundred milliseconds of a graphical startup).
  ;; These hooks live in `:init' because `:bind' makes leaf wrap the
  ;; accumulated `:config' body in `eval-after-load org-remark'; in
  ;; `:config' they only appeared after org-remark had already loaded,
  ;; so the first Info/EWW/EPUB buffer missed the integration.
  ;; These three modes are global minor modes: calling them without an
  ;; argument toggles them, so opening a second Info/EWW/EPUB buffer
  ;; used to switch the integration back off.  Pass +1 to enable
  ;; idempotently.
  (when (gearp! :tools org-remark info)
    (add-hook 'Info-mode-hook
              (lambda ()
                (require 'org-remark-info)
                (org-remark-info-mode +1))))
  (when (gearp! :tools org-remark eww)
    (add-hook 'eww-mode-hook
              (lambda ()
                (require 'org-remark-eww)
                (org-remark-eww-mode +1))))
  (when (gearp! :tools org-remark nov)
    (add-hook 'nov-mode-hook
              (lambda ()
                (require 'org-remark-nov)
                (org-remark-nov-mode +1))))
  ;; The pens need the library loaded (`org-remark-create' is a macro with no
  ;; autoload entry), but they do not need to run at startup: this fires
  ;; whenever org-remark loads, whoever loads it.
  :defer-config
  (org-remark-create "yellow"   '(:underline "gold" :background "lemon chiffon"))
  (org-remark-create "red-line" '(:underline (:color "red" :style wave)))
  :global-minor-mode org-remark-global-tracking-mode)
