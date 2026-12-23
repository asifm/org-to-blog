# org-to-blog

A pure-Emacs, Denote-first static blog generator. Write Org-mode notes in `.txt` (or `.org`) files, tag a subset with `publish`, and build/deploy HTML, category & tag pages, backlinks, an RSS feed, and a sitemap via `emacs --batch` and GitHub Pages—while keeping your raw note files in a **private repository**.

> **Note:** This repo is built primarily for personal use, so features, functions, and workflows may change without notice. Feel free to take, fork, and adapt it however you like—it should work out of the box as it stands (MIT licensed).

## Features

- **Denote-friendly (optional), `.txt` or `.org`:** Works with plain Org files using any filename, and also reads Denote filenames (`YYYYMMDDTHHMMSS--slug__tags.txt`). Recognizes standard Org keywords (`#+title:`, `#+date:`, `#+filetags:`, `#+category:`, `#+identifier:`, `#+description:`, `#+slug:`).
- **Single category + multiple tags:** Each post can belong to one `#+category:` (with dedicated `categories/index.html` and `categories/<slug>.html` pages) and multiple tags.
- **Subset selection:** Any note matching `org-blog-file-regexp` (`.txt` or `.org`) with the `publish` tag (in `#+filetags:` or Denote's `__tags` suffix) is exported, unless it also has the `draft` tag.
- **Safe `denote:` links & automatic backlinks:**
  - `[[denote:ID][label]]` to another published post resolves to its post URL and adds a **"Linked from"** backlink on the target post.
  - `[[denote:ID][label]]` to an unpublished/private note degrades to plain text (`<span class="unpublished-link">`) instead of producing a broken link.
- **Tufte-style sidenotes & margin notes:** Org footnotes (`[fn:1]`, `[fn::inline]`) become right-margin sidenotes on wide screens and tap-to-toggle inline notes on mobile (zero JS). `#+begin_marginnote` creates unnumbered margin notes.
- **Collapsible headings & left-margin TOC:** Headings (`<details open>`) fold/unfold like Org mode (`▸ Heading ...`), and `#table-of-contents` sits in the left margin on wide screens.
- **Full Org support:** Tables, LaTeX math (MathJax only loaded on posts with math), blockquotes, callouts (`#+begin_note`, `#+begin_warning`), full-width blocks (`#+begin_fullwidth`), syntax highlighting (`htmlize`), and local images/attachments (`[[file:...]]`, copied per post to `public/assets/<slug>/`).
- **Full-text RSS & sitemap:** Generates `rss.xml` (with `<content:encoded>`) and `sitemap.xml`.

---

## Quick Start (Local Preview)

Preview immediately using the included `example-notes/`:

```bash
make serve NOTES_DIR=example-notes
# Open http://localhost:8000
```

Once you've configured your own notes directory in [config.el](config.el) (default: `~/Documents/org/blog`):

```bash
make serve
```

Or run Emacs directly without `make`:

```bash
emacs --batch -Q --script publish.el
```

> **Live CSS tinkering:** `make serve` symlinks `public/style.css` → [static/style.css](static/style.css), so CSS edits appear on browser refresh without rebuilding. `make build` and GitHub Actions copy a real file into `public/`.

---

## Writing Notes

In your notes directory, tag any note you want to publish with `publish` (either in `#+filetags: :publish:` or in the Denote filename `__publish`). Add `draft` to hold a post back.

Optional Org keywords recognized by `publish.el`:

```org
#+title:       My Post Title
#+date:        [2026-12-13 Sun 14:31]
#+filetags:    :emacs:publish:
#+category:    Emacs
#+identifier:  20261213T143130
#+description: Short summary for the index page and RSS feed.
#+slug:        custom-url-slug
```

For images and attachments, place them inside your notes directory (e.g., `images/`) and link with relative paths:

```org
#+caption: System diagram
#+attr_html: :alt Architecture diagram
[[file:images/diagram.png]]
```

---

## Emacs & Denote Configuration

`publish.el` runs with `emacs --batch -Q`, requires **Emacs 26+** (CI builds on Emacs 29.4), and needs **no third-party Emacs packages** (it uses `htmlize` automatically if available in your `load-path` or `vendor/`).

**Denote is optional**—neither the `denote.el` package nor the Denote filename format is required. Plain `.org` or `.txt` files work using `#+title:`, `#+date:`, `#+filetags:`, and `#+category:` (with the filename slugified, or overridden by `#+slug:`). Denote IDs are only needed for `[[denote:ID][label]]` cross-links and automatic backlinks (and you can even set `#+identifier:` manually without Denote).

If you do use `denote.el` in Emacs and want `.txt` files with Org syntax (matching this repo's default), you may need to add the following to your Emacs config:

```elisp
;; 1. Tell Denote to use .txt extensions with Org frontmatter/syntax
(with-eval-after-load 'denote
  (setq denote-directory (expand-file-name "~/Documents/org/blog/"))
  (setq denote-file-type 'org)
  (setf (plist-get (alist-get 'org denote-file-types) :extension) ".txt"))

;; 2. Open .txt files in your blog directory in org-mode
;;    (skip if your Emacs/Doom config already opens them in org-mode)
(add-to-list 'auto-mode-alist '("/Documents/org/blog/.*\\.txt\\'" . org-mode))
```

- **Prefer standard `.org` files?** You don't need the snippet above—`publish.el` scans both `.txt` and `.org` out of the box.
- **Local syntax highlighting:** Install `htmlize` in Emacs (or place `htmlize.el` in a `vendor/` folder in this repo). GitHub Actions installs `htmlize` automatically during CI builds.

---

## Deploying to GitHub Pages (with a Private Notes Repo)

Keep this generator in a public repository (for free GitHub Pages) and your raw notes in a separate **private** repository (e.g., `youruser/blog-notes`):

1. **Enable GitHub Pages** on this repository:
   **Settings → Pages → Build and deployment → Source: GitHub Actions**.
2. **Create a fine-grained Personal Access Token** with read-only `Contents` access to your private notes repo, and save it in this repository's **Secrets** as `NOTES_REPO_TOKEN`.
3. **Configure repository Variables** (**Settings → Secrets and variables → Actions → Variables**):
   - `NOTES_REPO`: `youruser/blog-notes`
   - `SITE_TITLE`: your blog title
   - `SITE_URL`: your canonical URL (e.g., `https://youruser.github.io/org-to-blog`)
   - `SITE_AUTHOR`: your name
4. **(Optional) Auto-rebuild when you push to your private notes repo:**
   Without this step, pushing to your private notes repo won't rebuild the site automatically—trigger a deploy manually after pushing via **Actions → Build and Deploy Blog → Run workflow** (`gh workflow run deploy.yml`), or by pushing to `main` on `org-to-blog`.

   To auto-rebuild on every push instead, add `.github/workflows/trigger-blog.yml` to your private notes repo, and add a token with `Contents: Read and write` on `org-to-blog` as `BLOG_DISPATCH_TOKEN` in your private repo's Secrets:

   ```yaml
   name: Trigger Blog Rebuild
   on:
     push:
       branches: [main]
   jobs:
     trigger:
       runs-on: ubuntu-latest
       steps:
         - run: |
             curl -X POST \
               -H "Authorization: Bearer ${{ secrets.BLOG_DISPATCH_TOKEN }}" \
               -H "Accept: application/vnd.github+json" \
               https://api.github.com/repos/youruser/org-to-blog/dispatches \
               -d '{"event_type":"notes-updated"}'
   ```

---

## Customizing

- **Site & export settings:** Edit [config.el](config.el) (`org-blog-notes-dir`, `org-blog-sidenotes`, `org-blog-collapsible-headings`, `org-blog-enable-mathjax`, `org-blog-eval-babel`, etc.).
- **Styling & fonts:** Edit [static/style.css](static/style.css).
- **HTML layout, tags, or RSS:** Edit [publish.el](publish.el) (e.g., `org-blog--render-shell`).

---

## License

MIT — see [LICENSE](LICENSE).
