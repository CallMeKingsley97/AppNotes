#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

# Run ./build.sh first so these checks also validate the bundled translations.
mkdir -p Build/Tests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/Preferences.swift Tests/PreferencesTests.swift \
  -o Build/Tests/PreferencesTests
Build/Tests/PreferencesTests "$PWD/Build/AppNotes.app"
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/AppVersion.swift Sources/AppleRequestQueue.swift Sources/Models.swift Sources/AppDetails.swift Tests/DetailsFixtures.swift Tests/AppDetailsTests.swift \
  -o Build/Tests/AppDetailsTests
Build/Tests/AppDetailsTests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/Models.swift Tests/CustomCategoryTests.swift \
  -o Build/Tests/CustomCategoryTests
Build/Tests/CustomCategoryTests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/AppVersion.swift Sources/AppleRequestQueue.swift Sources/Models.swift Sources/Preferences.swift Sources/ManualImport.swift Tests/ManualImportTests.swift \
  -o Build/Tests/ManualImportTests
Build/Tests/ManualImportTests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/AppVersion.swift Sources/AppleRequestQueue.swift Sources/Models.swift Sources/AppDetails.swift \
  Sources/PriceModels.swift Sources/PriceClient.swift Sources/PriceMonitorStore.swift \
  Tests/DetailsFixtures.swift Tests/PriceFixtures.swift Tests/PriceMonitoringTests.swift \
  -o Build/Tests/PriceMonitoringTests
Build/Tests/PriceMonitoringTests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/AppVersion.swift Sources/AppleRequestQueue.swift Sources/Models.swift Sources/AppDetails.swift \
  Sources/PriceModels.swift Sources/PriceClient.swift Sources/PriceMonitorStore.swift \
  Tests/DetailsFixtures.swift Tests/PriceFixtures.swift Tests/MonitorReliabilityTests.swift \
  -o Build/Tests/MonitorReliabilityTests
Build/Tests/MonitorReliabilityTests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/SearchEngine.swift Sources/Models.swift Tests/SearchEngineTests.swift \
  -o Build/Tests/SearchEngineTests
Build/Tests/SearchEngineTests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/SearchEngine.swift Sources/DescriptionIndex.swift Sources/AppVersion.swift Sources/AppleRequestQueue.swift \
  Sources/Models.swift Sources/Preferences.swift Sources/AppDetails.swift \
  Tests/DetailsFixtures.swift Tests/DescriptionIndexTests.swift \
  -o Build/Tests/DescriptionIndexTests
Build/Tests/DescriptionIndexTests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/UpdateVersion.swift Sources/SparkleAppcast.swift Tests/UpdateVersionTests.swift \
  -o Build/Tests/UpdateVersionTests
Build/Tests/UpdateVersionTests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/UpdateVersion.swift Sources/SparkleAppcast.swift Sources/HomebrewClient.swift \
  Sources/UpdateSourceResolver.swift Sources/Models.swift Tests/UpdateSourceTests.swift \
  -o Build/Tests/UpdateSourceTests
Build/Tests/UpdateSourceTests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/UpdateVersion.swift Sources/HomebrewClient.swift Tests/HomebrewClientTests.swift \
  -o Build/Tests/HomebrewClientTests
Build/Tests/HomebrewClientTests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/AppVersion.swift Sources/AppleRequestQueue.swift Sources/UpdateVersion.swift \
  Sources/UpdateNetwork.swift Tests/UpdateNetworkTests.swift \
  -o Build/Tests/UpdateNetworkTests
Build/Tests/UpdateNetworkTests
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path Build/ModuleCache \
  Sources/AppVersion.swift Sources/AppleRequestQueue.swift Sources/Models.swift Sources/UpdateVersion.swift \
  Sources/SparkleAppcast.swift Sources/HomebrewClient.swift Sources/UpdateSourceResolver.swift \
  Sources/UpdateNetwork.swift Sources/UpdateStore.swift Tests/UpdateStoreTests.swift \
  -o Build/Tests/UpdateStoreTests
Build/Tests/UpdateStoreTests
plutil -lint Info.plist Resources/en.lproj/Localizable.strings Resources/zh-Hans.lproj/Localizable.strings
