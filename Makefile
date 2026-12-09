# Builds "Bazuca Mime.app" (one universal binary for Apple silicon and Intel, macOS 12+), installs it in
# /Applications and starts it at login. `make zip` makes Bazuca-Mime.zip for a GitHub release instead.
# The bundle is put together in a new folder and moved into place: rewriting the binary in place makes the
# kernel kill the next launch (cached signature no longer matches, OS_REASON_CODESIGNING).
# Personal settings and targets go in local.mk (not in git), for example:
#   SIGN = Apple Development          sign with your certificate (Xcode › Settings › Apple Accounts); the login item
#                                     then shows the app's name and icon
NAME = mime
ID = com.bazucasoft.mime
EXE = Bazuca Mime
APP = /Applications/Bazuca Mime.app
TMP = $(NAME).app.tmp
ZIP = Bazuca-Mime.zip
SIGN = -
SWIFTC = swiftc -O -swift-version 5
SOURCES = $(sort $(shell find Sources -name '*.swift'))
# `make` alone installs, even when local.mk adds targets of its own.
.DEFAULT_GOAL := install
-include local.mk
# `install` (re)registers the login item: from inside the app on macOS 13+ when signed with a certificate,
# otherwise ~/Library/LaunchAgents.
RESTART = "$(APP)/Contents/MacOS/$(EXE)" install

# A running copy is quit first: once its code on disk changes, macOS takes away its Local Network access.
install: bundle
	-pkill -x "$(EXE)" && sleep 1
	rm -rf "$(APP)" && mv $(TMP) "$(APP)"
	$(RESTART)

# The app for a GitHub release, always ad-hoc signed: $(ZIP)
zip:
	$(MAKE) bundle SIGN=-
	rm -rf zip.tmp && mkdir zip.tmp && mv $(TMP) "zip.tmp/$(EXE).app"
	ditto -c -k --keepParent "zip.tmp/$(EXE).app" $(ZIP)
	rm -rf zip.tmp

# actool resolves relative paths against the folder it first ran in, hence $(CURDIR).
bundle:
	rm -rf $(TMP) && mkdir -p $(TMP)/Contents/MacOS $(TMP)/Contents/Resources $(TMP)/Contents/Library/LaunchAgents
	$(SWIFTC) -target arm64-apple-macos12.0 -o $(TMP)/arm64 $(SOURCES)
	$(SWIFTC) -target x86_64-apple-macos12.0 -o $(TMP)/x86_64 $(SOURCES)
	lipo -create -output "$(TMP)/Contents/MacOS/$(EXE)" $(TMP)/arm64 $(TMP)/x86_64
	rm $(TMP)/arm64 $(TMP)/x86_64
	strip -x "$(TMP)/Contents/MacOS/$(EXE)"
	cp Resources/Info.plist $(TMP)/Contents/
	cp LICENSE $(TMP)/Contents/Resources/
	cp Resources/menubar.png $(TMP)/Contents/Resources/
	xcrun actool "$(CURDIR)/Resources/$(NAME).icon" --compile "$(CURDIR)/$(TMP)/Contents/Resources" --platform macosx --minimum-deployment-target 12.0 \
		--app-icon $(NAME) --output-partial-info-plist "$(CURDIR)/$(TMP)/icon.plist" >/dev/null && rm $(TMP)/icon.plist
	cp Resources/launchd.plist $(TMP)/Contents/Library/LaunchAgents/$(ID).plist
	codesign -s "$(SIGN)" -f $(TMP)

clean:
	rm -rf $(TMP) zip.tmp $(ZIP)

# Publishes v$(VERSION) on GitHub with $(ZIP) (needs gh with push access): change CFBundleShortVersionString in
# Resources/Info.plist and commit first. The notes list the commits since the previous release.
VERSION = $(shell /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
release:
	@[ -z "$$(git status --porcelain)" ] || { echo "Commit your changes first."; exit 1; }
	@! gh release view v$(VERSION) >/dev/null 2>&1 || { echo "v$(VERSION) exists: change CFBundleShortVersionString in Resources/Info.plist."; exit 1; }
	git push -q
	$(MAKE) zip
	git fetch -q --tags
	N=$$(mktemp) && PREV=$$(git describe --tags --abbrev=0 2>/dev/null || true) && \
		{ git log --format='- %s' $${PREV:+$$PREV..}HEAD; printf '\nInstall and requirements: see the README.\n'; } > $$N && \
		gh release create v$(VERSION) $(ZIP) --title "$(EXE) $(VERSION)" --notes-file $$N; rm -f $$N
	rm -f $(ZIP)

.PHONY: install release zip bundle clean
