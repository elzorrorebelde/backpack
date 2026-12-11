;;; backpack-startup-profile.el --- Profile Emacs startup step by step  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Jorge Javier Araya Navarro and Backpack contributors

;; Author: Jorge Javier Araya Navarro <jorge@esavara.cr>
;; URL: https://github.com/shackra/backpack

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Development-only startup profiler, driven by `backpack profile'.  It is
;; loaded by `early-init.el' only when the CLI's internal child signal is set;
;; normal startups pay nothing for it.
;;
;; The profiler records:
;;
;;   * a phase timeline (explicit marks inserted in the boot sequence),
;;   * a tree of every `load'/`require' with total, self and GC time,
;;   * startup hook spans,
;;   * elpaca queue/package/build-step timings (from elpaca's own log),
;;   * every deferred form from the user's init file,
;;   * a CPU profile of the whole startup,
;;   * the first buffer actually displayed, detected from a one-shot idle
;;     timer scheduled at `window-setup-hook' (after the first redisplay).
;;
;; Results are written to `.cache/etc/startup/' as a readable `.eld' file, a
;; human-readable `.txt' file and a raw CPU profile, and the report is shown
;; in the `*Backpack Startup Profile*' buffer.
;;
;; The profiler must never break boot: every advice body is wrapped so that
;; profiler errors are swallowed, and collection stops after repeated errors.

;;; Code:

;; `early-init.el' loads this file before anything else, so `cl-lib' is not
;; necessarily available yet: require it explicitly instead of relying on the
;; caller (that omission made every `backpack profile' run die on `cl-defun').
(require 'cl-lib)

;;; Variables

(defvar backpack-startup-profile--active nil
  "Non-nil while the startup profiler is collecting events.")

(defvar backpack-startup-profile--panicked nil
  "Non-nil if collection was stopped because of repeated profiler errors.")

(defvar backpack-startup-profile--errors 0
  "Number of internal profiler errors seen during this run.")

(defvar backpack-startup-profile--error-messages nil
  "The first few profiler error messages, newest first.")

(defvar backpack-startup-profile--origin
  (if (and (boundp 'before-init-time) before-init-time)
      (copy-sequence before-init-time)
    (current-time))
  "Emacs process start time, used as zero for all measurements.")

(defvar backpack-startup-profile--emacs-dir
  (file-name-as-directory (expand-file-name user-emacs-directory))
  "Backpack checkout directory captured when the profiler is loaded.")

(defvar backpack-startup-profile--output-dir
  (expand-file-name ".cache/etc/startup/" backpack-startup-profile--emacs-dir)
  "Directory where startup profile runs are written.")

(defvar backpack-startup-profile--marks nil
  "Timeline checkpoints, newest first.")

(defvar backpack-startup-profile--nodes nil
  "Completed profiler nodes, newest first.")

(defvar backpack-startup-profile--stack nil
  "Currently open profiler frames, innermost first.")

(defvar backpack-startup-profile--next-id 0
  "Id to assign to the next profiler node.")

(defvar backpack-startup-profile--finish-time nil
  "Offset (seconds) at which the first buffer was considered displayed.")

(defvar backpack-startup-profile--finished nil
  "Non-nil once the profiler finished and wrote its results.")

(defvar backpack-startup-profile--finish-scheduled nil
  "Non-nil once the one-shot finish timer was scheduled.")

(defvar backpack-startup-profile--displayed-buffer nil
  "Name of the buffer that was displayed when startup finished.")

(defvar backpack-startup-profile--data nil
  "Collected startup profile data (a plist).")

(defvar backpack-startup-profile--report-text nil
  "Rendered report text for the current profiler run.")

(defvar backpack-startup-profile--report-view 'flat
  "Current report view, either `flat' or `tree'.")

(defvar backpack-startup-profile--report-buffer-name "*Backpack Startup Profile*"
  "Name of the startup profile report buffer.")

(defvar backpack-startup-profile--show t
  "Non-nil means open the report buffer when the profile finishes.
Set by `backpack profile' in the child Emacs; not a user-facing option.")

(defvar backpack-startup-profile--exit nil
  "Non-nil means write the report and exit when profiling finishes.
Set by `backpack profile' in the child Emacs; not a user-facing option.")

(defvar backpack-startup-profile--json nil
  "Non-nil means write the profile as JSON instead of a human report.
Set by `backpack profile --json' in the child Emacs; not user-facing.")

(defvar backpack-startup-profile-insignificant-time 0.005
  "Entries faster than this many seconds are hidden from the flat tables.")

(defvar backpack-startup-profile--advice nil
  "Alist of (FUNCTION . ADVICE) installed by the profiler.")

(defvar backpack-startup-profile--added-hooks nil
  "List of (HOOK . FUNCTION) added by the profiler.")

(defvar backpack-startup-profile--cpu-profile nil
  "The CPU profile object for the current run.")

(defvar backpack-startup-profile--cpu-top nil
  "Top CPU functions for the current run.
Each entry is (NAME SAMPLES PERCENT MILLISECONDS).")

(defvar backpack-startup-profile--cpu-file nil
  "Path to the raw CPU profile written for the current run.")

(defvar backpack-startup-profile--cpu-started nil
  "Non-nil if this run started Emacs' CPU profiler.")

(defvar backpack-startup-profile--run-stamp nil
  "Timestamp string shared by all files written for the current run.")

(defvar backpack-startup-profile--elpaca-ends (make-hash-table :test #'eq)
  "Map of elpaca package id to its finish offset in seconds.")

(defvar backpack-startup-profile--queues-open nil
  "Alist of (QUEUE-ID . PLIST) for elpaca queues still processing.")

(defvar backpack-startup-profile--queues nil
  "Completed elpaca queue spans, newest first.")

(defvar backpack-startup-profile--report-files nil
  "Alist of (KIND . PATH) written for the current run.")

(defvar backpack-startup-profile--saved-enable-local-variables nil
  "Value of `enable-local-variables' before profiling changed it.")

(defvar backpack-startup-profile--changed-enable-local-variables nil
  "Non-nil if profiling changed `enable-local-variables'.")

;;; Time helpers

(defun backpack-startup-profile--now ()
  "Return seconds elapsed since `backpack-startup-profile--origin'."
  (float-time (time-subtract (current-time)
                             backpack-startup-profile--origin)))

(defun backpack-startup-profile--time->offset (time)
  "Convert TIME to seconds since the profiler origin."
  (if (and time (consp time))
      (float-time (time-subtract time backpack-startup-profile--origin))
    0.0))

;;; Error handling

(defun backpack-startup-profile--record-error (err)
  "Record profiler error ERR without signalling.
Collection is disabled after too many errors so a profiler bug can never
break the user's startup."
  (setq backpack-startup-profile--errors
        (1+ backpack-startup-profile--errors))
  (when (< (length backpack-startup-profile--error-messages) 5)
    (push (if (stringp err) err (error-message-string err))
          backpack-startup-profile--error-messages))
  (when (>= backpack-startup-profile--errors 25)
    (setq backpack-startup-profile--panicked t
          backpack-startup-profile--active nil)))

(defun backpack-startup-profile-active-p ()
  "Return non-nil if the startup profiler is collecting events."
  (and backpack-startup-profile--active
       (not backpack-startup-profile--panicked)))

(defun backpack-startup-profile-mark (name)
  "Record a timeline checkpoint called NAME.
No-op unless the profiler is active.  The first mark measures time since
Emacs started; each following mark measures the step since the previous one."
  (when (backpack-startup-profile-active-p)
    (condition-case err
        (let* ((at (backpack-startup-profile--now))
               (prev (car backpack-startup-profile--marks))
               (prev-at (if prev (plist-get prev :at) 0.0))
               (prev-gc (if prev (plist-get prev :gc-total) 0.0))
               (prev-gcs (if prev (plist-get prev :gcs-total) 0)))
          (push (list :name (format "%s" name)
                      :at at
                      :step (max 0.0 (- at prev-at))
                      :gc (max 0.0 (- (float gc-elapsed) prev-gc))
                      :gcs (max 0 (- gcs-done prev-gcs))
                      :gc-total (float gc-elapsed)
                      :gcs-total gcs-done)
                backpack-startup-profile--marks))
      (error (backpack-startup-profile--record-error err)))))

;;; Recorder core

(defun backpack-startup-profile--push (kind name &optional file)
  "Open a profiler frame of KIND called NAME, optionally associated with FILE.
Return the frame plist."
  (let* ((id (1+ backpack-startup-profile--next-id))
         (parent (car backpack-startup-profile--stack))
         (frame (list :id id
                      :kind kind
                      :name (if name (format "%s" name) "")
                      :file file
                      :parent (and parent (plist-get parent :id))
                      :start (backpack-startup-profile--now)
                      :start-gc (float gc-elapsed)
                      :start-gcs gcs-done
                      :child-total 0.0
                      :child-gc 0.0
                      :depth (length backpack-startup-profile--stack))))
    (setq backpack-startup-profile--next-id id)
    (push frame backpack-startup-profile--stack)
    frame))

(defun backpack-startup-profile--pop (frame)
  "Close FRAME, compute its times and return the resulting node."
  (let* ((end (backpack-startup-profile--now))
         (total (max 0.0 (- end (plist-get frame :start))))
         (gc (max 0.0 (- (float gc-elapsed) (plist-get frame :start-gc))))
         (child-total (plist-get frame :child-total))
         (self (max 0.0 (- total child-total gc)))
         (node (append frame (list :end end :total total :self self :gc gc)))
         (parent (car (delq frame backpack-startup-profile--stack))))
    (setq backpack-startup-profile--stack
          (delq frame backpack-startup-profile--stack))
    (when parent
      (plist-put parent :child-total
                 (+ (plist-get parent :child-total) total))
      (plist-put parent :child-gc
                 (+ (plist-get parent :child-gc) gc)))
    (push node backpack-startup-profile--nodes)
    node))

(defun backpack-startup-profile--safe-push (kind name &optional file)
  "Like `backpack-startup-profile--push' but never signal.
FILE, when non-nil, is the source file of the entry.
Return nil when recording a KIND entry NAME failed."
  (condition-case err
      (backpack-startup-profile--push kind name file)
    (error (backpack-startup-profile--record-error err) nil)))

(defun backpack-startup-profile--safe-pop (frame)
  "Like `backpack-startup-profile--pop' but never signal FRAME."
  (when frame
    (condition-case err
        (backpack-startup-profile--pop frame)
      (error (backpack-startup-profile--record-error err) nil))))

(defun backpack-startup-profile--form-preview (form)
  "Return a short one-line preview of FORM."
  (condition-case nil
      (let* ((print-level 3)
             (print-length 8)
             (string (prin1-to-string form))
             (string (replace-regexp-in-string "[\r\n]+" " " string)))
        (if (> (length string) 110)
            (concat (substring string 0 107) "...")
          string))
    (error "<unprintable form>")))

(defun backpack-startup-profile-eval (form)
  "Evaluate FORM, recording how long it takes when the profiler is active.
This is used for the deferred forms from the user's init file."
  (if (not (backpack-startup-profile-active-p))
      (eval form)
    (let ((frame (backpack-startup-profile--safe-push
                  'form (backpack-startup-profile--form-preview form))))
      (unwind-protect
          (eval form)
        (backpack-startup-profile--safe-pop frame)))))

;;; Advice

(defvar backpack-startup-profile--traced-functions
  '(frame-initialize
    frame-notice-user-settings
    tty-run-terminal-initialization
    startup--load-user-init-file
    command-line-1
    backpack-start
    backpack-finalize
    backpack-load-gear-files
    backpack--activate-packages
    backpack--sync-packages
    elpaca-process-queues)
  "Functions whose execution is recorded as a single span.")

(defvar backpack-startup-profile--watched-hooks
  '(before-init-hook
    after-init-hook
    emacs-startup-hook
    term-setup-hook
    window-setup-hook
    backpack-after-init-hook
    backpack-user-after-init-hook
    elpaca-after-init-hook
    elpaca--post-queues-hook)
  "Hooks whose execution is recorded as a single span.")

(defun backpack-startup-profile--advise (symbol function)
  "Add FUNCTION as :around advice to SYMBOL, remembering it for shutdown."
  (condition-case err
      (progn
        (advice-add symbol :around function)
        (push (cons symbol function) backpack-startup-profile--advice))
    (error (backpack-startup-profile--record-error err))))

(defun backpack-startup-profile--load-advice (orig file &rest args)
  "Record the time spent in a `load' call for FILE, then delegate to ORIG."
  (if (not (backpack-startup-profile-active-p))
      (apply orig file args)
    (let* ((file-name (if (stringp file)
                          (abbreviate-file-name file)
                        (format "%s" file)))
           (frame (backpack-startup-profile--safe-push
                   'load file-name (and (stringp file) file))))
      (unwind-protect
          (apply orig file args)
        (backpack-startup-profile--safe-pop frame)))))

(defun backpack-startup-profile--require-advice (orig feature &rest args)
  "Record the time spent loading FEATURE, then delegate to ORIG.
Only features that are not already loaded are recorded, so repeated
`require' calls do not pollute the profile."
  (let ((already-loaded (condition-case nil
                            (featurep feature)
                          (error t))))
    (if (or (not (backpack-startup-profile-active-p)) already-loaded)
        (apply orig feature args)
      (let ((frame (backpack-startup-profile--safe-push
                    'require (format "%s" feature))))
        (unwind-protect
            (apply orig feature args)
          (backpack-startup-profile--safe-pop frame))))))

(defun backpack-startup-profile--run-hooks-advice (orig &rest hooks)
  "Record startup HOOKS run through `run-hooks', then delegate to ORIG."
  (let ((watched (delq nil (mapcar (lambda (hook)
                                     (and (memq hook
                                                backpack-startup-profile--watched-hooks)
                                          hook))
                                   hooks))))
    (if (or (not (backpack-startup-profile-active-p)) (null watched))
        (apply orig hooks)
      (let ((frame (backpack-startup-profile--safe-push
                    'hook (mapconcat #'symbol-name watched ","))))
        (unwind-protect
            (apply orig hooks)
          (backpack-startup-profile--safe-pop frame))))))

(defun backpack-startup-profile--trace-function (symbol)
  "Record every call to SYMBOL as a profiler span."
  (let ((name (symbol-name symbol))
        (function nil))
    (setq function
          (lambda (orig &rest args)
            (if (not (backpack-startup-profile-active-p))
                (apply orig args)
              (let ((frame (backpack-startup-profile--safe-push
                            'function name)))
                (unwind-protect
                    (apply orig args)
                  (backpack-startup-profile--safe-pop frame))))))
    (backpack-startup-profile--advise symbol function)))

;;; Elpaca integration

(defvar backpack-startup-profile--elpaca-subscribed nil
  "Non-nil once the profiler subscribed to elpaca status changes.")

(defun backpack-startup-profile--elpaca-arrive (e)
  "Record when elpaca package E reached a terminal status."
  (when (backpack-startup-profile-active-p)
    (condition-case err
        (puthash (elpaca<-id e)
                 (backpack-startup-profile--now)
                 backpack-startup-profile--elpaca-ends)
      (error (backpack-startup-profile--record-error err)))))

(defun backpack-startup-profile--subscribe-elpaca ()
  "Subscribe to elpaca finish/fail events when elpaca is available."
  (when (and (backpack-startup-profile-active-p)
             (not backpack-startup-profile--elpaca-subscribed)
             (fboundp 'elpaca-subscribe))
    (condition-case err
        (progn
          (elpaca-subscribe 'finished #'backpack-startup-profile--elpaca-arrive)
          (elpaca-subscribe 'failed #'backpack-startup-profile--elpaca-arrive)
          (setq backpack-startup-profile--elpaca-subscribed t))
      (error (backpack-startup-profile--record-error err)))))

(defun backpack-startup-profile--unsubscribe-elpaca ()
  "Remove the elpaca status subscriptions, if any."
  (when backpack-startup-profile--elpaca-subscribed
    (ignore-errors
      (elpaca-unsubscribe 'finished #'backpack-startup-profile--elpaca-arrive))
    (ignore-errors
      (elpaca-unsubscribe 'failed #'backpack-startup-profile--elpaca-arrive))
    (setq backpack-startup-profile--elpaca-subscribed nil)))

(defun backpack-startup-profile--queue-start (queue)
  "Record the start of elpaca QUEUE."
  (when (backpack-startup-profile-active-p)
    (condition-case err
        (let ((id (ignore-errors (elpaca-q<-id queue)))
              (type (ignore-errors (elpaca-q<-type queue))))
          (push (cons id (list :id id
                               :type type
                               :start (backpack-startup-profile--now)))
                backpack-startup-profile--queues-open))
      (error (backpack-startup-profile--record-error err)))))

(defun backpack-startup-profile--queue-finish (queue)
  "Record the end of elpaca QUEUE."
  (when (backpack-startup-profile-active-p)
    (condition-case err
        (let* ((id (ignore-errors (elpaca-q<-id queue)))
               (entry (assq id backpack-startup-profile--queues-open)))
          (when entry
            (plist-put (cdr entry) :end (backpack-startup-profile--now))
            (setq backpack-startup-profile--queues-open
                  (delq entry backpack-startup-profile--queues-open))
            (push (cdr entry) backpack-startup-profile--queues)))
      (error (backpack-startup-profile--record-error err)))))

(defun backpack-startup-profile--post-queues-h ()
  "Mark the point where elpaca finished processing its queues."
  (when (backpack-startup-profile-active-p)
    (backpack-startup-profile-mark "elpaca-queues-done")))

(defun backpack-startup-profile--event-time (event)
  "Return the offset in seconds of elpaca EVENT, or nil."
  (condition-case nil
      (backpack-startup-profile--time->offset (elpaca-event<-time event))
    (error nil)))

(defun backpack-startup-profile--event-status (event)
  "Return the status symbol carried by elpaca EVENT, or nil."
  (condition-case nil
      (plist-get (elpaca-event<-payload event) :status)
    (error nil)))

(defun backpack-startup-profile--event-info (event)
  "Return the info string carried by elpaca EVENT, or nil."
  (condition-case nil
      (let ((info (plist-get (elpaca-event<-payload event) :info)))
        (and (stringp info) info))
    (error nil)))

(defun backpack-startup-profile--elpaca-wait (events end)
  "Return seconds EVENTS spent with an elpaca package blocked.
END bounds a still-blocked interval."
  (let ((waiting nil)
        (wait 0.0))
    (dolist (event events)
      (let ((time (backpack-startup-profile--event-time event))
            (status (backpack-startup-profile--event-status event))
            (type (ignore-errors (elpaca-event<-type event))))
        (cond
         ((or (eq type 'blocked) (eq status 'blocked))
          (unless waiting (setq waiting time)))
         ((and waiting time
               (not (eq type 'info))
               (not (eq type 'blocked)))
          (setq wait (+ wait (max 0.0 (- time waiting)))
                waiting nil)))))
    (when waiting
      (setq wait (+ wait (max 0.0 (- end waiting)))))
    wait))

(defun backpack-startup-profile--elpaca-steps (id events end)
  "Return build/activation step spans for elpaca package ID from EVENTS.
END is the package's finish offset."
  (let ((result nil)
        (rest events))
    (while (cdr rest)
      (let* ((event (car rest))
             (next (cadr rest))
             (start (backpack-startup-profile--event-time event))
             (stop (backpack-startup-profile--event-time next))
             (total (if (and start stop) (max 0.0 (- stop start)) 0.0))
             (name (or (backpack-startup-profile--event-info event)
                       (format "%s" (ignore-errors (elpaca-event<-type event))))))
        (when (and (> total 0.0001) name)
          (push (list :package (symbol-name id)
                      :name name
                      :start start
                      :end stop
                      :total total)
                result)))
      (setq rest (cdr rest)))
    ;; Include the gap to the recorded end, so the sum of steps covers the
    ;; package's active wall time.
    (when (and events end)
      (let* ((last (car (last events)))
             (start (backpack-startup-profile--event-time last))
             (total (if start (max 0.0 (- end start)) 0.0)))
        (when (> total 0.0001)
          (push (list :package (symbol-name id)
                      :name "finalize"
                      :start start
                      :end end
                      :total total)
                result))))
    (nreverse result)))

(defun backpack-startup-profile--collect-elpaca ()
  "Collect elpaca package, queue and build-step timings.
Return a plist with :packages, :steps and :queues, or nil when elpaca did
not run.  Everything is read from elpaca's own event log and hooks."
  (when (and (boundp 'elpaca--event-log)
             (or elpaca--event-log backpack-startup-profile--queues))
    (let ((by-id (make-hash-table :test 'eq))
          (events (reverse elpaca--event-log))
          (packages nil)
          (steps nil))
      (dolist (event events)
        (let ((id (ignore-errors (elpaca-event<-id event))))
          (when id
            (push event (gethash id by-id)))))
      (maphash
       (lambda (id package-events)
         (let* ((package-events
                 (sort package-events
                       (lambda (a b)
                         (< (or (backpack-startup-profile--event-time a) 0.0)
                            (or (backpack-startup-profile--event-time b) 0.0)))))
                (first (car package-events))
                (last-event (car (last package-events)))
                (entity (ignore-errors (elpaca-get id)))
                (queue-time (and entity
                                 (ignore-errors (elpaca<-queue-time entity))))
                (start (if queue-time
                           (backpack-startup-profile--time->offset queue-time)
                         (or (backpack-startup-profile--event-time first) 0.0)))
                (end (or (gethash id backpack-startup-profile--elpaca-ends)
                         (or (backpack-startup-profile--event-time last-event)
                             (backpack-startup-profile--now))))
                (wait (backpack-startup-profile--elpaca-wait package-events end))
                (total (max 0.0 (- end start)))
                (self (max 0.0 (- total wait)))
                (package-steps
                 (backpack-startup-profile--elpaca-steps id package-events end)))
           (push (list :name (symbol-name id)
                       :start start :end end
                       :total total :self self :wait wait)
                 packages)
           (setq steps (append package-steps steps))))
       by-id)
      (let ((packages
             (sort packages
                   (lambda (a b)
                     (> (plist-get a :self) (plist-get b :self)))))
            (steps
             (sort steps
                   (lambda (a b)
                     (> (plist-get a :total) (plist-get b :total))))))
        (list :packages packages
              :steps steps
              :queues (reverse backpack-startup-profile--queues))))))

;;; CPU profile

(defun backpack-startup-profile--start-cpu ()
  "Start Emacs' CPU profiler for this run, if available."
  (condition-case err
      (progn
        (require 'profiler)
        (when (fboundp 'profiler-cpu-start)
          (profiler-start 'cpu)
          (setq backpack-startup-profile--cpu-started t)))
    (error (backpack-startup-profile--record-error err))))

(defun backpack-startup-profile--cpu-top-functions (profile)
  "Return the hottest functions in CPU PROFILE.
Each entry is (NAME SAMPLES PERCENT MILLISECONDS), sorted by samples."
  (condition-case err
      (let ((log (profiler-fixup-log (profiler-profile-log profile)))
            (totals (make-hash-table :test #'equal))
            (total 0))
        (maphash (lambda (backtrace count)
                   (let ((name (if (and (vectorp backtrace)
                                        (> (length backtrace) 0))
                                   (format "%s" (aref backtrace 0))
                                 "?")))
                     (puthash name (+ count (gethash name totals 0)) totals)
                     (setq total (+ total count))))
                 log)
        (let (entries)
          (maphash (lambda (name count)
                     (push (list name
                                 count
                                 (* 100.0 (/ (float count) (max 1 total)))
                                 (* count (/ (float profiler-sampling-interval)
                                             1000000.0)))
                           entries))
                   totals)
          (sort entries (lambda (a b) (> (nth 1 a) (nth 1 b))))))
    (error
     (backpack-startup-profile--record-error err)
     nil)))

(defun backpack-startup-profile--finish-cpu ()
  "Stop the CPU profiler and write its raw profile to disk."
  (when backpack-startup-profile--cpu-started
    (condition-case err
        (progn
          (profiler-stop)
          (setq backpack-startup-profile--cpu-profile (profiler-cpu-profile))
          (setq backpack-startup-profile--cpu-top
                (backpack-startup-profile--cpu-top-functions
                 backpack-startup-profile--cpu-profile))
          (setq backpack-startup-profile--run-stamp
                (format-time-string "%Y%m%d-%H%M%S"))
          (let ((file (expand-file-name
                       (format "startup-%s-cpu.eld"
                               backpack-startup-profile--run-stamp)
                       backpack-startup-profile--output-dir)))
            (make-directory backpack-startup-profile--output-dir t)
            (profiler-write-profile backpack-startup-profile--cpu-profile file)
            (setq backpack-startup-profile--cpu-file file)))
      (error (backpack-startup-profile--record-error err)))))

;;; Report rendering

(defun backpack-startup-profile--ms (seconds)
  "Format SECONDS as a millisecond number."
  (format "%.2f" (* 1000.0 (or seconds 0.0))))

(defun backpack-startup-profile--percent (part total)
  "Return PART as a percentage of TOTAL."
  (if (> (or total 0.0) 0.0)
      (* 100.0 (/ (float (or part 0.0)) (float total)))
    0.0))

(defun backpack-startup-profile--take (list count)
  "Return the first COUNT elements of LIST."
  (let (result)
    (while (and list (> count 0))
      (push (car list) result)
      (setq list (cdr list)
            count (1- count)))
    (nreverse result)))

(defun backpack-startup-profile--nodes-of-kind (data kinds)
  "Return DATA nodes whose kind is in KINDS."
  (let (result)
    (dolist (node (plist-get data :nodes))
      (when (memq (plist-get node :kind) kinds)
        (push node result)))
    (nreverse result)))

(defun backpack-startup-profile--relative-file (node)
  "Return a repository-relative label for NODE."
  (let ((file (plist-get node :file)))
    (cond
     ((and file (stringp file)
           (string-prefix-p backpack-startup-profile--emacs-dir file))
      (substring file (length backpack-startup-profile--emacs-dir)))
     ((and file (stringp file)) (abbreviate-file-name file))
     (t (or (plist-get node :name) "")))))

(defun backpack-startup-profile--node-label (node)
  "Return the label used for NODE in the flat load tables."
  (if (eq (plist-get node :kind) 'require)
      (plist-get node :name)
    (backpack-startup-profile--relative-file node)))

(defun backpack-startup-profile--gear-node-p (node)
  "Return non-nil if NODE is a load of a Backpack gear file."
  (let ((file (plist-get node :file))
        (gears-dir (expand-file-name "lisp/gears/"
                                     backpack-startup-profile--emacs-dir)))
    (and (eq (plist-get node :kind) 'load)
         file
         (stringp file)
         (string-prefix-p gears-dir file))))

(defun backpack-startup-profile--significant-nodes (nodes show-all)
  "Filter NODES below `backpack-startup-profile-insignificant-time'.
When SHOW-ALL is non-nil, keep everything."
  (if show-all
      nodes
    (let (result)
      (dolist (node nodes)
        (when (>= (or (plist-get node :self) 0.0)
                  backpack-startup-profile-insignificant-time)
          (push node result)))
      (nreverse result))))

(defun backpack-startup-profile--sort-by-self (nodes)
  "Return NODES sorted by self time, descending."
  (sort (copy-sequence nodes)
        (lambda (a b)
          (> (or (plist-get a :self) 0.0)
             (or (plist-get b :self) 0.0)))))

(defun backpack-startup-profile--format-report (data &optional show-all)
  "Render DATA as the human-readable startup profile report.
When SHOW-ALL is non-nil, include insignificant entries."
  (let* ((total (or (plist-get data :total) 0.0))
         (marks (plist-get data :marks))
         (nodes (plist-get data :nodes))
         (elpaca (plist-get data :elpaca))
         (cpu (plist-get data :cpu))
         (errors (or (plist-get data :errors) 0)))
    (with-temp-buffer
      (insert "Backpack startup profile\n")
      (insert (make-string 25 ?=) "\n\n")
      (insert (format "Emacs                 : %s (%s, %s)\n"
                      (or (plist-get data :emacs-version) emacs-version)
                      (or (plist-get data :system-type) (symbol-name system-type))
                      (if (plist-get data :graphic) "graphical" "terminal")))
      (insert (format "Run                   : %s\n"
                      (or (plist-get data :timestamp) "?")))
      (insert (format "Total to first buffer : %.3f s\n" total))
      (insert (format "First buffer shown    : %s\n"
                      (or (plist-get data :displayed-buffer) "?")))
      (insert (format "Emacs init time       : %s s\n"
                      (if (plist-get data :after-init-time)
                          (format "%.3f" (plist-get data :after-init-time))
                        "unavailable")))
      (insert (format "Backpack init time    : %s s\n"
                      (if (plist-get data :backpack-init-time)
                          (format "%.3f" (plist-get data :backpack-init-time))
                        "unavailable")))
      (insert (format "GC                    : %d pause(s), %.3f s\n"
                      (or (plist-get data :gcs) 0)
                      (or (plist-get data :gc-elapsed) 0.0)))
      (insert (format "Delayed warnings      : %d\n"
                      (or (plist-get data :warnings) 0)))
      (when (> errors 0)
        (insert (format "Profiler errors       : %d (collection may be incomplete)\n"
                        errors)))
      (insert "\nNote: advice and the CPU profiler add overhead; compare runs,\n")
      (insert "not absolute numbers, when investigating regressions.\n")
      ;; Timeline
      (insert "\nPhase timeline\n--------------\n")
      (insert (format "%9s %9s %9s %4s %7s  %s\n"
                      "at(ms)" "step(ms)" "gc(ms)" "gcs" "step%" "phase"))
      (dolist (mark marks)
        (insert (format "%9s %9s %9s %4d %6.1f%%  %s\n"
                        (backpack-startup-profile--ms (plist-get mark :at))
                        (backpack-startup-profile--ms (plist-get mark :step))
                        (backpack-startup-profile--ms (plist-get mark :gc))
                        (or (plist-get mark :gcs) 0)
                        (backpack-startup-profile--percent
                         (plist-get mark :step) total)
                        (or (plist-get mark :name) "?"))))
      ;; Hooks
      (let ((hooks (sort (backpack-startup-profile--nodes-of-kind data '(hook))
                         (lambda (a b)
                           (< (or (plist-get a :start) 0.0)
                              (or (plist-get b :start) 0.0))))))
        (when hooks
          (insert "\nStartup hooks\n-------------\n")
          (insert (format "%9s %9s %9s  %s\n" "start(ms)" "total(ms)" "gc(ms)" "hook"))
          (dolist (node hooks)
            (insert (format "%9s %9s %9s  %s\n"
                            (backpack-startup-profile--ms (plist-get node :start))
                            (backpack-startup-profile--ms (plist-get node :total))
                            (backpack-startup-profile--ms (plist-get node :gc))
                            (plist-get node :name))))))
      ;; Elpaca
      (when elpaca
        (let ((packages (plist-get elpaca :packages))
              (steps (plist-get elpaca :steps))
              (queues (plist-get elpaca :queues)))
          (when queues
            (insert "\nElpaca queues\n-------------\n")
            (insert (format "%9s %9s  %s\n" "total(ms)" "start(ms)" "queue"))
            (dolist (queue queues)
              (insert (format "%9s %9s  %s\n"
                              (backpack-startup-profile--ms
                               (- (or (plist-get queue :end) 0.0)
                                  (or (plist-get queue :start) 0.0)))
                              (backpack-startup-profile--ms (plist-get queue :start))
                              (or (plist-get queue :type) "?")))))
          (when packages
            (insert "\nElpaca packages\n---------------\n")
            (insert (format "%9s %9s %9s  %s\n"
                            "total(ms)" "self(ms)" "wait(ms)" "package"))
            (dolist (package (backpack-startup-profile--take
                              packages (if show-all (length packages) 30)))
              (insert (format "%9s %9s %9s  %s\n"
                              (backpack-startup-profile--ms (plist-get package :total))
                              (backpack-startup-profile--ms (plist-get package :self))
                              (backpack-startup-profile--ms (plist-get package :wait))
                              (plist-get package :name)))))
          (when steps
            (insert "\nElpaca steps (top)\n------------------\n")
            (insert (format "%9s  %s\n" "total(ms)" "package / step"))
            (dolist (step (backpack-startup-profile--take
                           steps (if show-all (length steps) 25)))
              (insert (format "%9s  %s / %s\n"
                              (backpack-startup-profile--ms (plist-get step :total))
                              (plist-get step :package)
                              (plist-get step :name)))))))
      ;; Loads and requires
      (let ((loads (backpack-startup-profile--significant-nodes
                    (backpack-startup-profile--nodes-of-kind data '(load require))
                    show-all))
            (limit (if show-all 100000 25)))
        (setq loads (backpack-startup-profile--sort-by-self loads))
        (when loads
          (insert "\nSlowest loads and requires\n--------------------------\n")
          (insert (format "%9s %9s %9s %7s  %-7s %s\n"
                          "self(ms)" "gc(ms)" "total(ms)" "self%" "kind" "name"))
          (dolist (node (backpack-startup-profile--take loads limit))
            (insert (format "%9s %9s %9s %6.1f%%  %-7s %s%s\n"
                            (backpack-startup-profile--ms (plist-get node :self))
                            (backpack-startup-profile--ms (plist-get node :gc))
                            (backpack-startup-profile--ms (plist-get node :total))
                            (backpack-startup-profile--percent
                             (plist-get node :self) total)
                            (plist-get node :kind)
                            (make-string (min (or (plist-get node :depth) 0) 12) ?\s)
                            (backpack-startup-profile--node-label node))))))
      ;; Tree
      (when (eq backpack-startup-profile--report-view 'tree)
        (let* ((loads (backpack-startup-profile--significant-nodes
                       (backpack-startup-profile--nodes-of-kind data '(load require))
                       show-all))
               (children (make-hash-table :test 'eq))
               (roots nil))
          (dolist (node loads)
            (let ((parent (plist-get node :parent)))
              (if (and parent (gethash parent children))
                  (push node (gethash parent children))
                (if parent
                    (puthash parent (list node) children)
                  (push node roots)))))
          ;; Nodes whose parent was filtered out are promoted to roots.
          (let ((valid (make-hash-table :test 'eq)))
            (dolist (node loads) (puthash (plist-get node :id) t valid))
            (dolist (node roots) (puthash (plist-get node :id) t valid))
            (dolist (node loads)
              (let ((parent (plist-get node :parent)))
                (unless (and parent (gethash parent valid))
                  (unless (memq node roots) (push node roots))))))
          (let (child-ids)
            (maphash (lambda (id _value) (push id child-ids)) children)
            (dolist (id child-ids)
              (puthash id (sort (gethash id children)
                                (lambda (a b)
                                  (< (or (plist-get a :start) 0.0)
                                     (or (plist-get b :start) 0.0))))
                       children)))
          (setq roots (sort roots
                            (lambda (a b)
                              (< (or (plist-get a :start) 0.0)
                                 (or (plist-get b :start) 0.0)))))
          (when roots
            (insert "\nLoad tree\n---------\n")
            (insert (format "%9s  %s\n" "self(ms)" "name"))
            (backpack-startup-profile--insert-tree
             roots children 0 (if show-all 100000 400) :show-all show-all))))
      ;; Gears
      (let ((gears nil))
        (dolist (node nodes)
          (when (backpack-startup-profile--gear-node-p node)
            (push node gears)))
        (setq gears (backpack-startup-profile--sort-by-self gears))
        (when gears
          (insert "\nBackpack gear files\n-------------------\n")
          (insert (format "%9s %9s  %s\n" "self(ms)" "total(ms)" "gear file"))
          (dolist (node gears)
            (insert (format "%9s %9s  %s\n"
                            (backpack-startup-profile--ms (plist-get node :self))
                            (backpack-startup-profile--ms (plist-get node :total))
                            (backpack-startup-profile--relative-file node))))))
      ;; User forms
      (let ((forms (sort (backpack-startup-profile--nodes-of-kind data '(form))
                         (lambda (a b)
                           (< (or (plist-get a :start) 0.0)
                              (or (plist-get b :start) 0.0))))))
        (when forms
          (insert "\nUser init forms (deferred)\n--------------------------\n")
          (insert (format "%9s  %s\n" "total(ms)" "form"))
          (dolist (node forms)
            (insert (format "%9s  %s\n"
                            (backpack-startup-profile--ms (plist-get node :total))
                            (plist-get node :name))))))
      ;; CPU
      (let ((top (plist-get cpu :top)))
        (when top
          (insert "\nHot functions (CPU)\n-------------------\n")
          (insert (format "%8s %8s %7s  %s\n"
                          "samples" "~ms" "%" "function"))
          (dolist (entry (backpack-startup-profile--take top 20))
            (insert (format "%8s %8.1f %6.1f%%  %s\n"
                            (nth 1 entry) (nth 3 entry) (nth 2 entry)
                            (nth 0 entry))))))
      ;; Environment
      (insert "\nEnvironment\n-----------\n")
      (insert (format "Emacs                 : %s\n"
                      (or (plist-get data :emacs-version) emacs-version)))
      (insert (format "System                : %s / %s\n"
                      (or (plist-get data :system-type) (symbol-name system-type))
                      (or (plist-get data :system-configuration)
                          system-configuration)))
      (insert (format "Native compilation    : %s\n"
                      (if (plist-get data :native-comp) "yes" "no")))
      (insert (format "Daemon                : %s\n"
                      (if (plist-get data :daemon) "yes" "no")))
      (insert (format "Inhibit startup screen: %s\n"
                      (plist-get data :inhibit-startup-screen)))
      (insert (format "Initial buffer choice : %s\n"
                      (plist-get data :initial-buffer-choice)))
      (insert (format "Profiler errors       : %d\n" errors))
      (when (plist-get data :error-messages)
        (dolist (message (plist-get data :error-messages))
          (insert (format "  %s\n" message))))
      (buffer-string))))

(cl-defun backpack-startup-profile--insert-tree (nodes children depth limit
                                                 &key show-all)
  "Insert NODES and their CHILDREN into the current buffer.
DEPTH controls indentation.  SHOW-ALL keeps insignificant entries.
LIMIT bounds the number of lines.  Return the remaining limit."
  (let ((remaining limit))
    (while (and nodes (> remaining 0))
      (let ((node (car nodes)))
        (when (or show-all
                  (>= (or (plist-get node :total) 0.0)
                      backpack-startup-profile-insignificant-time))
          (insert (format "%s%9s  %s%s\n"
                          (make-string (* 2 depth) ?\s)
                          (backpack-startup-profile--ms (plist-get node :self))
                          (make-string (min (or (plist-get node :depth) 0) 12) ?\s)
                          (backpack-startup-profile--node-label node)))
          (setq remaining (1- remaining))
          (setq remaining
                (backpack-startup-profile--insert-tree
                 (gethash (plist-get node :id) children)
                 children (1+ depth) remaining :show-all show-all))))
      (setq nodes (cdr nodes)))
    remaining))

;;; JSON output

(defun backpack-startup-profile--json-seconds (value)
  "Round VALUE (seconds) for JSON output."
  (/ (round (* (float (or value 0.0)) 1000000.0)) 1000000.0))

(defun backpack-startup-profile--json-percent (part total)
  "Round PART/TOTAL as a percentage for JSON output."
  (/ (round (* 100.0 (backpack-startup-profile--percent part total))) 100.0))

(defun backpack-startup-profile--json-bool (value)
  "Return a JSON boolean for VALUE."
  (if value t :false))

(defun backpack-startup-profile--json-value (value)
  "Return VALUE as something `json-serialize' can encode."
  (cond
   ((null value) :null)
   ((or (stringp value) (numberp value)) value)
   ((eq value t) t)
   ((symbolp value) (symbol-name value))
   (t (format "%s" value))))

(defun backpack-startup-profile--json-node (node total)
  "Return NODE as a JSON alist relative to TOTAL seconds."
  (let ((file (plist-get node :file)))
    (list (cons 'id (or (plist-get node :id) :null))
          (cons 'parent_id (or (plist-get node :parent) :null))
          (cons 'kind (format "%s" (plist-get node :kind)))
          (cons 'name (or (plist-get node :name) ""))
          (cons 'file (if (and file (stringp file))
                          (backpack-startup-profile--relative-file node)
                        :null))
          (cons 'depth (or (plist-get node :depth) 0))
          (cons 'start_seconds
                (backpack-startup-profile--json-seconds
                 (plist-get node :start)))
          (cons 'end_seconds
                (backpack-startup-profile--json-seconds
                 (plist-get node :end)))
          (cons 'total_seconds
                (backpack-startup-profile--json-seconds
                 (plist-get node :total)))
          (cons 'self_seconds
                (backpack-startup-profile--json-seconds
                 (plist-get node :self)))
          (cons 'gc_seconds
                (backpack-startup-profile--json-seconds
                 (plist-get node :gc)))
          (cons 'self_percent_of_total
                (backpack-startup-profile--json-percent
                 (plist-get node :self) total)))))

(defun backpack-startup-profile--json-data (data)
  "Return the report DATA structured for JSON output."
  (let* ((total (or (plist-get data :total) 0.0))
         (nodes (plist-get data :nodes))
         (all-loads (backpack-startup-profile--nodes-of-kind data '(load require)))
         (loads (backpack-startup-profile--sort-by-self
                 (backpack-startup-profile--significant-nodes all-loads nil)))
         (loads (backpack-startup-profile--take loads 25))
         (hooks (sort (backpack-startup-profile--nodes-of-kind data '(hook))
                      (lambda (a b)
                        (< (or (plist-get a :start) 0.0)
                           (or (plist-get b :start) 0.0)))))
         (forms (sort (backpack-startup-profile--nodes-of-kind data '(form))
                      (lambda (a b)
                        (< (or (plist-get a :start) 0.0)
                           (or (plist-get b :start) 0.0)))))
         (gears nil)
         (elpaca (plist-get data :elpaca))
         (packages (plist-get elpaca :packages))
         (steps (plist-get elpaca :steps))
         (queues (plist-get elpaca :queues))
         (cpu (plist-get data :cpu)))
    (dolist (node nodes)
      (when (backpack-startup-profile--gear-node-p node)
        (push node gears)))
    (setq gears (backpack-startup-profile--sort-by-self gears))
    (list
     (cons 'schema_version 1)
     (cons 'summary
           (list
            (cons 'timestamp (or (plist-get data :timestamp) ""))
            (cons 'emacs_version (or (plist-get data :emacs-version) ""))
            (cons 'system_type (or (plist-get data :system-type) ""))
            (cons 'system_configuration
                  (or (plist-get data :system-configuration) ""))
            (cons 'graphic
                  (backpack-startup-profile--json-bool
                   (plist-get data :graphic)))
            (cons 'daemon
                  (backpack-startup-profile--json-bool
                   (plist-get data :daemon)))
            (cons 'native_comp
                  (backpack-startup-profile--json-bool
                   (plist-get data :native-comp)))
            (cons 'total_to_first_buffer_seconds
                  (backpack-startup-profile--json-seconds total))
            (cons 'first_buffer
                  (or (plist-get data :displayed-buffer) :null))
            (cons 'emacs_init_seconds
                  (if (plist-get data :after-init-time)
                      (backpack-startup-profile--json-seconds
                       (plist-get data :after-init-time))
                    :null))
            (cons 'backpack_init_seconds
                  (if (plist-get data :backpack-init-time)
                      (backpack-startup-profile--json-seconds
                       (plist-get data :backpack-init-time))
                    :null))
            (cons 'gc_pauses (or (plist-get data :gcs) 0))
            (cons 'gc_seconds
                  (backpack-startup-profile--json-seconds
                   (plist-get data :gc-elapsed)))
            (cons 'delayed_warnings (or (plist-get data :warnings) 0))
            (cons 'profiler_errors (or (plist-get data :errors) 0))
            (cons 'error_messages
                  (vconcat (mapcar #'identity
                                   (or (plist-get data :error-messages) nil))))
            (cons 'inhibit_startup_screen
                  (backpack-startup-profile--json-bool
                   (plist-get data :inhibit-startup-screen)))
            (cons 'initial_buffer_choice
                  (backpack-startup-profile--json-value
                   (plist-get data :initial-buffer-choice)))))
     (cons 'notes
           (vector
            "All *_seconds fields are seconds from Emacs process start (before-init-time)."
            "Advice and CPU sampling add overhead; compare profiler runs with each other."
            "The full raw event log is in the matching .eld file."))
     (cons 'phases
           (vconcat
            (mapcar
             (lambda (mark)
               (list (cons 'name (or (plist-get mark :name) ""))
                     (cons 'at_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get mark :at)))
                     (cons 'step_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get mark :step)))
                     (cons 'step_percent_of_total
                           (backpack-startup-profile--json-percent
                            (plist-get mark :step) total))
                     (cons 'gc_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get mark :gc)))
                     (cons 'gc_count (or (plist-get mark :gcs) 0))))
             (plist-get data :marks))))
     (cons 'hooks
           (vconcat
            (mapcar
             (lambda (node)
               (list (cons 'name (or (plist-get node :name) ""))
                     (cons 'start_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :start)))
                     (cons 'total_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :total)))
                     (cons 'self_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :self)))
                     (cons 'gc_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :gc)))
                     (cons 'total_percent_of_total
                           (backpack-startup-profile--json-percent
                            (plist-get node :total) total))))
             hooks)))
     (cons 'elpaca
           (list
            (cons 'queues
                  (vconcat
                   (mapcar
                    (lambda (queue)
                      (let* ((start (or (plist-get queue :start) 0.0))
                             (end (or (plist-get queue :end) start))
                             (total-queue (max 0.0 (- end start))))
                        (list (cons 'id (or (plist-get queue :id) :null))
                              (cons 'type
                                    (format "%s" (or (plist-get queue :type) "?")))
                              (cons 'start_seconds
                                    (backpack-startup-profile--json-seconds start))
                              (cons 'end_seconds
                                    (backpack-startup-profile--json-seconds end))
                              (cons 'total_seconds
                                    (backpack-startup-profile--json-seconds
                                     total-queue)))))
                    queues)))
            (cons 'packages_total (length packages))
            (cons 'packages_shown
                  (length (backpack-startup-profile--take packages 30)))
            (cons 'packages
                  (vconcat
                   (mapcar
                    (lambda (package)
                      (list (cons 'name (or (plist-get package :name) ""))
                            (cons 'start_seconds
                                  (backpack-startup-profile--json-seconds
                                   (plist-get package :start)))
                            (cons 'end_seconds
                                  (backpack-startup-profile--json-seconds
                                   (plist-get package :end)))
                            (cons 'total_seconds
                                  (backpack-startup-profile--json-seconds
                                   (plist-get package :total)))
                            (cons 'self_seconds
                                  (backpack-startup-profile--json-seconds
                                   (plist-get package :self)))
                            (cons 'wait_seconds
                                  (backpack-startup-profile--json-seconds
                                   (plist-get package :wait)))))
                    (backpack-startup-profile--take packages 30))))
            (cons 'steps_total (length steps))
            (cons 'steps_shown
                  (length (backpack-startup-profile--take steps 25)))
            (cons 'steps
                  (vconcat
                   (mapcar
                    (lambda (step)
                      (list (cons 'package (or (plist-get step :package) ""))
                            (cons 'name (or (plist-get step :name) ""))
                            (cons 'start_seconds
                                  (backpack-startup-profile--json-seconds
                                   (plist-get step :start)))
                            (cons 'end_seconds
                                  (backpack-startup-profile--json-seconds
                                   (plist-get step :end)))
                            (cons 'total_seconds
                                  (backpack-startup-profile--json-seconds
                                   (plist-get step :total)))))
                    (backpack-startup-profile--take steps 25))))))
     (cons 'loads
           (list
            (cons 'total_nodes (length all-loads))
            (cons 'significant_nodes
                  (length (backpack-startup-profile--significant-nodes
                           all-loads nil)))
            (cons 'shown_nodes (length loads))
            (cons 'hidden_below_seconds
                  backpack-startup-profile-insignificant-time)
            (cons 'nodes
                  (vconcat
                   (mapcar (lambda (node)
                             (backpack-startup-profile--json-node node total))
                           loads)))))
     (cons 'gears
           (vconcat
            (mapcar
             (lambda (node)
               (list (cons 'file
                           (backpack-startup-profile--relative-file node))
                     (cons 'start_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :start)))
                     (cons 'total_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :total)))
                     (cons 'self_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :self)))
                     (cons 'gc_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :gc)))
                     (cons 'self_percent_of_total
                           (backpack-startup-profile--json-percent
                            (plist-get node :self) total))))
             gears)))
     (cons 'user_forms
           (vconcat
            (mapcar
             (lambda (node)
               (list (cons 'form (or (plist-get node :name) ""))
                     (cons 'start_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :start)))
                     (cons 'total_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :total)))
                     (cons 'self_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :self)))
                     (cons 'gc_seconds
                           (backpack-startup-profile--json-seconds
                            (plist-get node :gc)))))
             forms)))
     (cons 'cpu
           (list
            (cons 'profile_file (or (plist-get cpu :file) :null))
            (cons 'functions_total (length (plist-get cpu :top)))
            (cons 'functions
                  (vconcat
                   (mapcar
                    (lambda (entry)
                      (list (cons 'name (or (nth 0 entry) ""))
                            (cons 'samples (or (nth 1 entry) 0))
                            (cons 'percent
                                  (/ (round (* 100.0 (or (nth 2 entry) 0.0)))
                                     100.0))
                            (cons 'milliseconds
                                  (/ (round (* 100.0 (or (nth 3 entry) 0.0)))
                                     100.0))))
                    (backpack-startup-profile--take
                     (plist-get cpu :top) 20)))))))))

(defun backpack-startup-profile--format-json (data)
  "Return DATA as a JSON string, or nil if serialization fails."
  (condition-case err
      (let ((json (json-serialize (backpack-startup-profile--json-data data))))
        (decode-coding-string json 'utf-8))
    (error
     (backpack-startup-profile--record-error err)
     nil)))

;;; Report files and buffer

(defun backpack-startup-profile--write-file (path content)
  "Write CONTENT to PATH, creating parent directories as needed."
  (make-directory (file-name-directory path) t)
  (let ((coding-system-for-write 'utf-8-unix)
        (inhibit-message t))
    (with-temp-file path
      (insert content))))

(defun backpack-startup-profile--serialize-data (data)
  "Serialize DATA as a readable Elisp plist."
  (require 'pp)
  (with-temp-buffer
    (insert ";; -*- mode: emacs-lisp; -*-\n")
    (insert ";; Backpack startup profile run\n")
    (insert (format ";; %s -- %s / Emacs %s\n\n"
                    (or (plist-get data :timestamp) "?")
                    (or (plist-get data :system-type) "?")
                    (or (plist-get data :emacs-version) emacs-version)))
    (let ((print-level nil)
          (print-length nil)
          (print-circle t))
      (pp data (current-buffer)))
    (buffer-string)))

(defun backpack-startup-profile--write-outputs (data text)
  "Write DATA and TEXT to `.eld'/`.txt' files, plus the `last.*' copies."
  (condition-case err
      (let* ((stamp (or backpack-startup-profile--run-stamp
                        (format-time-string "%Y%m%d-%H%M%S")))
             (base (expand-file-name (format "startup-%s" stamp)
                                     backpack-startup-profile--output-dir))
             (eld (concat base ".eld"))
             (txt (concat base ".txt"))
             (serialized (backpack-startup-profile--serialize-data data)))
        (setq backpack-startup-profile--run-stamp stamp)
        (backpack-startup-profile--write-file eld serialized)
        (backpack-startup-profile--write-file txt text)
        (backpack-startup-profile--write-file
         (expand-file-name "last.eld" backpack-startup-profile--output-dir)
         serialized)
        (backpack-startup-profile--write-file
         (expand-file-name "last.txt" backpack-startup-profile--output-dir)
         text)
        (setq backpack-startup-profile--report-files
              (list (cons 'eld eld) (cons 'txt txt)))
        backpack-startup-profile--report-files)
    (error
     (backpack-startup-profile--record-error err)
     nil)))

(defvar backpack-startup-profile-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map special-mode-map)
    (define-key map (kbd "q") #'quit-window)
    (define-key map (kbd "g") #'backpack-startup-profile-refresh)
    (define-key map (kbd "t") #'backpack-startup-profile-toggle-view)
    (define-key map (kbd "c") #'backpack-startup-profile-open-cpu)
    (define-key map (kbd "w") #'backpack-startup-profile-write-report)
    map)
  "Keymap for `backpack-startup-profile-mode'.")

(define-derived-mode backpack-startup-profile-mode special-mode
  "Backpack-Startup-Profile"
  "Major mode for the Backpack startup profile report.\n\n\\{backpack-startup-profile-mode-map}"
  (setq truncate-lines t)
  (setq buffer-read-only t)
  (setq header-line-format '(:eval (backpack-startup-profile--header-line))))

(defun backpack-startup-profile--header-line ()
  "Return the report buffer header line."
  (if backpack-startup-profile--data
      (format " Backpack startup profile  |  %.2fs to first buffer (%s)  |  view: %s   [t] toggle  [c] CPU  [w] write  [q] quit"
              (or (plist-get backpack-startup-profile--data :total) 0.0)
              (or (plist-get backpack-startup-profile--data :displayed-buffer) "?")
              (symbol-name backpack-startup-profile--report-view))
    " Backpack startup profile  |  no data"))

(defun backpack-startup-profile--render-buffer ()
  "Render `backpack-startup-profile--report-text' and return its buffer."
  (let ((buffer (get-buffer-create backpack-startup-profile--report-buffer-name)))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (or backpack-startup-profile--report-text ""))
        (goto-char (point-min)))
      (backpack-startup-profile-mode)
      (setq buffer-read-only t))
    buffer))

(defun backpack-startup-profile--show-report ()
  "Display the startup profile report in a right side window."
  (let ((buffer (backpack-startup-profile--render-buffer)))
    (display-buffer buffer
                    '((display-buffer-in-side-window)
                      (side . right)
                      (window-width . 0.4)
                      (preserve-size . (nil . t))))
    buffer))

(defun backpack-startup-profile-refresh ()
  "Regenerate the report buffer from the collected data."
  (interactive)
  (if (not backpack-startup-profile--data)
      (message "No startup profile data")
    (setq backpack-startup-profile--report-text
          (backpack-startup-profile--format-report
           backpack-startup-profile--data))
    (backpack-startup-profile--render-buffer)))

(defun backpack-startup-profile-toggle-view ()
  "Toggle the report between flat and tree views."
  (interactive)
  (setq backpack-startup-profile--report-view
        (if (eq backpack-startup-profile--report-view 'flat) 'tree 'flat))
  (backpack-startup-profile-refresh))

(defun backpack-startup-profile-write-report ()
  "Write the current report text to a new `.txt' file."
  (interactive)
  (if (not backpack-startup-profile--report-text)
      (message "No startup profile report to write")
    (let* ((stamp (format-time-string "%Y%m%d-%H%M%S"))
           (path (expand-file-name (format "startup-%s.txt" stamp)
                                   backpack-startup-profile--output-dir)))
      (backpack-startup-profile--write-file path
                                            backpack-startup-profile--report-text)
      (message "Startup profile written to %s" path))))

(defun backpack-startup-profile-open-cpu ()
  "Show Emacs' standard CPU profiler report for this run."
  (interactive)
  (if (not backpack-startup-profile--cpu-profile)
      (message "No CPU profile for this run")
    (require 'profiler)
    (display-buffer
     (profiler-report-setup-buffer backpack-startup-profile--cpu-profile)
     '((display-buffer-in-side-window)
       (side . right)
       (window-width . 0.5)))))

;;; First buffer

(defun backpack-startup-profile--schedule-finish ()
  "Schedule `backpack-startup-profile--finish' for the first idle moment.
Called from `window-setup-hook' (and `emacs-startup-hook' as a fallback),
so the timer cannot fire while startup is still doing `sit-for'/process
waits."
  (unless backpack-startup-profile--finish-scheduled
    (setq backpack-startup-profile--finish-scheduled t)
    (run-with-idle-timer 0 nil #'backpack-startup-profile--finish)))

(defun backpack-startup-profile--collect-data ()
  "Collect the current profile into a serializable plist."
  (let ((elpaca (condition-case err
                    (backpack-startup-profile--collect-elpaca)
                  (error
                   (backpack-startup-profile--record-error err)
                   nil))))
    (list :version 1
          :timestamp (format-time-string "%Y-%m-%dT%H:%M:%S%z")
          :emacs-version emacs-version
          :system-type (symbol-name system-type)
          :system-configuration system-configuration
          :native-comp (and (fboundp 'native-comp-available-p)
                            (native-comp-available-p))
          :graphic (display-graphic-p)
          :daemon (and (fboundp 'daemonp) (daemonp))
          :origin 0.0
          :total backpack-startup-profile--finish-time
          :after-init-time (and (boundp 'after-init-time)
                                after-init-time
                                (backpack-startup-profile--time->offset
                                 after-init-time))
          :backpack-init-time (and (boundp 'backpack-init-time)
                                   backpack-init-time)
          :displayed-buffer backpack-startup-profile--displayed-buffer
          :inhibit-startup-screen (and (boundp 'inhibit-startup-screen)
                                       inhibit-startup-screen)
          :initial-buffer-choice (and (boundp 'initial-buffer-choice)
                                      initial-buffer-choice)
          :warnings (if (boundp 'delayed-warnings-list)
                        (length delayed-warnings-list)
                      0)
          :gcs gcs-done
          :gc-elapsed (float gc-elapsed)
          :errors backpack-startup-profile--errors
          :error-messages (reverse backpack-startup-profile--error-messages)
          :marks (reverse backpack-startup-profile--marks)
          :nodes (reverse backpack-startup-profile--nodes)
          :elpaca elpaca
          :cpu (list :file backpack-startup-profile--cpu-file
                     :top backpack-startup-profile--cpu-top))))

(defun backpack-startup-profile--finish ()
  "Finish the current profile at the first idle moment after startup."
  (when (and backpack-startup-profile--active
             (not backpack-startup-profile--finished))
    (setq backpack-startup-profile--finish-time
          (backpack-startup-profile--now)
          backpack-startup-profile--finished t
          backpack-startup-profile--displayed-buffer
          (condition-case nil
              (buffer-name (window-buffer (selected-window)))
            (error "<no window>")))
    (backpack-startup-profile--finish-cpu)
    (setq backpack-startup-profile--data
          (condition-case err
              (backpack-startup-profile--collect-data)
            (error
             (backpack-startup-profile--record-error err)
             nil)))
    (backpack-startup-profile--stop)
    (when backpack-startup-profile--data
      (setq backpack-startup-profile--report-text
            (condition-case err
                (backpack-startup-profile--format-report
                 backpack-startup-profile--data)
              (error
               (backpack-startup-profile--record-error err)
               "")))
      (backpack-startup-profile--write-outputs
       backpack-startup-profile--data
       (or backpack-startup-profile--report-text ""))
      (if backpack-startup-profile--json
          (progn
            (condition-case err
                (let* ((json (or (backpack-startup-profile--format-json
                                  backpack-startup-profile--data)
                                 (json-serialize
                                  '((error . "failed to serialize startup profile")))))
                       (stamp (or backpack-startup-profile--run-stamp
                                  (format-time-string "%Y%m%d-%H%M%S"))))
                  (backpack-startup-profile--write-file
                   (expand-file-name (format "startup-%s.json" stamp)
                                     backpack-startup-profile--output-dir)
                   (concat json "\n"))
                  (backpack-startup-profile--write-file
                   (expand-file-name "last.json"
                                     backpack-startup-profile--output-dir)
                   (concat json "\n")))
              (error (backpack-startup-profile--record-error err)))
            (when backpack-startup-profile--exit
              (kill-emacs 0)))
        (when backpack-startup-profile--show
          (condition-case err
              (backpack-startup-profile--show-report)
            (error (backpack-startup-profile--record-error err))))
        (when backpack-startup-profile--exit
          (ignore-errors
            (princ backpack-startup-profile--report-text)
            (princ "\n"))
          (kill-emacs 0))))))

;;; Activation and shutdown

(defun backpack-startup-profile--env-flag-p (name)
  "Return non-nil if environment variable NAME is set to an affirmative value."
  (let ((value (getenv name)))
    (and value
         (not (member (downcase value)
                      '("" "0" "nil" "false" "no" "off"))))))

(defun backpack-startup-profile--requested-p ()
  "Return non-nil if the CLI's internal child signal asks for profiling."
  (backpack-startup-profile--env-flag-p "BACKPACK_INTERNAL_PROFILE_STARTUP"))

(defun backpack-startup-profile--auto-start-p ()
  "Return non-nil if the profiler should auto-start in this session."
  (and (backpack-startup-profile--requested-p)
       (not noninteractive)
       (not (and (fboundp 'daemonp) (daemonp)))))

(defun backpack-startup-profile--install-advice ()
  "Install the advice used while profiling."
  (backpack-startup-profile--advise 'load #'backpack-startup-profile--load-advice)
  (backpack-startup-profile--advise 'require #'backpack-startup-profile--require-advice)
  (backpack-startup-profile--advise 'run-hooks #'backpack-startup-profile--run-hooks-advice)
  (dolist (entry backpack-startup-profile--traced-functions)
    (backpack-startup-profile--trace-function entry)))

(defun backpack-startup-profile--add-hook-safe (hook function &optional depth)
  "Add FUNCTION to HOOK at DEPTH, remembering it for shutdown."
  (condition-case err
      (progn
        (add-hook hook function depth)
        (push (cons hook function) backpack-startup-profile--added-hooks))
    (error (backpack-startup-profile--record-error err))))

(defun backpack-startup-profile--install-hooks ()
  "Add the hooks used while profiling."
  (backpack-startup-profile--add-hook-safe
   'elpaca-queue-start-functions #'backpack-startup-profile--queue-start)
  (backpack-startup-profile--add-hook-safe
   'elpaca-queue-finish-functions #'backpack-startup-profile--queue-finish)
  (backpack-startup-profile--add-hook-safe
   'elpaca--post-queues-hook #'backpack-startup-profile--post-queues-h)
  (backpack-startup-profile--add-hook-safe
   'window-setup-hook #'backpack-startup-profile--schedule-finish 100)
  (backpack-startup-profile--add-hook-safe
   'emacs-startup-hook #'backpack-startup-profile--schedule-finish 100)
  (with-eval-after-load 'elpaca
    (backpack-startup-profile--subscribe-elpaca)))

(defun backpack-startup-profile--remove-advice ()
  "Remove every advice installed by the profiler."
  (dolist (entry backpack-startup-profile--advice)
    (ignore-errors (advice-remove (car entry) (cdr entry))))
  (setq backpack-startup-profile--advice nil))

(defun backpack-startup-profile--remove-hooks ()
  "Remove every hook and subscription installed by the profiler."
  (dolist (entry backpack-startup-profile--added-hooks)
    (ignore-errors (remove-hook (car entry) (cdr entry))))
  (setq backpack-startup-profile--added-hooks nil)
  (backpack-startup-profile--unsubscribe-elpaca))

(defun backpack-startup-profile--activate ()
  "Start collecting a startup profile."
  (unless backpack-startup-profile--active
    (setq backpack-startup-profile--active t
          backpack-startup-profile--panicked nil
          backpack-startup-profile--errors 0
          backpack-startup-profile--error-messages nil
          backpack-startup-profile--marks nil
          backpack-startup-profile--nodes nil
          backpack-startup-profile--stack nil
          backpack-startup-profile--next-id 0
          backpack-startup-profile--finish-time nil
          backpack-startup-profile--finished nil
          backpack-startup-profile--finish-scheduled nil
          backpack-startup-profile--displayed-buffer nil
          backpack-startup-profile--data nil
          backpack-startup-profile--report-text nil
          backpack-startup-profile--cpu-profile nil
          backpack-startup-profile--cpu-top nil
          backpack-startup-profile--cpu-file nil
          backpack-startup-profile--cpu-started nil
          backpack-startup-profile--run-stamp nil
          backpack-startup-profile--report-files nil
          backpack-startup-profile--elpaca-ends (make-hash-table :test #'eq)
          backpack-startup-profile--queues-open nil
          backpack-startup-profile--queues nil)
    ;; Make time-to-first-buffer mean what it says.
    (setq-default inhibit-redisplay nil)
    ;; Never block a profiled startup on a local-variables prompt.  Prompts
    ;; would stop the run before the first idle and also skew measurements.
    (setq backpack-startup-profile--saved-enable-local-variables
          enable-local-variables
          backpack-startup-profile--changed-enable-local-variables nil)
    (when (eq enable-local-variables t)
      (setq enable-local-variables :safe
            backpack-startup-profile--changed-enable-local-variables t))
    (backpack-startup-profile--start-cpu)
    (backpack-startup-profile-mark "emacs-start")
    (backpack-startup-profile--install-advice)
    (backpack-startup-profile--install-hooks)))

(defun backpack-startup-profile--stop ()
  "Stop collecting events and remove all profiler instrumentation."
  (setq backpack-startup-profile--active nil)
  (backpack-startup-profile--remove-advice)
  (backpack-startup-profile--remove-hooks)
  (when backpack-startup-profile--changed-enable-local-variables
    (setq enable-local-variables
          backpack-startup-profile--saved-enable-local-variables
          backpack-startup-profile--changed-enable-local-variables nil)))

;;; Auto-start

(when (backpack-startup-profile--auto-start-p)
  (condition-case err
      (backpack-startup-profile--activate)
    (error
     (message "Backpack startup profiler could not start: %s"
              (error-message-string err)))))

(provide 'backpack-startup-profile)
;;; backpack-startup-profile.el ends here
