;;; backpack-startup-profile.el --- Tests for the startup profiler  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Jorge Javier Araya Navarro and Backpack contributors

;;; Commentary:

;; These tests exercise the profiler's pure bookkeeping and rendering code.
;; They never start the CPU profiler or install advice, so they are fast and
;; safe to run in batch.

;;; Code:

(require 'ert)

(require 'cl-lib)

(require 'backpack-startup-profile)

(defun backpack-test--profile-env (name value)
  "Run a body with environment variable NAME set to VALUE.
This helper is used with `unwind-protect' by the tests."
  (setenv name value))

(ert-deftest test-backpack-startup-profile-env-flags ()
  "Environment variables are parsed as documented."
  :tags '(backpack startup-profile)
  (let ((old (getenv "BACKPACK_INTERNAL_PROFILE_STARTUP")))
    (unwind-protect
        (progn
          (backpack-test--profile-env "BACKPACK_INTERNAL_PROFILE_STARTUP" "1")
          (should (backpack-startup-profile--env-flag-p
                   "BACKPACK_INTERNAL_PROFILE_STARTUP"))
          (backpack-test--profile-env "BACKPACK_INTERNAL_PROFILE_STARTUP" "yes")
          (should (backpack-startup-profile--env-flag-p
                   "BACKPACK_INTERNAL_PROFILE_STARTUP"))
          (backpack-test--profile-env "BACKPACK_INTERNAL_PROFILE_STARTUP" "0")
          (should-not (backpack-startup-profile--env-flag-p
                       "BACKPACK_INTERNAL_PROFILE_STARTUP"))
          (backpack-test--profile-env "BACKPACK_INTERNAL_PROFILE_STARTUP" "off")
          (should-not (backpack-startup-profile--env-flag-p
                       "BACKPACK_INTERNAL_PROFILE_STARTUP"))
          (backpack-test--profile-env "BACKPACK_INTERNAL_PROFILE_STARTUP" nil)
          (should-not (backpack-startup-profile--env-flag-p
                       "BACKPACK_INTERNAL_PROFILE_STARTUP")))
      (backpack-test--profile-env "BACKPACK_INTERNAL_PROFILE_STARTUP" old))))

(ert-deftest test-backpack-startup-profile-mark-deltas ()
  "Marks record elapsed steps and GC deltas."
  :tags '(backpack startup-profile)
  (let ((backpack-startup-profile--active t)
        (backpack-startup-profile--panicked nil)
        (backpack-startup-profile--marks nil)
        (backpack-startup-profile--errors 0)
        (backpack-startup-profile--origin (current-time)))
    (backpack-startup-profile-mark "first")
    (backpack-startup-profile-mark "second")
    (should (= 2 (length backpack-startup-profile--marks)))
    (let ((latest (car backpack-startup-profile--marks))
          (first (car (last backpack-startup-profile--marks))))
      (should (equal "second" (plist-get latest :name)))
      (should (equal "first" (plist-get first :name)))
      (should (>= (plist-get latest :step) 0.0))
      (should (>= (plist-get latest :gc) 0.0))
      (should (>= (plist-get latest :gcs) 0)))))

(ert-deftest test-backpack-startup-profile-mark-inactive-noop ()
  "Marks are a no-op when the profiler is inactive."
  :tags '(backpack startup-profile)
  (let ((backpack-startup-profile--active nil)
        (backpack-startup-profile--marks nil))
    (backpack-startup-profile-mark "ignored")
    (should-not backpack-startup-profile--marks)))

(ert-deftest test-backpack-startup-profile-self-time-math ()
  "Nested frames subtract child durations and GC from self time."
  :tags '(backpack startup-profile)
  (let ((backpack-startup-profile--active t)
        (backpack-startup-profile--panicked nil)
        (backpack-startup-profile--stack nil)
        (backpack-startup-profile--nodes nil)
        (backpack-startup-profile--next-id 0)
        (backpack-startup-profile--errors 0)
        (backpack-startup-profile--error-messages nil)
        (gc-elapsed 0.0)
        (times '(0.0 1.0 3.0 4.0)))
    (cl-letf (((symbol-function 'backpack-startup-profile--now)
               (lambda () (pop times))))
      (let* ((parent (backpack-startup-profile--push 'load "parent"))
             (child (backpack-startup-profile--push 'load "child")))
        (backpack-startup-profile--pop child)
        (backpack-startup-profile--pop parent)))
    (should (= 2 (length backpack-startup-profile--nodes)))
    (dolist (node backpack-startup-profile--nodes)
      (pcase (plist-get node :name)
        ("child"
         (should (= 2.0 (plist-get node :total)))
         (should (= 2.0 (plist-get node :self)))
         (should (= 0.0 (plist-get node :gc))))
        ("parent"
         (should (= 4.0 (plist-get node :total)))
         (should (= 2.0 (plist-get node :self)))
         (should (= 2.0 (plist-get node :child-total))))))))

(ert-deftest test-backpack-startup-profile-require-only-when-new ()
  "Requires that were already loaded are not recorded again."
  :tags '(backpack startup-profile)
  (let ((backpack-startup-profile--active t)
        (backpack-startup-profile--panicked nil)
        (backpack-startup-profile--stack nil)
        (backpack-startup-profile--nodes nil)
        (backpack-startup-profile--next-id 0)
        (backpack-startup-profile--errors 0)
        (backpack-startup-profile--error-messages nil)
        (orig (lambda (&rest _) 'ok)))
    (cl-letf (((symbol-function 'featurep) (lambda (_feature) nil)))
      (backpack-startup-profile--require-advice orig 'fake-feature)
      (should (= 1 (length backpack-startup-profile--nodes))))
    (cl-letf (((symbol-function 'featurep) (lambda (_feature) t)))
      (backpack-startup-profile--require-advice orig 'fake-feature)
      (should (= 1 (length backpack-startup-profile--nodes))))))

(ert-deftest test-backpack-startup-profile-advice-error-is-safe ()
  "A recorder error never prevents the advised function from running."
  :tags '(backpack startup-profile)
  (let ((backpack-startup-profile--active t)
        (backpack-startup-profile--panicked nil)
        (backpack-startup-profile--errors 0)
        (backpack-startup-profile--error-messages nil))
    (cl-letf (((symbol-function 'backpack-startup-profile--push)
               (lambda (&rest _) (error "Deliberate profiler bug"))))
      (should (eq :ok (backpack-startup-profile--load-advice
                       (lambda (&rest _) :ok) "dummy-file"))))
    (should (> backpack-startup-profile--errors 0))))

(ert-deftest test-backpack-startup-profile-report-renders-synthetic-data ()
  "The report renderer handles a complete synthetic profile."
  :tags '(backpack startup-profile)
  (let* ((backpack-startup-profile--emacs-dir "/repo/")
         (backpack-startup-profile--report-view 'flat)
         (data (list :version 1
                     :timestamp "2026-01-01T00:00:00+0000"
                     :emacs-version "30.1"
                     :system-type "gnu/linux"
                     :system-configuration "x86_64-pc-linux-gnu"
                     :native-comp t
                     :graphic t
                     :daemon nil
                     :total 1.0
                     :after-init-time 0.7
                     :backpack-init-time 0.9
                     :displayed-buffer "*scratch*"
                     :inhibit-startup-screen t
                     :initial-buffer-choice nil
                     :warnings 0
                     :gcs 2
                     :gc-elapsed 0.1
                     :errors 0
                     :error-messages nil
                     :marks (list (list :name "start" :at 0.1 :step 0.1
                                        :gc 0.0 :gcs 0)
                                  (list :name "finish" :at 1.0 :step 0.9
                                        :gc 0.05 :gcs 2))
                     :nodes (list
                             (list :id 1 :kind 'load :name "parent"
                                   :file "/repo/lisp/backpack.el" :parent nil
                                   :depth 0 :start 0.1 :end 0.6
                                   :total 0.5 :self 0.4 :gc 0.01)
                             (list :id 2 :kind 'require :name "child"
                                   :file nil :parent 1 :depth 1
                                   :start 0.2 :end 0.5 :total 0.3
                                   :self 0.25 :gc 0.01)
                             (list :id 3 :kind 'hook :name "after-init-hook"
                                   :file nil :parent nil :depth 0
                                   :start 0.6 :end 0.7 :total 0.1
                                   :self 0.1 :gc 0.0)
                             (list :id 4 :kind 'load :name "theme"
                                   :file "/repo/lisp/gears/ui/theme.el"
                                   :parent nil :depth 0 :start 0.05 :end 0.15
                                   :total 0.1 :self 0.08 :gc 0.0)
                             (list :id 5 :kind 'form :name "(setq foo 1)"
                                   :file nil :parent nil :depth 0
                                   :start 0.8 :end 0.9 :total 0.1
                                   :self 0.1 :gc 0.0))
                     :elpaca (list
                              :packages (list (list :name "vertico"
                                                    :start 0.1 :end 0.9
                                                    :total 0.8 :self 0.7
                                                    :wait 0.1))
                              :steps (list (list :package "vertico"
                                                 :name "Activating"
                                                 :start 0.1 :end 0.2
                                                 :total 0.1))
                              :queues (list (list :id 0 :type 'init
                                                  :start 0.1 :end 0.9)))
                     :cpu (list :file "/repo/cpu.eld"
                                :top '(("backpack-start" 10 50.0 10.0)
                                       ("load" 5 25.0 5.0))))))
    (let ((report (backpack-startup-profile--format-report data t)))
      (should (string-match-p "Backpack startup profile" report))
      (should (string-match-p "Phase timeline" report))
      (should (string-match-p "Startup hooks" report))
      (should (string-match-p "Elpaca packages" report))
      (should (string-match-p "Slowest loads and requires" report))
      (should (string-match-p "Backpack gear files" report))
      (should (string-match-p "User init forms" report))
      (should (string-match-p "Hot functions (CPU)" report))
      (should (string-match-p "backpack-start" report)))
    (let ((backpack-startup-profile--report-view 'tree))
      (let ((report (backpack-startup-profile--format-report data t)))
        (should (string-match-p "Load tree" report))
        (should (string-match-p "backpack\.el" report))
        (should (string-match-p "child" report))))))

(ert-deftest test-backpack-startup-profile-json-serialization ()
  "The JSON view is valid and contains the report sections."
  :tags '(backpack startup-profile)
  (let* ((backpack-startup-profile--emacs-dir "/repo/")
         (data (list :version 1
                     :timestamp "2026-01-01T00:00:00+0000"
                     :emacs-version "30.1"
                     :system-type "gnu/linux"
                     :system-configuration "x86_64-pc-linux-gnu"
                     :native-comp t :graphic t :daemon nil
                     :total 1.0 :after-init-time 0.7
                     :backpack-init-time 0.9 :displayed-buffer "*scratch*"
                     :inhibit-startup-screen t :initial-buffer-choice nil
                     :warnings 0 :gcs 2 :gc-elapsed 0.1
                     :errors 0 :error-messages nil
                     :marks (list (list :name "start" :at 0.1 :step 0.1
                                        :gc 0.0 :gcs 0))
                     :nodes (list (list :id 1 :kind 'load :name "theme"
                                        :file "/repo/lisp/gears/ui/theme.el"
                                        :parent nil :depth 0 :start 0.05
                                        :end 0.15 :total 0.1 :self 0.08
                                        :gc 0.0))
                     :elpaca nil :cpu nil))
         (json (backpack-startup-profile--format-json data))
         (parsed (json-parse-string json :object-type 'hash-table)))
    (should (stringp json))
    (should (= 1 (gethash "schema_version" parsed)))
    (should (gethash "summary" parsed))
    (should (vectorp (gethash "phases" parsed)))
    (should (gethash "loads" parsed))
    (should (vectorp (gethash "gears" parsed)))
    (should (= 1 (length (gethash "gears" parsed))))))

(ert-deftest test-backpack-startup-profile-serialization-is-readable ()
  "Serialized profile data can be read back as Elisp."
  :tags '(backpack startup-profile)
  (let* ((data (list :version 1 :total 0.5 :nodes nil :marks nil))
         (serialized (backpack-startup-profile--serialize-data data))
         (read-back (with-temp-buffer
                      (insert serialized)
                      (goto-char (point-min))
                      (read (current-buffer)))))
    (should (equal 1 (plist-get read-back :version)))
    (should (= 0.5 (plist-get read-back :total)))))

(ert-deftest test-backpack-startup-profile-loads-without-cl-lib ()
  "The profiler loads on its own in a pristine Emacs.
`early-init.el' loads it before anything else in the boot sequence, so
`cl-lib' is not available yet and the module must require it itself.
Regression test for `void-function cl-defun' breaking `backpack profile'."
  :tags '(backpack startup-profile)
  (let* ((source (expand-file-name "lisp/backpack-startup-profile.el"
                                   backpack-emacs-dir))
         (emacs (or (and invocation-directory invocation-name
                         (expand-file-name invocation-name
                                           invocation-directory))
                    "emacs"))
         (buffer (generate-new-buffer " *backpack-profile-load*"))
         (form (format (concat "(progn "
                               "(when (featurep 'cl-lib) (kill-emacs 2)) "
                               "(load %S nil t) "
                               "(princ \"ok\"))")
                       source))
         status output)
    (unwind-protect
        (progn
          (setq status (call-process emacs nil buffer nil
                                     "-Q" "--batch" "--eval" form))
          (setq output (with-current-buffer buffer (buffer-string)))
          (should (= 0 status))
          (should (equal "ok" output)))
      (kill-buffer buffer))))

(ert-deftest test-backpack-startup-profile-keeps-cache-out-of-recentf ()
  "Profile runs are Backpack's output, not recently visited files.
`recentf' tracks whatever `find-file' opens, so a profile dump landed in
\"Switch to:\" as a candidate the user can only delete."
  :tags '(backpack startup-profile)
  (require 'recentf)
  (should (memq #'backpack--recentf-exclude-p recentf-exclude))
  (should-not (recentf-include-p
               (expand-file-name "etc/startup/startup-20261211-174445-cpu.eld"
                                 backpack-cache-dir)))
  (should (recentf-include-p
           (expand-file-name "lisp/backpack.el" backpack-emacs-dir))))

(provide 'backpack-startup-profile-tests)
;;; backpack-startup-profile.el ends here
