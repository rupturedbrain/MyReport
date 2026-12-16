;;; publish.el --- build the Org progress blog into public/  -*- lexical-binding: t; -*-
;;
;; Usage:  emacs --batch -Q -l build/publish.el -f my/build-site
;;
;; Pipeline
;;   1. STAGE  : copy org/ -> .build/src/, dropping drafts (#+DRAFT: t), and
;;               generate the section index pages + "Latest updates" on Home.
;;               (Generated files live in .build/, never in org/.)
;;   2. PUBLISH: ox-publish .build/src + static/ -> public/.
;;   Then `make` runs build/make_index.py for the search index.

(require 'cl-lib)
(require 'subr-x)

;;; --- htmlize (needed for themeable code colours) -------------------------
;; Avoid the user's full package set (noisy, may be broken): look for an
;; installed htmlize on the load path, else in ~/.emacs.d/elpa, else install it
;; non-interactively into a repo-local .elpa/ (needs network; used in CI).
(defun my/try-htmlize ()
  "Load htmlize; return nil (instead of signalling) if it cannot be loaded."
  (condition-case err (require 'htmlize nil t)
    (error (message "htmlize unusable here: %S" err) nil)))

(unless (and (>= emacs-major-version 28) (my/try-htmlize))
  (let ((found (car (file-expand-wildcards
                     (expand-file-name "~/.emacs.d/elpa/htmlize-*")))))
    (when found (add-to-list 'load-path found))))
(unless (or (< emacs-major-version 28) (my/try-htmlize))
  (require 'package)
  (setq package-user-dir
        (expand-file-name ".elpa" (file-name-directory
                                   (directory-file-name
                                    (file-name-directory (or load-file-name buffer-file-name)))))
        package-archives '(("melpa" . "https://melpa.org/packages/")))
  (package-initialize)
  (unless (package-installed-p 'htmlize)
    (package-refresh-contents)
    (package-install 'htmlize))
  (my/try-htmlize))

(unless (featurep 'htmlize)
  (message "WARNING: htmlize missing (needs Emacs 28+): code blocks will not be coloured"))

(require 'ox-publish)
(require 'ox-html)

;;; --- configuration --------------------------------------------------------
(defconst my/root
  (file-name-as-directory
   (expand-file-name ".." (file-name-directory (or load-file-name buffer-file-name))))
  "Repository root.")

(defconst my/site-title "Progress Blog")
(defconst my/sections '(("projects" . "Projects")
                        ("progress" . "Progress")
                        ("meetings" . "Meetings")))
(defconst my/nav-extra '(("search" . "Search")))

(defun my/path (&rest parts)
  (expand-file-name (mapconcat #'identity parts "/") my/root))

(defvar my/src-dir (my/path ".build/src"))
(defvar my/out-dir (my/path "public"))

;; Code blocks: emit CSS classes (coloured by static/css/org-code.css).
(setq make-backup-files nil)
(setq org-html-htmlize-output-type (if (featurep 'htmlize) 'css nil)
      org-export-default-language "en"
      org-export-with-toc t
      org-export-babel-evaluate nil
      org-html-validation-link nil
      ;; Always rebuild; this is a small site and CI starts clean anyway.
      org-publish-use-timestamps-flag nil
      org-publish-timestamp-directory (my/path ".org-timestamps/"))

;;; --- reading page metadata -----------------------------------------------
(defun my/keyword (key text)
  "Value of #+KEY: in TEXT, or nil."
  (when (string-match (format "^#\\+%s:[ \t]*\\(.*\\)$" key) text)
    (string-trim (match-string 1 text))))

(defun my/draft-p (text)
  (let ((v (my/keyword "DRAFT" text)))
    (and v (member (downcase v) '("t" "true" "yes")))))

(defun my/page-meta (file)
  "Return plist (:title :date :tags :desc) for the Org FILE."
  (let* ((text (with-temp-buffer
                 (insert-file-contents file)
                 (buffer-string)))
         (date (my/keyword "DATE" text))
         (tags (my/keyword "FILETAGS" text)))
    (list :title (or (my/keyword "TITLE" text)
                     (file-name-base file))
          :date (if (and date (string-match "\\([0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}\\)" date))
                    (match-string 1 date)
                  "")
          :tags (when tags (split-string tags ":" t "[ \t]+"))
          :desc (or (my/keyword "DESCRIPTION" text) ""))))

;;; --- stage 1: copy sources, drop drafts ----------------------------------
(defun my/stage-sources ()
  (let ((src (my/path "org")))
    (when (file-directory-p my/src-dir) (delete-directory my/src-dir t))
    (dolist (f (directory-files-recursively src ".*"))
      (let ((draft (and (string-suffix-p ".org" f)
                        (with-temp-buffer
                          (insert-file-contents f)
                          (my/draft-p (buffer-string))))))
        (unless draft
          (let ((dest (expand-file-name (file-relative-name f src) my/src-dir)))
            (make-directory (file-name-directory dest) t)
            (copy-file f dest t)))))))

;;; --- stage 1b: generated index pages -------------------------------------
(defun my/pages-in (section)
  "Metadata for every staged page of SECTION, newest first.
Each element: plist with :file (name relative to the section) + page meta."
  (let* ((dir (expand-file-name section my/src-dir))
         (files (when (file-directory-p dir)
                  (directory-files dir t "\\.org\\'")))
         (pages (cl-loop for f in files
                         unless (string= (file-name-nondirectory f) "index.org")
                         collect (append (list :file (file-name-nondirectory f)
                                               :section section)
                                         (my/page-meta f)))))
    (sort pages (lambda (a b)
                  (let ((da (plist-get a :date)) (db (plist-get b :date)))
                    (if (string= da db)
                        (string> (plist-get a :file) (plist-get b :file))
                      (string> da db)))))))

(defun my/html-escape (s) (org-html-encode-plain-text (or s "")))

(defun my/list-item (page href)
  (let ((tags (plist-get page :tags))
        (date (plist-get page :date))
        (desc (plist-get page :desc)))
    (concat
     "<li class=\"post-item\">"
     (format "<a class=\"post-title\" href=\"%s\">%s</a>" href (my/html-escape (plist-get page :title)))
     (unless (string-empty-p date)
       (format " <time class=\"post-date\" datetime=\"%s\">%s</time>" date date))
     (when tags
       (concat " <span class=\"tags\">"
               (mapconcat (lambda (tg) (format "<span class=\"tag\">%s</span>" (my/html-escape tg))) tags " ")
               "</span>"))
     (unless (string-empty-p desc)
       (format "<p class=\"post-desc\">%s</p>" (my/html-escape desc)))
     "</li>\n")))

(defun my/write-section-index (section title)
  (let ((pages (my/pages-in section)))
    (with-temp-file (expand-file-name (concat section "/index.org") my/src-dir)
      (insert (format "#+TITLE: %s\n#+OPTIONS: toc:nil num:nil\n\n" title))
      (insert "#+begin_export html\n")
      (if pages
          (progn
            (insert "<ul class=\"post-list\">\n")
            (dolist (p pages)
              (insert (my/list-item p (concat (file-name-sans-extension (plist-get p :file)) ".html"))))
            (insert "</ul>\n"))
        (insert "<p>Nothing here yet.</p>\n"))
      (insert "#+end_export\n"))))

(defun my/append-latest-to-home ()
  (let* ((all (cl-loop for s in my/sections append (my/pages-in (car s))))
         (sorted (sort all (lambda (a b) (string> (plist-get a :date) (plist-get b :date)))))
         (latest (cl-subseq sorted 0 (min 5 (length sorted)))))
    (with-temp-buffer
      (insert "\n* Latest updates\n#+begin_export html\n<ul class=\"post-list\">\n")
      (dolist (p latest)
        (insert (my/list-item p (format "%s/%s.html" (plist-get p :section)
                                        (file-name-sans-extension (plist-get p :file))))))
      (insert "</ul>\n#+end_export\n")
      (append-to-file (point-min) (point-max) (expand-file-name "index.org" my/src-dir)))))

;;; --- navigation, head, footer --------------------------------------------
(defun my/root-prefix (info)
  "Relative path from the page being exported back to the site root."
  (let* ((rel (file-relative-name (plist-get info :input-file) my/src-dir))
         (depth (cl-count ?/ rel)))
    (apply #'concat (make-list depth "../"))))

(defun my/current-section (info)
  (let ((rel (file-relative-name (plist-get info :input-file) my/src-dir)))
    (cond ((string-match "\\`\\([^/]+\\)/" rel) (match-string 1 rel))
          ((string= rel "search.org") "search")
          (t "home"))))

(defun my/site-preamble (info)
  (let* ((root (my/root-prefix info))
         (cur (my/current-section info))
         (item (lambda (id label href)
                 (format "<li><a href=\"%s\"%s>%s</a></li>"
                         href
                         (if (string= id cur) " aria-current=\"page\" class=\"current\"" "")
                         label))))
    (concat
     "<nav class=\"nav\" aria-label=\"Main\">"
     (format "<a class=\"site-title\" href=\"%sindex.html\"%s>%s</a>"
             root (if (string= cur "home") " aria-current=\"page\"" "") my/site-title)
     "<ul class=\"nav-links\">"
     (mapconcat (lambda (s) (funcall item (car s) (cdr s) (format "%s%s/index.html" root (car s))))
                my/sections "")
     (mapconcat (lambda (s) (funcall item (car s) (cdr s) (format "%s%s.html" root (car s))))
                my/nav-extra "")
     "</ul>"
     "<button type=\"button\" id=\"theme-toggle\" class=\"theme-toggle\" "
     "aria-label=\"Switch colour theme\" title=\"Switch colour theme\">Theme</button>"
     "</nav>")))

(defun my/site-postamble (info)
  (let ((date (org-export-get-date info "%Y-%m-%d"))
        (tags (plist-get info :filetags)))
    (concat
     (when (and date (not (string-empty-p date)))
       (format "<p class=\"page-meta\">Posted <time>%s</time>%s</p>"
               date
               (if tags (concat " &middot; " (mapconcat #'org-html-encode-plain-text tags ", ")) "")))
     (format "<p class=\"built\">Built %s &middot; <a href=\"#\">Back to top</a></p>"
             (format-time-string "%Y-%m-%d")))))

;; Tiny script in <head>: set data-theme before first paint (no flash).
;; {{ROOT}} is replaced per page by the final-output filter below.
(defconst my/head
  (concat
   "<script>(function(){var t;try{t=localStorage.getItem('theme')}catch(e){}"
   "if(t!=='light'&&t!=='dark'&&t!=='sepia'){t=(window.matchMedia&&matchMedia('(prefers-color-scheme: dark)').matches)?'dark':'light'}"
   "document.documentElement.setAttribute('data-theme',t)})();</script>\n"
   "<link rel=\"icon\" href=\"{{ROOT}}static/favicon.svg\" type=\"image/svg+xml\">\n"
   "<link rel=\"stylesheet\" href=\"{{ROOT}}static/css/themes.css\">\n"
   "<link rel=\"stylesheet\" href=\"{{ROOT}}static/css/base.css\">\n"
   "<link rel=\"stylesheet\" href=\"{{ROOT}}static/css/org-code.css\">\n"
   "<script src=\"{{ROOT}}static/js/theme.js\" defer></script>"))

(defun my/final-output-filter (output _backend info)
  (let ((root (my/root-prefix info)))
    (let ((out (replace-regexp-in-string "{{ROOT}}" root output t t)))
      ;; Make the theme attribute exist even before the inline script runs.
      (replace-regexp-in-string "<html lang=" "<html data-theme=\"light\" lang=" out t t))))

(add-to-list 'org-export-filter-final-output-functions #'my/final-output-filter)

;;; --- publish project definitions -----------------------------------------
(defun my/project-alist ()
  `(("pages"
     :base-directory ,my/src-dir
     :base-extension "org"
     :recursive t
     :publishing-directory ,my/out-dir
     :publishing-function org-html-publish-to-html
     :html-doctype "html5"
     :html-html5-fancy t
     :section-numbers nil
     :with-author nil
     :with-creator nil
     :with-toc t
     :html-validation-link nil
     :html-head-include-default-style nil
     :html-head-include-scripts nil
     :html-head ,my/head
     :html-preamble my/site-preamble
     :html-postamble my/site-postamble)
    ("assets"
     :base-directory ,my/src-dir
     :base-extension "png\\|jpg\\|jpeg\\|gif\\|svg\\|webp\\|pdf"
     :recursive t
     :publishing-directory ,my/out-dir
     :publishing-function org-publish-attachment)
    ("static"
     :base-directory ,(my/path "static")
     :base-extension "css\\|js\\|svg\\|ico\\|json\\|woff2"
     :recursive t
     :publishing-directory ,(my/path "public/static")
     :publishing-function org-publish-attachment)
    ("site" :components ("pages" "assets" "static"))))

(defun my/build-site ()
  "Entry point for `make build'."
  (my/stage-sources)
  (dolist (s my/sections)
    (make-directory (expand-file-name (car s) my/src-dir) t)
    (my/write-section-index (car s) (cdr s)))
  (my/append-latest-to-home)
  (setq org-publish-project-alist (my/project-alist))
  (org-publish-all t))

;;; publish.el ends here
