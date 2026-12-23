;;; -*- lexical-binding: t; -*-
(leaf emacs-lisp
  :when (gearp! :editing emacs-lisp)
  :doc "the language you swore you'd never learn, and now you can't stop"
  :hook
  ((emacs-lisp-mode-hook lisp-mode-hook lisp-data-mode-hook) .
   (lambda ()
     (toggle-truncate-lines +1)
     (unless (gearp! :editing emacs-lisp -display-line-numbers)
       (display-line-numbers-mode +1)))))

(leaf lispy
  :when (gearp! :editing emacs-lisp)
  :ensure (lispy :host github :repo "enzuru/lispy" :ref "2b211508f18dee10d10f9291e6572634b001e6f8")
  :hook ((emacs-lisp-mode-hook lisp-mode-hook lisp-interaction-mode-hook lisp-data-mode-hook) . lispy-mode)
  :setq
  (lispy-key-theme . '(special paredit c-digits))
  (lispy-close-quotes-at-end-p . t)
  (lispy-safe-copy . t)
  (lispy-safe-delete . t)
  (lispy-safe-paste . t)
  (lispy-delete-sexp-from-within . nil))

(leaf let-completion
  :doc "Let-binding values in Elisp completion"
  :when (gearp! :editing emacs-lisp)
  :ensure (let-completion :host github :repo "gggion/let-completion.el" :ref "460cdd5a73d857d6d91469e28f84f02465db8dac")
  :hook ((emacs-lisp-mode-hook lisp-mode-hook lisp-interaction-mode-hook lisp-data-mode-hook) . let-completion-mode)
  :setq let-completion-tag-kind-alist
  '((lambda              . "λ")
    (cl-function         . "𝘧")
    (function            . "𝘧")
    (make-hash-table     . "#s")
    (quote               . "'()")
    (cons                . "cons")
    (list                . "list")
    (make-vector         . "vec")
    (vector              . "vec")
    (rx                  . "rx")
    (rx-to-string        . "rx")
    (regexp-opt          . "rx")
    (format              . "str")
    (get-buffer-create   . "buffer")
    (make-process        . "proc")
    (start-process       . "proc")
    (make-pipe-process   . "proc")))

(leaf tree-guide
  :doc "Visual tree guides for lisp code"
  :when (gearp! :editing emacs-lisp tree-guide)
  :ensure (tree-guide :host github :repo "benvvalk/tree-guide.el" :ref "eb141fbdc7f6ae9817a44473edd830b5dcfa5bc4")
  :hook ((emacs-lisp-mode-hook lisp-mode-hook lisp-interaction-mode-hook lisp-data-mode-hook) . tree-guide-mode))
