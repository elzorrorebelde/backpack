;;; backpack-mu4e-pdf.el --- Tests for mu4e's PDF attachment handling  -*- lexical-binding: t; -*-

;;; Commentary:

;; The gear file is a `leaf' declaration, and evaluating it would queue a
;; package install, so only its definitions are loaded here.  mu4e and Gnus
;; are not loaded by the suite; the handful of MIME helpers the gear calls
;; are stubbed, and the handles are plain lists.
;;
;; What is covered: which parts are treated as PDF attachments, where the
;; part is written (Backpack's deletable cache, not mu4e's temp dir) and the
;; pdf-tools / external-viewer branching of the RET handler.

;;; Code:

(require 'ert)
(require 'cl-lib)

;; Declared here because `mm-decode' is not loaded by the suite.
(defvar mm-file-name-rewrite-functions nil
  "Placeholder for the Gnus option the gear calls `gnus-map-function' on.")

(defvar backpack-nonessential-dir nil
  "Set by `backpack' from the repo location; re-bound in the tests.")

;; `derived-mode-p' only knows modes that were really defined, so give the
;; suite a stand-in with the same name as mu4e's view mode.
(unless (fboundp 'mu4e-view-mode)
  (define-derived-mode mu4e-view-mode special-mode "mu4e-view"
    "Stand-in for mu4e's message view mode."))

(defun backpack-mu4e-pdf-test--definitions (form)
  "Return the `defun'/`defvar'/`defconst' forms found anywhere in FORM.
Dotted pairs are walked too: leaf keyword arguments use them."
  (cond
   ((not (consp form)) nil)
   ((memq (car form) '(defun defvar defconst)) (list form))
   (t (append (backpack-mu4e-pdf-test--definitions (car form))
              (backpack-mu4e-pdf-test--definitions (cdr form))))))

;; Load the gears' definitions, skipping the `leaf' forms themselves.
;; The pdf gear is included for the readiness flag the mu4e gear reads.
(dolist (gear '("lisp/gears/tools/pdf.el"
                "lisp/gears/email/mu4e.el"))
  (with-temp-buffer
    (insert-file-contents (expand-file-name gear backpack-emacs-dir))
    (goto-char (point-min))
    (let (form)
      (while (progn (setq form (ignore-errors (read (current-buffer)))) form)
        (dolist (def (backpack-mu4e-pdf-test--definitions form))
          (eval def t))))))

;;; Helpers

