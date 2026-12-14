;;; -*- lexical-binding: t; -*-
(require 'ert)

(load-file (expand-file-name "test/buffers/backpack-buffers.el" backpack-emacs-dir))

(load-file (expand-file-name "test/pouch/backpack-pouch.el" backpack-emacs-dir))

(load-file (expand-file-name "test/treesit/backpack-treesit.el" backpack-emacs-dir))

(load-file (expand-file-name "test/inventory/backpack-inventory.el" backpack-emacs-dir))

(load-file (expand-file-name "test/devenv/backpack-devenv.el" backpack-emacs-dir))

(load-file (expand-file-name "test/sync/backpack-sync.el" backpack-emacs-dir))

(load-file (expand-file-name "test/platform/backpack-platform.el" backpack-emacs-dir))

(load-file (expand-file-name "test/idle/backpack-idle.el" backpack-emacs-dir))

(load-file (expand-file-name "test/gears/backpack-gears.el" backpack-emacs-dir))

(load-file (expand-file-name "test/gears/backpack-jinx.el" backpack-emacs-dir))

(load-file (expand-file-name "test/gears/backpack-mu4e-pdf.el" backpack-emacs-dir))

(load-file (expand-file-name "test/fonts/backpack-fonts.el" backpack-emacs-dir))

(load-file (expand-file-name "test/startup/backpack-frame-colors.el" backpack-emacs-dir))

(load-file (expand-file-name "test/startup/backpack-startup-profile.el" backpack-emacs-dir))

(load-file (expand-file-name "test/native-comp/backpack-native-comp.el" backpack-emacs-dir))

(provide 'all-tests)
