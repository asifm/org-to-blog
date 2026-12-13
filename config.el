;;; config.el --- User configuration for org-to-blog -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; Customize your blog settings here. This file is automatically loaded by
;; `publish.el' if present. Environment variables (ORG_BLOG_*) override these
;; values when set (e.g. via `make' or GitHub Actions).

;;; Code:

;; Site metadata
(setq org-blog-site-title    "Notes & Essays"
      org-blog-site-subtitle "Selected notes published from Emacs & Org mode."
      org-blog-site-url      "https://example.github.io"
      org-blog-author        "Author")

;; Directories
(setq org-blog-notes-dir  (expand-file-name "~/Documents/org/blog")
      org-blog-output-dir (expand-file-name "public" org-blog-root-dir))

;; Filtering & file discovery
(setq org-blog-publish-tag   "publish"
      org-blog-draft-tag     "draft"
      org-blog-internal-tags '("publish" "draft")
      org-blog-file-regexp   "\\.\\(?:txt\\|org\\)\\'")

;; Org export behavior
(setq org-blog-eval-babel           nil
      org-blog-enable-mathjax       t
      org-blog-sidenotes            t
      org-blog-collapsible-headings t)

;;; config.el ends here