(defmacro backpack-mu4e-pdf-test--with-stubs (&rest body)
  "Run BODY with the MIME helpers the gear uses stubbed out.
A handle is a list (TYPE FILENAME DISPLAYED)."
  (declare (indent 0))
  `(cl-letf (((symbol-function 'mm-handle-media-type)
              (lambda (handle) (nth 0 handle)))
             ((symbol-function 'mm-handle-filename)
              (lambda (handle) (nth 1 handle)))
             ((symbol-function 'mm-handle-displayed-p)
              (lambda (handle) (nth 2 handle)))
             ((symbol-function 'gnus-map-function)
              (lambda (_funs filename) filename)))
     ,@body))

(defmacro backpack-mu4e-pdf-test--with-cache (file &rest body)
  "Run BODY with `backpack-nonessential-dir' bound to a fresh tmp directory.
FILE is the symbol to bind that directory to."
  (declare (indent 1))
  `(let ((,file (make-temp-file "backpack-mu4e-pdf-" t)))
     (let ((backpack-nonessential-dir ,file))
       (unwind-protect (progn ,@body)
         (delete-directory ,file t)))))

;;; Tests

(ert-deftest backpack-mu4e-pdf-part-detection ()
  "PDF parts that are not shown yet are diverted; the rest is not."
  (backpack-mu4e-pdf-test--with-stubs
    (should (backpack/mu4e--pdf-part-p
             '("application/pdf" "informe.pdf" nil)))
    ;; Type parameters travel with the media type.
    (should (backpack/mu4e--pdf-part-p
             '("application/pdf; name=informe.pdf" "informe.pdf" nil)))
    (should-not (backpack/mu4e--pdf-part-p
                 '("image/png" "foto.png" nil)))
    (should-not (backpack/mu4e--pdf-part-p
                 '("application/zip" "paquete.zip" nil)))
    ;; A part that is already displayed is left to Gnus, which removes it.
    (should-not (backpack/mu4e--pdf-part-p
                 '("application/pdf" "informe.pdf" t)))))

(ert-deftest backpack-mu4e-pdf-attachment-file-lives-under-the-cache ()
  "The part is written to a stable path in the deletable cache."
  (backpack-mu4e-pdf-test--with-cache cache
    (let ((saved nil))
      (backpack-mu4e-pdf-test--with-stubs
        (cl-letf (((symbol-function 'mm-save-part-to-file)
                   (lambda (handle file) (push (cons handle file) saved))))
          (let ((file (backpack/mu4e--pdf-attachment-file
                       '("application/pdf" "informe.pdf" nil))))
            (should (equal file
                           (expand-file-name "mu4e/attachments/informe.pdf"
                                             cache)))
            ;; The attachment directory is created on demand, even though the
            ;; directory itself is what `make-directory' had to build.
            (should (file-directory-p
                     (expand-file-name "mu4e/attachments" cache)))
            (should (equal saved
                           (list (cons '("application/pdf" "informe.pdf" nil)
                                       file)))))
          ;; A second visit reuses the same file instead of piling up copies.
          (should (equal (backpack/mu4e--pdf-attachment-file
                          '("application/pdf" "informe.pdf" nil))
                         (expand-file-name "mu4e/attachments/informe.pdf"
                                           cache)))
          (should (= (length saved) 2)))))))

