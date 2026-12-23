SCHEME := Rum
PROJECT := Rum.xcodeproj

# PROFILE=name builds a copy of Rum with its own bundle ID (com.lunguini.rum.profile.name), so
# its settings, bottle list, bottles, Wine installs and macOS permissions are separate from yours.
# Example: make run PROFILE=fresh    ·    make profile-reset PROFILE=fresh    ·    make profiles
PROFILE ?=
ifneq ($(PROFILE),)
  ifneq ($(shell echo '$(PROFILE)' | grep -E '^[A-Za-z0-9-]+$$'),$(PROFILE))
    $(error PROFILE may only contain letters, digits and dashes)
  endif
  PROFILE_ID := com.lunguini.rum.profile.$(PROFILE)
  # Profiles made before the bundle ID change keep their data under the old name.
  LEGACY_PROFILE_ID := com.adrianlungu.rum.profile.$(PROFILE)
  PROFILE_FLAGS := RUM_PROFILE_SUFFIX=.profile.$(PROFILE)
  DERIVED := build/profiles/$(PROFILE)
else
  DERIVED := build
endif
APP_DEBUG := $(DERIVED)/Build/Products/Debug/Rum.app
APP_RELEASE := $(DERIVED)/Build/Products/Release/Rum.app
BIN_DEBUG := $(APP_DEBUG)/Contents/MacOS/Rum
VERSION ?= $(or $(shell git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//'),1.1.0)
# CFBundleShortVersionString stays numeric (2.0.0); the full tag version (2.0.0-beta.3) goes in
# the RumFullVersion Info.plist key, which the update check and logs use. Same as Release.yml.
VERSION_FLAGS := MARKETING_VERSION=$(firstword $(subst -, ,$(VERSION))) RUM_FULL_VERSION=$(VERSION)

SHELL := /bin/bash
XCBEAUTIFY := $(shell command -v xcbeautify)

.PHONY: build build-release run debug lint test graphics-canary vulkan-canary clean kill site profiles profile-reset strings translate

build:
	set -o pipefail; \
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-derivedDataPath $(DERIVED) $(VERSION_FLAGS) $(PROFILE_FLAGS) build $(if $(XCBEAUTIFY),| xcbeautify,)

build-release:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
		-derivedDataPath $(DERIVED) $(VERSION_FLAGS) build

run: build
	open -n "$(APP_DEBUG)"

# Launch attached so print/NSLog goes to the terminal. Ctrl-C to quit. macOS then treats the
# terminal as responsible for Rum: permission prompts (such as System Audio Recording, for volume)
# are asked of the terminal and usually refused silently. Use `make run` to test those.
debug: build
	$(BIN_DEBUG)

lint:
	swiftlint --strict

test:
	swift test --package-path RumKit

graphics-canary:
	./scripts/graphics-canary.sh

# Check that every installed Wine engine gives 32- and 64-bit programs a Vulkan device, launched the
# way Rum launches them, in throwaway bottles. Opens no windows. Needs Go. ENGINE=id checks one.
VULKAN_CANARY := $(CURDIR)/$(DERIVED)/vulkan-canary
vulkan-canary:
	for arch in 386 amd64; do \
		GOOS=windows GOARCH=$$arch go build -ldflags -H=windowsgui \
			-o "$(VULKAN_CANARY)/vulkan-$$arch.exe" scripts/vulkan-device-canary.go || exit 1; \
	done
	RUM_CANARY_IDENTIFIER=com.lunguini.rum RUM_VULKAN_CANARY_DIR="$(VULKAN_CANARY)" $(if $(ENGINE),RUM_VULKAN_CANARY_ENGINE_ID="$(ENGINE)") \
		swift test --package-path RumKit --filter testVulkanDeviceOnInstalledEngines

# Pull new and changed strings from the code into the String Catalogs. The Xcode app does this when it
# builds; xcodebuild doesn't. Run before `make translate`.
STRINGSDATA := $(DERIVED)/Build/Intermediates.noindex
strings: build
	find "$(STRINGSDATA)/Rum.build/Debug/Rum.build" -name '*.stringsdata' -print0 \
		| xargs -0 xcrun xcstringstool sync Rum/Localizable.xcstrings --stringsdata
	find "$(STRINGSDATA)/RumKit.build/Debug/RumKit.build" -name '*.stringsdata' -print0 \
		| xargs -0 xcrun xcstringstool sync RumKit/Sources/RumKit/Resources/Localizable.xcstrings --stringsdata

# Fill missing translations in the String Catalogs (the app's and RumKit's) with Claude (Haiku
# translates, --review has Sonnet check). Needs uv and `ant auth login` or ANTHROPIC_API_KEY.
# Try ARGS="--dry-run".
translate:
	uv run scripts/translate_strings.py $(ARGS)

kill:
	-pkill -x Rum

clean:
	rm -rf $(DERIVED)

# Preview the website in docs/ at http://localhost:8000 (Ctrl-C to stop).
site:
	python3 -m http.server 8000 --directory docs

# List profiles that have been built.
profiles:
	@ls build/profiles 2>/dev/null || echo "No profiles yet. Try: make run PROFILE=fresh"

# Wipe a profile's data (settings, bottle list, bottles, Wine) so its next launch is a first launch.
# Never touches your normal Rum data.
profile-reset:
	@test -n "$(PROFILE)" || { echo "Usage: make profile-reset PROFILE=name"; exit 1; }
	-pkill -f "build/profiles/$(PROFILE)/Build/Products/Debug/Rum.app/"
	@for id in "$(PROFILE_ID)" "$(LEGACY_PROFILE_ID)"; do \
		defaults delete "$$id" 2>/dev/null; \
		: "macOS won't let the container folder or its metadata file be deleted; empty everything else."; \
		find "$(HOME)/Library/Containers/$$id" -mindepth 1 -maxdepth 1 \
			! -name .com.apple.containermanagerd.metadata.plist -exec rm -rf {} + 2>/dev/null; \
		rm -rf "$(HOME)/Library/Application Support/$$id" "$(HOME)/Library/Logs/$$id"; \
		tccutil reset All "$$id" >/dev/null 2>&1; \
	done; true
	@echo "Reset profile $(PROFILE)."
