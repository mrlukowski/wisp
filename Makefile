SHELL := /bin/bash
APP := .build/Wisp.app
BIN := $(APP)/Contents/MacOS/Wisp
SRC := $(wildcard Sources/*.swift)
CORE := Sources/Thresholds.swift Sources/Report.swift Sources/Detector.swift Sources/SwapWindow.swift Sources/Sample.swift Sources/SystemMetrics.swift
SDK := $(shell xcrun --sdk macosx --show-sdk-path)
FLAGS := -swift-version 5 -parse-as-library -target $(shell uname -m)-apple-macosx14.0 -sdk $(SDK) -module-cache-path .build/cache
SWIFT := xcrun swiftc $(FLAGS)

.PHONY: all build test run check preview install zip
all: build
build: $(BIN)
$(BIN): $(SRC) Assets/Info.plist Assets/Wisp.icns LICENSE Makefile
	@mkdir -p .build/cache $(APP)/Contents/{MacOS,Resources}
	$(SWIFT) -O $(SRC) -o .build/Wisp
	cp .build/Wisp $(BIN)
	cp Assets/Info.plist $(APP)/Contents/
	cp Assets/Wisp.icns LICENSE $(APP)/Contents/Resources/
	plutil -lint $(APP)/Contents/Info.plist
	codesign --force --sign - --timestamp=none $(APP)
	codesign --verify --strict $(APP)

test:
	@mkdir -p .build/cache
	$(SWIFT) -O $(CORE) Sources/Monitor.swift Sources/Signal.swift Sources/Update*.swift $(wildcard Tests/*Tests.swift) -o .build/tests
	.build/tests

check:
	@mkdir -p .build/cache
	$(SWIFT) $(CORE) Sources/Signal.swift Tests/Probe.swift -o .build/probe
	.build/probe

preview:
	@mkdir -p .build/cache
	$(SWIFT) $(filter-out Sources/Wisp.swift,$(SRC)) Tests/Preview.swift -o .build/preview
	.build/preview

run: build
	open $(APP)

install: build
	@mkdir -p "$$HOME/Applications"
	@test ! -e "$$HOME/Applications/Wisp.app" || { echo "Wisp already exists. Quit Wisp and move the old copy to the Trash before reinstalling."; exit 1; }
	ditto "$(APP)" "$$HOME/Applications/Wisp.app"
	codesign --verify --strict "$$HOME/Applications/Wisp.app"

zip: build
	ditto -c -k --norsrc --noextattr --keepParent "$(APP)" ".build/Wisp-$(shell uname -m).zip"
