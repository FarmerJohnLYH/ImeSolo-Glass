#!/bin/bash
# MinGW test build only. Use a disposable interactive Windows desktop.
set -eu
cd "$(dirname "$0")/.."
bash build.sh
cxx=${CXX:-i686-w64-mingw32-g++-posix}
opts=(-Os -s -static -municode -std=c++17 -Wall -Wextra -DUNICODE -D_UNICODE -DNOMINMAX -DWIN32_LEAN_AND_MEAN -D_WIN32_WINNT=0x0A00 -Isrc)
mkdir -p build/replay
"$cxx" "${opts[@]}" -DIMESOLO_WAV_TEST -include tests/replay.hpp -mwindows src/stream_ui.cpp build/local.o -lgdiplus -o build/replay/ImeSolo.exe -lcrypt32 -lwinmm -limm32 -luser32 -lgdi32 -ladvapi32 -lshell32 -lole32 -loleaut32 -luuid
"$cxx" "${opts[@]}" tests/focus.cpp -o build/replay/focus.exe -luser32
"$cxx" "${opts[@]}" tests/update.cpp -o build/UpdateTest.exe -lcrypt32
"$cxx" "${opts[@]}" tests/window.cpp -o build/UI.exe -lgdiplus -luser32 -lgdi32 -ladvapi32 -lshell32 -lole32 -loleaut32 -luuid
