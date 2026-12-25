PROJECT := GBDeviceInspector.xcodeproj
SCHEME := GBDeviceInspector
DESTINATION ?= generic/platform=iOS Simulator

.PHONY: all project check-project build

all: build

# Regenerate the committed Xcode project from project.yml.
project:
	xcodegen generate

check-project: project
	git diff --exit-code -- $(PROJECT)/project.pbxproj project.yml Info.plist

build:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug -destination '$(DESTINATION)' build
