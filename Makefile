EMACS ?= emacs
OUTPUT_DIR ?= public
PORT ?= 8000

NOTES_ENV := $(if $(NOTES_DIR),ORG_BLOG_NOTES_DIR="$(NOTES_DIR)")

.PHONY: build serve clean

build:
	$(NOTES_ENV) ORG_BLOG_OUTPUT_DIR="$(OUTPUT_DIR)" $(EMACS) --batch -Q --script publish.el

serve: build
	ln -sf "$(CURDIR)/static/style.css" "$(OUTPUT_DIR)/style.css"
	python3 -m http.server -d "$(OUTPUT_DIR)" $(PORT)

clean:
	rm -rf "$(OUTPUT_DIR)"
