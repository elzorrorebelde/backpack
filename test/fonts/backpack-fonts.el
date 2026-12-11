;;; backpack-fonts.el --- Tests for the font macro  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)

(defmacro backpack-fonts-test--capture (&rest body)
  "Run BODY with faces, graphics and warnings stubbed.
Returns (CALLS WARNINGS), and binds `backpack--font-reported' so the
once-per-session dedup starts clean."
  `(let ((calls nil) (warnings nil))
     (let ((backpack--font-reported nil))
       (cl-letf (((symbol-function 'set-face-attribute)
                  (lambda (face frame &rest args)
                    ;; A graphical-frame stub makes Emacs recalculate some
                    ;; faces (`icon', with a real frame).  Our calls always
                    ;; pass nil as FRAME, so keep only those.
                    (when (null frame)
                      (push (list face frame args) calls))))
                 ((symbol-function 'display-warning)
                  (lambda (_type message &rest _args) (push message warnings))))
         ,@body))
     (list (nreverse calls) (nreverse warnings))))

(defmacro backpack-fonts-test--graphic (frame-p &rest body)
  "Run BODY with `display-graphic-p' answering FRAME-P."
  `(cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) ,frame-p)))
     ,@body))

(defmacro backpack-fonts-test--fonts (&rest body)
  "Run BODY with `find-font' returning a font -- every family is installed."
  `(cl-letf (((symbol-function 'find-font) (lambda (&rest _) 'font)))
     ,@body))

(ert-deftest backpack-fonts-test-default-role ()
  "16 points becomes the 160 that `:height' expects."
  (let* ((result (backpack-fonts-test--capture
                  (backpack-fonts-test--graphic t
                    (backpack-fonts-test--fonts
                     (backpack-font! "Test Mono" 16 'default)))))
         (calls (car result)))
    (should (equal calls '((default nil (:family "Test Mono" :height 160)))))
    (should-not (cadr result))))

(ert-deftest backpack-fonts-test-each-role-maps-to-its-face ()
  (let* ((result (backpack-fonts-test--capture
                  (backpack-fonts-test--graphic t
                    (backpack-fonts-test--fonts
                     (backpack-font! "Mono" 14 'fixed)
                     (backpack-font! "Prose" 15 'variable)))))
         (calls (car result)))
    (should (equal calls
                   '((fixed-pitch nil (:family "Mono" :height 140))
                     (variable-pitch nil (:family "Prose" :height 150)))))))

(ert-deftest backpack-fonts-test-long-role-names-are-accepted ()
  (let* ((result (backpack-fonts-test--capture
                  (backpack-fonts-test--graphic t
                    (backpack-fonts-test--fonts
                     (backpack-font! "Mono" 14 'fixed-pitch)
                     (backpack-font! "Prose" 15 'variable-pitch))))))
    (should (equal (car result)
                   '((fixed-pitch nil (:family "Mono" :height 140))
                     (variable-pitch nil (:family "Prose" :height 150)))))))

(ert-deftest backpack-fonts-test-role-defaults-to-default ()
  (let* ((result (backpack-fonts-test--capture
                  (backpack-fonts-test--graphic t
                    (backpack-fonts-test--fonts
                     (backpack-font! "Test Mono" 16))))))
    (should (equal (car result)
                   '((default nil (:family "Test Mono" :height 160)))))))

(ert-deftest backpack-fonts-test-size-is-optional ()
  (let* ((result (backpack-fonts-test--capture
                  (backpack-fonts-test--graphic t
                    (backpack-fonts-test--fonts
                     (backpack-font! "Test Mono" nil 'fixed))))))
    (should (equal (car result) '((fixed-pitch nil (:family "Test Mono")))))))

(ert-deftest backpack-fonts-test-fractional-points-round ()
  (let* ((result (backpack-fonts-test--capture
                  (backpack-fonts-test--graphic t
                    (backpack-fonts-test--fonts
                     (backpack-font! "Test Mono" 13.5 'default))))))
    (should (equal (car result)
                   '((default nil (:family "Test Mono" :height 135)))))))

(ert-deftest backpack-fonts-test-extra-attributes-pass-through ()
  (let* ((result (backpack-fonts-test--capture
                  (backpack-fonts-test--graphic t
                    (backpack-fonts-test--fonts
                     (backpack-font! "Test Mono" 16 'default :weight 'medium))))))
    (should (equal (car result)
                   '((default nil (:family "Test Mono" :height 160
                                :weight medium)))))))

(ert-deftest backpack-fonts-test-unknown-role-fails-at-expansion ()
  (should-error (macroexpand-all '(backpack-font! "Mono" 16 'mono))
                :type 'error))

(ert-deftest backpack-fonts-test-refuses-old-emacs-at-expansion ()
  (let ((emacs-version "28.2"))
    (should-error (macroexpand-all '(backpack-font! "Mono" 16 'default))
                  :type 'error)))

;;; Verification

(ert-deftest backpack-fonts-test-warns-once-per-missing-family ()
  "The face is still set, but the missing family is reported only once."
  (let* ((result (backpack-fonts-test--capture
                  (backpack-fonts-test--graphic t
                    (cl-letf (((symbol-function 'find-font) (lambda (&rest _) nil)))
                      (backpack-font! "Nope Mono" 16 'default)
                      (backpack-font! "Nope Mono" 16 'fixed)))))
         (calls (car result))
         (warnings (cadr result)))
    (should (equal calls
                   '((default nil (:family "Nope Mono" :height 160))
                     (fixed-pitch nil (:family "Nope Mono" :height 160)))))
    (should (= 1 (length warnings)))
    (should (string-match-p "Nope Mono" (car warnings)))
    (should (string-match-p "backpack-font!" (car warnings)))
    (should (string-match-p "default role" (car warnings)))))

(ert-deftest backpack-fonts-test-no-lookup-without-a-graphic-frame ()
  "Batch and terminal sessions cannot look fonts up, so they stay quiet."
  (let* ((result (backpack-fonts-test--capture
                  (backpack-fonts-test--graphic nil
                    (cl-letf (((symbol-function 'find-font)
                               (lambda (&rest _) (error "must not be called"))))
                      (backpack-font! "Nope Mono" 16 'default)))))
         (calls (car result)))
    (should (equal calls '((default nil (:family "Nope Mono" :height 160)))))
    (should-not (cadr result))))

(ert-deftest backpack-fonts-test-no-warning-when-family-is-installed ()
  (let* ((result (backpack-fonts-test--capture
                  (backpack-fonts-test--graphic t
                    (backpack-fonts-test--fonts
                     (backpack-font! "Test Mono" 16 'default))))))
    (should-not (cadr result))))

(provide 'backpack-fonts-test)
;;; backpack-fonts.el ends here