#!/usr/bin/env bash
# bump-version.sh – bump version string across all places
# Usage: ./scripts/bump-version.sh 1.2.3
# Or for workflow_dispatch from GitHub: pass via env var BUMP_VERSION

set -euo pipefail

VERSION="${1:-${BUMP_VERSION:-}}"
if [ -z "$VERSION" ]; then
  echo "Usage: $0 <version>" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# --- pubspec.yaml (app) ------------------------------------
PUBSPEC="$ROOT/app/pubspec.yaml"
sed -i '' "s/^version: .*/version: ${VERSION}+1/" "$PUBSPEC"
echo "✅ Updated app/pubspec.yaml → version: ${VERSION}"

# --- push-server pyproject.toml ---------------------------
PYPROJECT="$ROOT/push-server/pyproject.toml"
sed -i '' "s/^version = .*/version = \"${VERSION}\"/" "$PYPROJECT"
echo "✅ Updated push-server/pyproject.toml → version = \"${VERSION}\""

# --- CHANGELOG.md (add Unreleased header if missing) ------
CHANGELOG="$ROOT/CHANGELOG.md"
if [ ! -f "$CHANGELOG" ]; then
  cat > "$CHANGELOG" <<EOF
# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

EOF
fi

# Insert new section right after the header
UNRELEASED_HEADER="## [Unreleased]"
NEW_SECTION="## [v$VERSION] - $(date +%Y-%m-%d)

### Added
- Initial release."

if grep -qF "$UNRELEASED_HEADER" "$CHANGELOG"; then
  # Replace the stub Unreleased with actual version section
  sed -i '' "s|## \[Unreleased\]|## [v$VERSION] - $(date +%Y-%m-%d)|" "$CHANGELOG"
else
  sed -i '' "1a\\
## [v$VERSION] - $(date +%Y-%m-%d)\\
\\
### Added\\
- Initial release.\\
" "$CHANGELOG"
fi

echo "✅ Updated CHANGELOG.md"

echo ""
echo "Done. Don't forget to:"
echo "  git add app/pubspec.yaml push-server/pyproject.toml CHANGELOG.md"
echo "  git commit -m \"chore(version): bump to v$VERSION\""
echo "  git tag v$VERSION"
