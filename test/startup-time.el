;;; -*- lexical-binding: t; -*-
(require 'ert)

(defun backpack-measure-emacs-startup ()
  "Return the startup time in seconds, measured from `before-init-time'."
  (float-time (time-subtract after-init-time before-init-time)))

(ert-deftest test-emacs-startup-time ()
  "Display Emacs' startup time."
  :tags '(performance startup-time)
  (let ((load-time (backpack-measure-emacs-startup)))
    (should (numberp load-time))
    (message "⏰ Emacs startup time: %.3f second(s)" load-time)
    (should t)))

(provide 'startup-time)
