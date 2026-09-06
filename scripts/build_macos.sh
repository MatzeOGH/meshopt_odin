#!/usr/bin/env bash
# Build ./meshoptimizer into build/meshopt_macos.a (static, universal arm64+x86_64).
set -euo pipefail
cd "$(dirname "$0")/.."

CXX="${CXX:-clang++}"
CXXFLAGS="-std=c++11 -O3 -DNDEBUG -fno-exceptions -fno-rtti -fno-threadsafe-statics -arch arm64 -arch x86_64 -mmacosx-version-min=11.0"

rm -rf obj && mkdir -p obj build

for f in meshoptimizer/src/*.cpp; do
	echo "compiling $f"
	$CXX $CXXFLAGS -c "$f" -o "obj/$(basename "${f%.cpp}").o"
done

echo "compiling scripts/shim.cpp"
$CXX $CXXFLAGS -c scripts/shim.cpp -o obj/shim.o

# libtool, not ar: it handles universal (fat) objects.
libtool -static -o build/meshopt_macos.a obj/*.o
echo "built build/meshopt_macos.a"
lipo -info build/meshopt_macos.a || true
