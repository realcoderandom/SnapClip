.PHONY: build test icon app release run clean xcode

XCODE_DEV_DIR := $(shell [ -d /Applications/Xcode.app/Contents/Developer ] && echo /Applications/Xcode.app/Contents/Developer)
ENV_PREFIX := $(if $(XCODE_DEV_DIR),DEVELOPER_DIR=$(XCODE_DEV_DIR),)

build:
	$(ENV_PREFIX) swift build

test:
	$(ENV_PREFIX) swift test

icon:
	$(ENV_PREFIX) swift scripts/generate_app_icon.swift

app:
	./scripts/bundle_app.sh debug

release:
	./scripts/bundle_app.sh release

run: app
	open build/SnapClip.app

xcode:
	open SnapClip.xcodeproj

clean:
	$(ENV_PREFIX) swift package clean
	rm -rf build .build
