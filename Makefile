## Makefile

all:

REPO_USER    := conao3
PACKAGE_NAME := google-api
REPO_NAME    := google-api.el

EMACS        ?= emacs

##################################################

.PHONY: all help build test lint check clean

all: help

help:
	$(info )
	$(info Commands)
	$(info ========)
	$(info   - make          # Show this help)
	$(info   - make build    # Compile Elisp files)
	$(info   - make test     # Compile Elisp files and test $(PACKAGE_NAME))
	$(info   - make lint     # Lint Elisp files)
	$(info   - make check    # Run lint and tests)
	$(info )
	$(info Cleaning)
	$(info ========)
	$(info   - make clean    # Clean compiled files)
	$(info )
	$(info This Makefile required `keg`)
	$(info See https://github.com/$(REPO_USER)/$(REPO_NAME)#contribution)
	$(info )

##############################

build:
	keg build

lint:
	keg lint

test: build
	keg exec $(EMACS) --batch -l test/$(PACKAGE_NAME)-tests.el -f cort-test-run

check: lint
	$(MAKE) test

clean:
	keg clean
