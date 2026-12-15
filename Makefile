APP := build/Space Glide.app
BUNDLE_ID := local.spaceglide.editor
SCRATCH := .build.nosync

.PHONY: build debug run check test install clean cert logs dmg

build:
	scripts/build.sh

debug:
	CONFIG=debug scripts/build.sh

# Quit every running copy, rebuild and launch.
run: build
	-pkill -x SpaceGlide; sleep 0.5
	open "$(APP)"

# Confirm the private gesture and Space APIs resolve on this macOS build.
check: build
	"$(APP)/Contents/MacOS/SpaceGlide" --check

test:
	xcrun swift test --scratch-path $(SCRATCH)

install: build
	-pkill -x SpaceGlide; sleep 0.5
	mkdir -p ~/Applications
	rm -rf ~/Applications/"Space Glide.app"
	ditto "$(APP)" ~/Applications/"Space Glide.app"
	@echo "Installed to ~/Applications/Space Glide.app"

# Build build/Space-Glide-<version>.dmg for a GitHub release.
dmg:
	scripts/make-dmg.sh

cert:
	scripts/make-signing-cert.sh

# Stream the app's timing and connection log.
logs:
	/usr/bin/log stream --style compact --predicate 'subsystem == "$(BUNDLE_ID)"'

clean:
	rm -rf build $(SCRATCH)
