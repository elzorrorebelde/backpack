;; -*- lexical-binding: t; -*-

(leaf treemacs
  :doc "a tree style file and project explorer"
  :when (gearp! :tools treemacs)
  :ensure (treemacs
           :host github :repo "Alexander-Miller/treemacs"
           :files (:defaults
                   "icons"
                   "src/elisp/treemacs*.el"
                   ;; Keep the python helpers under src/scripts: that is where
                   ;; `treemacs-async' and `treemacs-mu4e' look for them.
                   ("scripts" "src/scripts/treemacs*.py")
                   ;; The extensions are excluded from the MELPA recipe, so
                   ;; they are pulled straight from src/extra.
                   "src/extra/treemacs-magit.el"
                   "src/extra/treemacs-mu4e.el"
                   "src/extra/treemacs-tab-bar.el")
           :ref "2ab5a3c89fa01bbbd99de9b8986908b2bc5a7b49")
  :doctor
  ("git" . ("used for the git status indicators and the commit-diff mode" required))
  ("python3" . ("speeds up git status and mu4e mail counting" optional))
  ;; `C-c f' is free: `C-c t' is the terminal namespace and `C-c r' already
  ;; belongs to `consult-recent-file' (consult is enabled by default).
  :bind
  (("C-c f t" . treemacs)
   ("C-c f d" . treemacs-select-directory)
   ("C-c f b" . treemacs-bookmark)
   ("C-c f f" . treemacs-find-file)
   ("C-c f T" . treemacs-find-tag))
  :custom
  (treemacs-position                        . 'left)
  (treemacs-width                           . 35)
  (treemacs-width-is-initially-locked       . t)
  (treemacs-sorting                         . 'alphabetic-asc)
  (treemacs-show-hidden-files               . t)
  (treemacs-select-when-already-in-treemacs . 'move-back)
  (treemacs-space-between-root-nodes        . t)
  ;; `:setq' and not `:custom': `:bind' above defers the tail of this block
  ;; with `eval-after-load', so the paths are applied to treemacs' own
  ;; `defcustom's instead of racing them.  The backquote-comma keeps the value
  ;; as a single form, otherwise `:setq' splits the list into several setqs.
  :setq
  (treemacs-persist-file            . `,(expand-file-name "treemacs-persist" backpack-state-dir))
  (treemacs-last-error-persist-file . `,(expand-file-name "treemacs-persist-at-last-error" backpack-state-dir))
  :config
  ;; Everything from here on is lazy: it runs the first time treemacs is loaded.
  ;; These modes cannot use `:global-minor-mode', that keyword sits outside the
  ;; deferred body and would pull treemacs (~350ms) into every startup.
  (treemacs-follow-mode 1)
  (treemacs-filewatch-mode 1)
  ;; `treemacs-fringe-indicator-mode' needs the `always' argument, which
  ;; `:global-minor-mode' cannot pass, and there is no fringe outside a GUI.
  (when (display-graphic-p)
    (treemacs-fringe-indicator-mode 'always))

  ;; `deferred' shells out to the python helper; `simple' is the fallback.
  (pcase (cons (and (executable-find "git") t)
               (and treemacs-python-executable t))
    (`(t . t) (treemacs-git-mode 'deferred))
    (`(t . _) (treemacs-git-mode 'simple)))

  ;; The extensions ship inside the treemacs build (see `:files' above), so
  ;; they are plain leaves gated on flags instead of their own elpaca recipes.
  (leaf treemacs-magit
    :doc "keep treemacs' git indicators in sync with magit operations"
    :when (and (not (gearp! :tools treemacs -magit))
               (gearp! :tools magit))
    :require t)

  (leaf treemacs-mu4e
    :doc "a mu4e maildir sidebar rendered with treemacs"
    :when (and (not (gearp! :tools treemacs -mu4e))
               (gearp! :email mu4e))
    :doctor ("mu" . ("needed to list and count maildirs" required))
    :require t
    :bind ("C-c f m" . treemacs-mu4e))

  (leaf treemacs-tab-bar
    :doc "scope treemacs workspaces to tab-bar tabs"
    :when (gearp! :tools treemacs tab-bar)
    :require t
    :config (treemacs-set-scope-type 'Tabs)))

(leaf treemacs-nerd-icons
  :doc "nerd-icons file and directory icons for treemacs"
  :unless (gearp! :tools treemacs -nerd-icons)
  :ensure (treemacs-nerd-icons
           :host github :repo "rainstormstudio/treemacs-nerd-icons"
           :ref "0c5ddcb978da639f01ddb023febc40fc755171e5")
  :fonts ("Symbols Nerd Font" . "used by nerd-icons for the file-type glyphs")
  ;; `:after treemacs' keeps the theme out of the startup path: the order is
  ;; still queued for `backpack ensure', but the theme is only installed when
  ;; treemacs is actually loaded, before its first render.
  :after treemacs
  :require t
  :config (treemacs-nerd-icons-config))
