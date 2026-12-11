;; -*- lexical-binding: t; -*-

(defun backpack--powershell-setup-h ()
  "Enable line numbers in PowerShell buffers unless the gear disables them."
  (unless (gearp! :editing powershell -display-line-numbers)
    (display-line-numbers-mode +1)))

(defun backpack--powershell-unbind-h ()
  "Remove the autoloaded `powershell' command from the command list."
  (when (fboundp 'powershell)
    (fmakunbound 'powershell)))

(leaf powershell-mode
  :doc "Major mode for editing PowerShell scripts"
  :when (gearp! :editing powershell)
  :ensure (powershell :ref "ae60e11c96cc1767f05ce0cab6a917240ce2e37a")
  :doctor ("pwsh" . ("PowerShell 7+ cross-platform shell" optional))
  :hook
  (powershell-mode-hook . backpack--powershell-setup-h))

;; When only the editing gear is active (no :term powershell), remove
;; the autoloaded inferior shell command to avoid exposing it in M-x.
;; Must run after all packages are activated so the autoload exists.
(when (and (gearp! :editing powershell)
           (not (gearp! :term powershell)))
  (add-hook 'backpack-user-after-init-hook #'backpack--powershell-unbind-h))
