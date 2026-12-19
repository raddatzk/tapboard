# tapboard. The package tests run without the app; the app is generated with XcodeGen and built
# with xcodebuild.

PACKAGE := Packages/Tapboard
# Package.resolved also pins Sparkle, which only the app target (xcodebuild) uses; plain `swift test`
# would drop that pin and leave the tree dirty (a CI release then refuses or gets "-dirty").
SWIFTPM_FLAGS := --only-use-versions-from-resolved-file
SCHEME := tapboard
CONFIG := Debug

# Sign local builds with a stable team identity: the "Device Control and Data Access" permission is
# tied to the designated requirement (team + bundle id), so it survives rebuilds (spike/SPIKE.md,
# "Permissions"). An ad-hoc signature changes with every build and macOS would ask again each time.
# Override with IDENTITY=- for ad-hoc, or IDENTITY= to leave the build unsigned.
IDENTITY ?= Developer ID Application
BUNDLE_ID := me.raddatz.tapboard

.PHONY: all generate build sign test run clean presets strings

all: test build

# Generate tapboard.xcodeproj from project.yml (not in git).
generate:
	xcodegen generate --quiet

# Build unsigned, then sign with the stable identity (see IDENTITY above).
build: generate
	xcodebuild -project tapboard.xcodeproj -scheme $(SCHEME) -configuration $(CONFIG) \
		-destination 'platform=macOS' -quiet \
		CODE_SIGNING_ALLOWED=NO build
	@$(MAKE) --no-print-directory sign

sign:
	@if [ -z "$(IDENTITY)" ]; then echo "sign: IDENTITY empty — leaving the build unsigned"; exit 0; fi; \
	app=$$(xcodebuild -project tapboard.xcodeproj -scheme $(SCHEME) -configuration $(CONFIG) \
		-showBuildSettings 2>/dev/null | awk '/ BUILT_PRODUCTS_DIR /{d=$$3} / FULL_PRODUCT_NAME /{n=$$3} END{print d"/"n}'); \
	scripts/sign-app.sh "$$app" "$(IDENTITY)"; \
	echo "signed $$app with \"$(IDENTITY)\""

# Bring App/Localizable.xcstrings in step with the code after a build: new texts are added, gone
# ones dropped, and every text without a translation is listed (scripts/strings.py).
strings: build
	python3 scripts/strings.py update
	python3 scripts/strings.py check

# Check every preset in presets/ and write presets/index.json, the catalog the app downloads.
presets:
	swift run $(SWIFTPM_FLAGS) --package-path $(PACKAGE) tapboard-presets write $(CURDIR)/presets

# Package tests (TapboardCore against the recorded spike traces), no app target needed.
test:
	swift test $(SWIFTPM_FLAGS) --package-path $(PACKAGE)

# Build and launch the menu bar app. Quit a running instance first: `open` would only re-activate it.
run: build
	@killall tapboard 2>/dev/null && sleep 1 || true; \
	app=$$(xcodebuild -project tapboard.xcodeproj -scheme $(SCHEME) -configuration $(CONFIG) \
		-showBuildSettings 2>/dev/null | awk '/ BUILT_PRODUCTS_DIR /{d=$$3} / FULL_PRODUCT_NAME /{n=$$3} END{print d"/"n}'); \
	echo "launching $$app"; open "$$app"

clean:
	rm -rf tapboard.xcodeproj .build $(PACKAGE)/.build
