#!/bin/bash
set -eu
mkdir -p build
python3 tools/embed_skin.py
i686-w64-mingw32-windres --preprocessor="${CC:-i686-w64-mingw32-gcc-posix}" --preprocessor-arg=-E --preprocessor-arg=-xc --preprocessor-arg=-DRC_INVOKED build/art.rc build/art.o
"${CXX:-i686-w64-mingw32-g++-posix}" -Os -s -static -municode -std=c++17 -Wall -Wextra -DUNICODE -D_UNICODE -DNOMINMAX -DWIN32_LEAN_AND_MEAN -D_WIN32_WINNT=0x0A00 -Isrc -Ibuild -mwindows src/glass_setup.cpp build/art.o -o build/Glass.exe -lcrypt32 -luser32 -lshell32 -lole32 -luuid
