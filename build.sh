#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build
cxx=${CXX:-i686-w64-mingw32-g++-posix}
cc=${CC:-i686-w64-mingw32-gcc-posix}
flags=(-Os -s -static -municode -std=c++17 -Wall -Wextra -DUNICODE -D_UNICODE -DNOMINMAX -DWIN32_LEAN_AND_MEAN -D_WIN32_WINNT=0x0A00 -Isrc)
for rc in local;do
    i686-w64-mingw32-windres --preprocessor="$cc" --preprocessor-arg=-E --preprocessor-arg=-xc --preprocessor-arg=-DRC_INVOKED -Isrc src/$rc.rc build/$rc.o
done
"$cxx" "${flags[@]}" -mwindows src/stream_ui.cpp build/local.o -lgdiplus -o build/ImeSolo.exe -lcrypt32 -lwinmm -limm32 -luser32 -lgdi32 -ladvapi32 -lshell32 -lole32 -loleaut32 -luuid
bash tools/build_glass.sh
