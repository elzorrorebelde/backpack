;; -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; One macro, three roles.  Emacs renders text through three faces and each
;; one deserves its own font:
;;
;;   default   -- the `default' face: ordinary text in every buffer
;;   fixed     -- the `fixed-pitch' face: monospaced runs inside a
;;                `variable-pitch' buffer (code blocks in Org, for instance)
;;   variable  -- the `variable-pitch' face: prose, when a buffer asks for a
;;                proportional font
;;
;;   (backpack-font! "Iosevka Nerd Font Mono" 16 'default)
;;   (backpack-font! "Iosevka Nerd Font Mono" 16 'fixed)
;;   (backpack-font! "Iosevka Comfy"          16 'variable)
;;
;; Sizes are in points and `:height' wants tenths of a point, so 16 becomes
;; 160 and 13.5 becomes 135.  Omit the size (or pass nil) to keep the current
;; one, and pass extra face attributes as keyword arguments:
;;
;;   (backpack-font! "Iosevka Term" 14 'default :weight 'medium)
;;
;; Verification happens where it can be authoritative: the face is set, and
;; when a graphical frame exists the family is looked up with `find-font'.  A
;; family that is not installed is still applied (Emacs falls back to another
;; font) but a warning names it, once per session, because a typo there is
;; otherwise silent.
;;
;; The lookup cannot happen in `backpack ensure': a batch session has no frame
;; and `find-font' answers nil for every family, installed or not.  The only
;; portable probe needs a frame, so checking there would report false
;; negatives; platform tools (`fc-match' on Linux, registry or
;; `system_profiler' elsewhere) would be untested per-platform code.  Hence one
;; code path, and no verification during sync.
;;
;; Version support.  `set-face-attribute' is the recommended way to give a
;; face a family and an absolute height in every Emacs this project supports,
;; so there is one code path.  The NEWS research behind that claim:
;;
;;   Emacs 29.1  only adds the `medium' weight (NEWS, "Fonts"); `:height'
;;               stays an absolute size in 1/10 pt for integer values.
;;   Emacs 30.x  no change to `set-face-attribute', `:family', `:height' or
;;               the `default' face.
;;   Emacs 31.1  makes a face that inherits from itself an error (NEWS,
;;               "Defining or modifying a face...") -- that concerns
;;               `:inherit', not `:family'/`:height'.
;;
;; The expansion therefore refuses older Emacsen instead of silently emitting
;; a call whose semantics it cannot vouch for.

;;; Code:

(defconst backpack-font--roles
  '((default  . default)
    (fixed    . fixed-pitch)
    (fixed-pitch . fixed-pitch)
    (variable . variable-pitch)
    (variable-pitch . variable-pitch))
  "Faces reachable through the ROLE argument of `backpack-font!'.")

(defvar backpack--font-reported nil
  "Families already reported as missing in this session.
A user typically sets the same family for `default' and `fixed-pitch', and
warning twice about it would be noise.")

(defun backpack--font-role (form)
  "Return ROLE as a symbol, accepting FORM written as `sym' or `(quote sym)'.
Signal an error for anything that is not a known role."
  (let ((role (if (and (consp form) (eq (car form) 'quote)) (cadr form) form)))
    (unless (assq role backpack-font--roles)
      (error "backpack-font!: unknown role `%S' (use `default', `fixed' or `variable')"
             form))
    role))

(defun backpack--font-installed-p (family)
  "Return t when FAMILY is installed, nil when it is not, `unknown' when
this session cannot tell.  Only a graphical frame can answer: a batch or
terminal session has no font backend, and `find-font' would say nil for
every family."
  (cond
   ((not (stringp family)) 'unknown)
   ((not (display-graphic-p)) 'unknown)
   (t (and (find-font (font-spec :family family)) t))))

(defun backpack--font-apply (face family points attributes macro role)
  "Give FACE the FAMILY, POINTS and ATTRIBUTES (a plist).
POINTS is a number in points, or nil to keep the current size.  When the
session can tell that FAMILY is missing, warn once per session; MACRO and
ROLE name the caller and the role in that warning."
  (let ((installed (backpack--font-installed-p family)))
    (when (and (eq installed nil)
               (not (member family backpack--font-reported)))
      (push family backpack--font-reported)
      (display-warning
       'backpack
       (format "%s: font family %S (%s role) is not installed; %S falls back"
               macro family role face)))
    (apply #'set-face-attribute face nil
           (append (when (stringp family) (list :family family))
                   (when (numberp points)
                     (list :height (round (* 10 points))))
                   attributes))))

(defmacro backpack-font! (family &optional size role &rest attributes)
  "Use FAMILY at SIZE points for the face named by ROLE.
ROLE is a literal `default' (the `default' face), `fixed' (the
`fixed-pitch' face, for monospaced runs inside variable-pitch text) or
`variable' (the `variable-pitch' face, for prose).  The full face names
`fixed-pitch' and `variable-pitch' are accepted too.

SIZE is a number in points -- `:height' stores tenths, so 16 becomes
160 -- or nil to keep the current size.  ATTRIBUTES are extra face
attributes, for example `:weight' or `:slant'.

On a graphical frame the family is verified with `find-font' and a missing
one is reported once, since a typo would otherwise fall back silently.
Batch sessions (`backpack ensure') cannot look fonts up, so they set the
face without verifying.  The size and role are resolved when the macro
expands, so ROLE must be a literal symbol."
  (declare (debug (form &optional form form &rest form)))
  (when (version< emacs-version "29.1")
    (error "backpack-font!: Emacs 29.1 or newer is required (this is %s)"
           emacs-version))
  (let* ((role (backpack--font-role (or role 'default)))
         (face (cdr (assq role backpack-font--roles))))
    `(backpack--font-apply ',face ,family ,size (list ,@attributes)
                           "backpack-font!" ',role)))

(provide 'backpack-fonts)
;;; backpack-fonts.el ends here