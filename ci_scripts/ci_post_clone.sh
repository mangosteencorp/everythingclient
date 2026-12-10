#!/bin/bash
set -euo pipefail

cd "$CI_PRIMARY_REPOSITORY_PATH"

# Trust Swift macros and package plugins on headless Xcode Cloud runners (e.g. Swiftfin).
defaults write com.apple.dt.Xcode IDESkipMacroFingerprintValidation -bool YES
defaults write com.apple.dt.Xcode IDESkipPackagePluginFingerprintValidatation -bool YES

# Generate gitignored Build.xcconfig from Xcode Cloud environment variables.
: "${TMDB_API_KEY:?Set TMDB_API_KEY as a secret environment variable in the Xcode Cloud workflow}"
BUNDLE_ID="${PRODUCT_BUNDLE_IDENTIFIER:-com.openmangosteen.everythingclient}"

cat > Rebuild/Rebuild/Build.xcconfig <<EOF
TMDB_API_KEY=${TMDB_API_KEY}
PRODUCT_BUNDLE_IDENTIFIER=${BUNDLE_ID}
EOF

# Generate gitignored PreviewSecrets.swift required by DEBUG / test builds.
sed "s|REPLACE_ME|${TMDB_API_KEY}|" \
  Sources/TMDB_Shared_Backend/Preview/PreviewSecrets.swift.template \
  > Sources/TMDB_Shared_Backend/Preview/PreviewSecrets.swift
