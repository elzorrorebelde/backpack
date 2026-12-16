;;; -*- lexical-binding: t; -*-
;; Mark treesit-auto for activation in sync mode (needed for grammar
;; installation).  This must come BEFORE the leaf declaration so the
;; package is registered before elpaca processes the queue.  We also
;; refuse to even register treesit-auto when this Emacs was built
;; without tree-sitter support: the package's own load-time code
;; calls treesit C functions that are not bound on such builds, which
;; would crash the gear before our :unless can take effect.
(when (and (not (gearp! :ui -treesit))
           (backpack-treesit-available-p))
  (backpack-enable-on-sync! treesit-auto))

(leaf treesit-auto
  :doc "activate treesit everywhere"
  :unless (or (gearp! :ui -treesit)
              (not (backpack-treesit-available-p)))
  :ensure (treesit-auto :ref "e10d10adcf1a71d2c1813b44be00774237dad750")
  :require t
  :advice
  (:around treesit-install-language-grammar
           (lambda (orig-fun lang &optional out-dir)
             "Ensure that all grammars are compiled and put on `backpack-tree-sitter-installation-dir'.
On Emacs 29, `treesit-install-language-grammar' does not accept an
OUT-DIR argument, so we call it with LANG only and let grammars land
in the default location \(<user-emacs-directory>/tree-sitter/\)."
             (if (>= emacs-major-version 30)
                 (funcall orig-fun lang (or out-dir backpack-tree-sitter-installation-dir))
               (funcall orig-fun lang))))
  :init
  ;; Grammars are installed by `backpack ensure', never at runtime.
  ;; Disable both treesit-auto's install prompt and Emacs 31's
  ;; `treesit-auto-install-grammar'.  When a grammar is missing,
  ;; Backpack's treesit advices show an echo-area warning naming the
  ;; gear to enable instead of prompting the user.
  (setq treesit-auto-install nil)
  (when (boundp 'treesit-auto-install-grammar)
    (setq treesit-auto-install-grammar 'never))
  :config
  ;; Set treesit-auto-langs to only the languages declared by enabled gears
  (when backpack--treesit-langs
    (setq treesit-auto-langs backpack--treesit-langs))
  (add-to-list 'treesit-extra-load-path backpack-tree-sitter-installation-dir)
  ;; Only enable the global mode in normal mode, not during sync
  (unless (backpack-sync-mode-p)
    (global-treesit-auto-mode)))
