#!/bin/bash
# Tests Pontil's core, then drives real windows for a few minutes. Give names of window tests to run only those.
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p build; rm -f build/tested
if [ $# = 0 ]; then
  echo "1 of 2: testing the core..."
  (cd PontilCore && swift test --skip SyncTests > ../build/core.log 2>&1)
  grep -aE "✘|Test run with|error:" build/core.log | sort -u | tail -5
  echo "2 of 2: testing real windows. Pontil opens and closes by itself..."
fi
ONLY=(); for name in "$@"; do ONLY+=("-only-testing:PontilTests/BrowserTests/$name()"); done
# What an interrupted run left behind would confuse this one.
rm -rf /tmp/pontil-tests
python3 AppTests/serve.py > build/site.log 2>&1 &
SITE=$!
TEST_RUNNER_PONTIL_DEMO=/tmp/pontil-tests TEST_RUNNER_PONTIL_SITE=http://localhost:8080 \
  xcodebuild test -project Pontil.xcodeproj -scheme Pontil -destination 'platform=macOS,arch=arm64' -derivedDataPath build/xcode \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -default-test-execution-time-allowance 90 ${ONLY[@]+"${ONLY[@]}"} > build/test.log 2>&1
kill $SITE
cp /tmp/pontil-tests/translation.txt build/ 2> /dev/null
grep -aE "✘|✔ Test run|error:" build/test.log | sort -u | tail -8
date > build/tested
echo "Done."
