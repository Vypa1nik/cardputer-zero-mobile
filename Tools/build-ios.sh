#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/mc
export CLANG_MODULE_CACHE_PATH="$PWD/build/mc" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/build/mc"
# SwiftTerm ships a build plug-in that records its Git version. Xcode asks to trust it once;
# a script cannot answer, so skip the prompt. Package.resolved pins the reviewed revision.
exec xcodebuild -project ios/CardputerZero.xcodeproj -scheme CardputerZero \
    -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$PWD/build/ios" \
    -onlyUsePackageVersionsFromResolvedFile -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO \
    CLANG_MODULE_CACHE_PATH="$PWD/build/mc" MTL_COMPILER_FLAGS="\"-fmodules-cache-path=$PWD/build/mc\"" build
