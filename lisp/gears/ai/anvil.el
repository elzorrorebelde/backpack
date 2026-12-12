;; -*- lexical-binding: t; -*-

(leaf anvil
  :doc "Emacs MCP server — Forge Emacs into an AI’s Weapon"
  :url "https://github.com/zawatton/anvil.el"
  :when (gearp! :ai anvil)
  :ensure (anvil :host github :repo "zawatton/anvil.el"
                 :ref "4306ea1058c6b7b659f2ac1f27426bfc1178eb5f"
                 :files ("anvil*.el" "anvil-stdio.sh"))
  ;; The body runs from Backpack's idle queue.  `:idle t' expands *inside*
  ;; the `elpaca' form, so the timer is only created once the package is
  ;; installed and active -- no need for the old
  ;; `backpack-user-after-init-hook' dance.
  :idle t
  :preface
  (defun backpack--anvil-quiet-spawn (orig &rest args)
    "Run ORIG with ARGS without painting the echo area.
`anvil-worker-enable' defers `anvil-worker-spawn' with `run-at-time 1',
so it runs outside the `inhibit-message' binding that Backpack's idle
queue establishes and would otherwise flash the pool announcement."
    (let ((inhibit-message t))
      (apply orig args)))
  :setq
  (anvil-modules . '(worker eval org file host git proc fs emacs text clipboard data net))
  ;; Cada worker es un daemon Emacs completo (~90 MB RSS).  El lane `batch'
  ;; no tiene trabajo propio: con tamano 0 el clasificador degrada esas
  ;; llamadas a `:write' (anvil-worker.el:408), asi que se ahorra un proceso
  ;; sin perder capacidad.  El lane `read' baja a 1 porque el pool de 2 solo
  ;; se justifica con lecturas concurrentes.
  (anvil-worker-read-pool-size . 1)
  (anvil-worker-batch-pool-size . 0)
  :custom
  (anvil-server-install-directory . `,(expand-file-name "anvil" backpack-nonessential-dir))
  :config
  (progn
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
           (when (and (gearp! :ai anvil shell-filter) (gearp! :ai anvil state))   '(shell-filter))))
    ;; Install/enable/start costs ~0.5 s (module loading included); `:idle t'
    ;; keeps it off the startup path while bringing the server up as soon as
    ;; Emacs is idle.  All three commands are autoloaded, so no `:require'.
    (unless (advice-member-p #'backpack--anvil-quiet-spawn 'anvil-worker-spawn)
      (advice-add 'anvil-worker-spawn :around #'backpack--anvil-quiet-spawn))
    ;; `anvil-worker.el' solo hace `write-region ... 'append' sobre
    ;; `anvil-worker.log'; nada lo rota.  Al arrancar, si paso de 1 MiB,
    ;; se guarda una generacion anterior.
    (let ((log (expand-file-name "anvil-worker.log" user-emacs-directory)))
      (when (and (file-regular-p log)
                 (> (file-attribute-size (file-attributes log))
                    (* 1024 1024)))
        (rename-file log (concat log ".1") t)))
    (unless (file-exists-p (expand-file-name "anvil-stdio.sh"
                                             anvil-server-install-directory))
      (anvil-server-install))
    (anvil-enable)
    (anvil-server-start)))