;;; -*- lexical-binding: t; -*-
;; Declare tree-sitter languages needed by this gear
(when (backpack-treesit-was-asked 'shell)
  (backpack-treesit-recipe! bash
    :ts-mode 'bash-ts-mode
    :remap 'sh-mode
    :url "https://github.com/tree-sitter/tree-sitter-bash"
    :ext "\\.\\(?:[ckz]?sh\\|bash\\)\\'"
    :revision "487734f87fd87118028a65a4599352fa99c9cde8"
    :versions ((:until-abi 14 :revision "v0.23.3"))))

(defun backpack--shell-setup-h ()
  "Disable line truncation and enable line numbers in shell buffers."
  (toggle-truncate-lines +1)
  (unless (gearp! :editing shell -display-line-numbers)
    (display-line-numbers-mode +1)))

(leaf sh-mode
  :doc "edit shell scripts, where quoting is a lifestyle"
  :when (gearp! :editing shell)
  :hook
  ((sh-mode-hook bash-ts-mode-hook) . electric-pair-local-mode)
  ((sh-mode-hook bash-ts-mode-hook) . backpack--shell-setup-h))

(leaf bash-ts-mode
  :doc "tree-sitter support for shell scripts"
  :when (gearp! :editing shell)
  :unless (gearp! :editing shell -treesit)
  :after sh-mode)
