.PHONY: build test test-updates setup-updates icon app release dmg dmg-all run clean-cache clean xcode

XCODE_DEV_DIR := $(shell [ -d /Applications/Xcode.app/Contents/Developer ] && echo /Applications/Xcode.app/Contents/Developer)
ENV_PREFIX := $(if $(XCODE_DEV_DIR),DEVELOPER_DIR=$(XCODE_DEV_DIR),)

build:
	$(ENV_PREFIX) swift build

test:
	$(ENV_PREFIX) swift test

test-updates:
	$(ENV_PREFIX) ./scripts/test_updates.sh

setup-updates:
	$(ENV_PREFIX) ./scripts/setup_updates.sh

icon:
	$(ENV_PREFIX) swift scripts/generate_app_icon.swift

app:
	./scripts/bundle_app.sh debug

release:
	./scripts/bundle_app.sh release

dmg:
	./scripts/package_dmg.sh

dmg-all:
	./scripts/package_dmg.sh arm64
	./scripts/package_dmg.sh x86_64

run:
	SNAPCLIP_RUN=1 ./scripts/bundle_app.sh debug

xcode:
	open SnapClip.xcodeproj

clean-cache:
	$(ENV_PREFIX) swift package clean
	rm -rf .build

clean: clean-cache
	rm -rf build
