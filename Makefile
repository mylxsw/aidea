
ipa:
	flutter build ipa --no-tree-shake-icons --release 
	open build/ios/ipa

ifeq ($(shell uname -s),Darwin)
DEVICE ?= macos
endif

# Public broker settings only. The Slack client secret belongs on the broker.
MACOS_OAUTH = --dart-define="AIDEA_SLACK_OAUTH_ISSUER=$$AIDEA_SLACK_OAUTH_ISSUER" --dart-define="AIDEA_SLACK_OAUTH_CLIENT_ID=$$AIDEA_SLACK_OAUTH_CLIENT_ID"

# Use the project team's identities when available. An existing custom
# configuration always wins. Plain Flutter and Xcode use the same file.
MACOS_DISTRIBUTION_IDENTITY := Developer ID Application: YIYAO  GUAN (N95437SZ2A)
MACOS_SIGNING_CONFIG := macos/Runner/Configs/Signing.local.xcconfig
.PHONY: configure-macos-signing
configure-macos-signing:
	@if [ ! -f "$(MACOS_SIGNING_CONFIG)" ] && security find-identity -v -p codesigning | grep -F '$(MACOS_DISTRIBUTION_IDENTITY)' >/dev/null; then \
		cp -n macos/Runner/Configs/Signing.example.xcconfig "$(MACOS_SIGNING_CONFIG)"; \
	fi

run: $(if $(filter macos,$(DEVICE)),configure-macos-signing)
	flutter run --release $(if $(DEVICE),-d "$(DEVICE)") $(if $(filter macos,$(DEVICE)),$(MACOS_OAUTH))

build-all: build-android ipa build-dmg
	rm -fr build/release 
	mkdir -p build/release
	mv build/app/outputs/flutter-apk/app-release.apk build/release/aidea-android.apk
	mv build/ios/ipa/askaide.ipa build/release/aidea-ios.ipa
	mv build/macos/Build/Products/Package/AIdea-Installer.dmg build/release/aidea-macos.dmg
	open build/release

build-android:
	flutter build apk --release --no-tree-shake-icons

build-and-sync-android: build-android 
	mv build/app/outputs/flutter-apk/app-release.apk /Users/mylxsw/ResilioSync/ResilioSync/临时文件/aidea-release.apk

build-macos-debug:
	python3 scripts/build_macos_debug.py

build-macos-debug-berth:
	python3 scripts/build_macos_debug.py --buildberth

build-macos: MACOS_APP := build/macos/Build/Products/Release/AIdea.app
build-macos: MACOS_SIGN := codesign -f -o runtime --timestamp -s "$(MACOS_DISTRIBUTION_IDENTITY)"
build-macos: configure-macos-signing
	flutter build macos --no-tree-shake-icons --release $(MACOS_OAUTH)
	$(MACOS_SIGN) "$(MACOS_APP)/Contents/Frameworks/App.framework"
	$(MACOS_SIGN) "$(MACOS_APP)/Contents/Frameworks/FlutterMacOS.framework"
	$(MACOS_SIGN) --entitlements macos/Runner/Release.entitlements "$(MACOS_APP)"

build-appimage:
	flutter build linux --no-tree-shake-icons --release 
	mkdir -p aidea_app.AppDir
	cp -r build/linux/x64/release/bundle/* aidea_app.AppDir
	cp assets/app.png aidea_app.AppDir/
	cp AppRun aidea_app.AppDir/
	cp askaide.desktop aidea_app.AppDir/
	appimagetool aidea_app.AppDir/

build-dmg: build-macos
	rm -fr build/macos/Build/Products/Package
	mkdir -p build/macos/Build/Products/Package && cp -r build/macos/Build/Products/Release/AIdea.app build/macos/Build/Products/Package
	create-dmg --volname "AIdea Installer" \
		--volicon "install.icns" \
		--background "background.jpg" \
		--window-pos 200 120 \
		--window-size 600 320 \
		--icon-size 100 \
		--icon "AIdea.app" 170 130 \
		--hide-extension "AIdea.app" \
		--app-drop-link 430 130 \
		--sandbox-safe \
		--no-internet-enable \
		"build/macos/Build/Products/Package/AIdea-Installer.dmg" \
		"build/macos/Build/Products/Package"
	open build/macos/Build/Products/Package/

build-web:
	#flutter build web --web-renderer canvaskit --release --dart-define=FLUTTER_WEB_CANVASKIT_URL=https://resources.aicode.cc/canvaskit/
	flutter build web --web-renderer canvaskit --release
	cd scripts && go run main.go ../build/web/main.dart.js && cd ..

build-web-samehost:
	flutter build web --web-renderer canvaskit --release --dart-define=API_SERVER_URL=/
	cd scripts && go run main.go ../build/web/main.dart.js && cd ..

deploy-web: build-web
	cd build && tar -zcvf web.tar.gz web
	scp build/web.tar.gz huawei-1:/data/webroot
	ssh huawei-1 "cd /data/webroot && tar -zxvf web.tar.gz && rm -rf web.tar.gz app && mv web app"
	rm -fr build/web.tar.gz

.PHONY: run build-android build-macos ipa build-web-samehost build-web deploy-web build-dmg build-all build-and-sync-android
.PHONY: build-macos-debug build-macos-debug-berth
