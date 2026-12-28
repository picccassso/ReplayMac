#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_NAME="ReplayCap" # SwiftPM product name, shared by both variants
INFO_PLIST="$ROOT_DIR/Resources/Info.plist"
ENTITLEMENTS="$ROOT_DIR/Resources/ReplayCap.dev.entitlements"
ICON_PATH="$ROOT_DIR/Resources/ReplayCap.icns"

# Direct/GitHub builds are branded ReplayMac; --appstore builds keep the
# canonical ReplayCap identity (App Review Guideline 5.2.5 forbids "Mac"
# in App Store app names).
#
# --appstore: Mac App Store variant — compiles out the GitHub update checker
# (-DAPPSTORE) and signs with the App Store entitlements (no network client).
# Local testing only; the actual MAS submission still needs Distribution
# signing and a provisioning profile via Xcode/Transporter.
APP_NAME="ReplayMac"
APPSTORE_FLAG=""
BUILD_CONFIG="release"
SKIP_INITIAL_BUILD=false
# Universal (arm64 + x86_64) so the app runs on Intel Macs too. Rosetta does
# not help here — it translates Intel to ARM, not the reverse — so an Intel
# Mac needs a real x86_64 slice. Multi-arch builds land in
# .build/apple/Products/Release rather than the per-arch directory.
ARCH_FLAGS="--arch arm64 --arch x86_64"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --appstore)
      APP_NAME="ReplayCap"
      APPSTORE_FLAG="-Xswiftc -DAPPSTORE"
      ENTITLEMENTS="$ROOT_DIR/Resources/ReplayCap.appstore.entitlements"
      printf 'Building Mac App Store variant (update checker disabled).\n'
      ;;
    --debug)
      BUILD_CONFIG="debug"
      ;;
    --native-arch)
      ARCH_FLAGS=""
      ;;
    --skip-build)
      SKIP_INITIAL_BUILD=true
      ;;
    -h|--help)
      cat <<'EOF'
Usage: ./build-app.sh [--appstore] [--debug] [--native-arch] [--skip-build]

  --appstore     Build the Mac App Store variant (ReplayCap, -DAPPSTORE).
  --debug        Build using the debug configuration instead of release.
  --native-arch  Build only for the host architecture instead of universal.
  --skip-build   Skip the initial swift build if the binary is already built.
EOF
      exit 0
      ;;
    *)
      printf 'Unknown option: %s\n' "$1" >&2
      exit 2
      ;;
  esac
  shift
done

# SDK_VERSION is used by vtool to stamp linked platform metadata onto the binary
SDK_VERSION="${REPLAYMAC_SDK_VERSION:-$(xcrun --sdk macosx --show-sdk-version)}"
if [ "${SDK_VERSION%%.*}" -lt 26 ]; then
  printf 'Xcode 26 or later with a macOS 26+ SDK is required.\n' >&2
  exit 1
fi
# Allow local review builds alongside an app that is currently running.
APP_DIR="${REPLAYMAC_BUILD_OUTPUT_DIR:-$ROOT_DIR/dist}/${APP_NAME}.app"
SCRATCH_DIR="${REPLAYMAC_SCRATCH_PATH:-$ROOT_DIR/.build}"
if [ -z "${REPLAYMAC_SCRATCH_PATH:-}" ] && [ -d "$SCRATCH_DIR" ] && [ -n "$(find "$SCRATCH_DIR" ! -user "$(id -u)" -print -quit 2>/dev/null)" ]; then
  SCRATCH_DIR="$ROOT_DIR/.build-uid-$(id -u)"
fi
SCRATCH_FLAGS="--scratch-path $SCRATCH_DIR"

# If run under sudo, restore user ownership on exit so future non-sudo builds never hit permission errors.
if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_UID:-}" ]; then
  trap 'chown -R "${SUDO_UID}:${SUDO_GID:-20}" "$ROOT_DIR/.build"* "$ROOT_DIR/dist" 2>/dev/null || true' EXIT
fi

