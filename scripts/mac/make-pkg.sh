#!/bin/bash
# Builds a .pkg that installs gas.app to /Applications and launches it. Builds and signs the app first, unless an already-built app path is given as $1.
set -euo pipefail
cd "$(dirname "$0")/../.."
VERSION=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml | head -1)
ROOT=dist/pkgroot
rm -rf "$ROOT" dist/gas-component.pkg "dist/gas-$VERSION.pkg"
if [ $# -ge 1 ]; then
  APP="$1"
  KEEP_STAGE=1
else
  APP=$(scripts/mac/build-release.sh)
  KEEP_STAGE=0
fi
mkdir -p "$ROOT/Applications"
ditto "$APP" "$ROOT/Applications/gas.app"
echo "→ Creating PKG…" >&2
# Always replace /Applications/gas.app: no relocation onto other copies with the same bundle id,
# and no version check, which silently skips a bundle whose build is not newer.
pkgbuild --analyze --root "$ROOT" dist/component.plist >/dev/null
i=0
while plutil -extract "$i" xml1 -o /dev/null dist/component.plist >/dev/null 2>&1; do
  plutil -replace "$i.BundleIsRelocatable" -bool NO dist/component.plist
  plutil -replace "$i.BundleIsVersionChecked" -bool NO dist/component.plist
  plutil -replace "$i.BundleOverwriteAction" -string upgrade dist/component.plist
  i=$((i + 1))
done
pkgbuild --root "$ROOT" --component-plist dist/component.plist --install-location / \
  --identifier com.gilad.agentusage --version "$VERSION" \
  --scripts scripts/mac/pkg/scripts dist/gas-component.pkg >/dev/null
rm -f dist/component.plist
sed "s/version=\"0.1.0\"/version=\"$VERSION\"/" scripts/mac/pkg/distribution.xml > dist/distribution.xml
productbuild --distribution dist/distribution.xml --resources scripts/mac/pkg/resources \
  --package-path dist "dist/gas-$VERSION.pkg" >/dev/null
if [ "$KEEP_STAGE" = 1 ]; then
  rm -rf "$ROOT" dist/gas-component.pkg dist/distribution.xml
else
  rm -rf "$ROOT" dist/stage dist/gas-component.pkg dist/distribution.xml
fi
echo "dist/gas-$VERSION.pkg"
