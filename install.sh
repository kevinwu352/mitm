#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")" && pwd)"
derived_data_dir="$project_dir/build"
app_path="$derived_data_dir/Build/Products/Release/mitm.app"
shared_derived_data_dir="$HOME/Library/Developer/Xcode/DerivedData"
install_path="/Applications/mitm.app"

xcodebuild \
  -project "$project_dir/mitm.xcodeproj" \
  -scheme mitm \
  -configuration Release \
  -derivedDataPath "$derived_data_dir" \
  CODE_SIGNING_ALLOWED=NO \
  build

if [[ ! -d "$app_path" ]]; then
  echo "Build succeeded, but the app was not found at: $app_path" >&2
  exit 1
fi

sudo pkill -9 -x mitm || [[ $? -eq 1 ]]
sudo rm -rf -- "$install_path"
sudo ditto --rsrc --extattr --acl "$app_path" "$install_path"
rm -rf -- "$app_path"
for shared_project_dir in "$shared_derived_data_dir"/mitm-*; do
  [[ -d "$shared_project_dir" ]] || continue
  rm -rf -- "$shared_project_dir/Build/Products/Debug/mitm.app"
done
echo "Installed to $install_path"
