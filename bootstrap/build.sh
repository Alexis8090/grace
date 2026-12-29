#!/bin/sh
# bootstrap/build.sh — Zero-Rust Self-Hosted Grace Compiler Bootstrap & Fixed-Point Verifier.
#
# Requirements: ONLY `clang` and `gzip` (NO Rust, NO Cargo, NO Python, NO Node!).
#
# Usage:
#   sh bootstrap/build.sh                  # Build self-hosted `build/grace`
#   sh bootstrap/build.sh --verify         # Build + verify Stage 1 == Stage 2 fixed-point + run tests
#   sh bootstrap/build.sh --cross-macos-x86_64  # Build macOS x86_64 release binary via clang -arch x86_64

set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$ROOT"

VERIFY=0
CROSS_MACOS_X64=0
CROSS_WIN_X64=0
for arg in "$@"; do
    case "$arg" in
        --verify) VERIFY=1 ;;
        --cross-macos-x86_64) CROSS_MACOS_X64=1 ;;
        --cross-windows-x86_64) CROSS_WIN_X64=1 ;;
        -h|--help)
            echo "usage: sh bootstrap/build.sh [--verify] [--cross-macos-x86_64] [--cross-windows-x86_64]"
            exit 0
            ;;
        *)
            echo "error: unknown flag: $arg" >&2
            exit 1
            ;;
    esac
done

OS="$(uname -s)"
ARCH="$(uname -m)"
mkdir -p build

RT_FILES="runtime/core.c runtime/swisstable.c runtime/sort_crypto_enc.c runtime/text_json_sys.c runtime/web_http.c runtime/sys_cli.c runtime/toml_yaml.c runtime/ui_core.c runtime/ui_gtk4.c runtime/ui_appkit.c runtime/ui_web.c"

RT_ARCH_FLAGS=""
if [ "$ARCH" = "x86_64" ] && [ "$CROSS_MACOS_X64" = "0" ]; then
    RT_ARCH_FLAGS="-march=x86-64-v3"
elif [ "$ARCH" = "arm64" ] || [ "$ARCH" = "aarch64" ]; then
    if [ "$OS" = "Darwin" ]; then
        RT_ARCH_FLAGS="-mcpu=apple-m1"
    fi
fi

LD_GC_FLAGS="-Wl,--gc-sections"
LINK_SYS_FLAGS="-pthread -ldl -lm"
PIC_FLAG="-fPIC"
if [ "$OS" = "Darwin" ]; then
    LD_GC_FLAGS="-Wl,-dead_strip"
    LINK_SYS_FLAGS="-pthread"
fi
case "$OS" in
    MINGW*|MSYS*|CYGWIN*)
        LINK_SYS_FLAGS="-lws2_32"
        PIC_FLAG=""
        ;;
esac

sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

echo "==> [1/3] Compiling Grace C/SIMD runtime (clang -O3)..."
cat $RT_FILES | clang -O3 $RT_ARCH_FLAGS $PIC_FLAG -ffunction-sections -fdata-sections -c -x c - -o build/grace_rt.o

echo "==> [2/3] Bootstrapping Stage-0 compiler from portable LLVM IR (zero Rust)..."
gzip -dc bootstrap/grace_stage0.ll.gz | clang -O2 -Wno-override-module $LD_GC_FLAGS $LINK_SYS_FLAGS -x ir - -x none build/grace_rt.o -o build/grace-stage0
./build/grace-stage0 --version

echo "==> [3/3] Self-compiling Stage-1 build/grace from compiler/main.grace..."
GRACE_NO_CACHE=1 ./build/grace-stage0 build compiler/main.grace --release -o build/grace
./build/grace --version

if [ "$CROSS_MACOS_X64" = "1" ]; then
    echo "==> Cross-compiling x86_64-apple-darwin binary..."
    GRACE_NO_CACHE=1 ./build/grace build compiler/main.grace --target macos-x64 --release -o build/grace-x86_64-apple-darwin
    file build/grace-x86_64-apple-darwin
fi

