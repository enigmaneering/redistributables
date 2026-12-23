#!/bin/bash
set -e

# Build script for Naga
# Outputs a relocatable package with the Naga CLI binary

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${BUILD_DIR:-$SCRIPT_DIR/../build}"
OUTPUT_DIR="${OUTPUT_DIR:-$SCRIPT_DIR/../output}"

# Query GitHub for latest wgpu release if not specified
# Naga is now part of the wgpu project
if [ -z "$NAGA_VERSION" ]; then
    echo "Querying GitHub for latest wgpu release..."
    ANSWER=$(curl -s --retry 3 ${GH_TOKEN:+-H "Authorization: token $GH_TOKEN"} https://api.github.com/repos/gfx-rs/wgpu/releases/latest) || true
    NAGA_VERSION=$(printf '%s\n' "$ANSWER" | sed -n -E 's/.*"tag_name": "([^"]+)".*/\1/p')
    if [ -z "$NAGA_VERSION" ]; then
        # No stand-in version: an answer without a tag used to build
        # v28.0.0 and leave the leg green, at a tag whose license
        # verify-licenses had not hashed.
        echo "::error::could not determine the latest wgpu release: GitHub's API answered without a tag_name. To build a named tag, set NAGA_VERSION."
        printf 'GitHub answered: %.300s\n' "${ANSWER:-(nothing)}"
        exit 1
    fi
    echo "Latest wgpu release: $NAGA_VERSION"
fi

# Detect platform
if [[ "$OSTYPE" == "darwin"* ]]; then
    ARCH=$(uname -m)
    # Override with MACOS_ARCH if provided (for cross-compilation)
    if [ -n "$MACOS_ARCH" ]; then
        ARCH="$MACOS_ARCH"
    fi
    PLATFORM="darwin-$ARCH"
elif [[ "$OSTYPE" == "linux-gnu"* ]]; then
    # CMAKE_ARCH names the target of a Linux cross build (riscv64 on the
    # x86_64 runner); the host's own architecture otherwise.
    PLATFORM="linux-${CMAKE_ARCH:-$(uname -m)}"
elif [[ "$OSTYPE" == "msys" || "$OSTYPE" == "win32" || "$OSTYPE" == "cygwin" ]]; then
    # Use CROSS_COMPILE_TARGET if set, otherwise detect from uname
    if [ -n "$CROSS_COMPILE_TARGET" ]; then
        ARCH="$CROSS_COMPILE_TARGET"
    else
        ARCH=$(uname -m)
    fi
    PLATFORM="windows-$ARCH"
fi

# Normalize architecture names
PLATFORM=$(echo "$PLATFORM" | sed 's/x86_64/amd64/g' | sed 's/aarch64/arm64/g')

echo "Building Naga for $PLATFORM..."

# Check if Rust is installed
if ! command -v cargo &> /dev/null; then
    echo "Error: Rust/Cargo not found. Please install Rust from https://rustup.rs/"
    exit 1
fi

# Create build directory
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

# Clone wgpu (contains Naga)
if [ ! -d "wgpu" ]; then
    echo "Cloning wgpu (contains Naga)..."
    git clone --depth 1 --branch "$NAGA_VERSION" https://github.com/gfx-rs/wgpu.git
fi

cd wgpu

# Verify licenses exist before building (fail fast)
echo "Verifying license files..."
if [ ! -f "LICENSE.APACHE" ] || [ ! -f "LICENSE.MIT" ]; then
    echo "Error: LICENSE files not found in wgpu repository"
    exit 1
fi
echo "License files verified"

# Build Naga CLI
echo "Building Naga CLI..."

# Set up cross-compilation target if needed
CARGO_TARGET=""
CARGO_TARGET_FLAG=""

if [[ "$OSTYPE" == "darwin"* ]] && [ -n "$MACOS_ARCH" ]; then
    # macOS cross-compilation
    if [ "$MACOS_ARCH" = "x86_64" ]; then
        CARGO_TARGET="x86_64-apple-darwin"
    elif [ "$MACOS_ARCH" = "arm64" ]; then
        CARGO_TARGET="aarch64-apple-darwin"
    fi

    if [ -n "$CARGO_TARGET" ]; then
        echo "Cross-compiling for $CARGO_TARGET"
        rustup target add "$CARGO_TARGET"
        CARGO_TARGET_FLAG="--target $CARGO_TARGET"
    fi
elif [[ "$OSTYPE" == "linux-gnu"* ]] && [ -n "$CMAKE_ARCH" ] && [ "$CMAKE_ARCH" = "aarch64" ]; then
    # Linux ARM64 cross-compilation
    CARGO_TARGET="aarch64-unknown-linux-gnu"
    echo "Cross-compiling for $CARGO_TARGET"
    rustup target add "$CARGO_TARGET"
    CARGO_TARGET_FLAG="--target $CARGO_TARGET"

    # Set up cross-compilation environment
    export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc
elif [[ "$OSTYPE" == "linux-gnu"* ]] && [ -n "$CMAKE_ARCH" ] && [ "$CMAKE_ARCH" = "riscv64" ]; then
    # Linux RISC-V cross-compilation (linux-riscv64 on ubuntu-24.04). The
    # Rust target is tier 2 with host tools; its linker and any C that a
    # crate's build script compiles come from Ubuntu's cross toolchain.
    CARGO_TARGET="riscv64gc-unknown-linux-gnu"
    echo "Cross-compiling for $CARGO_TARGET"
    rustup target add "$CARGO_TARGET"
    CARGO_TARGET_FLAG="--target $CARGO_TARGET"
    export CARGO_TARGET_RISCV64GC_UNKNOWN_LINUX_GNU_LINKER=riscv64-linux-gnu-gcc
    export CC_riscv64gc_unknown_linux_gnu=riscv64-linux-gnu-gcc
    export CXX_riscv64gc_unknown_linux_gnu=riscv64-linux-gnu-g++
    export AR_riscv64gc_unknown_linux_gnu=riscv64-linux-gnu-ar
elif [[ "$OSTYPE" == "msys" || "$OSTYPE" == "win32" || "$OSTYPE" == "cygwin" ]]; then
    # Windows — use GNU/MinGW ABI to match the rest of the redistributable
    # stack (glslang, spirv-cross, SPIRV-Tools all built with MinGW GCC on
    # x86_64 and MinGW Clang on aarch64).  Linking an MSVC-built naga FFI
    # against MinGW libmental fails with undefined references to MSVC-only
    # runtime symbols (__chkstk, __imp_NtWriteFile, MSVC vtables, etc.).
    if [ -n "$CROSS_COMPILE_TARGET" ] && [ "$CROSS_COMPILE_TARGET" = "aarch64" ]; then
        # Rust has no stable aarch64-pc-windows-gnu; the gnullvm target uses
        # Clang/LLVM-MinGW which matches the CLANGARM64 MSYS2 environment
        # libmental uses on Windows arm64.
        CARGO_TARGET="aarch64-pc-windows-gnullvm"
    else
        CARGO_TARGET="x86_64-pc-windows-gnu"
    fi
    echo "Targeting $CARGO_TARGET (MinGW ABI to match libmental's Windows build)"
    rustup target add "$CARGO_TARGET"
    CARGO_TARGET_FLAG="--target $CARGO_TARGET"
fi

# Build the CLI tool (naga-cli package produces naga binary)
cargo build --release --package naga-cli $CARGO_TARGET_FLAG

# Build the FFI library — Cargo.toml declares both staticlib and cdylib,
# so a single `cargo build` produces:
#   - libnaga_ffi.a                       (statically linked into libmental)
#   - libnaga_ffi.{dylib,so,dll}          (kept for runtime dlopen consumers)
echo "Building Naga FFI library (static + dynamic)..."
FFI_DIR="$SCRIPT_DIR/../naga-ffi"
cargo build --release --manifest-path "$FFI_DIR/Cargo.toml" $CARGO_TARGET_FLAG

# Determine binary locations.  The naga-cli build runs out of wgpu/ so its
# target dir is wgpu/target/.  The FFI crate is OUTSIDE wgpu's workspace,
# so Cargo places its target at $FFI_DIR/target/ — keep them separate.
if [ -n "$CARGO_TARGET" ]; then
    CLI_BIN_DIR="target/$CARGO_TARGET/release"
    FFI_BIN_DIR="$FFI_DIR/target/$CARGO_TARGET/release"
else
    CLI_BIN_DIR="target/release"
    FFI_BIN_DIR="$FFI_DIR/target/release"
fi

# Package output
PACKAGE_DIR="$OUTPUT_DIR/naga-$PLATFORM"
mkdir -p "$PACKAGE_DIR/bin"
mkdir -p "$PACKAGE_DIR/lib"
mkdir -p "$PACKAGE_DIR/include"

# Copy CLI binary
echo "Packaging binary..."
if [[ "$OSTYPE" == "msys" || "$OSTYPE" == "win32" || "$OSTYPE" == "cygwin" ]]; then
    cp "$CLI_BIN_DIR/naga.exe" "$PACKAGE_DIR/bin/"
else
    cp "$CLI_BIN_DIR/naga" "$PACKAGE_DIR/bin/"
fi

# Copy FFI libraries — static + dynamic.  A prior version silently masked
# failures here with `cp ... 2>/dev/null || true`, shipping FFI-less naga
# packages that broke downstream consumers.  Fail loud instead — the canary
# below verifies both artifacts actually landed in lib/.
#
# With the MinGW ABI on Windows (gnu / gnullvm), Cargo's naming aligns with
# Unix conventions: libnaga_ffi.a for static, libnaga_ffi.dll.a as the
# import library for the dll, naga_ffi.dll itself.  Downstream libmental
# uses libnaga_ffi.a on every platform.
echo "Packaging FFI libraries (from $FFI_BIN_DIR)..."

if [[ "$OSTYPE" == "darwin"* ]]; then
    cp "$FFI_BIN_DIR/libnaga_ffi.a" "$PACKAGE_DIR/lib/"
    cp "$FFI_BIN_DIR/libnaga_ffi.dylib" "$PACKAGE_DIR/lib/"
    for dylib in "$PACKAGE_DIR/lib/"*.dylib; do
        install_name_tool -id "@rpath/$(basename "$dylib")" "$dylib"
    done
    FFI_DYN_ARTIFACT="libnaga_ffi.dylib"
elif [[ "$OSTYPE" == "msys" || "$OSTYPE" == "win32" || "$OSTYPE" == "cygwin" ]]; then
    cp "$FFI_BIN_DIR/libnaga_ffi.a" "$PACKAGE_DIR/lib/"
    cp "$FFI_BIN_DIR/naga_ffi.dll" "$PACKAGE_DIR/lib/"
    # MinGW also emits libnaga_ffi.dll.a (import library for the dll) —
    # consumers that dynamically link rather than dlopen will need it.
    if [ -f "$FFI_BIN_DIR/libnaga_ffi.dll.a" ]; then
        cp "$FFI_BIN_DIR/libnaga_ffi.dll.a" "$PACKAGE_DIR/lib/"
    fi
    FFI_DYN_ARTIFACT="naga_ffi.dll"
else
    cp "$FFI_BIN_DIR/libnaga_ffi.a" "$PACKAGE_DIR/lib/"
    cp "$FFI_BIN_DIR/libnaga_ffi.so" "$PACKAGE_DIR/lib/"
    FFI_DYN_ARTIFACT="libnaga_ffi.so"
fi
FFI_STATIC_ARTIFACT="libnaga_ffi.a"

# Canary: verify both static and dynamic FFI artifacts landed.  libmental
# statically links the archive; missing it silently disables WGSL.
for required in "$FFI_STATIC_ARTIFACT" "$FFI_DYN_ARTIFACT"; do
    if [ ! -f "$PACKAGE_DIR/lib/$required" ]; then
        echo "Error: $required missing from $PACKAGE_DIR/lib/" >&2
        echo "       Expected source: $FFI_BIN_DIR/$required" >&2
        echo "       $FFI_BIN_DIR contents:" >&2
        ls -la "$FFI_BIN_DIR" >&2 || true
        exit 1
    fi
done

# Copy FFI header
cp "$FFI_DIR/naga_ffi.h" "$PACKAGE_DIR/include/"

# Copy licenses (wgpu/naga is dual-licensed)
echo "Packaging licenses..."
cp "LICENSE.APACHE" "$PACKAGE_DIR/LICENSE.APACHE"
cp "LICENSE.MIT" "$PACKAGE_DIR/LICENSE.MIT"

# Copy LICENSES directory if it exists
if [ -d "LICENSES" ]; then
    cp -r "LICENSES" "$PACKAGE_DIR/"
fi

# Create archive
cd "$OUTPUT_DIR"
tar -czf "naga-${PLATFORM}.tar.gz" "naga-$PLATFORM"
echo "Created: naga-${PLATFORM}.tar.gz"

echo "Build complete!"
