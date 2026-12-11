;; -*- lexical-binding: t; -*-
(cl-defmacro backpack/mu4e-easy-context
             (&key
              c-name maildir mail
              (sent-action 'sent)
              (name user-full-name)
              (sig (format "Sent from GNU Emacs %s" emacs-version)))
  "Create an mu4e account context from the keyword arguments.

C-NAME names the context, MAILDIR is its folder root and MAIL is the
address.  SENT-ACTION, NAME and SIG set the sent-mail behaviour, the
sender name and the signature.  See the README for the supported keywords."
  (declare (debug (&rest sexp)))
  (let
                 ((inbox      (concat "/" maildir "/Inbox"))
                  (sent       (concat "/" maildir "/Sent"))
                  (trash      (concat "/" maildir "/Trash"))
                  (refile     (concat "/" maildir "/Archive"))
                  (draft      (concat "/" maildir "/Drafts")))
               `(with-eval-after-load "mu4e-context"
                  (make-mu4e-context
                   :name ,c-name
                   :match-func
                   (lambda (msg)
                     (when msg
                       (string-match-p
                        (concat "^/" ,maildir "/")
                        (mu4e-message-field msg :maildir))))
                   :vars '((user-mail-address              .       ,mail)
                           (user-full-name                 .       ,name)
                           (mu4e-sent-folder               .       ,sent)
                           (mu4e-drafts-folder             .       ,draft)
                           (mu4e-trash-folder              .       ,trash)
                           (mu4e-refile-folder             .       ,refile)
                           (mu4e-compose-signature         .       (concat ,sig))
                           (mu4e-sent-messages-behavior    .       ,sent-action)
                           (message-signature              .       ,sig)
                           (mu4e-maildir-shortcuts         .
                                                           ((,inbox        .       ?i)
                                                            (,sent         .       ?s)
                                                            (,trash        .       ?t)
                                                            (,refile       .       ?a)
                                                            (,draft        .       ?d))))))))

(provide 'backpack-email-utils)

