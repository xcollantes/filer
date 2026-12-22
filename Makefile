# Build Filer.app without Xcode (Command Line Tools only).
SIGN ?= Apple Development
CSFLAGS ?=
# Saved with: xcrun notarytool store-credentials filer
NOTARY ?= filer
CONFIG ?= release
APP := Filer.app
# Swift Testing ships outside the default search path in the CLT, and its
# Foundation cross-import overlay ships without a module, so skip it.
FW := /Library/Developer/CommandLineTools/Library/Developer/Frameworks
# Testing.framework loads lib_TestingInterop.dylib from here.
INTEROP := /Library/Developer/CommandLineTools/Library/Developer/usr/lib
TESTFLAGS := -Xswiftc -F -Xswiftc $(FW) -Xlinker -F -Xlinker $(FW) \
	-Xlinker -rpath -Xlinker $(FW) \
	-Xlinker -rpath -Xlinker $(INTEROP) \
	-Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays

.PHONY: build app run test install dist clean

build:
	swift build -c $(CONFIG)

app: build
	mkdir -p $(APP)/Contents/MacOS
	cp Info.plist $(APP)/Contents/Info.plist
	mkdir -p $(APP)/Contents/Resources
	cp Resources/Filer.icns $(APP)/Contents/Resources/
	cp "$$(swift build -c $(CONFIG) --show-bin-path)/Filer" \
		$(APP)/Contents/MacOS/Filer
	codesign --force $(CSFLAGS) --sign "$(SIGN)" $(APP)

run: app
	open $(APP)

# One at a time: AppKit's text classes can deadlock when two tests first
# use them on different threads.
test:
	swift test --no-parallel $(TESTFLAGS)

install: app
	rm -rf /Applications/$(APP)
	cp -R $(APP) /Applications/

# Filer.zip for other Macs: Developer ID + hardened runtime, notarized and
# stapled so Gatekeeper opens it without a warning.
dist:
	$(MAKE) app SIGN="Developer ID Application" \
		CSFLAGS="--options runtime --timestamp"
	ditto -c -k --keepParent $(APP) Filer.zip
	xcrun notarytool submit Filer.zip --keychain-profile $(NOTARY) --wait
	xcrun stapler staple $(APP)
	ditto -c -k --keepParent $(APP) Filer.zip

clean:
	rm -rf .build $(APP) Filer.zip
