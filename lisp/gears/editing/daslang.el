;;; -*- lexical-binding: t; -*-
;; Support for daslang (daScript), Gaijin Entertainment's scripting language.

(when (gearp! :editing daslang)
  (when (backpack-treesit-was-asked 'daslang "30.1")
    (backpack-treesit-recipe! daslang
      :url "https://github.com/GaijinEntertainment/tree-sitter-daslang"
      :ext "\\.das\\'"
      :ts-mode 'daslang-mode
      :versions ((:revision "594fe7c4f1d0c7381bb84b43f9daf6187f14cce3"))))

  (defun backpack--daslang-defun-name (node)
    "Return the name of NODE, a daslang declaration."
    (let ((name (treesit-node-child-by-field-name node "name")))
      (and name (treesit-node-text name t))))

  (defun backpack--daslang-font-lock-settings ()
    "Return tree-sitter font-lock settings for daslang."
    (treesit-font-lock-rules
     :language 'daslang
     :feature 'comment
     '(((comment) @font-lock-comment-face)
       ((block_comment) @font-lock-comment-face))

     :language 'daslang
     :feature 'string
     '(((constant_string) @font-lock-string-face)
       ((string_builder) @font-lock-string-face))

     :language 'daslang
     :feature 'keyword
     '((["let" "var" "def" "operator" "class" "enum" "struct" "typedef"
         "return" "yield" "if" "elif" "else" "for" "while" "try"
         "recover" "finally" "module" "require" "options" "expect"
         "generator" "static_if" "static_elif" "pass" "unsafe" "with"
         "new" "type" "typedecl" "typeinfo" "cast" "reinterpret"
         "addr" "deref" "in" "is" "as" "upcast" "delete" "abstract"
         "const" "explicit" "implicit" "override" "private" "public"
         "sealed" "shared" "static" "template" "uninitialized"]
        @font-lock-keyword-face)
       ((break_expression) @font-lock-keyword-face)
       ((continue_expression) @font-lock-keyword-face))

     :language 'daslang
     :feature 'number
     '(((constant_integer) @font-lock-number-face)
       ((constant_unsigned_integer) @font-lock-number-face)
       ((constant_integer64) @font-lock-number-face)
       ((constant_unsigned_integer64) @font-lock-number-face)
       ((constant_unsigned_integer8) @font-lock-number-face)
       ((constant_float) @font-lock-number-face)
       ((constant_double) @font-lock-number-face)
       ((constant_float16) @font-lock-number-face))

     :language 'daslang
     :feature 'constant
     '(((constant_boolean) @font-lock-constant-face)
       ((constant_pointer) @font-lock-constant-face))

     :language 'daslang
     :feature 'type
     '(((basic_type) @font-lock-type-face)
       ((structure_type (identifier) @font-lock-type-face))
       ((type_macro name: (identifier) @font-lock-type-face))
       ((struct_declaration name: (identifier) @font-lock-type-face))
       ((class_declaration name: (identifier) @font-lock-type-face))
       ((enumeration_declaration name: (identifier) @font-lock-type-face))
       ((typedef_declaration name: (identifier) @font-lock-type-face))
       ((tuple_alias_declaration name: (identifier) @font-lock-type-face))
       ((variant_alias_declaration name: (identifier) @font-lock-type-face))
       ((bitfield_alias_declaration name: (identifier) @font-lock-type-face)))

     :language 'daslang
     :feature 'function
     '(((function_declaration
         name: [(identifier) (basic_type)] @font-lock-function-name-face))
       ((call name: (identifier) @font-lock-function-call-face))
       ((call name: (qualified_name
                     name: (identifier) @font-lock-function-call-face)))
       ((named_call name: (identifier) @font-lock-function-call-face))
       ((named_call name: (qualified_name
                           name: (identifier) @font-lock-function-call-face)))
       ((invoke name: (identifier) @font-lock-function-call-face))
       ((address target: (identifier) @font-lock-function-name-face)))

     :language 'daslang
     :feature 'parameter
     '(((_ arguments: (variable_declaration
                      name: (identifier) @font-lock-variable-name-face))))

     :language 'daslang
     :feature 'member
     '((field name: (identifier) @font-lock-property-use-face)
       (safe_field name: (identifier) @font-lock-property-use-face)
       (field_declaration name: (identifier) @font-lock-property-name-face)
       (make_field_declaration name: (identifier) @font-lock-property-name-face)
       (is_variant name: (identifier) @font-lock-property-use-face)
       (as_variant name: (identifier) @font-lock-property-use-face)
       (annotation_argument name: _ @font-lock-property-name-face)
       (enumeration_entry name: (identifier) @font-lock-constant-face)
       (bitfield_entry name: (identifier) @font-lock-constant-face))

     :language 'daslang
     :feature 'operator
     '((["=" "<-" ":=" "!==" "!<-" "!:=" "+=" "-=" "*=" "/=" "%="
         "&=" "|=" "^=" "&&=" "||=" "^^=" "<<=" ">>=" "<<<=" ">>>="
         "+" "-" "*" "/" "%" "++" "--" "==" "!=" "<" ">" "<=" ">="
         "<<" ">>" "<<<" ">>>" "&" "|" "^" "~" "!" "&&" "||" "^^"
         "?" "??" "!??" "#" ".." "=>" "<|" "|>" "@@"]
        @font-lock-operator-face))

     :language 'daslang
     :feature 'module
     '((module_declaration name: _ @font-lock-constant-face)
       (module_path (identifier) @font-lock-constant-face)
       (qualified_name module: (identifier) @font-lock-constant-face)
       (require_declaration alias: (identifier) @font-lock-constant-face)
       (require_declaration group: (identifier) @font-lock-constant-face))))

  (defun backpack--daslang-setup-h ()
    "Set up a daslang buffer."
    (electric-pair-local-mode +1)
    (toggle-truncate-lines +1)
    (unless (gearp! :editing daslang -display-line-numbers)
      (display-line-numbers-mode +1)))

  (define-derived-mode daslang-mode prog-mode "daslang"
    "Major mode for editing daslang (daScript) source code."
    :syntax-table nil
    (setq-local comment-start "//")
    (setq-local comment-end "")
    (setq-local comment-start-skip "//+\\s-*")
    (setq-local indent-tabs-mode nil)
    (when (treesit-ready-p 'daslang)
      (treesit-parser-create 'daslang)
      (setq-local treesit-font-lock-settings
                  (backpack--daslang-font-lock-settings))
      (setq-local treesit-font-lock-feature-list
                  '((comment string keyword number constant)
                    (type function parameter)
                    (member operator module)))
      (setq-local treesit-simple-indent-rules
                  '((daslang
                     ((node-is "}") parent-bol 0)
                     ((node-is ")") parent-bol 0)
                     ((node-is "]") parent-bol 0)
                     ((parent-is "block_expression") parent-bol standard-indent)
                     ((parent-is "struct_declaration") parent-bol standard-indent)
                     ((parent-is "class_declaration") parent-bol standard-indent)
                     ((parent-is "enumeration_declaration") parent-bol standard-indent)
                     ((parent-is "source_file") column-0 0)
                     (catch-all parent-bol 0))))
      (setq-local treesit-defun-type-regexp
                  (regexp-opt '("function_declaration"
                                "struct_declaration"
                                "class_declaration"
                                "enumeration_declaration"
                                "typedef_declaration")))
      (when (boundp 'treesit-simple-imenu-settings)
        (setq-local treesit-simple-imenu-settings
                    '(("Functions" "^function_declaration$"
                       nil backpack--daslang-defun-name)
                      ("Types" "^\\(struct\\|class\\|enumeration\\|typedef\\|tuple_alias\\|variant_alias\\|bitfield_alias\\)_declaration$"
                       nil backpack--daslang-defun-name))))
      (treesit-major-mode-setup)))

  (leaf daslang-mode
    :doc "daslang (daScript) — Gaijin Entertainment's statically-typed scripting language"
    :when (gearp! :editing daslang)
    :doctor ("daslang" . ("the daslang compiler and runtime" optional))
    :init
    (add-to-list 'auto-mode-alist '("\\.das\\'" . daslang-mode))
    :hook
    (daslang-mode-hook . backpack--daslang-setup-h))

  (defun backpack--daslang-lsp-command (&optional _interactive)
    "Return an Eglot contact for the daslang LSP server."
    (let* ((root (locate-dominating-file default-directory "bin/watchdog"))
           (local (and root (expand-file-name "bin/watchdog" root))))
      (cond
       ((and local (file-executable-p local)) (list local "--lsp"))
       ((executable-find "daslang-watchdog")
        (list (executable-find "daslang-watchdog") "--lsp"))
       ((executable-find "watchdog")
        (list (executable-find "watchdog") "--lsp"))
       ((executable-find "daslang")
        (list (executable-find "daslang") "utils/watchdog/main.das" "--" "--lsp"))
       (t (user-error "daslang LSP server not found (looked for watchdog)")))))

  (leaf eglot
    :doc "Language Server Protocol support for daslang via watchdog"
    :when (and (gearp! :editing daslang) (gearp! :editing daslang lsp))
    :doctor ("watchdog" . ("the daslang watchdog LSP server" required))
    :hook (daslang-mode-hook . eglot-ensure)
    :config
    (add-to-list 'eglot-server-programs
                 '(daslang-mode . backpack--daslang-lsp-command)))

  (defun backpack--daslang-fmt-command ()
    "Return the command list for formatting daslang source, or nil."
    (cond
     ((executable-find "das-fmt") (list (executable-find "das-fmt")))
     ((executable-find "daslang")
      (list (executable-find "daslang") "-tool" "das-fmt"))
     (t nil)))

  (defun daslang-format-buffer ()
    "Format the current daslang buffer with das-fmt."
    (interactive)
    (let* ((cmd (backpack--daslang-fmt-command))
           (tmp (make-temp-file "daslang-fmt-" nil ".das"))
           (point (point))
           (content (buffer-substring-no-properties (point-min) (point-max))))
      (unless cmd
        (delete-file tmp)
        (user-error "das-fmt not found; install the daslang SDK"))
      (unwind-protect
          (progn
            (with-temp-file tmp
              (insert content))
            (let ((status (apply #'call-process
                                 (car cmd) nil "*daslang-fmt*" nil
                                 (append (cdr cmd) (list "--path" tmp)))))
              (unless (zerop status)
                (user-error "das-fmt failed (exit %s); see *daslang-fmt*" status)))
            (let ((formatted (with-temp-buffer
                               (insert-file-contents tmp)
                               (buffer-string))))
              (unless (string= formatted content)
                (let ((inhibit-modification-hooks t))
                  (erase-buffer)
                  (insert formatted)
                  (goto-char (min point (point-max)))
                  (set-buffer-modified-p t)))))
        (delete-file tmp))))

  (leaf daslang-format
    :doc "format daslang buffers with das-fmt"
    :when (gearp! :editing daslang)
    :doctor ("das-fmt" . ("the daslang source formatter" optional)))

  (when (and (gearp! :editing daslang dap) (gearp! :tools dape))
    (with-eval-after-load 'dape
      (add-to-list 'dape-configs
                   '(daslang
                     modes (daslang-mode)
                     ensure dape-ensure-command
                     command "daslang"
                     command-args (list "--das-wait-debugger" "-no-optimization"
                                        (dape-buffer-default) "--"
                                        "--das-debug-port" :autoport)
                     command-cwd dape-command-cwd
                     port :autoport
                     :request "launch"
                     :type "daslang"
                     :cwd dape-cwd
                     :program dape-buffer-default)))))

;;; daslang.el ends here
