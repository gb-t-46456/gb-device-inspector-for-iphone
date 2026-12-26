#!/bin/sh
set -e

# Xcode Cloud builds the iOS app target from GBDeviceInspector.xcodeproj.
# This app has no Package.swift because it imports UIKit / AVFoundation;
# the shared protocol stack and controller engine live in gb-core-swift.
exit 0