if [ "$CROSS_WIN_X64" = "1" ]; then
    echo "==> Cross-compiling x86_64-pc-windows-gnu binary (grace.exe)..."
    GRACE_NO_CACHE=1 ./build/grace build compiler/main.grace --target windows-x64 --release -o build/grace-x86_64-pc-windows-gnu.exe
    file build/grace-x86_64-pc-windows-gnu.exe
fi

if [ "$VERIFY" = "1" ]; then
    echo "==> Verifying Stage-1 == Stage-2 bit-for-bit fixed-point bootstrap..."
    GRACE_NO_CACHE=1 ./build/grace build compiler/main.grace --release -o build/grace-stage2
    ./build/grace build compiler/main.grace --emit-ir -o build/stage1.ll
    ./build/grace-stage2 build compiler/main.grace --emit-ir -o build/stage2.ll

    H_IR1="$(sha256_file build/stage1.ll)"
    H_IR2="$(sha256_file build/stage2.ll)"
    H_BIN1="$(sha256_file build/grace)"
    H_BIN2="$(sha256_file build/grace-stage2)"

    echo "  stage1.ll     : $H_IR1"
    echo "  stage2.ll     : $H_IR2"
    echo "  build/grace   : $H_BIN1"
    echo "  grace-stage2  : $H_BIN2"

    if [ "$H_IR1" != "$H_IR2" ]; then
        echo "ERROR: Stage-1 and Stage-2 LLVM IR diverged!" >&2
        exit 1
    fi
    if [ "$OS" != "Darwin" ]; then
        if [ "$H_BIN1" != "$H_BIN2" ]; then
            echo "ERROR: Stage-1 and Stage-2 binaries diverged!" >&2
            exit 1
        fi
        echo "  FIXED POINT VERIFIED (bit-for-bit identical IR and ELF binary!)"
    else
        ./build/grace-stage2 --version >/dev/null
        echo "  FIXED POINT VERIFIED (bit-for-bit identical IR; Mach-O embeds per-link LC_UUID/codesign)"
    fi

    echo "==> Running full Grace-native test suites..."
    GRACE_TEST_BIN="$ROOT/build/grace" ./build/grace test tests/compiler_tests.grace
    GRACE_TEST_BIN="$ROOT/build/grace" ./build/grace test tests/stdlib_tests.grace
    GRACE_TEST_BIN="$ROOT/build/grace" ./build/grace test tests/view_dsl_tests.grace
    GRACE_TEST_BIN="$ROOT/build/grace" ./build/grace test tests/day_to_day_tests.grace
    GRACE_TEST_BIN="$ROOT/build/grace" ./build/grace test tests/toml_yaml_tests.grace
    GRACE_TEST_BIN="$ROOT/build/grace" ./build/grace test tests/systems_core_tests.grace
    GRACE_TEST_BIN="$ROOT/build/grace" ./build/grace test tests/native_ui_tests.grace
    GRACE_TEST_BIN="$ROOT/build/grace" ./build/grace test tests/ann_tests.grace
    GRACE_TEST_BIN="$ROOT/build/grace" ./build/grace test tests/gguf_tests.grace
    ./build/grace test examples/wasm_math.grace
    ./build/grace test examples/ui_and_web_dsl.grace
    ./build/grace test examples/deterministic_sim.grace
    ./build/grace test examples/tailcall_vm.grace
    ./build/grace test bench/grace/det_race_1000.grace

    echo "==> Verifying live web API server, CLI grep tool, SIMD TOML parser & local AI engine..."
    ./build/grace run examples/web_api_server.grace -- --self-test
    ./build/grace run examples/deterministic_sim.grace >/dev/null
    ./build/grace run examples/tailcall_vm.grace >/dev/null
    ./build/grace run examples/simd_toml_parser.grace >/dev/null
    ./build/grace run examples/local_ai_engine.grace >/dev/null
    printf "alpha\ngrace-fast\nbeta\n" | ./build/grace run examples/cli_grep_tool.grace -- -n "grace-[a-z]+" | grep -q "2:grace-fast"

    echo "==> Verifying all 9 examples & all 31 stdlib modules..."
    for f in examples/*.grace std/*.grace; do
        ./build/grace check "$f" >/dev/null
    done
    echo "  ALL TESTS, EXAMPLES (9/9), AND STDLIB MODULES (31/31) PASSED!"
fi

echo "done: build/grace"
