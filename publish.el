;;; publish.el --- Pure Emacs Denote-first static blog generator -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; Builds a static blog from a directory of Denote .txt (or .org) Org-mode files.
;; Only notes tagged with `org-blog-publish-tag' (default: "publish") and
;; without `org-blog-draft-tag' (default: "draft") are exported.
;;
;; Run headlessly:
;;   emacs --batch -Q --script publish.el
;;
;; Configure via the variables below or environment variables:
;;   ORG_BLOG_NOTES_DIR     (default: "~/Documents/org/blog")
;;   ORG_BLOG_OUTPUT_DIR    (default: "./public")
;;   ORG_BLOG_SITE_TITLE    (default: "Notes & Essays")
;;   ORG_BLOG_SITE_SUBTITLE (default: "Selected notes published from Emacs & Org mode.")
;;   ORG_BLOG_SITE_URL      (default: "https://example.github.io")
;;   ORG_BLOG_AUTHOR        (default: "Author")

;;; Code:

(require 'cl-lib)
(require 'org)
(require 'ox-html)
(require 'subr-x)

(defvar org-blog-root-dir
  (file-name-directory (or load-file-name buffer-file-name default-directory))
  "Root directory of the blog generator repository.")

;; Optional syntax highlighting via htmlize (from vendor/ or installed packages)
(let ((vendor-dir (expand-file-name "vendor" org-blog-root-dir)))
  (when (file-directory-p vendor-dir)
    (add-to-list 'load-path vendor-dir)))
(when (require 'package nil t)
  (package-initialize))
(require 'htmlize nil t)

;;;; Configuration ------------------------------------------------------------

(defvar org-blog-notes-dir
  (expand-file-name "~/Documents/org/blog")
  "Directory containing your Denote / Org note files.")

(defvar org-blog-output-dir
  (expand-file-name "public" org-blog-root-dir)
  "Directory where the generated HTML site is written.")

(defvar org-blog-static-dir
  (expand-file-name "static" org-blog-root-dir)
  "Directory containing static assets (CSS, favicon, etc.) copied to output.")

(defvar org-blog-site-title "Notes & Essays"
  "Blog title shown in header, page titles, and RSS feed.")

(defvar org-blog-site-subtitle
  "Selected notes published from Emacs & Org mode."
  "Short subtitle shown on the home page.")

(defvar org-blog-site-url "https://example.github.io"
  "Canonical base URL of the blog (no trailing slash), used for RSS.")

(defvar org-blog-author "Author"
  "Author name used in metadata and RSS.")

(defvar org-blog-publish-tag "publish"
  "Org tag required for a note to be published.")

(defvar org-blog-draft-tag "draft"
  "Org tag that excludes a note from publishing even if `org-blog-publish-tag' is set.")

(defvar org-blog-internal-tags '("publish" "draft")
  "Tags hidden from public tag lists and tag pages.")

(defvar org-blog-file-regexp "\\.\\(?:txt\\|org\\)\\'"
  "Regexp matching note files to scan (defaults to .txt and .org).")

(defvar org-blog-eval-babel nil
  "When non-nil, evaluate Org Babel source blocks during export.")

(defvar org-blog-enable-mathjax t
  "When non-nil, include MathJax script on post pages.")

(defvar org-blog-sidenotes t
  "When non-nil, convert Org footnotes into Tufte-style margin sidenotes.")

(defvar org-blog-collapsible-headings t
  "When non-nil, make Org headings collapsible using <details>/<summary>.")

;; Load user overrides from config.el if present, then apply env overrides
(let ((config-file (expand-file-name "config.el" org-blog-root-dir)))
  (when (file-exists-p config-file)
    (load config-file nil t)))

(when-let* ((v (getenv "ORG_BLOG_NOTES_DIR")))
  (setq org-blog-notes-dir (expand-file-name v org-blog-root-dir)))
(when-let* ((v (getenv "ORG_BLOG_OUTPUT_DIR")))
  (setq org-blog-output-dir (expand-file-name v org-blog-root-dir)))
(when-let* ((v (getenv "ORG_BLOG_SITE_TITLE")))
  (setq org-blog-site-title v))
(when-let* ((v (getenv "ORG_BLOG_SITE_SUBTITLE")))
  (setq org-blog-site-subtitle v))
(when-let* ((v (getenv "ORG_BLOG_SITE_URL")))
  (setq org-blog-site-url (string-trim-right v "/")))
(when-let* ((v (getenv "ORG_BLOG_AUTHOR")))
  (setq org-blog-author v))

;;;; Internal State -----------------------------------------------------------

(defvar org-blog--id-to-post (make-hash-table :test 'equal)
  "Hash table mapping Denote identifiers to published post plists.")

(defvar org-blog--copied-assets (make-hash-table :test 'equal)
  "Hash table tracking copied local image assets.")

(defvar org-blog--current-slug nil
  "Slug of the post currently being exported.")

(defvar org-blog--current-post nil
  "Plist of the post currently being exported.")

(defvar org-blog--backlinks (make-hash-table :test 'equal)
  "Hash table mapping target Denote IDs to lists of linking post plists.")

;;;; Utilities ----------------------------------------------------------------

(defun org-blog--html-escape (str)
  "Escape HTML special characters in STR."
  (if (not str) ""
    (let ((s (format "%s" str)))
      (setq s (replace-regexp-in-string "&" "&amp;" s t t))
      (setq s (replace-regexp-in-string "<" "&lt;" s t t))
      (setq s (replace-regexp-in-string ">" "&gt;" s t t))
      (setq s (replace-regexp-in-string "\"" "&quot;" s t t))
      s)))

(defun org-blog--slugify (str)
  "Convert STR into a URL-safe lowercase slug."
  (let* ((s (downcase (or str "untitled")))
         (s (replace-regexp-in-string "[^a-z0-9]+" "-" s))
         (s (replace-regexp-in-string "\\`-+\\|-+\\'" "" s)))
    (if (string-empty-p s) "untitled" s)))

(defun org-blog--parse-denote-filename (filepath)
  "Extract Denote metadata from FILEPATH if it follows Denote naming.
Returns plist (:id :slug :tags) or nil values where not matched."
  (let ((base (file-name-base filepath)))
    (if (string-match
         "\\`\\([0-9]\\{8\\}T[0-9]\\{6\\}\\)\\(?:==[^-_]+\\)?--\\([^_]+\\)\\(?:__\\(.+\\)\\)?\\'"
         base)
        (list :id (match-string 1 base)
              :slug (match-string 2 base)
              :tags (when (match-string 3 base)
                      (split-string (match-string 3 base) "_" t)))
      (list :id nil :slug (org-blog--slugify base) :tags nil))))

(defun org-blog--parse-date (date-str denote-id)
  "Parse DATE-STR (or fallback to DENOTE-ID) into (TIME . YYYY-MM-DD)."
  (let* ((clean (when date-str
                  (replace-regexp-in-string "[<>\\[\\]]" "" (string-trim date-str))))
         (time
          (cond
           ((and clean (not (string-empty-p clean)))
            (condition-case nil
                (org-time-string-to-time clean)
              (error nil)))
           ((and denote-id (string-match "\\`\\([0-9]\\{4\\}\\)\\([0-9]\\{2\\}\\)\\([0-9]\\{2\\}\\)" denote-id))
            (encode-time 0 0 0
                         (string-to-number (match-string 3 denote-id))
                         (string-to-number (match-string 2 denote-id))
                         (string-to-number (match-string 1 denote-id))))
           (t (current-time)))))
    (unless time (setq time (current-time)))
    (cons time (format-time-string "%Y-%m-%d" time))))

(defun org-blog--rfc822-date (time)
  "Format TIME as RFC-822 string for RSS."
  (let ((system-time-locale "C"))
    (format-time-string "%a, %d %b %Y %H:%M:%S %z" time)))

;;;; Note Discovery -----------------------------------------------------------

(defun org-blog--read-post-metadata (filepath)
  "Read Org and Denote metadata from FILEPATH.
Returns a plist describing the note."
  (let* ((file-meta (org-blog--parse-denote-filename filepath))
         (denote-id (plist-get file-meta :id))
         (default-slug (plist-get file-meta :slug))
         (filename-tags (plist-get file-meta :tags)))
    (with-temp-buffer
      (insert-file-contents filepath)
      (let ((org-inhibit-startup t))
        (org-mode))
      (let* ((kw (org-collect-keywords
                  '("TITLE" "DATE" "FILETAGS" "CATEGORY" "IDENTIFIER" "DESCRIPTION" "SLUG")))
             (title (or (cadr (assoc "TITLE" kw)) default-slug))
             (date-raw (cadr (assoc "DATE" kw)))
             (filetags-raw (cadr (assoc "FILETAGS" kw)))
             (category-vals (delq nil (mapcar (lambda (v)
                                                (let ((s (string-trim v)))
                                                  (unless (string-empty-p s) s)))
                                              (cdr (assoc "CATEGORY" kw)))))
             (category (car category-vals))
             (id (or (cadr (assoc "IDENTIFIER" kw)) denote-id))
             (description (or (cadr (assoc "DESCRIPTION" kw)) ""))
             (custom-slug (cadr (assoc "SLUG" kw)))
             (slug (org-blog--slugify (or custom-slug default-slug)))
             (kw-tags (when filetags-raw
                        (split-string filetags-raw ":" t "[ \t]+")))
             (all-tags (delete-dups (append kw-tags filename-tags)))
             (parsed-date (org-blog--parse-date date-raw id))
             (words (count-words (point-min) (point-max)))
             (reading-time (max 1 (ceiling (/ (float words) 200.0)))))
        (when (> (length category-vals) 1)
          (message "Warning: %s has multiple #+category: values; using %S."
                   (file-name-nondirectory filepath) category))
        (list :file filepath
              :id id
              :slug slug
              :url (format "posts/%s.html" slug)
              :title title
              :description description
              :category category
              :date-time (car parsed-date)
              :date-str (cdr parsed-date)
              :reading-time reading-time
              :all-tags all-tags
              :public-tags (cl-remove-if
                            (lambda (tag) (member tag org-blog-internal-tags))
                            all-tags))))))

(defun org-blog--discover-posts ()
  "Find all publishable note files in `org-blog-notes-dir', sorted newest first."
  (unless (file-directory-p org-blog-notes-dir)
    (error "Notes directory does not exist: %s" org-blog-notes-dir))
  (let* ((files (directory-files-recursively org-blog-notes-dir org-blog-file-regexp))
         (posts nil))
    (clrhash org-blog--id-to-post)
    (dolist (file files)
      (unless (string-match-p "/\\.\\|/#" file)
        (let* ((meta (org-blog--read-post-metadata file))
               (tags (plist-get meta :all-tags)))
          (when (and (member org-blog-publish-tag tags)
                     (not (member org-blog-draft-tag tags)))
            (push meta posts)
            (when-let* ((id (plist-get meta :id)))
              (puthash id meta org-blog--id-to-post))))))
    (sort posts (lambda (a b)
                  (time-less-p (plist-get b :date-time)
                               (plist-get a :date-time))))))

;;;; Org Link & Asset Handling ------------------------------------------------

(defun org-blog--export-denote-link (path desc backend _info)
  "Export a `denote:' link for PATH with description DESC for BACKEND.
Resolves to a relative link if the target note is published, or plain text if not."
  (if (not (org-export-derived-backend-p backend 'html))
      (or desc path)
    ;; Denote links can be `denote:20261213T143130' or `denote:20261213T143130#heading'
    (let* ((parts (split-string path "#"))
           (id (car parts))
           (anchor (cadr parts))
           (target (gethash id org-blog--id-to-post))
           (label (or desc (and target (plist-get target :title)) id)))
      (if target
          (progn
            (when (and org-blog--current-post
                       (not (equal (plist-get org-blog--current-post :slug)
                                   (plist-get target :slug))))
              (let ((existing (gethash id org-blog--backlinks)))
                (unless (cl-some (lambda (p)
                                   (equal (plist-get p :slug)
                                          (plist-get org-blog--current-post :slug)))
                                 existing)
                  (puthash id (append existing (list org-blog--current-post))
                           org-blog--backlinks))))
            (format "<a href=\"%s.html%s\">%s</a>"
                    (plist-get target :slug)
                    (if anchor (concat "#" anchor) "")
                    (org-blog--html-escape label)))
        (message "Notice: denote:%s is not published; rendering as plain text." id)
        (format "<span class=\"unpublished-link\" title=\"Unpublished note\">%s</span>"
                (org-blog--html-escape label))))))

(org-link-set-parameters "denote" :export #'org-blog--export-denote-link)

(defun org-blog--copy-local-asset (src-path)
  "Copy local file SRC-PATH into output/assets/<slug>/ and return relative URL."
  (let* ((abs-src (expand-file-name src-path))
         (slug-dir (or org-blog--current-slug "shared"))
         (assets-dir (expand-file-name (format "assets/%s" slug-dir) org-blog-output-dir))
         (filename (file-name-nondirectory abs-src))
         (dest (expand-file-name filename assets-dir)))
    (when (file-regular-p abs-src)
      (make-directory assets-dir t)
      (unless (gethash dest org-blog--copied-assets)
        (copy-file abs-src dest t)
        (puthash dest t org-blog--copied-assets))
      (format "../assets/%s/%s" slug-dir filename))))

(defun org-blog--convert-footnotes-to-sidenotes (html)
  "Convert `ox-html' footnotes in HTML into Tufte-style margin sidenotes."
  (if (not (and org-blog-sidenotes
                (string-match-p "<div id=\"footnotes\">" html)))
      html
    (let ((defs (make-hash-table :test 'equal))
          (fn-block-start (string-match "<div id=\"footnotes\">" html)))
      ;; 1. Extract each footnote definition from #footnotes
      (with-temp-buffer
        (insert (substring html fn-block-start))
        (goto-char (point-min))
        (while (re-search-forward
                "<div class=\"footdef\"><sup><a id=\"\\([^\"]+\\)\"[^>]*>[^<]+</a></sup>[ \t\n]*<div class=\"footpara\" role=\"doc-footnote\">\\(\\(?:.\\|\n\\)*?\\)</div></div>"
                nil t)
          (let* ((fn-id (match-string 1))
                 (raw-body (string-trim (match-string 2)))
                 ;; Unwrap <p class="footpara"> so content is valid inline HTML inside <span>
                 (clean-body (replace-regexp-in-string
                              "</p>[ \t\n]*<p class=\"footpara\">" "<br/><br/>"
                              raw-body t t)))
            (setq clean-body (replace-regexp-in-string "\\`<p class=\"footpara\">[ \t\n]*" "" clean-body))
            (setq clean-body (replace-regexp-in-string "[ \t\n]*</p>\\'" "" clean-body))
            (puthash fn-id (string-trim clean-body) defs))))
      ;; 2. Strip the bottom #footnotes section and replace body footrefs with sidenotes
      (let ((body (substring html 0 fn-block-start)))
        (replace-regexp-in-string
         "<sup><a id=\"\\([^\"]+\\)\" class=\"footref\" href=\"#\\([^\"]+\\)\"[^>]*>\\([^<]+\\)</a></sup>"
         (lambda (match)
           (let* ((ref-id (replace-regexp-in-string "[^a-zA-Z0-9_-]" "-" (match-string 1 match)))
                  (fn-id (match-string 2 match))
                  (num (match-string 3 match))
                  (note-html (gethash fn-id defs)))
             (if (not note-html)
                 match
               (format (concat
                        "<label for=\"sn-%s\" class=\"margin-toggle sidenote-number\">%s</label>"
                        "<input type=\"checkbox\" id=\"sn-%s\" class=\"margin-toggle\"/>"
                        "<span class=\"sidenote\"><span class=\"sidenote-num\">%s.</span> %s</span>")
                       ref-id num ref-id num note-html))))
         body t t)))))

(defun org-blog--make-headings-collapsible (html)
  "Convert `ox-html' outline containers in HTML into <details open> sections."
  (if (not org-blog-collapsible-headings)
      html
    (with-temp-buffer
      (insert html)
      (goto-char (point-min))
      (while (re-search-forward
              "<div id=\"\\(outline-container-[^\"]+\\)\" class=\"\\(outline-[0-9]+\\)\">[ \t\n]*\\(<h[2-6][^>]*>.*?</h[2-6]>\\)"
              nil t)
        (let ((id (match-string 1))
              (cls (match-string 2))
              (heading (match-string 3))
              (body-start nil))
          (replace-match
           (format "<details id=\"%s\" class=\"%s\" open>\n<summary>%s</summary>"
                   id cls heading)
           t t)
          (setq body-start (point))
          ;; Find the matching closing </div> for this outline-container
          (let ((depth 1)
                (found nil))
            (while (and (> depth 0)
                        (re-search-forward "<\\(/?\\)div\\b[^>]*>" nil t))
              (if (string-empty-p (match-string 1))
                  (setq depth (1+ depth))
                (setq depth (1- depth))
                (when (= depth 0)
                  (setq found t)
                  (replace-match "</details>" t t))))
            ;; Continue scanning inside the body for nested subheadings
            (when found
              (goto-char body-start)))))
      (buffer-string))))

(defun org-blog--filter-collapsible-headings (text backend _info)
  "Filter exported HTML TEXT for BACKEND to make headings collapsible."
  (if (org-export-derived-backend-p backend 'html)
      (org-blog--make-headings-collapsible text)
    text))

(defun org-blog--filter-sidenotes (text backend _info)
  "Filter exported HTML TEXT for BACKEND to convert footnotes into sidenotes."
  (if (org-export-derived-backend-p backend 'html)
      (org-blog--convert-footnotes-to-sidenotes text)
    text))

(defun org-blog--rewrite-attr-urls (html tag attr)
  "Rewrite local file URLs in HTML for <TAG ATTR=\"...\"> and copy assets."
  (let ((re (format "<%s\\b\\([^>]*?\\)\\b%s=\"\\([^\"]+\\)\"" tag attr)))
    (replace-regexp-in-string
     re
     (lambda (match)
       (let ((mid (match-string 1 match))
             (url (match-string 2 match)))
         (if (or (string-match-p "\\`\\(?:https?://\\|mailto:\\|tel:\\|data:\\|javascript:\\|#\\|\\.\\./assets/\\)" url)
                 (string-match-p "\\.html\\(?:#.*\\)?\\'" url))
             match
           (let ((clean (string-remove-prefix "file://" url)))
             (if-let* ((new-url (org-blog--copy-local-asset clean)))
                 (format "<%s%s%s=\"%s\"" tag mid attr new-url)
               match)))))
     html t t)))

(defun org-blog--filter-local-assets (text backend _info)
  "Rewrite local asset paths in exported HTML TEXT for BACKEND and copy them."
  (if (not (org-export-derived-backend-p backend 'html))
      text
    (org-blog--rewrite-attr-urls
     (org-blog--rewrite-attr-urls text "img" "src")
     "a" "href")))

;;;; HTML Templates -----------------------------------------------------------

(defun org-blog--render-shell (title body &optional depth extra-head)
  "Wrap BODY in the site HTML5 shell with page TITLE.
DEPTH is 0 for root pages, 1 for pages in subdirectories like posts/ or tags/.
EXTRA-HEAD is optional raw HTML appended to the <head> element."
  (let ((prefix (if (and depth (> depth 0))
                    (apply #'concat (make-list depth "../"))
                  "")))
    (concat
     "<!DOCTYPE html>\n"
     "<html lang=\"en\">\n"
     "<head>\n"
     "  <meta charset=\"utf-8\">\n"
     "  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
     (format "  <title>%s</title>\n" (org-blog--html-escape title))
     (format "  <link rel=\"stylesheet\" href=\"%sstyle.css\">\n" prefix)
     "  <link rel=\"expect\" href=\"#main-content\" blocking=\"render\">\n"
     (format "  <link rel=\"alternate\" type=\"application/rss+xml\" title=\"%s\" href=\"%srss.xml\">\n"
             (org-blog--html-escape org-blog-site-title) prefix)
     (or extra-head "")
     "</head>\n"
     "<body>\n"
     "  <header class=\"site-header\">\n"
     "    <div class=\"container\">\n"
     (format "      <a class=\"site-title\" href=\"%sindex.html\">%s</a>\n"
             prefix (org-blog--html-escape org-blog-site-title))
     "      <nav class=\"site-nav\">\n"
     (format "        <a href=\"%sindex.html\">Posts</a>\n" prefix)
     (format "        <a href=\"%scategories/index.html\">Categories</a>\n" prefix)
     (format "        <a href=\"%stags/index.html\">Tags</a>\n" prefix)
     (format "        <a href=\"%srss.xml\">RSS</a>\n" prefix)
     "      </nav>\n"
     "    </div>\n"
     "  </header>\n"
     "  <main id=\"main-content\" class=\"container\">\n"
     body
     "  </main>\n"
     "  <footer class=\"site-footer\">\n"
     "    <div class=\"container\">\n"
     (format "      <p>Written by %s in Emacs Org mode.</p>\n"
             (org-blog--html-escape org-blog-author))
     "    </div>\n"
     "  </footer>\n"
     "</body>\n"
     "</html>\n")))

(defun org-blog--render-category-link (category prefix)
  "Render an HTML link for CATEGORY using relative PREFIX."
  (if (not category) ""
    (format "<a class=\"category\" href=\"%scategories/%s.html\">%s</a>"
            prefix
            (org-blog--slugify category)
            (org-blog--html-escape category))))

(defun org-blog--render-tag-pills (tags prefix)
  "Render HTML tag links for TAGS using relative PREFIX."
  (if (null tags) ""
    (concat
     "<span class=\"tag-list\">"
     (mapconcat
      (lambda (tag)
        (format "<a class=\"tag\" href=\"%stags/%s.html\">#%s</a>"
                prefix
                (org-blog--slugify tag)
                (org-blog--html-escape tag)))
      tags " ")
     "</span>")))

;;;; Export & Page Generators -------------------------------------------------

(defun org-blog--render-post-body (post)
  "Export POST body to HTML and store it on POST as :body-html."
  (let* ((file (plist-get post :file))
         (slug (plist-get post :slug))
         (org-export-use-babel org-blog-eval-babel)
         (org-confirm-babel-evaluate nil)
         (org-html-doctype "html5")
         (org-html-html5-fancy t)
         (org-html-validation-link nil)
         (org-html-head-include-default-style nil)
         (org-html-head-include-scripts nil)
         (org-html-with-latex 'mathjax)
         (org-html-htmlize-output-type (if (featurep 'htmlize) 'css 'inline-css))
         (org-blog--current-slug slug)
         (org-blog--current-post post)
         (org-export-filter-final-output-functions
          (list #'org-blog--filter-local-assets
                #'org-blog--filter-sidenotes
                #'org-blog--filter-collapsible-headings))
         (body-html
          (with-temp-buffer
            (insert-file-contents file)
            (setq default-directory (file-name-directory file))
            (org-mode)
            (org-export-as 'html nil nil t))))
    (plist-put post :body-html body-html)
    post))

(defun org-blog--render-backlinks (post)
  "Render HTML backlinks section for POST, or empty string if none."
  (let* ((id (plist-get post :id))
         (links (when id (gethash id org-blog--backlinks))))
    (if (null links) ""
      (concat
       "<section class=\"backlinks\">\n"
       "  <h2>Linked from</h2>\n"
       "  <ul>\n"
       (mapconcat
        (lambda (src)
          (format "    <li><a href=\"%s.html\">%s</a> <time datetime=\"%s\">%s</time></li>\n"
                  (plist-get src :slug)
                  (org-blog--html-escape (plist-get src :title))
                  (plist-get src :date-str)
                  (plist-get src :date-str)))
        links "")
       "  </ul>\n"
       "</section>\n"))))

(defun org-blog--render-post-nav (newer older)
  "Render prev/next navigation given NEWER and OLDER post plists."
  (if (and (null newer) (null older)) ""
    (concat
     "<nav class=\"post-nav\">\n"
     (if newer
         (format "  <a class=\"post-nav-newer\" href=\"%s.html\">← %s</a>\n"
                 (plist-get newer :slug)
                 (org-blog--html-escape (plist-get newer :title)))
       "  <span></span>\n")
     (if older
         (format "  <a class=\"post-nav-older\" href=\"%s.html\">%s →</a>\n"
                 (plist-get older :slug)
                 (org-blog--html-escape (plist-get older :title)))
       "  <span></span>\n")
     "</nav>\n")))

(defun org-blog--write-post (post &optional newer older)
  "Write POST HTML page to `org-blog-output-dir'/posts/ with NEWER/OLDER links."
  (let* ((file (plist-get post :file))
         (slug (plist-get post :slug))
         (title (plist-get post :title))
         (date-str (plist-get post :date-str))
         (reading-time (plist-get post :reading-time))
         (tags (plist-get post :public-tags))
         (category (plist-get post :category))
         (desc (plist-get post :description))
         (body-html (plist-get post :body-html))
         (out-file (expand-file-name (format "posts/%s.html" slug) org-blog-output-dir)))
    (make-directory (file-name-directory out-file) t)
    (let* ((post-html
            (concat
             "<article class=\"post\">\n"
             "  <header class=\"post-header\">\n"
             (format "    <h1>%s</h1>\n" (org-blog--html-escape title))
             "    <div class=\"post-meta\">\n"
             (format "      <time datetime=\"%s\">%s</time>\n" date-str date-str)
             (format "      <span class=\"reading-time\">· %d min read</span>\n" reading-time)
             (if category (concat "      " (org-blog--render-category-link category "../") "\n") "")
             (if tags (concat "      " (org-blog--render-tag-pills tags "../") "\n") "")
             "    </div>\n"
             "  </header>\n"
             "  <div class=\"post-content\">\n"
             body-html
             "  </div>\n"
             (org-blog--render-backlinks post)
             (org-blog--render-post-nav newer older)
             "</article>\n"))
           (meta-desc (if (string-empty-p desc) ""
                        (format "  <meta name=\"description\" content=\"%s\">\n"
                                (org-blog--html-escape desc))))
           (mathjax (if (and org-blog-enable-mathjax
                             (string-match-p "\\\\(\\|\\\\\\[\\|\\$\\$" body-html))
                        "  <script defer src=\"https://cdn.jsdelivr.net/npm/mathjax@3/es5/tex-mml-chtml.js\"></script>\n"
                      ""))
           (full-html (org-blog--render-shell
                       (format "%s — %s" title org-blog-site-title)
                       post-html 1 (concat meta-desc mathjax))))
      (with-temp-file out-file
        (insert full-html)))
    (message "Exported: %s -> posts/%s.html" (file-name-nondirectory file) slug)))

(defun org-blog--render-post-list (posts prefix)
  "Render an HTML list of POSTS using relative PREFIX."
  (concat
   "<ul class=\"post-list\">\n"
   (mapconcat
    (lambda (post)
      (let ((title (plist-get post :title))
            (url (plist-get post :url))
            (date-str (plist-get post :date-str))
            (desc (plist-get post :description))
            (category (plist-get post :category))
            (tags (plist-get post :public-tags)))
        (concat
         "  <li class=\"post-item\">\n"
         "    <div class=\"post-item-header\">\n"
         (format "      <time datetime=\"%s\">%s</time>\n" date-str date-str)
         (format "      <a class=\"post-item-title\" href=\"%s%s\">%s</a>\n"
                 prefix url (org-blog--html-escape title))
         "    </div>\n"
         (if (string-empty-p desc) ""
           (format "    <p class=\"post-item-desc\">%s</p>\n"
                   (org-blog--html-escape desc)))
         (if (or category tags)
             (format "    <div class=\"post-item-tags\">%s%s</div>\n"
                     (if category
                         (concat (org-blog--render-category-link category prefix)
                                 (if tags " " ""))
                       "")
                     (if tags (org-blog--render-tag-pills tags prefix) ""))
           "")
         "  </li>\n")))
    posts "")
   "</ul>\n"))

(defun org-blog--write-index (posts)
  "Write index.html listing POSTS."
  (let* ((body (concat
                "<section class=\"intro\">\n"
                (format "  <p>%s</p>\n" (org-blog--html-escape org-blog-site-subtitle))
                "</section>\n"
                "<section>\n"
                "  <h2>Posts</h2>\n"
                (if posts
                    (org-blog--render-post-list posts "")
                  "  <p>No published posts yet.</p>\n")
                "</section>\n"))
         (out-file (expand-file-name "index.html" org-blog-output-dir)))
    (with-temp-file out-file
      (insert (org-blog--render-shell org-blog-site-title body 0)))))

(defun org-blog--write-categories (posts)
  "Write categories/index.html and categories/<category>.html for POSTS."
  (let ((cat-map (make-hash-table :test 'equal))
        (cats-dir (expand-file-name "categories" org-blog-output-dir)))
    (make-directory cats-dir t)
    (dolist (post posts)
      (when-let* ((cat (plist-get post :category)))
        (puthash cat (append (gethash cat cat-map) (list post)) cat-map)))
    (let* ((all-cats (sort (hash-table-keys cat-map) #'string<))
           (index-body
            (concat
             "<h1>Categories</h1>\n"
             (if (null all-cats)
                 "<p>No categories yet.</p>\n"
               (concat
                "<ul class=\"category-index\">\n"
                (mapconcat
                 (lambda (cat)
                   (let ((count (length (gethash cat cat-map))))
                     (format "  <li><a class=\"category\" href=\"%s.html\">%s</a> <span class=\"category-count\">(%d)</span></li>\n"
                             (org-blog--slugify cat)
                             (org-blog--html-escape cat)
                             count)))
                 all-cats "")
                "</ul>\n")))))
      (with-temp-file (expand-file-name "index.html" cats-dir)
        (insert (org-blog--render-shell
                 (format "Categories — %s" org-blog-site-title)
                 index-body 1)))
      (dolist (cat all-cats)
        (let* ((cat-posts (gethash cat cat-map))
               (cat-body (concat
                          (format "<h1>%s</h1>\n" (org-blog--html-escape cat))
                          (org-blog--render-post-list cat-posts "../"))))
          (with-temp-file (expand-file-name (format "%s.html" (org-blog--slugify cat)) cats-dir)
            (insert (org-blog--render-shell
                     (format "%s — %s" cat org-blog-site-title)
                     cat-body 1))))))))

(defun org-blog--write-tags (posts)
  "Write tags/index.html and tags/<tag>.html for all public tags in POSTS."
  (let ((tag-map (make-hash-table :test 'equal))
        (tags-dir (expand-file-name "tags" org-blog-output-dir)))
    (make-directory tags-dir t)
    (dolist (post posts)
      (dolist (tag (plist-get post :public-tags))
        (puthash tag (append (gethash tag tag-map) (list post)) tag-map)))
    (let* ((all-tags (sort (hash-table-keys tag-map) #'string<))
           (index-body
            (concat
             "<h1>Tags</h1>\n"
             (if (null all-tags)
                 "<p>No tags yet.</p>\n"
               (concat
                "<ul class=\"tag-index\">\n"
                (mapconcat
                 (lambda (tag)
                   (let ((count (length (gethash tag tag-map))))
                     (format "  <li><a class=\"tag\" href=\"%s.html\">#%s</a> <span class=\"tag-count\">(%d)</span></li>\n"
                             (org-blog--slugify tag)
                             (org-blog--html-escape tag)
                             count)))
                 all-tags "")
                "</ul>\n")))))
      (with-temp-file (expand-file-name "index.html" tags-dir)
        (insert (org-blog--render-shell
                 (format "Tags — %s" org-blog-site-title)
                 index-body 1)))
      (dolist (tag all-tags)
        (let* ((tag-posts (gethash tag tag-map))
               (tag-body (concat
                          (format "<h1>#%s</h1>\n" (org-blog--html-escape tag))
                          (org-blog--render-post-list tag-posts "../"))))
          (with-temp-file (expand-file-name (format "%s.html" (org-blog--slugify tag)) tags-dir)
            (insert (org-blog--render-shell
                     (format "#%s — %s" tag org-blog-site-title)
                     tag-body 1))))))))

(defun org-blog--absolutize-rss-urls (html)
  "Convert relative post/asset URLs in HTML to absolute URLs for RSS readers."
  (let ((out (replace-regexp-in-string
              "\\(src\\|href\\)=\"\\.\\./assets/"
              (format "\\1=\"%s/assets/" org-blog-site-url)
              html t nil)))
    (replace-regexp-in-string
     "href=\"\\([a-z0-9-]+\\.html\\(?:#[^\"]*\\)?\\)\""
     (format "href=\"%s/posts/\\1\"" org-blog-site-url)
     out t nil)))

(defun org-blog--write-rss (posts)
  "Write full-text rss.xml for POSTS."
  (let ((out-file (expand-file-name "rss.xml" org-blog-output-dir)))
    (with-temp-file out-file
      (insert
       "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
       "<rss version=\"2.0\" xmlns:atom=\"http://www.w3.org/2005/Atom\" xmlns:content=\"http://purl.org/rss/1.0/modules/content/\">\n"
       "  <channel>\n"
       (format "    <title>%s</title>\n" (org-blog--html-escape org-blog-site-title))
       (format "    <link>%s/</link>\n" org-blog-site-url)
       (format "    <description>%s</description>\n" (org-blog--html-escape org-blog-site-subtitle))
       (format "    <atom:link href=\"%s/rss.xml\" rel=\"self\" type=\"application/rss+xml\"/>\n" org-blog-site-url)
       (mapconcat
        (lambda (post)
          (let* ((title (plist-get post :title))
                 (url (format "%s/%s" org-blog-site-url (plist-get post :url)))
                 (desc (plist-get post :description))
                 (pub-date (org-blog--rfc822-date (plist-get post :date-time)))
                 (body (org-blog--absolutize-rss-urls (or (plist-get post :body-html) "")))
                 (cdata-safe (replace-regexp-in-string "]]>" "]]]]><![CDATA[>" body t t)))
            (concat
             "    <item>\n"
             (format "      <title>%s</title>\n" (org-blog--html-escape title))
             (format "      <link>%s</link>\n" url)
             (format "      <guid>%s</guid>\n" url)
             (format "      <pubDate>%s</pubDate>\n" pub-date)
             (if (string-empty-p desc) ""
               (format "      <description>%s</description>\n" (org-blog--html-escape desc)))
             (format "      <content:encoded><![CDATA[%s]]></content:encoded>\n" cdata-safe)
             "    </item>\n")))
        (seq-take posts 20) "")
       "  </channel>\n"
       "</rss>\n"))))

(defun org-blog--write-sitemap (posts)
  "Write sitemap.xml for POSTS and index pages."
  (let ((out-file (expand-file-name "sitemap.xml" org-blog-output-dir)))
    (with-temp-file out-file
      (insert
       "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
       "<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n"
       (format "  <url><loc>%s/</loc></url>\n" org-blog-site-url)
       (format "  <url><loc>%s/categories/</loc></url>\n" org-blog-site-url)
       (format "  <url><loc>%s/tags/</loc></url>\n" org-blog-site-url)
       (mapconcat
        (lambda (post)
          (format "  <url><loc>%s/%s</loc><lastmod>%s</lastmod></url>\n"
                  org-blog-site-url
                  (plist-get post :url)
                  (plist-get post :date-str)))
        posts "")
       "</urlset>\n"))))

(defun org-blog--copy-static ()
  "Copy files from `org-blog-static-dir' to `org-blog-output-dir'."
  (when (file-directory-p org-blog-static-dir)
    (dolist (file (directory-files org-blog-static-dir t "\\`[^.]"))
      (when (file-regular-p file)
        (copy-file file
                   (expand-file-name (file-name-nondirectory file) org-blog-output-dir)
                   t)))))

;;;; Main Entry Point ---------------------------------------------------------

(defun org-blog-build ()
  "Build the entire static blog."
  (interactive)
  (clrhash org-blog--copied-assets)
  (clrhash org-blog--backlinks)
  (when (file-directory-p org-blog-output-dir)
    (delete-directory org-blog-output-dir t))
  (make-directory org-blog-output-dir t)
  (let ((posts (org-blog--discover-posts)))
    (message "Found %d published post(s) in %s" (length posts) org-blog-notes-dir)
    ;; Pass 1: export bodies and collect backlinks
    (dolist (post posts)
      (org-blog--render-post-body post))
    ;; Pass 2: write post pages with backlinks and prev/next navigation
    (dotimes (i (length posts))
      (let ((post (nth i posts))
            (newer (when (> i 0) (nth (1- i) posts)))
            (older (when (< (1+ i) (length posts)) (nth (1+ i) posts))))
        (org-blog--write-post post newer older)))
    (org-blog--write-index posts)
    (org-blog--write-categories posts)
    (org-blog--write-tags posts)
    (org-blog--write-rss posts)
    (org-blog--write-sitemap posts)
    (org-blog--copy-static)
    (message "Build complete: %s" org-blog-output-dir)))

(when noninteractive
  (org-blog-build))

(provide 'publish)
;;; publish.el ends here
