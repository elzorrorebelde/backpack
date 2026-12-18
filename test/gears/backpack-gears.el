;;; backpack-gears.el --- Tests for the gear manifest  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)

(ert-deftest backpack-gear-files-all-exist ()
  "Every gear in the manifest resolves to a file on disk.
`backpack-load-gear-files' no longer lists gear files inline, so a typo
or a forgotten entry has to fail here."
  (should (> (length backpack--gear-files) 60))
  (dolist (gear backpack--gear-files)
    (should (file-exists-p
             (expand-file-name (concat "gears/" gear ".el") backpack-core-dir)))))

(ert-deftest backpack-gear-files-are-unique ()
  "A duplicated entry would load the same gear twice."
  (should (= (length backpack--gear-files)
             (length (delete-dups (copy-sequence backpack--gear-files))))))

(ert-deftest backpack-gear-embark-consult-is-pinned-package ()
  "The embark gear declares embark-consult as a pinned Elpaca package.
The MELPA/GNU ELPA recipe for `embark' excludes embark-consult.el, so
without its own package declaration Embark warns when Consult loads."
  (let ((file (expand-file-name "gears/completion/embark.el"
                                backpack-core-dir))
        (form nil))
    (with-temp-buffer
      (insert-file-contents file)
      (condition-case nil
          (while t
            (let ((sexp (read (current-buffer))))
              (when (and (eq (car-safe sexp) 'leaf)
                         (eq (cadr sexp) 'embark-consult))
                (setq form sexp))))
        (end-of-file nil)))
    (should form)
    (let ((ensure (plist-get (cddr form) :ensure)))
      (should (eq (car-safe ensure) 'embark-consult))
      (should (equal (plist-get (cdr ensure) :ref)
                     "87e53827cf6659dcc4ac4e54be9af34aeca44f6e")))))

(provide 'backpack-gears-test)
;;; backpack-gears.el ends here