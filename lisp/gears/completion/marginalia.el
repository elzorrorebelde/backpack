;;; -*- lexical-binding: t; -*-
(leaf marginalia
  :doc "adds marginalia to the minibuffer completions"
  :unless (gearp! :completion -marginalia)
  :ensure (marginalia :ref "42eafcfddbe88d92ed96521a00a5a90a49bac4dd")
  :bind (:minibuffer-local-map
         ("M-A" . marginalia-cycle))
  :leaf-defer nil
  :config
  (marginalia-mode))
