;;; -*- lexical-binding: t; -*-

;;; Tests for the `:idle' leaf keyword and Backpack's shared idle queue.

(require 'ert)
(require 'cl-lib)

(defmacro backpack-idle-test--clean (&rest body)
  "Run BODY with an empty idle queue and no timer left behind."
  `(let ((backpack--idle-queue nil)
         (backpack--idle-timer nil))
     (unwind-protect
         (progn ,@body)
       (when (timerp backpack--idle-timer)
         (cancel-timer backpack--idle-timer))
       (setq backpack--idle-queue nil
             backpack--idle-timer nil))))

(ert-deftest backpack-idle-delay-is-random-and-bounded ()
  "Delays stay inside the configured bounds and are not a constant."
  (let ((samples (cl-loop repeat 200 collect (backpack--idle-delay))))
    (should (cl-every (lambda (delay)
                        (and (>= delay backpack--idle-min-delay)
                             (<= delay backpack--idle-max-delay)))
                      samples))
    (should (> (length (delete-dups (copy-sequence samples))) 10))))

(ert-deftest backpack-idle-keyword-is-registered-before-require ()
  "`:idle' must sit before `:require' in `leaf-keywords'.
Leaf expands the plist right to left, so that position is what keeps
`:require'/`:config'/`:global-minor-mode' inside the timer."
  (let* ((keys (leaf-plist-keys leaf-keywords))
         (idle (cl-position :idle keys))
         (require (cl-position :require keys)))
    (should (integerp idle))
    (should (integerp require))
    (should (< idle require))))

(ert-deftest backpack-idle-keyword-defers-activation-not-registration ()
  "`:bind' and `:hook' stay immediate; the load-forcing body waits."
  (let* ((exp (prin1-to-string
               (macroexpand-all
                '(leaf backpack-idle-test-pkg
                   :ensure backpack-idle-test-pkg
                   :idle t
                   :bind (("C-c z" . backpack-idle-test-cmd))
                   :hook (backpack-idle-test-mode-hook . backpack-idle-test-h)
                   :global-minor-mode backpack-idle-test-global-mode
                   :config (backpack-idle-test-config)))))
         (idle (string-match "backpack-idle-schedule" exp)))
    (should idle)
    (dolist (immediate '("leaf-keys" "add-hook"))
      (let ((pos (string-match (regexp-quote immediate) exp)))
        (should pos)
        (should (< pos idle))))
    (dolist (deferred '("backpack-idle-test-global-mode 1"
                        "backpack-idle-test-config"))
      (let ((pos (string-match (regexp-quote deferred) exp)))
        (should pos)
        (should (> pos idle))))))

(ert-deftest backpack-idle-keyword-value-plumbing ()
  "`:idle t' emits a nil delay (random); `:idle <n>' pins n seconds."
  (let ((exp-t (prin1-to-string
                (macroexpand-all
                 '(leaf backpack-idle-test-a :idle t :config (ignore)))))
        (exp-n (prin1-to-string
                (macroexpand-all
                 '(leaf backpack-idle-test-b :idle 2.5 :config (ignore))))))
    (should (string-match-p "backpack-idle-schedule" exp-t))
    (should (string-match-p "\"backpack-idle-test-a\" nil" exp-t))
    (should (string-match-p "\"backpack-idle-test-b\" 2.5" exp-n))))

(ert-deftest backpack-idle-keyword-emits-call-not-side-effects ()
  "Expanding a leaf must not run its body.
The template is `eval'ed at macro-expansion time; a side effect there
would leak into the generated code."
  (backpack-idle-test--clean
   (let ((ran nil))
     (let ((noninteractive nil))
       (macroexpand-all
        `(leaf backpack-idle-test-pkg
           :idle t
           :config (setq ran t))))
     (should-not ran))))

(ert-deftest backpack-idle-leaf-is-skipped-in-batch ()
  "Batch sessions have no idle time, and `:idle' is runtime setup.
Running it there would start servers and load Org inside `ensure'."
  (defvar backpack-idle-test--flag nil)
  (setq backpack-idle-test--flag nil)
  (let ((noninteractive t))
    (eval '(leaf backpack-idle-test-local
             :idle t
             :config (setq backpack-idle-test--flag :ran))
          t))
  (should-not backpack-idle-test--flag)
  (should-not backpack--idle-queue))

(ert-deftest backpack-idle-schedule-defers-when-interactive ()
  "Scheduling arms one timer and does not run the work immediately."
  (backpack-idle-test--clean
   (let ((ran nil)
         (noninteractive nil))
     (backpack-idle-schedule (lambda () (setq ran t)) "later")
     (should-not ran)
     (should (timerp backpack--idle-timer))
     (should (= 1 (length backpack--idle-queue))))))

(ert-deftest backpack-idle-drain-runs-one-entry-per-firing ()
  "One firing must not run the whole queue: that would lump the costs."
  (backpack-idle-test--clean
   (let ((order nil)
         (noninteractive nil))
     (backpack-idle-schedule (lambda () (push 1 order)) "one")
     (backpack-idle-schedule (lambda () (push 2 order)) "two")
     (backpack--idle-drain)
     (should (equal order '(1)))
     (should (= 1 (length backpack--idle-queue)))
     (should (timerp backpack--idle-timer))
     (backpack-idle-run-all)
     (should (equal order '(2 1))))))

(ert-deftest backpack-idle-run-silences-echo-area-but-still-logs ()
  "Deferred work must not paint the echo area, yet stay in *Messages*."
  (backpack-idle-test--clean
   (let ((inhibit-during nil)
         (noninteractive nil))
     (backpack-idle-schedule
      (lambda ()
        (setq inhibit-during inhibit-message)
        (message "backpack-idle-test--logged-line"))
      "quiet")
     (backpack-idle-run-all)
     (should inhibit-during)
     (should (with-current-buffer (get-buffer-create "*Messages*")
               (save-excursion
                 (goto-char (point-min))
                 (search-forward "backpack-idle-test--logged-line" nil t)))))))

(ert-deftest backpack-idle-run-all-clears-queue-and-timer ()
  (backpack-idle-test--clean
   (let ((noninteractive nil))
     (backpack-idle-schedule #'ignore "one")
     (backpack-idle-run-all)
     (should-not backpack--idle-queue)
     (should-not backpack--idle-timer))))

(ert-deftest backpack-idle-queue-isolates-errors ()
  "A failing entry is reported and the rest still runs."
  (backpack-idle-test--clean
   (let ((ok nil)
         (warned nil)
         (noninteractive nil))
     (cl-letf (((symbol-function 'display-warning)
                (lambda (_type message &rest _args) (setq warned message))))
       (backpack-idle-schedule (lambda () (error "boom")) "broken")
       (backpack-idle-schedule (lambda () (setq ok t)) "fine")
       (backpack-idle-run-all))
     (should ok)
     (should (stringp warned))
     (should (string-match-p "broken" warned)))))

(ert-deftest backpack-idle-explicit-delay-wins-over-random ()
  (backpack-idle-test--clean
   (let ((noninteractive nil))
     (backpack-idle-schedule #'ignore "slow" 3.0)
     (should (= 3.0 (backpack--idle-next-delay)))
     (backpack-idle-schedule #'ignore "fast" 0.25)
     (should (= 0.25 (backpack--idle-next-delay))))))

(provide 'backpack-idle-tests)