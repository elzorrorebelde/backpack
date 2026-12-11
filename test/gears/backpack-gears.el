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

(provide 'backpack-gears-test)
;;; backpack-gears.el ends here