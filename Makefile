SHELL := /bin/bash
# Keep signed bundles outside synced Documents folders, which add Finder metadata.
DERIVED ?= $(HOME)/Library/Developer/Xcode/DerivedData/LatexOCR-local
APP = $(DERIVED)/Build/Products/Release/LatexOCR.app
XCODE = xcodebuild -project LatexOCR.xcodeproj -scheme LatexOCR -destination 'platform=macOS,arch=arm64' -derivedDataPath "$(DERIVED)" -skipPackageUpdates -jobs 8

.PHONY: build run test benchmark download
build:
	$(XCODE) -configuration Release build
	@echo "Built $(APP)"

run: build
	open "$(APP)"

test:
	$(XCODE) -configuration Debug test

download: build
	"$(APP)/Contents/MacOS/LatexOCR" --download

benchmark: build
	python3 Benchmarks/run.py "$(APP)/Contents/MacOS/LatexOCR"
