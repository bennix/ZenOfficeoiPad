#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
manifest=Native/WorkbookEngine/Cargo.toml
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
cargo build --release --manifest-path "$manifest" --target aarch64-apple-ios
cargo build --release --manifest-path "$manifest" --target aarch64-apple-ios-sim
rm -rf Native/Frameworks/WorkbookEngine.xcframework
xcodebuild -create-xcframework \
  -library Native/WorkbookEngine/target/aarch64-apple-ios/release/libzenoffice_ipad_workbook.a -headers Native/WorkbookEngine/include \
  -library Native/WorkbookEngine/target/aarch64-apple-ios-sim/release/libzenoffice_ipad_workbook.a -headers Native/WorkbookEngine/include \
  -output Native/Frameworks/WorkbookEngine.xcframework
xcodegen generate --spec project.yml