(ert-deftest backpack-mu4e-pdf-attachment-file-names ()
  "The stored name is the attachment's, with directories stripped and a
`.pdf' extension ensured."
  (backpack-mu4e-pdf-test--with-cache cache
    (backpack-mu4e-pdf-test--with-stubs
      (cl-letf (((symbol-function 'mm-save-part-to-file) (lambda (_h _f) nil)))
        (dolist (case '(("ruta/informe.PDF" . "informe.PDF")
                        ("sin-extension" . "sin-extension.pdf")
                        (nil . "attachment.pdf")
                        ("" . "attachment.pdf")))
          (let ((file (backpack/mu4e--pdf-attachment-file
                       (list "application/pdf" (car case) nil))))
            (should (equal (file-name-nondirectory file) (cdr case)))
            (should (equal (file-name-directory file)
                           (expand-file-name "mu4e/attachments/" cache)))))))))

(ert-deftest backpack-mu4e-pdf-show-uses-pdf-tools-when-ready ()
  "With the pdf gear armed, the file is visited in this Emacs.
`pdf-view-mode' is not even `fboundp' in the suite -- pdf-tools does not
autoload it -- so this also pins the branch not depending on that: the
pdf gear's readiness flag alone decides."
  (backpack-mu4e-pdf-test--with-cache cache
    (let ((visited nil)
          (opened nil))
      (backpack-mu4e-pdf-test--with-stubs
        (cl-letf (((symbol-function 'mm-save-part-to-file) (lambda (_h _f) nil))
                  ((symbol-function 'find-buffer-visiting) (lambda (&rest _) nil))
                  ((symbol-function 'find-file-read-only)
                   (lambda (file &rest _) (push file visited)))
                  ((symbol-function 'mu4e--view-open-file)
                   (lambda (file &rest _) (push file opened))))
          (let ((backpack--pdf-tools-ready t))
            (backpack/mu4e--show-pdf-attachment
             '("application/pdf" "informe.pdf" nil))))
        (let ((expected (expand-file-name "mu4e/attachments/informe.pdf" cache)))
          (should (equal visited (list expected)))
          (should-not opened))))))

(ert-deftest backpack-mu4e-pdf-show-falls-back-to-the-external-viewer ()
  "Without pdf-tools the file is handed to mu4e's own open helper."
  (backpack-mu4e-pdf-test--with-cache cache
    (let ((visited nil)
          (opened nil))
      (backpack-mu4e-pdf-test--with-stubs
        (cl-letf (((symbol-function 'mm-save-part-to-file) (lambda (_h _f) nil))
                  ((symbol-function 'find-file-read-only)
                   (lambda (file &rest _) (push file visited)))
                  ((symbol-function 'mu4e--view-open-file)
                   (lambda (file &rest _) (push file opened))))
          ;; The gear is either off or its epdfinfo is missing: the variable
          ;; the pdf gear sets is nil in both cases.
          (let ((backpack--pdf-tools-ready nil))
            (backpack/mu4e--show-pdf-attachment
             '("application/pdf" "informe.pdf" nil))))
        (let ((expected (expand-file-name "mu4e/attachments/informe.pdf" cache)))
          (should (equal opened (list expected)))
          (should-not visited))))))

(ert-deftest backpack-mu4e-pdf-show-reverts-a-visited-file ()
  "Re-pressing RET rewrites the file; a live buffer must not keep the old one."
  (backpack-mu4e-pdf-test--with-cache cache
    (let ((reverted nil))
      (backpack-mu4e-pdf-test--with-stubs
        (cl-letf (((symbol-function 'mm-save-part-to-file) (lambda (_h _f) nil))
                  ((symbol-function 'find-buffer-visiting)
                   (lambda (file) (with-current-buffer (get-buffer-create "fake.pdf")
                                    (push file reverted)
                                    (current-buffer))))
                  ((symbol-function 'revert-buffer)
                   (lambda (&rest _) (setq reverted (cons 'reverted reverted))))
                  ((symbol-function 'find-file-read-only) (lambda (&rest _) nil)))
          (let ((backpack--pdf-tools-ready t))
            (backpack/mu4e--show-pdf-attachment
             '("application/pdf" "informe.pdf" nil)))
          (kill-buffer "fake.pdf"))
        (should (equal reverted
                       (list 'reverted
                             (expand-file-name "mu4e/attachments/informe.pdf"
                                               cache))))))))

(ert-deftest backpack-mu4e-enter-routes-only-pdf-parts-in-mu4e ()
  "RET keeps Gnus' behaviour for everything but PDF parts in mu4e views."
  (let ((delegated nil)
        (shown nil))
    (backpack-mu4e-pdf-test--with-stubs
      (cl-letf (((symbol-function 'backpack/mu4e--show-pdf-attachment)
                 (lambda (handle) (push handle shown))))
        ;; A PDF in mu4e's view buffer.
        (let ((major-mode 'mu4e-view-mode))
          (backpack/mu4e--enter-mime-part
           (lambda (handle) (push handle delegated))
           '("application/pdf" "informe.pdf" nil)))
        (should (equal shown '(("application/pdf" "informe.pdf" nil))))
        (should-not delegated)
        ;; A non-PDF part in the same buffer.
        (let ((major-mode 'mu4e-view-mode))
          (backpack/mu4e--enter-mime-part
           (lambda (handle) (push handle delegated))
           '("image/png" "foto.png" nil)))
        (should (equal delegated '(("image/png" "foto.png" nil))))
        (should (= (length shown) 1))
        ;; A PDF outside mu4e's view (a plain Gnus article, say).
        (let ((major-mode 'fundamental-mode))
          (backpack/mu4e--enter-mime-part
           (lambda (handle) (push handle delegated))
           '("application/pdf" "informe.pdf" nil)))
        (should (= (length delegated) 2))
        (should (= (length shown) 1))))))

(ert-deftest backpack-pdf-tools-ready-defaults-to-nil ()
  "Other gears may ask the pdf gear's readiness flag without guarding it."
  (should-not (bound-and-true-p backpack--pdf-tools-ready)))

(provide 'backpack-mu4e-pdf)

;;; backpack-mu4e-pdf.el ends here
