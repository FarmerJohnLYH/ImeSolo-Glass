#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build
for test in live core capture/sim capture/worker long;do
  dest=build/$(basename "$test")
  g++ -O2 -pthread -std=c++17 -Itests/capture -Isrc tests/$test.cpp -o "$dest"
  "$dest"
done
