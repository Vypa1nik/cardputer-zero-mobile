#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/mc
export CLANG_MODULE_CACHE_PATH="$PWD/build/mc" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/build/mc"
exec xcodebuild -project ios/CardputerZero.xcodeproj -scheme CardputerZero \
    -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$PWD/build/ios" \
    -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO \
    CLANG_MODULE_CACHE_PATH="$PWD/build/mc" build
