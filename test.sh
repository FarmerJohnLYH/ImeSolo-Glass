#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build
for test in refine live core capture/sim long;do
  dest=build/$(basename "$test")
  g++ -O2 -std=c++17 -Itests/capture -Isrc tests/$test.cpp -o "$dest"
  "$dest"
done
