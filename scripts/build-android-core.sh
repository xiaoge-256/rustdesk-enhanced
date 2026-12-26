#!/usr/bin/env bash
# Portable Linux/macOS build script for the Android arm64-v8a Rust core (liblibrustdesk.so).
# Requires:
#   - Rust target: rustup target add aarch64-linux-android
#   - cargo-ndk:   cargo install cargo-ndk
#   - ANDROID_NDK_HOME (NDK r28c+ recommended)
#   - VCPKG_ROOT with arm64-android dependencies installed (using repository vcpkg.json)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [ ! -f libs/hbb_common/Cargo.toml ]; then
  echo "ERROR: libs/hbb_common is missing. Run: git submodule update --init --recursive" >&2
  exit 1
fi

: "${ANDROID_NDK_HOME:?Please set ANDROID_NDK_HOME to your Android NDK path}"
: "${VCPKG_ROOT:?Please set VCPKG_ROOT to your vcpkg installation path}"

export VCPKG_ROOT
export ANDROID_NDK_HOME

cargo ndk -t arm64-v8a -p 21 -- build --locked --release --lib --features flutter,hwcodec

CORE_SO="$REPO_ROOT/target/aarch64-linux-android/release/liblibrustdesk.so"
mkdir -p "$REPO_ROOT/flutter/android/app/src/main/jniLibs/arm64-v8a"
cp -f "$CORE_SO" "$REPO_ROOT/flutter/android/app/src/main/jniLibs/arm64-v8a/librustdesk.so"
echo "Built and copied: $CORE_SO"
sha256sum "$CORE_SO"