resolve_signing_identity() {
  if [ -n "${SIGNING_IDENTITY:-}" ]; then
    printf '%s\n' "$SIGNING_IDENTITY"
    return
  fi

  local identities line identity
  identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"

  while IFS= read -r line; do
    case "$line" in
      *"Developer ID Application:"*)
        identity="${line#*\"}"
        identity="${identity%\"*}"
        printf '%s\n' "$identity"
        return
        ;;
    esac
  done <<< "$identities"

  while IFS= read -r line; do
    case "$line" in
      *"Apple Development:"*)
        identity="${line#*\"}"
        identity="${identity%\"*}"
        printf '%s\n' "$identity"
        return
        ;;
    esac
  done <<< "$identities"

  printf '%s\n' "-"
}

SIGN_IDENTITY="$(resolve_signing_identity)"

if [ "$SIGN_IDENTITY" = "-" ]; then
  printf 'Warning: No Apple Development certificate found; using ad-hoc signing. macOS may ask for screen/audio permission repeatedly after rebuilds.\n'
else
  printf 'Using signing identity: %s\n' "$SIGN_IDENTITY"
fi

if [ "$SKIP_INITIAL_BUILD" = false ]; then
  # Build once so SPM generates resource bundle accessors
  # shellcheck disable=SC2086  # Build flag lists are intentionally word-split
  swift build -c "$BUILD_CONFIG" --package-path "$ROOT_DIR" $SCRATCH_FLAGS $ARCH_FLAGS $APPSTORE_FLAG
fi

