;; -*- lexical-binding: t; -*-

(leaf eca
  :doc "Editor Code Assistant (ECA) integration for Emacs"
  :url "https://eca.dev"
  :when (gearp! :ai eca)
  :ensure (eca :host github :repo "editor-code-assistant/eca-emacs"
               :ref "3be9714e1e0fe957c06a55cacd7dd6cc5b866968"
               :files ("*.el"))
  :doctor ("eca" . ("server binary" 'required)))
