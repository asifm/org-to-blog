EMACS ?= emacs
NOTES_DIR ?= example-notes
OUTPUT_DIR ?= public
PORT ?= 8000

.PHONY: build serve clean

build:
	ORG_BLOG_NOTES_DIR="$(NOTES_DIR)" ORG_BLOG_OUTPUT_DIR="$(OUTPUT_DIR)" $(EMACS) --batch -Q --script publish.el

serve: build
	python3 -m http.server -d "$(OUTPUT_DIR)" $(PORT)

clean:
	rm -rf "$(OUTPUT_DIR)"
