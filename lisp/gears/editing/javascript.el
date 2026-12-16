;;; -*- lexical-binding: t; -*-
;; Declare tree-sitter languages needed by this gear
(when (or (backpack-treesit-was-asked 'javascript)
          ;; svelte-ts-mode reuses js-ts-mode's font-lock settings, which
          ;; include jsdoc rules.
          (backpack-treesit-was-asked 'svelte "30.1"))
  (backpack-treesit-recipe! javascript
    :ts-mode 'js-ts-mode
    :remap 'js-mode
    :url "https://github.com/tree-sitter/tree-sitter-javascript"
    :ext "\\.js\\'"
    :versions ((:until-abi 14 :revision "39798e26b6d4dbcee8e522b8db83f8b2df33a5ea")))
  ;; Emacs 30+ `js--treesit-font-lock-settings' includes JSDoc rules
  ;; unconditionally, and modes reusing it (svelte-ts-mode) do not guard
  ;; them behind `treesit-ready-p'.  Without this grammar,
  ;; `treesit-major-mode-setup' fails to compile the jsdoc queries and
  ;; aborts mode setup.  Pin the same revision Emacs ships in
  ;; `treesit-language-source-alist'.
  (backpack-treesit-recipe! jsdoc
    :url "https://github.com/tree-sitter/tree-sitter-jsdoc"
    :revision "b253abf68a73217b7a52c0ec254f4b6a7bb86665"))

(leaf js
  :doc "the language that keeps giving (and taking away semicolons)"
  :when (gearp! :editing javascript)
  :mode "\\.js\\'"
  :hook
  ((js-mode-hook js-ts-mode-hook) . electric-pair-local-mode)
  ((js-mode-hook js-ts-mode-hook) .
   (lambda ()
     (toggle-truncate-lines +1)
     (unless (gearp! :editing javascript -display-line-numbers)
       (display-line-numbers-mode +1)))))

(leaf js-ts-mode
  :doc "tree-sitter support for JavaScript"
  :when (gearp! :editing javascript)
  :unless (gearp! :editing javascript -treesit)
  :mode "\\.js\\'"
  :after js)

(leaf js2-mode
  :doc "improved JavaScript editing with AST-based analysis"
  :when (gearp! :editing javascript js2)
  :ensure (js2-mode :ref "41d0e7f5ef51109c682016baa6fc6846e03e8517")
  :hook (js-mode-hook . js2-minor-mode))

(leaf eglot
  :doc "Language Server Protocol support for JavaScript"
  :when (and (gearp! :editing javascript) (gearp! :editing javascript lsp))
  :doctor ("typescript-language-server" . ("the LSP server for JavaScript and TypeScript" required))
  :hook ((js-mode-hook js-ts-mode-hook) . eglot-ensure))
