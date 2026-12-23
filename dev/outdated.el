;;; outdated.el — check & update pinned package refs in Backpack gears  -*- lexical-binding: t; -*-
;;
;; Dev tool: reports which packages are behind upstream and can update
;; their pinned :ref commits in-place.
;;
;; Usage: ./dev/outdated [--update] [--pouch <p>] [--gear <g>]
;;
;; Resolves package URLs using elpaca's menu system (cached MELPA + ELPA
;; indices).  No extra network after `backpack ensure`.
;; Clones each repo into a temp dir for tag-preferring checks.

(require 'cl-lib)

;; -- Configuration -----------------------------------------------------------

(defvar backpack-outdated--repo-root nil)
(defvar backpack-outdated--update-p nil)
(defvar backpack-outdated--pouch-filter nil)
(defvar backpack-outdated--gear-filter nil)
(defvar backpack-outdated--porcelain-p nil
  "Non-nil when `--porcelain' was requested (machine-readable TSV output).")

;; -- Elpaca bootstrap --------------------------------------------------------

(defun backpack-outdated--bootstrap-elpaca ()
  "Load Elpaca from base-packages so that recipes can be resolved."
  (let ((bp (or backpack-outdated--repo-root
                (getenv "BACKPACK_REPO_ROOT")
                default-directory)))
    (add-to-list 'load-path (expand-file-name "base-packages/leaf.el" bp))
    (add-to-list 'load-path (expand-file-name "base-packages/leaf-keywords.el" bp))
    (add-to-list 'load-path (expand-file-name "base-packages/elpaca" bp))
    (require 'leaf)
    (setq user-emacs-directory bp)
    (setq elpaca-directory
          (expand-file-name ".cache/nonessentials/elpaca/" bp))
    (setq elpaca-cache-directory
          (expand-file-name "cache" elpaca-directory))
    (setq elpaca-builds-directory
          (expand-file-name "builds" elpaca-directory))
    (setq elpaca-repos-directory
          (expand-file-name "repos" elpaca-directory))
    (load (expand-file-name "base-packages/elpaca/elpaca.el" bp) nil t)
    (condition-case nil
        (load (expand-file-name "base-packages/elpaca/elpaca-menu-melpa.el" bp)
              nil t)
      (error (princ "WARNING: no MELPA menu\n" t)))
    (condition-case nil
        (load (expand-file-name "base-packages/elpaca/elpaca-menu-elpa.el" bp)
              nil t)
      (error (princ "WARNING: no ELPA menu\n" t)))
    (setq elpaca-menu-functions
          '(elpaca-menu-melpa elpaca-menu-non-gnu-elpa
                              elpaca-menu-gnu-elpa elpaca-menu-declarations))))

;; -- Path helpers ------------------------------------------------------------

(defun backpack-outdated--gears-dir ()
  "Return the absolute path of the directory holding the gear files."
  (expand-file-name "lisp/gears/" backpack-outdated--repo-root))

;; -- Plist helpers -----------------------------------------------------------

(defun backpack-outdated--plist-get (key plist)
  "Return the value of KEY in PLIST without signaling on malformed lists."
  (catch 'done
    (let ((rest plist))
      (while rest
        (when (eq (car rest) key)
          (throw 'done (if (cdr rest) (cadr rest) nil)))
        (if (keywordp (car rest))
            (if (and (cdr rest) (consp (cadr rest)))
                (setq rest (cddr rest))
              (setq rest (cddr rest)))
          (setq rest (cdr rest))))
      nil)))

(defun backpack-outdated--plist-member-p (key plist)
  "Return non-nil when KEY is present in PLIST."
  (catch 'done
    (let ((rest plist))
      (while rest
        (when (eq (car rest) key) (throw 'done rest))
        (if (keywordp (car rest))
            (if (and (cdr rest) (consp (cadr rest)))
                (setq rest (cddr rest))
              (setq rest (cddr rest)))
          (setq rest (cdr rest))))
      nil)))

;; -- Parser ------------------------------------------------------------------

(defun backpack-outdated--ensure-form-p (sexp)
  "Return non-nil when SEXP is a list headed by a non-nil symbol."
  (and (consp sexp) (symbolp (car sexp)) (not (eq (car sexp) 'nil))))

(defun backpack-outdated--parse-leaf-block (sexp filepath)
  "Return the package entries declared by the leaf block SEXP in FILEPATH."
  (let* ((leaf-pkg (cadr sexp))
         (tail (cddr sexp))
         (ensure-tail (backpack-outdated--plist-member-p :ensure tail))
         (results nil))
    (when ensure-tail
      (let ((ensure-val (cadr ensure-tail)))
        (when (backpack-outdated--ensure-form-p ensure-val)
          (let ((pkg (car ensure-val))
                (ref (backpack-outdated--plist-get :ref ensure-val))
                (host (backpack-outdated--plist-get :host ensure-val))
                (repo (backpack-outdated--plist-get :repo ensure-val)))
            (push (list :package pkg :ref ref :host host :repo repo
                        :leaf-pkg leaf-pkg :file filepath)
                  results)))))
    (nreverse results)))

(defun backpack-outdated--parse-one-file (filepath)
  "Return the package entries declared in the gear file FILEPATH."
  (let ((entries nil))
    (with-temp-buffer
      (insert-file-contents filepath)
      (goto-char (point-min))
      (condition-case nil
          (while t
            (let ((sexp (read (current-buffer))))
              (when (and (consp sexp) (eq (car sexp) 'leaf))
                (dolist (e (backpack-outdated--parse-leaf-block sexp filepath))
                  (push e entries)))))
        (end-of-file nil)))
    (nreverse entries)))

;; -- URL resolution via elpaca recipe ----------------------------------------

(defun backpack-outdated--recipe->url (recipe pkg-name)
  "Convert a full elpaca RECIPE plist to a git URL string.
Handles string repos, cons cell repos ((url . local-name)).
PKG-NAME is the fallback repository name for hosts such as sourcehut."
  (let* ((fetcher (plist-get recipe :fetcher))
         (rrepo (plist-get recipe :repo))
         (rurl (plist-get recipe :url))
         ;; GNU/NonGNU ELPA uses cons cells: ("url" . "local-name")
         (repo-url (cond ((stringp rrepo) rrepo)
                         ((consp rrepo) (car rrepo)))))
    (cond
     ;; Already a full URL (from GNU/NonGNU ELPA cons cells)
     ((and (stringp repo-url)
           (string-match-p "\\`https?://\\|\\`git@" repo-url))
      repo-url)
     ;; github/gitlab/codeberg fetcher + string repo
     ((and (memq fetcher '(github gitlab codeberg)) (stringp repo-url))
      (let ((h (cond ((eq fetcher 'github) "github.com")
                     ((eq fetcher 'gitlab) "gitlab.com")
                     ((eq fetcher 'codeberg) "codeberg.org"))))
        (format "https://%s/%s" h repo-url)))
     ;; explicit :url
     ((stringp rurl) rurl)
     ;; git fetcher with repo
     ((and (eq fetcher 'git) (stringp repo-url)) repo-url)
     ;; sourcehut
     ((eq fetcher 'sourcehut)
      (format "https://git.sr.ht/~%s" (or repo-url pkg-name)))
     ;; fallback: assume github
     ((stringp repo-url)
      (format "https://github.com/%s" repo-url)))))

(defun backpack-outdated--resolve-url (entry)
  "Resolve git URL for ENTRY."
  (catch 'backpack-outdated--resolve-done
    (let* ((pkg (plist-get entry :package))
           (host (plist-get entry :host))
           (repo (plist-get entry :repo))
           (pkg-name (if (symbolp pkg) (symbol-name pkg) pkg)))
      ;; Tier 1: explicit :host/:repo in gear file
      (when host
        (let ((host-str
               (cond ((eq host 'github) "github.com")
                     ((eq host 'gitlab) "gitlab.com")
                     ((eq host 'codeberg) "codeberg.org")
                     ((eq host 'sourcehut) "git.sr.ht")
                     ((stringp host) host))))
          (when host-str
            (throw 'backpack-outdated--resolve-done
                   (if (eq host 'sourcehut)
                       (format "https://%s/~%s" host-str (or repo pkg-name))
                     (format "https://%s/%s" host-str (or repo pkg-name)))))))
      ;; Tier 2: elpaca recipe (cached menus)
      (condition-case nil
          (throw 'backpack-outdated--resolve-done
                 (backpack-outdated--recipe->url
                  (elpaca-recipe (list (intern pkg-name)))
                  pkg-name))
        (error nil))
      nil)))

(defun backpack-outdated--resolve-branch (entry)
  "Return the recipe branch for ENTRY, or nil for the default branch.
ELPA mirror packages live on a per-package branch (elpa/NAME); without
it the fallback to HEAD would compare against the mirror's default branch,
whose commits do not exist on the branch elpaca checks out."
  (let* ((pkg (plist-get entry :package))
         (pkg-name (if (symbolp pkg) (symbol-name pkg) pkg)))
    (condition-case nil
        (let ((branch (plist-get (elpaca-recipe (list (intern pkg-name))) :branch)))
          (when branch (format "%s" branch)))
      (error nil))))

;; -- Shell helpers -----------------------------------------------------------

(defun backpack-outdated--sh (cmd)
  "Run CMD through the shell and return its trimmed output, or nil on failure."
  (with-temp-buffer
    (let ((exit (call-process shell-file-name nil '(t nil) nil
                              shell-command-switch cmd)))
      (when (zerop exit) (string-trim (buffer-string))))))

(defun backpack-outdated--short (sha)
  "Return the first seven characters of SHA, or nil when SHA is nil."
  (when sha (substring sha 0 7)))

(defun backpack-outdated--say (string)
  "Print STRING to stdout, or to stderr when `--porcelain' is active.
The chatter (progress, banner) must not pollute the TSV stream."
  (princ string (if backpack-outdated--porcelain-p
                     #'external-debugging-output
                   t)))

;; -- Temp clone + tag-preferring check ---------------------------------------

(defun backpack-outdated--check-package (url pinned-ref &optional branch)
  "Shallow-clone URL, find latest tag/HEAD vs PINNED-REF.
BRANCH, when non-nil, is the branch whose tip is used when no tag applies
(ELPA mirrors carry one branch per package)."
  (catch 'backpack-outdated--check-early
    (let ((resolved-url url))
      (unless (backpack-outdated--sh (format "git ls-remote -q %s HEAD"
                                             (shell-quote-argument resolved-url)))
        (setq resolved-url (concat url ".git"))
        (unless (backpack-outdated--sh (format "git ls-remote -q %s HEAD"
                                               (shell-quote-argument resolved-url)))
          (throw 'backpack-outdated--check-early
                 (list :error "URL is not a git repository"))))
      (let* ((tmp-dir (make-temp-file "bp-check-" t))
             (result nil))
        (unwind-protect
            (condition-case err
                (progn
                  (backpack-outdated--sh (format "git init %s 2>/dev/null"
                                                 (shell-quote-argument tmp-dir)))
                  (let ((default-directory tmp-dir))
                    (backpack-outdated--sh (format "git remote add origin %s"
                                                   (shell-quote-argument resolved-url)))
                    (backpack-outdated--sh "git fetch --tags origin 2>&1")
                    (unless (zerop (call-process "git" nil nil nil
                                                 "cat-file" "-e" pinned-ref))
                      (backpack-outdated--sh
                       (format "git fetch origin %s 2>&1"
                               (shell-quote-argument pinned-ref))))
                    (let ((head-sha (backpack-outdated--sh
                                     (format "git rev-parse %s"
                                             (shell-quote-argument
                                              (if branch
                                                  (format "refs/remotes/origin/%s" branch)
                                                "refs/remotes/origin/HEAD")))))
                          (pinned-date
                           (backpack-outdated--sh
                            (format "git log -1 --format=%%cs %s"
                                    (shell-quote-argument pinned-ref)))))
                      (let* ((tags (split-string
                                    (or (backpack-outdated--sh "git tag") "") "\n" t))
                             (desc nil))
                        (dolist (tag tags)
                          (condition-case nil
                              (when (zerop
                                     (call-process
                                      "git" nil nil nil
                                      "merge-base" "--is-ancestor"
                                      pinned-ref tag))
                                (let ((d (backpack-outdated--sh
                                          (format
                                           "git log -1 --format=%%ct %s"
                                           (shell-quote-argument tag)))))
                                  (when d
                                    (push (cons tag (string-to-number d))
                                          desc))))
                            (error nil)))
                        (if desc
                            (let* ((best (car
                                          (sort desc
                                                (lambda (a b)
                                                  (> (cdr a) (cdr b))))))
                                   (tag-name (car best))
                                   (tag-sha (backpack-outdated--sh
                                             (format
                                              "git rev-parse --verify %s^{commit}"
                                              (shell-quote-argument
                                               tag-name)))))
                              (setq result
                                    (list :latest (or tag-sha head-sha)
                                          :tag (and tag-sha tag-name)
                                          :pinned-date pinned-date
                                          :source (if tag-sha 'tag 'head))))
                          (when head-sha
                            (setq result
                                  (list :latest head-sha :tag nil
                                        :pinned-date pinned-date
                                        :source 'head))))))))
              (error
               (setq result (list :error (error-message-string err)))))
          (condition-case nil
              (call-process "rm" nil nil nil "-rf" tmp-dir)
            (error nil)))
        result))))

;; -- Scanning ----------------------------------------------------------------

(defun backpack-outdated--gear-name-from-path (filepath)
  "Return the gear name derived from the path of the gear file FILEPATH."
  (let* ((rel (file-relative-name filepath (backpack-outdated--gears-dir)))
         (parts (split-string rel "/")))
    (when (>= (length parts) 2)
      (cons (car parts) (file-name-sans-extension (car (last parts)))))))

(defun backpack-outdated--scan ()
  "Return the outdated-package results for every declared package."
  (let ((results nil)
        (gears-dir (backpack-outdated--gears-dir)))
    (dolist (file (directory-files-recursively gears-dir "\\.el$"))
      (let* ((pkg (backpack-outdated--gear-name-from-path file)))
        (when (and pkg
                   (or (null backpack-outdated--pouch-filter)
                       (string= (car pkg) backpack-outdated--pouch-filter))
                   (or (null backpack-outdated--gear-filter)
                       (string= (cdr pkg) backpack-outdated--gear-filter)))
          (dolist (entry (backpack-outdated--parse-one-file file))
            (when (plist-get entry :ref)
              (setq entry (plist-put entry :pouch (car pkg)))
              (setq entry (plist-put entry :gear (cdr pkg)))
              (push entry results))))))
    (nreverse results)))

;; -- Reporting ---------------------------------------------------------------

(defun backpack-outdated--report (entries results)
  "Print a summary of ENTRIES compared against RESULTS."
  (let ((cp nil) (cg nil) (ok 0) (out 0) (err 0))
    (dolist (entry entries)
      (let* ((pkg (plist-get entry :package))
             (pouch (plist-get entry :pouch))
             (gear (plist-get entry :gear))
             (ref (plist-get entry :ref))
             (name (if (symbolp pkg) (symbol-name pkg) pkg))
             (r (cdr (assoc name results))))
        (unless (and (string= (or pouch "") (or cp ""))
                     (string= (or gear "") (or cg "")))
          (when cg (princ "\n" t))
          (setq cp pouch cg gear)
          (princ (format "Gear: %s/%s (%s)\n" pouch gear gear) t))
        (cond
         ((plist-get r :error)
          (cl-incf err)
          (princ (format "  %-25s %-7s  ERROR: %s\n"
                         name (backpack-outdated--short ref) (plist-get r :error)) t))
         ((string= ref (plist-get r :latest))
          (cl-incf ok)
          (let ((tag (plist-get r :tag)))
            (princ
             (format "  %-25s %-7s  %sOK\n"
                     name (backpack-outdated--short ref)
                     (if tag (format "(%-12s) " tag) "")) t)))
         (t
          (cl-incf out)
          (let* ((sha (plist-get r :latest))
                 (tag (plist-get r :tag))
                 (date (plist-get r :pinned-date))
                 (label (or tag "HEAD")))
            (princ (format "  %-25s %-7s -> %-8s (%-7s) OUTDATED%s\n"
                           name (backpack-outdated--short ref) label
                           (backpack-outdated--short sha)
                           (if date (format " (%s)" date) "")) t))))))
    (princ "\n" t)
    (princ (format "Summary: %d outdated, %d current, %d errors\n"
                   out ok err) t)))

(defun backpack-outdated--porcelain-row (entry result)
  "Return the TSV line describing ENTRY and RESULT.
Columns: status, pouch, gear, package, file, pinned sha, pinned date,
label (tag or HEAD), latest sha or error message."
  (let* ((pkg (plist-get entry :package))
         (name (if (symbolp pkg) (symbol-name pkg) pkg))
         (pouch (or (plist-get entry :pouch) ""))
         (gear (or (plist-get entry :gear) ""))
         (file (or (plist-get entry :file) ""))
         (rel (if (stringp file)
                  (file-relative-name
                   file (expand-file-name
                         (or backpack-outdated--repo-root default-directory)))
                ""))
         (ref (or (plist-get entry :ref) ""))
         (date (or (plist-get result :pinned-date) ""))
         (error (plist-get result :error)))
    (if error
        (format "ERROR\t%s\t%s\t%s\t%s\t%s\t%s\t\t%s"
                pouch gear name rel ref date
                (replace-regexp-in-string "[\t\n]+" " " error))
      (let ((tag (plist-get result :tag)))
        (format "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s"
                (if (string= ref (plist-get result :latest)) "OK" "OUTDATED")
                pouch gear name rel ref date
                (or tag "HEAD")
                (or (plist-get result :latest) ""))))))

(defun backpack-outdated--report-porcelain (entries results)
  "Print one TSV line per ENTRY, comparing against RESULTS."
  (dolist (entry entries)
    (let* ((pkg (plist-get entry :package))
           (name (if (symbolp pkg) (symbol-name pkg) pkg))
           (r (cdr (assoc name results))))
      (princ (backpack-outdated--porcelain-row entry r) t)
      (terpri))))

;; -- Updating ----------------------------------------------------------------

(defun backpack-outdated--replace-ref (filepath old-ref new-ref)
  "Replace OLD-REF with NEW-REF in FILEPATH and return non-nil on success."
  (with-temp-buffer
    (insert-file-contents filepath)
    (goto-char (point-min))
    (when (search-forward (format ":ref \"%s\"" old-ref) nil t)
      (replace-match (format ":ref \"%s\"" new-ref) t t)
      (write-region nil nil filepath)
      t)))

(defun backpack-outdated--do-update (entry result)
  "Ask whether to update ENTRY to the latest revision in RESULT and do it if confirmed."
  (let* ((pkg (plist-get entry :package))
         (name (if (symbolp pkg) (symbol-name pkg) pkg))
         (sha (plist-get result :latest))
         (tag (plist-get result :tag))
         (label (or tag "HEAD"))
         (gear (plist-get entry :gear))
         (pouch (plist-get entry :pouch))
         (old (plist-get entry :ref))
         (fp (plist-get entry :file)))
    (if (string= old sha)
        (princ (format "  %s/%s: already up-to-date\n" gear name) t)
      (princ "\n" t)
      (princ (format "Update %s/%s (%s): %s -> %s (%s) [y/N]? "
                     pouch gear name (backpack-outdated--short old)
                     label (backpack-outdated--short sha)) t)
      (when (string-match-p "\\`[yY]" (read-string ""))
        (if (backpack-outdated--replace-ref fp old sha)
            (princ (format "  V Updated %s/%s\n" gear name) t)
          (princ (format "  X Failed to update %s/%s\n"
                         gear name) t))))))

;; -- Main --------------------------------------------------------------------

(defun backpack-outdated--main ()
  "Entry point: parse the command line and report outdated packages."
  (setq backpack-outdated--repo-root
        (or backpack-outdated--repo-root
            (getenv "BACKPACK_REPO_ROOT")
            default-directory))
  (backpack-outdated--say "Bootstrapping elpaca (cached indices)...\n")
  (condition-case err
      (backpack-outdated--bootstrap-elpaca)
    (error (backpack-outdated--say (format "FATAL: %s\n" (error-message-string err)))
           (kill-emacs 1)))
  (backpack-outdated--say "Scanning gears...\n")
  (let* ((entries (backpack-outdated--scan))
         (results nil)
         (total (length entries))
         (done 0)
         (seen (make-hash-table :test 'equal)))
    (backpack-outdated--say (format "Checking %d packages...\n" total))
    (dolist (entry entries)
      (let* ((pkg (plist-get entry :package))
             (name (if (symbolp pkg) (symbol-name pkg) pkg))
             (ref (plist-get entry :ref)))
        (unless (gethash name seen)
          (puthash name t seen)
          (cl-incf done)
          (backpack-outdated--say (format "  [%d/%d] %s..." done total name))
          (let ((url (backpack-outdated--resolve-url entry))
                (branch (backpack-outdated--resolve-branch entry)))
            (if (not url)
                (progn (backpack-outdated--say " no URL\n")
                       (push (cons name (list :error "no URL resolved"))
                             results))
              (let ((check (backpack-outdated--check-package url ref branch)))
                (if (plist-get check :error)
                    (progn (backpack-outdated--say
                            (format " ERROR: %s\n" (plist-get check :error)))
                           (push (cons name check) results))
                  (let ((sha (plist-get check :latest))
                        (tag (plist-get check :tag)))
                    (if (string= ref sha)
                        (backpack-outdated--say
                         (format " OK%s\n"
                                 (if tag (format " (%s)" tag) "")))
                      (backpack-outdated--say
                       (format " -> %s (%s)\n"
                               (or tag "HEAD")
                               (backpack-outdated--short sha))))
                    (push (cons name check) results)))))))))
    (if backpack-outdated--porcelain-p
        (backpack-outdated--report-porcelain entries results)
      (backpack-outdated--say "\n")
      (backpack-outdated--report entries results)
      (backpack-outdated--say "\n"))
    (when backpack-outdated--update-p
      (let ((out 0))
        (dolist (entry entries)
          (let* ((name (if (symbolp (plist-get entry :package))
                           (symbol-name (plist-get entry :package))
                         (plist-get entry :package)))
                 (r (cdr (assoc name results)))
                 (sha (plist-get r :latest)))
            (when (and sha (not (string= (plist-get entry :ref) sha))
                       (null (plist-get r :error)))
              (cl-incf out))))
        (if (zerop out)
            (princ "\nAll up-to-date.\n" t)
          (princ (format "\n%d package(s) can be updated:\n" out) t)
          (dolist (entry entries)
            (let* ((name (if (symbolp (plist-get entry :package))
                             (symbol-name (plist-get entry :package))
                           (plist-get entry :package)))
                   (r (cdr (assoc name results)))
                   (sha (plist-get r :latest)))
              (when (and sha
                         (not (string= (plist-get entry :ref) sha))
                         (null (plist-get r :error)))
                (backpack-outdated--do-update entry r))))
          (princ "\nDone.\n" t)))))
  (kill-emacs 0))

;; -- Argument parsing --------------------------------------------------------

(defun backpack-outdated--parse-argv ()
  "Parse the command-line arguments and set the filters accordingly."
  (let ((args command-line-args-left))
    (while args
      (pcase (car args)
        ("--update" (setq backpack-outdated--update-p t))
        ("--porcelain" (setq backpack-outdated--porcelain-p t))
        ("--pouch" (setq args (cdr args))
         (setq backpack-outdated--pouch-filter (car args)))
        ("--gear" (setq args (cdr args))
         (setq backpack-outdated--gear-filter (car args)))
        (_ nil))
      (setq args (cdr args)))))

(backpack-outdated--parse-argv)

(backpack-outdated--say "\nBackpack Outdated - check pinned package refs\n")

(backpack-outdated--say
 (format "Repository root: %s\n"
         (or backpack-outdated--repo-root
             (getenv "BACKPACK_REPO_ROOT")
             default-directory)))

(backpack-outdated--main)

;;; outdated.el ends here
