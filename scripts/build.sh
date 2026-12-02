#!/bin/bash
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$TASK_ROOT"
xcodebuild -project BendMac.xcodeproj -scheme FoldUtility -configuration Release \
  -derivedDataPath build CODE_SIGN_IDENTITY=- build
codesign --verify --strict build/Build/Products/Release/FoldUtility.app
