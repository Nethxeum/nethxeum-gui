#!/bin/bash
export PATH="/mingw64/bin:/usr/bin:$PATH"
export PKG_CONFIG_PATH="/mingw64/qt5-static/lib/pkgconfig:/mingw64/lib/pkgconfig"

mkdir -p /c/nethxeum/build/release
cd /c/nethxeum/build/release

cmake \
  -G Ninja \
  -D STATIC=ON \
  -D DEV_MODE=ON \
  -D MANUAL_SUBMODULES=1 \
  -D ARCH=x86-64 \
  -D BUILD_64=ON \
  -D CMAKE_BUILD_TYPE=Release \
  -D BUILD_TAG=win-x64 \
  -D MINGW=ON \
  -D CMAKE_C_COMPILER=gcc \
  -D CMAKE_CXX_COMPILER=g++ \
  -D CMAKE_RC_COMPILER=windres \
  -D CMAKE_CXX_STANDARD=17 \
  -D USE_DEVICE_TREZOR=OFF \
  "-DCMAKE_PREFIX_PATH=C:/msys64/mingw64/qt5-static;C:/msys64/mingw64" \
  /c/nethxeum 2>&1

CMAKE_EXIT=$?
echo "CMake exit code: $CMAKE_EXIT"
if [ $CMAKE_EXIT -eq 0 ]; then
  echo "=== Starting ninja build ==="
  cd /c/nethxeum/build/release
  ninja -j$(nproc) 2>&1
  echo "Ninja exit code: $?"
fi
