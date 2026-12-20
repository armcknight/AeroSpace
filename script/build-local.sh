#!/usr/bin/env bash
# Build a release AeroSpace.app and aerospace CLI into .local-release for local use (see `make install-local`).
# Unlike build-release.sh, it works with uncommitted changes and skips docs, shell completion,
# validation, packaging and the universal binary.
cd "$(dirname "$0")/.."
source ./script/setup.sh

codesign_identity="aerospace-codesign-certificate"
while test $# -gt 0; do
    case $1 in
        --codesign-identity) codesign_identity="$2"; shift 2;;
        *) echo "Unknown option $1" > /dev/stderr; exit 1 ;;
    esac
done

source ./versions.sh
export SWIFTPM_MACOS_MIN_DEPLOYMENT_TARGET=$MACOS_MIN_DEPLOYMENT_TARGET

out="$PWD/.local-release"
build_version="0.0.0-SNAPSHOT"

./generate.sh

rm -rf "$out" && mkdir "$out"
build_info_file="$out/build-info.txt"
printf '%s\n%s\n%s\n' "$build_version" "$(git rev-parse HEAD)" "$(git rev-parse --short HEAD)" > "$build_info_file"

# CLI
swift_build_cli=(build -c release --product aerospace)
swift "${swift_build_cli[@]}" \
    -Xlinker -sectcreate \
    -Xlinker __TEXT \
    -Xlinker __aero_build \
    -Xlinker "$build_info_file"
cp "$(swift "${swift_build_cli[@]}" --show-bin-path)/aerospace" "$out/aerospace"
codesign -f -s "$codesign_identity" "$out/aerospace"

# App
cd ./xcode
    /usr/bin/xcrun xcodebuild build \
        -scheme AeroSpace \
        -destination "generic/platform=macOS" \
        -configuration Release \
        -derivedDataPath .xcode-build \
        MARKETING_VERSION="$build_version" \
        AEROSPACE_CODE_SIGN_IDENTITY="$codesign_identity" \
        AEROSPACE_BUILD_INFO_LDFLAGS="-sectcreate __TEXT __aero_build $build_info_file" \
        MACOSX_DEPLOYMENT_TARGET="${MACOS_MIN_DEPLOYMENT_TARGET}.0" \
        > "$out/xcodebuild.log" 2>&1 || { tail -50 "$out/xcodebuild.log" > /dev/stderr; exit 1; }
cd -
cp -r xcode/.xcode-build/Build/Products/Release/AeroSpace.app "$out"

codesign -v "$out/AeroSpace.app"
codesign -v "$out/aerospace"
echo
echo "$out/AeroSpace.app"
echo "$out/aerospace"
