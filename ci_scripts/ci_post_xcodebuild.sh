#!/bin/sh
set -e

# Xcode Cloud builds the iOS app target from GBDeviceInspector.xcodeproj.
# This app has no Package.swift because it imports UIKit / AVFoundation;
# the shared protocol stack and controller engine live in gb-t-46456-core-swift.
exit 0
