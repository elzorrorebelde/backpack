;;; -*- lexical-binding: t; -*-
(defun backpack--make-setup-h ()
  "Disable line truncation and enable line numbers in Makefile buffers."
  (toggle-truncate-lines +1)
  (unless (gearp! :editing make -display-line-numbers)
    (display-line-numbers-mode +1)))

(leaf make-mode
  :doc "tabs vs spaces? here there's only tabs. always tabs."
  :when (gearp! :editing make)
  :hook
  ((makefile-mode-hook makefile-gmake-mode-hook makefile-bsdmake-mode-hook) . electric-pair-local-mode)
  ((makefile-mode-hook makefile-gmake-mode-hook makefile-bsdmake-mode-hook) . backpack--make-setup-h))
