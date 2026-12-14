;;; -*- lexical-binding: t; -*-
(require 'xdg)

(leaf mu4e-query
  :when (gearp! :email mu4e)
  :doc "use Emacs lisp to create valid mu queries"
  :ensure (mu4e-query :host github :repo "mickeynp/mu4e-query" :ref "088d14e210a870a85cef11a307a68d41b202063d")
  :require t
  :leaf-defer nil)

(leaf mu4e-contrib
  :unless (gearp! :email mu4e -fix-msg-background-color)
  :after mu4e
  :preface
  (defun shr-no-colourise-region (&rest ignore))
  :custom
  (mu4e-html2text-command . 'mu4e-shr2text)
  (shr-color-visible-luminance-min . 60)
  (shr-color-visible-distance-min . 5)
  :advice
  (:around shr-colorize-region shr-no-colourise-region))

(leaf mu4e
  :when (gearp! :email mu4e)
  :tag "email" "mu4e"
  :ensure (mu4e :host github :repo "djcb/mu" :ref "5a5c4bd4bbea46c4018f5346bb1a995a0827b2af"
                 :files ("mu4e/*.el" "mu4e/*.el.in"))
  :doctor
  ("msmtp" . "program that sends email")
  :bind
  ("C-c u"      .       mu4e)
  (:mu4e-main-mode-map
   ("x"         .       bury-buffer)
   ("I"         .       mu4e-update-index)
   ("<tab>"     .       shr-next-link)
   ("<backtab>" .       shr-previous-link))
  (:mu4e-headers-mode-map
   ("M"         .       mu4e-headers-mark-all)
   ("N"         .       mu4e-headers-mark-all-unread-read))
  :preface
  (defvar backpack/mu4e--window-configuration nil
    "Window configuration saved before entering mu4e.")
  (defun backpack/mu4e-save-window-configuration (&rest _)
    "Save the current window configuration before mu4e takes over."
    (setq backpack/mu4e--window-configuration
          (current-window-configuration)))
  (defun backpack/mu4e-restore-window-configuration ()
    "Restore the window configuration that was active before mu4e."
    (when backpack/mu4e--window-configuration
      (set-window-configuration backpack/mu4e--window-configuration)
      (setq backpack/mu4e--window-configuration nil)))
  (defun backpack/mu4e-compose-goodies ()
    "Apply the mu4e compose mode settings."
    (set-fill-column 72)
    (turn-on-auto-fill)
    (electric-indent-local-mode -1)
    (when (gearp! :checkers spelling)
      (jinx-mode 1)))
  (defun backpack/mu4e~headers-human-date (msg)
    "Show date without year if message is from current year; show the year otherwise."
    (let* ((date (mu4e-msg-field msg :date))
           (tm   (decode-time date))
           (cur  (decode-time (current-time)))
           (day  (nth 3 tm))
           (mon  (nth 4 tm))
           (year (nth 5 tm))
           (cyr  (nth 5 cur)))
      (if (= year cyr)
          (format-time-string mu4e-headers-time-format date)
        (format-time-string mu4e-headers-date-format date))))
  ;; RET on a MIME button runs `gnus-mm-display-part', which asks the
  ;; mailcap for a viewer.  For application/pdf that resolves to
  ;; `doc-view-mode' (it precedes `pdf-view-mode' in `mailcap-mime-data'
  ;; and Lisp viewers are preferred over shell commands), and
  ;; `mm-display-external' calls it on a file-less `*mm*' buffer holding
  ;; the raw part -- which renders nothing and leaves the raw bytes on
  ;; screen.  So PDF attachments are diverted here: pdf-tools when the
  ;; pdf gear armed it, an external viewer otherwise.
  (defun backpack/mu4e--pdf-part-p (handle)
    "Non-nil when HANDLE is a PDF attachment that is not shown yet."
    (and (not (mm-handle-displayed-p handle))
         (let ((type (mm-handle-media-type handle)))
           (and (stringp type)
                (string-prefix-p "application/pdf" type)))))
  (defun backpack/mu4e--pdf-attachment-file (handle)
    "Write PDF HANDLE to a file and return its name.

The file goes under `backpack-nonessential-dir', not into mu4e's own
`mu4e--temp-dir': that directory is deleted when mu4e quits, and the
per-view temporaries are deleted when the view buffer is killed, while
a pdf-view buffer must keep its file around.  The name is derived from
the attachment's, so pressing RET again reuses the same file."
    (let* ((raw (mm-handle-filename handle))
           (name (and raw
                      (gnus-map-function mm-file-name-rewrite-functions
                                         (file-name-nondirectory raw))))
           (name (if (and (stringp name) (> (length name) 0))
                     (replace-regexp-in-string "/" "-" name)
                   "attachment.pdf"))
           (name (if (string-suffix-p ".pdf" (downcase name))
                     name
                   (concat name ".pdf")))
           (dir (expand-file-name "mu4e/attachments"
                                  backpack-nonessential-dir))
           (file (expand-file-name name dir)))
      (unless (file-directory-p dir)
        (make-directory dir t))
      (mm-save-part-to-file handle file)
      file))
  (defun backpack/mu4e--show-pdf-attachment (handle)
    "Open PDF HANDLE with pdf-tools, or externally when unavailable.

pdf-tools is used when the pdf gear armed it (`backpack--pdf-tools-ready',
i.e. the gear is enabled and `epdfinfo' was built); the visit goes
through `auto-mode-alist' so the gear's lazy dispatcher
(`backpack--pdf-view-dispatch') does the actual loading.  Note that
`pdf-view-mode' is not autoloaded by pdf-tools, so it is `fboundp' only
after the first PDF has been opened -- it cannot be part of this
condition.  Otherwise the file is opened the way mu4e's own \"open\"
MIME-part action does (`mu4e-view-open-program', xdg-open by default)."
    (let ((file (backpack/mu4e--pdf-attachment-file handle)))
      (if (bound-and-true-p backpack--pdf-tools-ready)
          (progn
            ;; The file is rewritten on every RET; a buffer already
            ;; visiting it must not keep showing the previous contents.
            (when-let* ((buf (find-buffer-visiting file)))
              (with-current-buffer buf
                (revert-buffer t t)))
            (find-file-read-only file))
        (mu4e--view-open-file file))))
  (defun backpack/mu4e--enter-mime-part (orig handle)
    "Show HANDLE on RET, opening PDF attachments with pdf-tools.

Around `gnus-mm-display-part'.  Only PDF parts in a mu4e view buffer
are diverted; everything else keeps Gnus' behaviour (ORIG)."
    (if (and (derived-mode-p 'mu4e-view-mode)
             (backpack/mu4e--pdf-part-p handle))
        (backpack/mu4e--show-pdf-attachment handle)
      (funcall orig handle)))
  :hook
  (mu4e-compose-mode-hook . backpack/mu4e-compose-goodies)
  (mu4e-quit-hook . backpack/mu4e-restore-window-configuration)
  :advice
  (:before mu4e backpack/mu4e-save-window-configuration)
  (:override mu4e~headers-human-date backpack/mu4e~headers-human-date)
  (:around gnus-mm-display-part backpack/mu4e--enter-mime-part)
  :custom
  (gnus-article-date-headers            .       '(combined-local-lapsed))
  (mu4e-maildir                         .       "~/Maildir")
  (mu4e-update-interval                 .       5)
  (mu4e-attachment-dir                  .       `,(xdg-user-dir "DOWNLOAD"))
  (mu4e-change-filenames-when-moving    .       t)
  (mail-user-agent                      .       'mu4e-user-agent)
  (message-citation-line-function       .       'message-insert-formatted-citation-line)
  (mu4e-compose-format-flowed           .       t)
  (mu4e-headers-auto-update             .       t)
  (mu4e-headers-date-format             .       "%d/%m/%Y %H:%M")
  (mu4e-index-cleanup                   .       t)
  (mu4e-index-lazy-check                .       nil)
  (mu4e-main-hide-personal-addresses    .       t)
  (mu4e-main-buffer-name                .       "*mu4e-main*")
  (mu4e-use-fancy-chars                 .       t)
  (mu4e-context-policy                  .       'pick-first) ;; start with the first (default) context;
  (mu4e-compose-context-policy          .       'ask) ;; ask for context if no context matches;
  (message-kill-buffer-on-exit          .       t)
  ;; optional
  ;; store link to message if in header view, not to header query:
  (org-mu4e-link-query-in-headers-mode  .       nil)
  ;; don't have to confirm when quitting:
  (mu4e-confirm-quit                    .       nil)
  ;; number of visible headers in horizontal split view:
  (mu4e-headers-visible-lines           .       5)
  ;; hide annoying "mu4e Retrieving mail..." msg in mini buffer:
  (mu4e-hide-index-messages             .       t)
  ;; M-x find-function RET message-citation-line-format for docs:
  (message-citation-line-function       .       'message-insert-formatted-citation-line)
  ;; by default do show related emails:
  (mu4e-search-include-related          .       nil)
  ;; ommit duplicates
  (mu4e-search-skip-duplicates          .       t)
  (mu4e-headers-attach-mark             .       `("a" . ,(propertize "@" 'face '(:foreground "gold" :weight bold))))
  (mu4e-headers-calendar-mark           .       `("c" . ,(propertize "%" 'face '(:foreground "deep sky blue"))))
  (mu4e-headers-draft-mark              .       `("D" . ,(propertize "*" 'face '(:foreground "orange" :slant italic))))
  (mu4e-headers-encrypted-mark          .       `("x" . ,(propertize "?" 'face '(:foreground "medium purple" :weight bold))))
  (mu4e-headers-flagged-mark            .       `("F" . ,(propertize "+" 'face '(:foreground "red" :weight bold))))
  (mu4e-headers-list-mark               .       `("l" . ,(propertize "L" 'face '(:foreground "forest green"))))
  (mu4e-headers-new-mark                .       `("N" . ,(propertize "!" 'face '(:foreground "orange red" :weight bold))))
  (mu4e-headers-passed-mark             .       `("P" . ,(propertize ">" 'face '(:foreground "gray"))))
  (mu4e-headers-personal-mark           .       `("p" . ,(propertize "y" 'face '(:foreground "light sea green" :slant italic))))
  (mu4e-headers-replied-mark            .       `("R" . ,(propertize "R" 'face '(:foreground "steel blue" :weight bold))))
  (mu4e-headers-seen-mark               .       `("S" . ,(propertize "]" 'face '(:foreground "gray55"))))
  (mu4e-headers-signed-mark             .       `("s" . ,(propertize "{" 'face '(:foreground "green4" :weight bold))))
  (mu4e-headers-trashed-mark            .       `("T" . ,(propertize "X" 'face '(:foreground "firebrick" :weight bold))))
  (mu4e-headers-unread-mark             .       `("u" . ,(propertize "[" 'face '(:foreground "dodger blue" :weight bold))))
  (mu4e-headers-date-format             .       "%b %-d, %Y") ; e.g., "mar 3 2024"
  (mu4e-headers-time-format             .       "%b %-d, %H:%M") ; e.g., "mar 3, 17:47"
  ;; Gmail style headers
  (mu4e-headers-fields                  .       '((:human-date  . 14)
                                                  (:flags       . 8)
                                                  (:from        . 31)
                                                  (:subject     . 88)))
  ;; Plain `setq', deliberately in `:init'.  `:custom' runs
  ;; `customize-set-variable', which calls `custom-load-symbol' and loads the
  ;; library defining the option: `send-mail-function' alone pulled sendmail +
  ;; rfc2047 + mm-util into every startup (~130 ms).  `:config' would not do
  ;; either -- `:bind'/`:hook' make leaf defer the whole body in
  ;; `eval-after-load 'mu4e', and these must be set before mu4e loads.
  ;; None of them has a custom `:set' function, and
  ;; `message-send-mail-with-sendmail' is autoloaded, so it resolves when a
  ;; message is actually sent.
  :init
  (setq sendmail-program (executable-find "msmtp")
        message-sendmail-f-is-evil t
        message-sendmail-extra-arguments '("--read-envelope-from")
        message-send-mail-function #'message-send-mail-with-sendmail
        send-mail-function #'message-send-mail-with-sendmail)
  :config
  (setf (alist-get 'trash mu4e-marks)
        '(:char ("d" . "▼")
                :prompt "dtrash"
                :dyn-target (lambda (target msg) (mu4e-get-trash-folder msg))
                ;; Here's the main difference to the regular trash mark, no +T
                ;; before -N so the message is not marked as IMAP-deleted, unless
                ;; it's Gmail.
                :action (lambda (docid msg target)
                          (let ((maildir (mu4e-message-field msg :maildir)))
                            (if (string-match-p "Gmail\\|Google" maildir)
                                (mu4e--server-move docid (mu4e--mark-check-target target) "+T+S-u-N")
                              (mu4e--server-move docid (mu4e--mark-check-target target) "+S-u-N"))))))
  (setf (alist-get 'refile mu4e-marks)
        '(:char ("r" . "▶")
                :prompt "refile"
                :dyn-target (lambda (target msg) (mu4e-get-refile-folder msg))
                ;; Notice the special treatment for Gmail.
                :action (lambda (docid msg target)
                          (let ((maildir (mu4e-message-field msg :maildir)))
                            (if (string-match-p "Gmail\\|Google" maildir)
                                (mu4e--server-remove docid)
                              (mu4e--server-move docid (mu4e--mark-check-target target) "+S-u-N")))))))
