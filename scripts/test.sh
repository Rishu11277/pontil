#!/bin/bash
# Runs the tests that drive real windows. Pontil opens and closes by itself for a few minutes. Give names to run only those tests.
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p build; rm -f build/tested
ONLY=(); for name in "$@"; do ONLY+=("-only-testing:PontilTests/BrowserTests/$name()"); done
python3 AppTests/serve.py > build/site.log 2>&1 &
SITE=$!
echo "Testing in real windows..."
TEST_RUNNER_PONTIL_DEMO=/tmp/pontil-tests TEST_RUNNER_PONTIL_SITE=http://localhost:8080 \
  xcodebuild test -project Pontil.xcodeproj -scheme Pontil -destination 'platform=macOS,arch=arm64' -derivedDataPath build/xcode \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -default-test-execution-time-allowance 90 ${ONLY[@]+"${ONLY[@]}"} > build/test.log 2>&1
kill $SITE
grep -aE "✘|✔ Test run|error:" build/test.log | sort -u | tail -8
date > build/tested
