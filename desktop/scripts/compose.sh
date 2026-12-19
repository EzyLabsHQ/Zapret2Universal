#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/composer
xcrun actool macos/icon/AppIcon.icon --compile build/composer --target-device mac --platform macosx --enable-on-demand-resources NO --bundle-identifier io.github.zapret2mac.app --minimum-deployment-target 14.0 --app-icon AppIcon --output-partial-info-plist build/composer.plist --output-format human-readable-text --warnings --errors