# Patch generated accessors to load bundles from Contents/Resources
# instead of the app root, which avoids breaking code signing.
#
# This is a no-op while ARCH_FLAGS is set: passing --arch switches SwiftPM to
# the Xcode build system, whose generated accessor already searches
# Bundle.main.resourceURL (= Contents/Resources) before falling back to the
# bundle root, and which builds under .build/apple/ rather than the per-arch
# directories globbed below. Kept as a guard for thin builds (empty
# ARCH_FLAGS), where the native build system emits the naive
# Bundle.main.bundleURL form that does need patching.
PATCHED_ACCESSOR=false
for accessor in "$SCRATCH_DIR"/*-apple-macosx/"$BUILD_CONFIG"/*.build/DerivedSources/resource_bundle_accessor.swift; do
  if [ -f "$accessor" ] && grep -q 'Bundle\.main\.bundleURL\.appendingPathComponent("[^"/]*\.bundle")' "$accessor"; then
    sed -i '' 's|Bundle\.main\.bundleURL\.appendingPathComponent("\([^"/]*\.bundle\)")|Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/\1")|g' "$accessor"
    PATCHED_ACCESSOR=true
  fi
done

# Only rebuild if a generated accessor was actually patched
if [ "$PATCHED_ACCESSOR" = true ]; then
  # shellcheck disable=SC2086
  swift build -c "$BUILD_CONFIG" --package-path "$ROOT_DIR" $SCRATCH_FLAGS $ARCH_FLAGS $APPSTORE_FLAG
fi

# ARCH_FLAGS must be repeated when calling swift build --show-bin-path: without
# them SwiftPM reports the per-arch path instead of the universal binary path.
# For native thin builds, resolve the SwiftPM config symlink directly to avoid
# a redundant manifest evaluation.
if [ -z "$ARCH_FLAGS" ] && [ -x "$SCRATCH_DIR/$BUILD_CONFIG/$BIN_NAME" ]; then
  BIN_DIR="$(cd "$SCRATCH_DIR/$BUILD_CONFIG" && pwd -P)"
else
  # shellcheck disable=SC2086
  BIN_DIR="$(swift build -c "$BUILD_CONFIG" --show-bin-path --package-path "$ROOT_DIR" $SCRATCH_FLAGS $ARCH_FLAGS)"
fi
BIN_PATH="$BIN_DIR/$BIN_NAME"

if [ -d "$APP_DIR" ] && ! rm -rf "$APP_DIR" 2>/dev/null; then
  if ! mv "$APP_DIR" "$(dirname "$APP_DIR")/.${APP_NAME}-stale-$$" 2>/dev/null; then
    APP_DIR="$(dirname "$APP_DIR")/latest/${APP_NAME}.app"
    rm -rf "$APP_DIR"
  fi
fi
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$APP_DIR/Contents/Frameworks"

cp "$INFO_PLIST" "$APP_DIR/Contents/Info.plist"
# Rebrand the canonical (ReplayCap) plist for the direct build: bundle name,
# executable, icon file, and user-facing usage descriptions. The bundle
# identifier (com.replaymac.app) contains no "ReplayCap" and is untouched.
if [ "$APP_NAME" != "ReplayCap" ]; then
  sed -i '' "s/ReplayCap/${APP_NAME}/g" "$APP_DIR/Contents/Info.plist"
fi
# Compile localized Info.plist permission prompts into Contents/Resources/*.lproj
# and apply the same direct-build rebranding.
if [ -f "$ROOT_DIR/Resources/InfoPlist.xcstrings" ]; then
  xcrun xcstringstool compile "$ROOT_DIR/Resources/InfoPlist.xcstrings" --output-directory "$APP_DIR/Contents/Resources"
  if [ "$APP_NAME" != "ReplayCap" ]; then
    for infoplist_strings in "$APP_DIR/Contents/Resources"/*.lproj/InfoPlist.strings; do
      if [ -f "$infoplist_strings" ]; then
        sed -i '' "s/ReplayCap/${APP_NAME}/g" "$infoplist_strings"
      fi
    done
  fi
fi
# Apple privacy manifest (required for App Store submissions since May 2024);
# ships in Contents/Resources for both direct and --appstore builds, before codesign.
cp "$ROOT_DIR/Resources/PrivacyInfo.xcprivacy" "$APP_DIR/Contents/Resources/PrivacyInfo.xcprivacy"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/$APP_NAME"
chmod +x "$APP_DIR/Contents/MacOS/$APP_NAME"

# Explicit platform metadata opts into native Liquid Glass while retaining macOS 15
vtool -set-build-version macos 15.0 "$SDK_VERSION" -replace -output "$APP_DIR/Contents/MacOS/$APP_NAME" "$APP_DIR/Contents/MacOS/$APP_NAME"

if [ -f "$ICON_PATH" ]; then
  cp "$ICON_PATH" "$APP_DIR/Contents/Resources/${APP_NAME}.icns"
fi

# Ensure @executable_path/../Frameworks is in the binary rpath
if ! otool -l "$APP_DIR/Contents/MacOS/$APP_NAME" | awk '/cmd LC_RPATH/{getline; getline; print $2}' | grep -F '@executable_path/../Frameworks' >/dev/null; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP_DIR/Contents/MacOS/$APP_NAME"
fi

# Strip baked-in Xcode toolchain rpaths so the binary never relies on a local Xcode install
while IFS= read -r rpath_to_delete; do
  if [ -n "$rpath_to_delete" ]; then
    printf 'Removing build toolchain rpath: %s\n' "$rpath_to_delete"
    install_name_tool -delete_rpath "$rpath_to_delete" "$APP_DIR/Contents/MacOS/$APP_NAME"
  fi
done < <(otool -l "$APP_DIR/Contents/MacOS/$APP_NAME" | awk '/cmd LC_RPATH/{getline; getline; print $2}' | grep -E '/Applications/Xcode|/Developer|/Toolchains' | sort -u)

# Verify all toolchain rpaths were successfully removed
remaining_toolchain_rpaths="$(otool -l "$APP_DIR/Contents/MacOS/$APP_NAME" | awk '/cmd LC_RPATH/{getline; getline; print $2}' | grep -E '/Applications/Xcode|/Developer|/Toolchains' || true)"
if [ -n "$remaining_toolchain_rpaths" ]; then
  printf 'Error: Failed to strip toolchain rpath(s) from binary:\n%s\n' "$remaining_toolchain_rpaths" >&2
  exit 1
fi

# Embed required Swift compatibility libraries from the toolchain (respecting DEVELOPER_DIR)
SWIFT_BIN="$(xcrun --find swift 2>/dev/null || true)"
if [ -n "$SWIFT_BIN" ]; then
  TOOLCHAIN_DIR="$(cd "$(dirname "$SWIFT_BIN")/../.." && pwd)"
else
  DEVELOPER_DIR_RESOLVED="${DEVELOPER_DIR:-$(xcode-select -p)}"
  TOOLCHAIN_DIR="$DEVELOPER_DIR_RESOLVED/Toolchains/XcodeDefault.xctoolchain"
fi
while IFS= read -r rpath_lib; do
  if [ -n "$rpath_lib" ]; then
    lib_name="$(basename "$rpath_lib")"
    compat_path="$(find "$TOOLCHAIN_DIR" -path "*/macosx/$lib_name" -print -quit)"
    if [ -n "$compat_path" ] && [ -f "$compat_path" ]; then
      printf 'Embedding Swift compatibility library: %s\n' "$lib_name"
      cp "$compat_path" "$APP_DIR/Contents/Frameworks/$lib_name"
      chmod 644 "$APP_DIR/Contents/Frameworks/$lib_name"
    fi
  fi
