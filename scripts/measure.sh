#!/bin/bash
# Compares Pontil before and after the latest changes, Safari and Chrome: how fast they open, how fast pages load and how
# much memory five sites take. It takes about ten minutes. Please leave the Mac alone while windows open and close.
cd "$(dirname "$0")/.." || exit 1
mkdir -p build/measure; rm -f build/measured
if [ ! -f build/measure/before.json ]; then
  echo "1 of 3: measuring the Pontil you have now, then Chrome and Safari (about six minutes)..."
  python3 scripts/measure.py before 2>&1 | tee build/measure/before.log
fi
echo "2 of 3: the new Pontil"
bash scripts/build.sh
if ! grep -q "BUILD SUCCEEDED" build/build.log; then date > build/measured; exit 1; fi
echo "3 of 3: measuring the new Pontil (about two minutes)..."
sleep 5
python3 scripts/measure.py after 2>&1 | tee build/measure/after.log
python3 scripts/measure.py table
open /Applications/Pontil.app
date > build/measured
