;;; backpack-frame-colors.el --- Tests for the first-frame colours  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)

(defmacro backpack-frame-colors-test--with-file (&rest body)
  "Run BODY with `backpack--frame-colors-file' pointing at a temp file."
  `(let* ((dir (make-temp-file "backpack-colors" t))
          (backpack--frame-colors-file (expand-file-name "theme-colors.eld" dir)))
     (unwind-protect (progn ,@body)
       (delete-directory dir t))))

(defun backpack-frame-colors-test--write (state)
  "Write STATE as the theme-colours state file."
  (with-temp-file backpack--frame-colors-file
    (pp state (current-buffer))))

(defvar backpack-frame-colors-test--state
  '(:selected doom-one
    :themes ((doom-one . (:background "#282c34" :foreground "#bbc2cf"))
             (doom-gruvbox . (:background "#282828" :foreground "#ebdbb2"))))
  "Two themes, as produced by `backpack--frame-colors-store'.")

;;; Selected theme

(ert-deftest backpack-frame-colors-test-selected-theme-from-gear ()
  (let ((backpack--gear '(:ui (theme doom-gruvbox) diff-hl)))
    (should (eq 'doom-gruvbox (backpack--selected-theme))))
  (let ((backpack--gear '(:ui (theme doom-one))))
    (should (eq 'doom-one (backpack--selected-theme))))
  (let ((backpack--gear '(:ui diff-hl)))
    (should-not (backpack--selected-theme))))

;;; Applying

(ert-deftest backpack-frame-colors-test-apply-uses-the-selected-theme ()
  "The theme the gear selects wins, not the one applied last time."
  (backpack-frame-colors-test--with-file
   (let ((default-frame-alist nil)
         (backpack--gear '(:ui (theme doom-gruvbox))))
     (backpack-frame-colors-test--write backpack-frame-colors-test--state)
     (backpack--frame-colors-apply)
     (should (equal (alist-get 'background-color default-frame-alist) "#282828"))
     (should (equal (alist-get 'foreground-color default-frame-alist) "#ebdbb2")))))

(ert-deftest backpack-frame-colors-test-apply-falls-back-to-the-last-theme ()
  "A brand-new theme still gets a themed frame, not the default colours."
  (backpack-frame-colors-test--with-file
   (let ((default-frame-alist nil)
         (backpack--gear '(:ui (theme doom-nord))))
     (backpack-frame-colors-test--write backpack-frame-colors-test--state)
     (backpack--frame-colors-apply)
     (should (equal (alist-get 'background-color default-frame-alist) "#282c34")))))

(ert-deftest backpack-frame-colors-test-apply-keeps-user-choices ()
  (backpack-frame-colors-test--with-file
   (let ((default-frame-alist '((background-color . "#000000")))
         (backpack--gear '(:ui (theme doom-gruvbox))))
     (backpack-frame-colors-test--write backpack-frame-colors-test--state)
     (backpack--frame-colors-apply)
     (should (equal (alist-get 'background-color default-frame-alist) "#000000"))
     (should (equal (alist-get 'foreground-color default-frame-alist) "#ebdbb2")))))

(ert-deftest backpack-frame-colors-test-apply-ignores-tty-pseudo-colours ()
  "A state file painted by a TTY frame must not poison the next frame.
TTY frames answer \"unspecified-fg\"/\"unspecified-bg\", and setting those on a
graphical frame fails with `Undefined color', so no frame opens at all."
  (backpack-frame-colors-test--with-file
   (let ((default-frame-alist nil)
         (backpack--gear '(:ui (theme doom-one))))
     (backpack-frame-colors-test--write
      '(:selected doom-one
        :themes ((doom-one . (:background "unspecified-bg"
                              :foreground "unspecified-fg")))))
     (backpack--frame-colors-apply)
     (should-not (alist-get 'background-color default-frame-alist))
     (should-not (alist-get 'foreground-color default-frame-alist)))))

(ert-deftest backpack-frame-colors-test-apply-without-state-changes-nothing ()
  (backpack-frame-colors-test--with-file
   (let ((default-frame-alist '((width . 80)))
         (backpack--gear '(:ui (theme doom-one))))
     (backpack--frame-colors-apply)
     (should (equal default-frame-alist '((width . 80)))))))

;;; Storing

(ert-deftest backpack-frame-colors-test-store-adds-a-theme ()
  (backpack-frame-colors-test--with-file
   (backpack-frame-colors-test--write
    '(:selected doom-one :themes ((doom-one . (:background "#111" :foreground "#eee")))))
   (backpack--frame-colors-store 'doom-gruvbox "#282828" "#ebdbb2")
   (let ((state (backpack--read-state-file backpack--frame-colors-file)))
     (should (eq (plist-get state :selected) 'doom-gruvbox))
     (should (equal (cdr (assq 'doom-gruvbox (plist-get state :themes)))
                    '(:background "#282828" :foreground "#ebdbb2")))
     ;; The other theme is kept: switching back needs no new run.
     (should (equal (cdr (assq 'doom-one (plist-get state :themes)))
                    '(:background "#111" :foreground "#eee"))))))

(ert-deftest backpack-frame-colors-test-store-updates-in-place ()
  (backpack-frame-colors-test--with-file
   (backpack-frame-colors-test--write backpack-frame-colors-test--state)
   (backpack--frame-colors-store 'doom-one "#000000" "#ffffff")
   (let ((state (backpack--read-state-file backpack--frame-colors-file)))
     (should (equal (cdr (assq 'doom-one (plist-get state :themes)))
                    '(:background "#000000" :foreground "#ffffff")))
     (should (= 2 (length (plist-get state :themes)))))))

;;; Recording from a running session

(ert-deftest backpack-frame-colors-test-record-writes-the-theme-colours ()
  (backpack-frame-colors-test--with-file
   (let ((custom-enabled-themes '(doom-one)))
     (cl-letf (((symbol-function 'face-attribute)
                (lambda (_face attribute &optional _frame)
                  (if (eq attribute :background) "#282c34" "#bbc2cf"))))
       (backpack--frame-colors-record)))
   (let ((state (backpack--read-state-file backpack--frame-colors-file)))
     (should (eq (plist-get state :selected) 'doom-one))
     (should (equal (cdr (assq 'doom-one (plist-get state :themes)))
                    '(:background "#282c34" :foreground "#bbc2cf"))))))

(ert-deftest backpack-frame-colors-test-record-skips-unresolved-colours ()
  (backpack-frame-colors-test--with-file
   (let ((custom-enabled-themes '(doom-one)))
     (cl-letf (((symbol-function 'face-attribute)
                (lambda (_face attribute &optional _frame)
                  (if (eq attribute :background) "#282c34" "unspecified"))))
       (backpack--frame-colors-record)))
   (should-not (backpack--read-state-file backpack--frame-colors-file))))

(ert-deftest backpack-frame-colors-test-record-skips-tty-pseudo-colours ()
  "Recording from a TTY frame would store \"unspecified-fg\" as a real colour.
That happens when the theme is enabled while the daemon has no graphical
frame yet, and it breaks every frame created afterwards."
  (backpack-frame-colors-test--with-file
   (let ((custom-enabled-themes '(doom-one)))
     (cl-letf (((symbol-function 'face-attribute)
                (lambda (_face attribute &optional _frame)
                  (if (eq attribute :background)
                      "unspecified-bg"
                    "unspecified-fg"))))
       (backpack--frame-colors-record)))
   (should-not (backpack--read-state-file backpack--frame-colors-file))))

(ert-deftest backpack-frame-colors-test-record-requires-a-theme ()
  (backpack-frame-colors-test--with-file
   (let ((custom-enabled-themes nil))
     (backpack--frame-colors-record))
   (should-not (backpack--read-state-file backpack--frame-colors-file))))

;;; Reading a theme in batch

(ert-deftest backpack-frame-colors-test-theme-face-colors ()
  "A theme's face spec exposes its colours without a frame.
The low-colour branches say `unspecified' or use palette names, so the
first branch with literal colours must win."
  (let ((original (get 'default 'theme-face)))
    (unwind-protect
        (progn
          (put 'default 'theme-face
               '((fake-theme
                  ((((class color) (min-colors 257))
                    (:background "#123456" :foreground "#abcdef"))
                   (((class color) (min-colors 16))
                    (:background unspecified :foreground "brightwhite"))))))
          (should (equal (backpack--theme-face-colors 'fake-theme)
                         '("#123456" . "#abcdef")))
          (should-not (backpack--theme-face-colors 'another-theme)))
      (put 'default 'theme-face original))))

(provide 'backpack-frame-colors-test)
;;; backpack-frame-colors.el ends here