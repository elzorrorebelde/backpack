;;; -*- lexical-binding: t; -*-
;; Declare tree-sitter languages needed by this gear
(when (backpack-treesit-was-asked 'rust)
  (backpack-treesit-recipe! rust
    :ts-mode 'rust-ts-mode
    :remap 'rust-mode
    :url "https://github.com/tree-sitter/tree-sitter-rust"
    :ext "\\.rs\\'"
    :versions ((:until-abi 14 :revision "3d087c3df25286140393ddecc339208fae107149"))))

(defun backpack--rust-setup-h ()
  "Disable line truncation and enable line numbers in Rust buffers."
  (toggle-truncate-lines +1)
  (unless (gearp! :editing rust -display-line-numbers)
    (display-line-numbers-mode +1)))

(leaf rust-mode
  :doc "the borrow checker said no, and it was right"
  :ensure (rust-mode :ref "0058837c048cc031ca1a13f598a6a6604777458b")
  :when (gearp! :editing rust)
  :hook
  ((rust-mode-hook rust-ts-mode-hook) . electric-pair-local-mode)
  ((rust-mode-hook rust-ts-mode-hook) . backpack--rust-setup-h)
  :config
  (leaf cargo-mode
    :doc "Cargo process support for Emacs"
    :when (gearp! :editing rust cargo)
    :ensure (cargo-mode :ref "33528954218f8957a26f3fef506c3537823d569d")
    :doctor ("cargo" . "the Rust package manager")
    :custom (compilation-scroll-output . t)
    :hook ((rust-mode-hook rust-ts-mode-hook) . cargo-minor-mode)))

(leaf eglot
  :doc "Language Server Protocol support for rust-mode"
  :when (and (gearp! :editing rust) (gearp! :editing rust lsp))
  :doctor
  ("rust-analyzer" . "an implementation of Language Server Protocol for the Rust programming language")
  :hook ((rust-mode-hook rust-ts-mode-hook) . eglot-ensure)
  :config
  (add-to-list 'eglot-server-programs '(rust-mode . ("rust-analyzer")))
  (add-to-list 'eglot-server-programs '(rust-ts-mode . ("rust-analyzer"))))

(leaf ob-rust
  :doc "Rust source blocks in org-mode"
  :when (and (gearp! :editing rust) (gearp! :editing org))
  :after org
  :ensure (ob-rust :ref "be059d231fafeb24a658db212a55ccdc55c0c500")
  :doctor ("rustc" . "the Rust compiler")
  :config
  (org-babel-do-load-languages
   'org-babel-load-languages (append org-babel-load-languages '((rust . t)))))
