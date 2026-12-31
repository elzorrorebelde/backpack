;;; -*- lexical-binding: t; -*-
(defun backpack--org-line-numbers-h ()
  "Show line numbers in Org buffers when the gear enables them."
  (when (gearp! :editing org display-line-numbers)
    (display-line-numbers-mode)))

(defun backpack--org-line-spacing-h ()
  "Use a compact line spacing in Org buffers."
  (setq line-spacing 0.2))

(leaf org
  :doc "your life in plain text -- notes, todos, spreadsheets, and accidentally a whole operating system"
  :when (gearp! :editing org)
  :mode "\\.org\\'"
  :ensure (org :ref "79ace270a10f684b509d84244bff8af8390f8ed7" :host github :repo "emacs-straight/org-mode")
  :hook
  (org-mode-hook . backpack--org-line-numbers-h)
  (org-mode-hook . visual-line-mode)
  :custom
  (org-startup-with-latex-preview . t)
  (org-startup-with-inline-images . `,(not (gearp! :editing org -inline-images)))
  (org-src-window-setup . 'other-window))

(leaf mixed-pitch
  :doc "a minor mode that enables mixing fixed-pitch (also known as fixed-width or monospace) and variable-pitch (AKA “proportional”) fonts"
  :url "https://gitlab.com/jabranham/mixed-pitch"
  :unless (gearp! :editing org -mixed-pitch)
  :after org
  :ensure (mixed-pitch :ref "519e05f74825abf04b7d2e0e38ec040d013a125a" :host gitlab :repo "jabranham/mixed-pitch")
  :hook (org-mode-hook . mixed-pitch-mode))

(leaf olivetti
  :doc "a simple Emacs minor mode for a nice writing environment"
  :url "https://github.com/rnkn/olivetti"
  :unless (gear-with-any-flagp! :editing org -centered -olivetti)
  :after org
  :ensure (olivetti :ref "d2ccae56b442d9c5b06dd2481057abbd7eb82551" :host github :repo "rnkn/olivetti")
  :hook (org-mode-hook . olivetti-mode)
  :custom
  (olivetti-body-width . 0.618033988749)) ;; large segment in gold proportion

(leaf org-modern
  :doc "a modern style for your Org buffers using font locking and text properties"
  :unless (gearp! :editing org -modern)
  :ensure (org-modern :ref "5133c3ccbc494f51fd687a31166098f33d471c95" :host github :repo "minad/org-modern")
  :custom
  (org-adapt-indentation                .       t)
  (org-agenda-tags-column               .       0)
  (org-auto-align-tags                  .       nil)
  (org-catch-invisible-edits            .       'show-and-error)
  (org-edit-src-content-indentation     .       0)
  (org-ellipsis                         .       "…")
  (org-hide-emphasis-markers            .       t)
  (org-insert-heading-respect-content   .       t)
  (org-pretty-entities                  .       t)
  (org-special-ctrl-a/e                 .       t)
  (org-src-fontify-natively             .       t)
  (org-src-tab-acts-natively            .       t)
  (org-tags-column                      .       0)
  ;; `:after org' keeps this entire body off the startup path:
  ;; `global-org-modern-mode' loads org-modern at activation, and
  ;; org-modern requires `org' (~240 ms).  The faces and variables below
  ;; are Org's own, so they need Org loaded too.  `:elpaca' expands
  ;; before `:after', so the package is still queued.
  :after org
  :global-minor-mode global-org-modern-mode
  :hook
  (org-mode-hook . backpack--org-line-spacing-h)
  :config
  ;; Resize Org headings
  (dolist (face '((org-level-1 . 1.25)
                  (org-level-2 . 1.2)
                  (org-level-3 . 1.2)
                  (org-level-4 . 1.2)
                  (org-level-5 . 1.2)
                  (org-level-6 . 1.2)
                  (org-level-7 . 1.2)
                  (org-level-8 . 1.2)))
    (set-face-attribute (car face) nil :weight 'bold :height (cdr face)))
  ;; increase the size of LaTeX-previews
  (plist-put org-format-latex-options :scale 2)
  ;; Make the document title a bit bigger
  (set-face-attribute 'org-document-title nil   :weight 'bold :height 1.6)
  (set-face-attribute 'org-block nil            :foreground 'unspecified :inherit 'fixed-pitch :height 0.85)
  (set-face-attribute 'org-code nil             :inherit '(shadow fixed-pitch) :height 0.85)
  (set-face-attribute 'org-verbatim nil         :inherit '(shadow fixed-pitch) :height 0.85)
  (set-face-attribute 'org-special-keyword nil  :inherit '(font-lock-comment-face fixed-pitch))
  (set-face-attribute 'org-meta-line nil        :inherit '(font-lock-comment-face fixed-pitch))
  (set-face-attribute 'org-checkbox nil         :inherit 'fixed-pitch))

(leaf org-roam
  :doc "a plain-text knowledge management system. It brings some of Roam's more powerful features into the Org-mode ecosystem"
  :url "https://github.com/org-roam/org-roam"
  :when (gearp! :editing org roam)
  :after org
  :ensure (org-roam :ref "903bd4ec56d29247990d005ed9052c201e18b812" :host github :repo "org-roam/org-roam")
  :doctor ("sqlite3" . ("SQLite database engine" required))
  :setq
  (org-roam-node-display-template .  `,(concat "${title:*} " (propertize "${tags:10}" 'face 'org-tag)))
  :bind
  ("C-c n l" . org-roam-buffer-toggle)
  ("C-c n f" . org-roam-node-find)
  ("C-c n g" . org-roam-graph)
  ("C-c n i" . org-roam-node-insert)
  ("C-c n c" . org-roam-capture)
  ;; for daily notes
  ("C-c n j" . org-roam-dailies-capture-today)
  :preface
  (defun backpack--org-roam-check-directory ()
    "Return t if `org-roam-directory' has a valid directory."
    (and (stringp org-roam-directory)
         (not (string-empty-p (string-trim org-roam-directory)))
         (file-directory-p (expand-file-name org-roam-directory))))
  (defun backpack--org-roam-strip-comments (s)
    "Like `org-roam-strip-comments', but inside an Org buffer.
`org-at-comment-p' calls `org-element-at-point', which warns in
non-Org buffers; Org-roam's version runs in a plain `with-temp-buffer'."
    (with-temp-buffer
      (delay-mode-hooks (org-mode))
      (insert s)
      (goto-char (point-min))
      (while (not (eobp))
        (if (org-at-comment-p)
            (delete-region (line-beginning-position)
                           (progn (forward-line) (point)))
          (forward-line)))
      (buffer-string)))
  :advice
  (:override org-roam-strip-comments backpack--org-roam-strip-comments)
  (:around org-roam-db-autosync-mode
           (lambda (orig-fun arg &rest args)
             (if (and (or (null arg)
                          (eq arg t)
                          (and (numberp arg) (> arg 0)))
                      (not (backpack--org-roam-check-directory)))
                 (user-error "`org-roam-directory' not set or does not exist, please set it in your private configuration")
               (apply orig-fun arg args))))
  (:before org-roam-db-sync
           (lambda (&rest _)
             (unless (backpack--org-roam-check-directory)
               (user-error "`org-roam-directory' not set or does not exist, please set it in your private configuration"))))
  :global-minor-mode org-roam-db-autosync-mode)

