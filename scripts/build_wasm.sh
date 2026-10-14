#!/usr/bin/env bash
# Build ./meshoptimizer into build/meshopt_wasm.o (wasm32).
# libc comes from Odin's vendor:libc-shim, used as the clang sysroot.
# Output is a relocatable .o, not an .a: Odin turns a foreign .a into wasm
# imports instead of linking it, leaving unresolved symbols.
set -euo pipefail
cd "$(dirname "$0")/.."

CXX="${CXX:-clang++}"
ODIN_ROOT="${ODIN_ROOT:-$(odin root)}"

SYSROOT="$ODIN_ROOT/vendor/libc-shim"
if [ ! -d "$SYSROOT/include" ]; then
	echo "vendor:libc-shim not found at $SYSROOT (is ODIN_ROOT correct?)" >&2
	exit 1
fi

WASM_LD="${WASM_LD:-}"
if [ -z "$WASM_LD" ]; then
	for candidate in wasm-ld wasm-ld-18 /usr/lib/llvm-*/bin/wasm-ld; do
		if command -v "$candidate" >/dev/null 2>&1; then WASM_LD="$candidate"; break; fi
	done
fi
if [ -z "$WASM_LD" ]; then
	echo "wasm-ld not found; install lld (apt-get install lld)" >&2
	exit 1
fi

# gnu++11: libc-shim's stdlib.h uses `typeof`, a GNU extension.
# -DNDEBUG: compile out asserts, so no assert handler is needed from libc-shim.
# -mcpu=mvp: no post-MVP proposals, so the object loads in the widest runtime set.
# -include wasm_libc.h: the float math routines libc-shim lacks (see wasm_shim.cpp).
CXXFLAGS="-std=gnu++11 -O3 -DNDEBUG -DMESHOPTIMIZER_ALLOC_NOCACHE -fno-exceptions -fno-rtti -fno-threadsafe-statics"
CXXFLAGS="$CXXFLAGS --target=wasm32 --sysroot=$SYSROOT -mcpu=mvp"
CXXFLAGS="$CXXFLAGS -include scripts/wasm_libc.h"

rm -rf obj && mkdir -p obj build

for f in meshoptimizer/src/*.cpp; do
	echo "compiling $f"
	$CXX $CXXFLAGS -c "$f" -o "obj/$(basename "${f%.cpp}").o"
done

for f in scripts/shim.cpp scripts/wasm_shim.cpp; do
	echo "compiling $f"
	$CXX $CXXFLAGS -c "$f" -o "obj/$(basename "${f%.cpp}").o"
done

"$WASM_LD" --relocatable obj/*.o -o build/meshopt_wasm.o
echo "built build/meshopt_wasm.o"
