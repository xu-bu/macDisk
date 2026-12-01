# DiskMeter

macOS menu bar app: ring icon with disk-used %. Hover or click to see live disk read/write speed.

Download the latest `DiskMeter-macos.zip` from Releases, unzip, then:

    xattr -d com.apple.quarantine DiskMeter && ./DiskMeter

Build: `swiftc -O DiskMeter.swift -o DiskMeter`
