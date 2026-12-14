APP := build/Space Glide.app
BUNDLE_ID := local.spaceglide.editor
SCRATCH := .build.nosync

.PHONY: build debug run check test install clean cert logs

build:
	scripts/build.sh

debug:
	CONFIG=debug scripts/build.sh

# Quit any running copy, rebuild and launch.
run: build
	-osascript -e 'quit app id "$(BUNDLE_ID)"' 2>/dev/null
	open "$(APP)"

# Confirm the private gesture and Space APIs resolve on this macOS build.
check: build
	"$(APP)/Contents/MacOS/SpaceGlide" --check

test:
	xcrun swift test --scratch-path $(SCRATCH)

install: build
	-osascript -e 'quit app id "$(BUNDLE_ID)"' 2>/dev/null
	mkdir -p ~/Applications
	rm -rf ~/Applications/"Space Glide.app"
	ditto "$(APP)" ~/Applications/"Space Glide.app"
	@echo "Installed to ~/Applications/Space Glide.app"

cert:
	scripts/make-signing-cert.sh

# Stream the app's timing and connection log.
logs:
	/usr/bin/log stream --style compact --predicate 'subsystem == "$(BUNDLE_ID)"'

clean:
	rm -rf build $(SCRATCH)
