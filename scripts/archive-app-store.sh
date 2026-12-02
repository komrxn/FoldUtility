#!/bin/bash
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$TASK_ROOT"
SIGNING_ARGS=(-allowProvisioningUpdates)
CHECK_ARGS=(--require-publisher)
if [[ "${1:-}" == --unsigned ]]; then
    SIGNING_ARGS=(CODE_SIGNING_ALLOWED=NO)
    CHECK_ARGS=(--unsigned)
    shift
elif [[ ! -f release/Publisher.xcconfig ]]; then
    echo 'Copy release/Publisher.example.xcconfig to release/Publisher.xcconfig and fill your publisher details first.' >&2
    exit 2
fi
ARCHIVE_DEST="${1:-$TASK_ROOT/build/AppStore/FoldUtility-$(date +%Y%m%d-%H%M%S).xcarchive}"
[[ ! -e "$ARCHIVE_DEST" ]] || { echo 'Choose a new archive path.' >&2; exit 2; }
xcodebuild -project BendMac.xcodeproj -scheme FoldUtilityAppStore -configuration AppStore \
  -destination 'generic/platform=macOS' -derivedDataPath build/AppStoreDerived \
  -archivePath "$ARCHIVE_DEST" "${SIGNING_ARGS[@]}" archive
python3 scripts/app_store.py check-app "$ARCHIVE_DEST/Products/Applications/FoldUtility.app" "${CHECK_ARGS[@]}"
echo "Archive: $ARCHIVE_DEST"