(leaf org-noter
  :doc "a synchronized, Org-mode, document annotator"
  :url "https://github.com/org-noter/org-noter"
  :when (gearp! :editing org noter)
  :after org
  :ensure (org-noter :ref "525f978cbc9cec3f2c1e23dbc3388c670667cb80" :host github :repo "org-noter/org-noter")
  ;; `:setq' expands to plain `setq', not `customize-set-variable', so it
  ;; does not load org-noter (or pdf-tools through org-noter-pdf) at startup.
  ;; With `:after org' it runs once Org is available, before the first session.
  :setq
  ;; Drop nov/djvu from the defaults: Backpack has no gears for those
  ;; packages, so keeping them only produces missing-package messages
  ;; when org-noter loads. pdf-view-mode and text highlighting are
  ;; only enabled when the `:tools pdf' gear provides pdf-tools
  ;; (without it, `org-noter-highlight-selected-text' would call the
  ;; void `pdf-view-active-region-p' when inserting notes in
  ;; doc-view).
  (org-noter-supported-modes             . `,(if (gearp! :tools pdf)
                                     '(doc-view-mode pdf-view-mode)
                                   '(doc-view-mode)))
  (org-noter-auto-save-last-location     . t)
  (org-noter-default-notes-file-names    . '("notes.org" "Notes.org"))
  (org-noter-separate-notes-from-heading . t)
  (org-noter-highlight-selected-text     . `,(and (gearp! :tools pdf) t))
  :defer-config
  (when (gearp! :editing org roam)
    (org-noter-enable-org-roam-integration)))

(leaf org-appear
  :doc "toggle hidden Org mode element parts on cursor hover"
  :when (gearp! :editing org appear)
  :after org
  :ensure (org-appear :ref "77d23efec5f5c25fc0798364d2b51a3ce3d8d518" :host github :repo "awth13/org-appear")
  :hook (org-mode-hook . org-appear-mode))

(leaf ob-org
  :doc "Org source blocks in org-mode"
  :when (gearp! :editing org)
  :after org
  :config
  (org-babel-do-load-languages
   'org-babel-load-languages (append org-babel-load-languages '((org . t)))))
