#!/bin/bash
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$TASK_ROOT"
swift test --package-path Packages/FoldCore
xcodebuild -project BendMac.xcodeproj -scheme FoldUtilityTests -configuration Debug \
  -derivedDataPath build CODE_SIGN_IDENTITY=- test