done < <(otool -l "$APP_DIR/Contents/MacOS/$APP_NAME" | awk '/cmd LC_LOAD_DYLIB/{getline; getline; print $2}' | grep '^@rpath/' | sort -u)

# Verify all required non-weak @rpath dependencies exist inside the bundle
missing_dylibs=0
while IFS= read -r required_rpath_lib; do
  if [ -n "$required_rpath_lib" ]; then
    lib_name="$(basename "$required_rpath_lib")"
    if [ ! -f "$APP_DIR/Contents/Frameworks/$lib_name" ]; then
      printf 'Error: Required dylib %s is missing from %s/Contents/Frameworks!\n' "$lib_name" "$APP_DIR" >&2
      missing_dylibs=$((missing_dylibs + 1))
    fi
  fi
done < <(otool -l "$APP_DIR/Contents/MacOS/$APP_NAME" | awk '/cmd LC_LOAD_DYLIB/{getline; getline; print $2}' | grep '^@rpath/' | sort -u)

if [ "$missing_dylibs" -gt 0 ]; then
  printf 'Build failed: %d required @rpath dylib(s) are missing from the app bundle.\n' "$missing_dylibs" >&2
  exit 1
fi

# Clean up empty Frameworks directory if no libraries were needed
if [ -d "$APP_DIR/Contents/Frameworks" ] && [ -z "$(ls -A "$APP_DIR/Contents/Frameworks")" ]; then
  rmdir "$APP_DIR/Contents/Frameworks"
fi

# Copy SPM resource bundles into Contents/Resources so they are sealed by codesign
for bundle in "$BIN_DIR"/*.bundle; do
  if [ -d "$bundle" ]; then
    dest_bundle="$APP_DIR/Contents/Resources/$(basename "$bundle")"
    cp -R "$bundle" "$dest_bundle"

    # Native llbuild SwiftPM copies .xcstrings raw instead of compiling them.
    # Compile any uncompiled catalogs in place so Bundle.module resolves
    # translations identically on Xcode 26 (llbuild) and Xcode 27 / Xcode.
    bundle_res_dir="$dest_bundle"
    if [ -d "$dest_bundle/Contents/Resources" ]; then
      bundle_res_dir="$dest_bundle/Contents/Resources"
    fi
    while IFS= read -r xcstrings_file; do
      if [ -n "$xcstrings_file" ]; then
        xcrun xcstringstool compile "$xcstrings_file" --output-directory "$bundle_res_dir"
        rm -f "$xcstrings_file"
      fi
    done < <(find "$dest_bundle" -name '*.xcstrings' -type f)

    # Mirror the localization bundle's .lproj directories into the main app
    # bundle so macOS advertises every catalog language to the system.
    if [ "$(basename "$dest_bundle")" = "${BIN_NAME}_Localization.bundle" ]; then
      while IFS= read -r lproj_dir; do
        if [ -n "$lproj_dir" ]; then
          mkdir -p "$APP_DIR/Contents/Resources/$(basename "$lproj_dir")"
        fi
      done < <(find "$dest_bundle" -name '*.lproj' -type d)
    fi
  fi
done

# Hardened runtime + secure timestamp are required for notarization.
# Ad-hoc signatures support neither, so only add them for real identities.
HARDENING_FLAGS=""
if [ "$SIGN_IDENTITY" != "-" ]; then
  HARDENING_FLAGS="--options runtime --timestamp"
fi

# Sign embedded frameworks first, from the inside out
if [ -d "$APP_DIR/Contents/Frameworks" ]; then
  for dylib in "$APP_DIR/Contents/Frameworks"/*.dylib; do
    if [ -f "$dylib" ]; then
      # shellcheck disable=SC2086
      codesign --force $HARDENING_FLAGS --sign "$SIGN_IDENTITY" "$dylib"
    fi
  done
fi

# shellcheck disable=SC2086  # HARDENING_FLAGS intentionally word-splits
codesign --force --deep $HARDENING_FLAGS --sign "$SIGN_IDENTITY" --entitlements "$ENTITLEMENTS" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

printf "Built app: %s\n" "$APP_DIR"
