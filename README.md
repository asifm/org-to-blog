# org-to-blog

A pure-Emacs, Denote-first static blog generator. Write Org-mode notes in `.txt` (or `.org`) files, tag a subset with `publish`, and build/deploy HTML, tag pages, and an RSS feed via `emacs --batch` and GitHub Pages—while keeping your raw note files in a **private repository**.

## How It Works

- **Denote-first, `.txt` by default:** Reads Denote `.txt` (and `.org`) files (`YYYYMMDDTHHMMSS--slug__tags.txt`) containing standard Org keywords (`#+title:`, `#+date:`, `#+filetags:`, `#+identifier:`, `#+description:`, `#+slug:`).
- **Subset selection:** Any note file matching `org-blog-file-regexp` (`.txt` or `.org`) with the `publish` tag (in `#+filetags:` or Denote's `__tags` suffix) is exported, unless it also has the `draft` tag.
- **Safe `denote:` links:**
  - `[[denote:ID][label]]` to another published post resolves to its post URL.
  - `[[denote:ID][label]]` to an unpublished/private note degrades to plain text (`<span class="unpublished-link">`) instead of producing a broken link.
- **Full Org power + Sidenotes:** Uses Emacs's native `ox-html` exporter—tables, LaTeX math (MathJax), blockquotes, source blocks, and local images (automatically copied to `public/assets/`) all work natively. Org footnotes (`[fn:1]`, `[fn::inline]`) become Tufte-style margin sidenotes (no JavaScript), and `#+begin_marginnote` creates unnumbered margin notes.
- **Zero required external packages:** Works with stock `emacs --batch -Q` (uses `htmlize` automatically if available in your `load-path`).

## Local Usage

By default, [config.el](config.el) reads notes from `~/Documents/org/blog`:

```bash
make serve
# Open http://localhost:8000
```

Preview with the included `example-notes/` or another directory:

```bash
make serve NOTES_DIR=example-notes
```

Or run Emacs directly:

```bash
ORG_BLOG_NOTES_DIR=~/Documents/org/blog ORG_BLOG_OUTPUT_DIR=public emacs --batch -Q --script publish.el
```

## Private Notes Repo + GitHub Pages Setup

Keep this generator in a public (or Pages-enabled) repo and your note files in a separate **private** repo (e.g., `youruser/notes`):

1. **Enable GitHub Pages** on this repository:
   **Settings → Pages → Build and deployment → Source: GitHub Actions**.
2. **Create a fine-grained Personal Access Token** (with read-only `Contents` access to your private notes repo) and add it to this repository's secrets as `NOTES_REPO_TOKEN`.
3. **Configure repository variables** in this repository (**Settings → Secrets and variables → Actions → Variables**):
   - `NOTES_REPO`: `youruser/notes`
   - `SITE_TITLE`: your blog title
   - `SITE_URL`: your canonical URL (e.g. `https://youruser.github.io/org-to-blog`)
   - `SITE_AUTHOR`: your name
4. **(Optional) Auto-rebuild when you push to your private notes repo:**
   Add a small workflow in your private `notes` repo (`.github/workflows/trigger-blog.yml`) that sends a `repository_dispatch` (`notes-updated`) to this repo on push to `main`:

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

## Customizing

- **Site & export settings:** Edit [config.el](config.el) (automatically loaded by [publish.el](publish.el)).
- **Styling:** Edit [static/style.css](static/style.css). During `make serve`, `public/style.css` is symlinked to `static/style.css` so CSS changes appear on browser refresh without rebuilding (while `make build` and CI copy the real file).
- **HTML layout, tags, or RSS:** Edit [publish.el](publish.el) (e.g., `org-blog--render-shell`).
