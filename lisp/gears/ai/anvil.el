;; -*- lexical-binding: t; -*-

(defun backpack--anvil-start-on-idle ()
  "Install (if needed), enable and start the anvil MCP server.
Installation, module loading and server start-up cost ~0.5 s; running
them here, from an idle timer, keeps that off the startup critical path
while still bringing the server up as soon as Emacs is idle."
  (unless (file-exists-p (expand-file-name "anvil-stdio.sh"
                                           anvil-server-install-directory))
    (anvil-server-install))
  (anvil-enable)
  (anvil-server-start))

(defun backpack--anvil-schedule-start-h ()
  "Schedule the anvil start-up once startup has finished.
Runs on `backpack-user-after-init-hook' so packages are already active
when the timer fires."
  (run-with-idle-timer 0.5 nil #'backpack--anvil-start-on-idle))

(leaf anvil
  :doc "Emacs MCP server — Forge Emacs into an AI’s Weapon"
  :url "https://github.com/zawatton/anvil.el"
  :when (gearp! :ai anvil)
  :ensure (anvil :host github :repo "zawatton/anvil.el"
                 :ref "4306ea1058c6b7b659f2ac1f27426bfc1178eb5f"
                 :files ("anvil*.el" "anvil-stdio.sh"))
  :hook (backpack-user-after-init-hook . backpack--anvil-schedule-start-h)
  :setq
  (anvil-modules . '(worker eval org file host git proc fs emacs text clipboard data net))
  :custom
  (anvil-server-install-directory . `,(expand-file-name "anvil" backpack-nonessential-dir))
  :config
  (setq anvil-optional-modules
        (append
         (when (gearp! :ai anvil ide)                                           '(ide))
         (when (gearp! :ai anvil state)                                         '(sqlite org-index))
         (when (gearp! :ai anvil cron)                                          '(cron))
         (when (gearp! :ai anvil http)                                          '(http sqlite org-index))
         (when (gearp! :ai anvil browser)                                       '(browser))
         (when (gearp! :ai anvil mu4e)                                          '(mu4e))
         (when (gearp! :ai anvil wanderlust)                                    '(wl))
         (when (gearp! :ai anvil elisp)                                         '(elisp))
         (when (gearp! :ai anvil memory)                                        '(memory))
         (when (gearp! :ai anvil worklog)                                       '(worklog))
         (when (gearp! :ai anvil state)                                         '(state))
         (when (gearp! :ai anvil defs)                                          '(defs))
         (when (and (gearp! :ai anvil context) (gearp! :ai anvil state))        '(context))
         (when (and (gearp! :ai anvil shell-filter) (gearp! :ai anvil state))   '(shell-filter)))))
