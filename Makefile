# LatchPDF: run `make install` to build the app and put it in /Applications.
# Use another folder with: make install PREFIX="$HOME/Applications"

PREFIX ?= /Applications
APP := LatchPDF.app

ifeq ($(strip $(PREFIX)),)
$(error PREFIX is empty; leave it out to use /Applications)
endif

.DEFAULT_GOAL := help
.PHONY: help build test install uninstall dmg appstore iphone test-iphone clean check-tools check-closed

help:
	@echo "make install     build LatchPDF and install it in $(PREFIX)"
	@echo "make uninstall   remove it from $(PREFIX)"
	@echo "make build       build it in this folder only"
	@echo "make test        run the tests"
	@echo "make dmg         package a download in dist/ (see docs/RELEASING.md)"
	@echo "make appstore    package it for the Mac App Store (see docs/APPSTORE.md)"
	@echo "make iphone      open the iPhone app in the simulator (needs Xcode)"
	@echo "make test-iphone run the tests on a simulated iPhone"
	@echo "make clean       delete the built app from this folder"

check-tools:
	@[ "$$(uname)" = Darwin ] || { echo "LatchPDF only runs on macOS."; exit 1; }
	@[ "$$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || { echo "LatchPDF needs macOS 14 or later."; exit 1; }
	@xcode-select -p >/dev/null 2>&1 || { echo "Apple's Command Line Tools are needed. Run: xcode-select --install"; exit 1; }

# Replacing the app while it runs could lose unsaved pages.
check-closed:
	@! pgrep -x "LatchPDF|PDFDesk" >/dev/null || { echo "LatchPDF is open. Quit it, then try again."; exit 1; }

build: check-tools
	@./build.sh

test: check-tools
	@./build.sh test

install: check-closed build
	@mkdir -p "$(PREFIX)"
	@rm -rf "$(PREFIX)/$(APP)"
	@ditto "$(APP)" "$(PREFIX)/$(APP)"
	@echo "Installed: $(PREFIX)/$(APP)"
	@[ ! -d "$(PREFIX)/PDF Desk.app" ] || echo "LatchPDF replaces PDF Desk. Move the old $(PREFIX)/PDF Desk.app to the Trash."

uninstall: check-closed
	@rm -rf "$(PREFIX)/$(APP)"
	@echo "Removed: $(PREFIX)/$(APP)"

dmg: check-tools
	@./release.sh

appstore: check-tools
	@./appstore.sh

iphone:
	@./iphone.sh

test-iphone:
	@./iphone.sh test

clean:
	@rm -rf "$(APP)" dist iPhone/build
