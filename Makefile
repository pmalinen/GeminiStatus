APP_NAME = GeminiStatus
APP_BUNDLE = $(APP_NAME).app
MACOS_DIR = $(APP_BUNDLE)/Contents/MacOS
RESOURCES_DIR = $(APP_BUNDLE)/Contents/Resources
PLIST = gemini-status-bar/Info.plist
ICON = AppIcon.icns
SWIFT_SRC = gemini-status-bar/GeminiStatus.swift

.PHONY: all build clean install

all: build

build:
	mkdir -p $(MACOS_DIR)
	mkdir -p $(RESOURCES_DIR)
	swiftc -o $(MACOS_DIR)/$(APP_NAME) \
		-sdk $(shell xcrun --show-sdk-path --sdk macosx) \
		-framework AppKit \
		-framework UserNotifications \
		$(SWIFT_SRC)
	cp $(PLIST) $(APP_BUNDLE)/Contents/Info.plist
	@if [ -f $(ICON) ]; then \
		cp $(ICON) $(RESOURCES_DIR)/; \
		echo "Copied icon to resources."; \
	fi
	codesign --force --deep --sign - $(APP_BUNDLE)
	@echo "Build complete and ad-hoc signed: $(APP_BUNDLE)"

clean:
	rm -rf $(APP_BUNDLE)
	@echo "Cleaned build artifacts."

install: build
	cp -R $(APP_BUNDLE) /Applications/
	@echo "Installed to /Applications/$(APP_BUNDLE)"
