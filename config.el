;;; config.el --- User configuration for org-to-blog -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; Customize your blog settings here. This file is automatically loaded by
;; `publish.el' if present. Environment variables (used by `make' and GitHub
;; Actions) take precedence when set.

;;; Code:

;; Site metadata
(setq org-blog-site-title    (or (getenv "ORG_BLOG_SITE_TITLE") "Notes & Essays")
      org-blog-site-subtitle (or (getenv "ORG_BLOG_SITE_SUBTITLE")
                                 "Selected notes published from Emacs & Org mode.")
      org-blog-site-url      (string-trim-right
                              (or (getenv "ORG_BLOG_SITE_URL") "https://example.github.io")
                              "/")
      org-blog-author        (or (getenv "ORG_BLOG_AUTHOR") "Author"))

;; Directories
(setq org-blog-notes-dir  (if-let* ((env-dir (getenv "ORG_BLOG_NOTES_DIR")))
                              (expand-file-name env-dir org-blog-root-dir)
                            (expand-file-name "~/Documents/org/blog"))
      org-blog-output-dir (expand-file-name
                           (or (getenv "ORG_BLOG_OUTPUT_DIR") "public")
                           org-blog-root-dir))

;; Filtering & file discovery
(setq org-blog-publish-tag   "publish"
      org-blog-draft-tag     "draft"
      org-blog-internal-tags '("publish" "draft")
      org-blog-file-regexp   "\\.\\(?:txt\\|org\\)\\'")

;; Org export behavior
(setq org-blog-eval-babel     nil
      org-blog-enable-mathjax t
      org-blog-sidenotes      t)

;;; config.el ends here
