#!/bin/bash
set -e

# Build script for SPIRV-Cross
# Outputs a relocatable package with libraries and headers

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${BUILD_DIR:-$SCRIPT_DIR/../build}"
OUTPUT_DIR="${OUTPUT_DIR:-$SCRIPT_DIR/../output}"

# Query GitHub for latest vulkan-sdk tag if not specified
if [ -z "$SPIRV_CROSS_VERSION" ]; then
    echo "Querying GitHub for latest SPIRV-Cross Vulkan SDK tag..."
    ANSWER=$(curl -s --retry 3 ${GH_TOKEN:+-H "Authorization: token $GH_TOKEN"} https://api.github.com/repos/KhronosGroup/SPIRV-Cross/tags) || true
    SPIRV_CROSS_VERSION=$(printf '%s\n' "$ANSWER" | sed -n -E 's/.*"name": "([^"]*vulkan-sdk-[^"]*)".*/\1/p' | sed -n 1p)
    if [ -z "$SPIRV_CROSS_VERSION" ]; then
        # No stand-in ref: an answer without a vulkan-sdk tag used to build
        # the branch main and leave the leg green, where verify-licenses
        # says every clone is at the version the build uses, never a
        # default branch.
        echo "::error::could not determine the latest SPIRV-Cross vulkan-sdk tag: GitHub's API answered without one. To build a named tag, set SPIRV_CROSS_VERSION."
        printf 'GitHub answered: %.300s\n' "${ANSWER:-(nothing)}"
        exit 1
    fi
    echo "Latest Vulkan SDK tag: $SPIRV_CROSS_VERSION"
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

echo "Building SPIRV-Cross for $PLATFORM..."

# Detect number of CPU cores
if [[ "$OSTYPE" == "darwin"* ]]; then
    NCPU=$(sysctl -n hw.ncpu)
elif [[ "$OSTYPE" == "linux-gnu"* ]]; then
    NCPU=$(nproc)
else
    NCPU=4
fi

# Create build directory
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

# Clone SPIRV-Cross
if [ ! -d "spirv-cross" ]; then
    echo "Cloning SPIRV-Cross..."
    git clone --depth 1 --branch "$SPIRV_CROSS_VERSION" https://github.com/KhronosGroup/SPIRV-Cross.git spirv-cross
fi

# Verify license exists before building (fail fast)
echo "Verifying license file..."
if [ ! -f "spirv-cross/LICENSE" ]; then
    echo "Error: LICENSE not found in SPIRV-Cross repository"
    exit 1
fi
echo "License file verified"

# Build SPIRV-Cross
cd spirv-cross
mkdir -p build
cd build

# Set up architecture for cross-compilation
CMAKE_ARCH_FLAG=""
CMAKE_OSX_ARCH_FLAG=""
CMAKE_SYSTEM_PROCESSOR=""
CMAKE_LINKER=""
CMAKE_C_COMPILER=""
CMAKE_CXX_COMPILER=""

# macOS cross-compilation (arm64 runner can build x86_64)
if [ -n "$MACOS_ARCH" ]; then
    CMAKE_OSX_ARCH_FLAG="-DCMAKE_OSX_ARCHITECTURES=$MACOS_ARCH"
fi

# Windows uses Ninja generator with MinGW
CMAKE_GENERATOR=""
if [[ "$OSTYPE" == "msys" || "$OSTYPE" == "win32" || "$OSTYPE" == "cygwin" ]]; then
    CMAKE_GENERATOR="-G Ninja"
    echo "Using MinGW with Ninja generator"

    # Cross-compilation for ARM64 using Clang
    if [ -n "$CROSS_COMPILE_TARGET" ] && [ "$CROSS_COMPILE_TARGET" = "aarch64" ]; then
        echo "Cross-compiling to ARM64 using Clang"
        # Use the llvm-mingw Clang which has ARM64 support
        # It's extracted in the repository root during the workflow
        # Convert to Windows path for CMake
        LLVM_MINGW_DIR="$SCRIPT_DIR/../llvm-mingw-20260311-ucrt-x86_64"
        # Resolve to absolute path and convert to Windows path for CMake
        if [ -d "$LLVM_MINGW_DIR" ]; then
            LLVM_MINGW_ABS="$(cd "$LLVM_MINGW_DIR" && pwd)"
            # For CMake compiler path, use Windows path
            LLVM_MINGW_ROOT_WIN="$(cygpath -w "$LLVM_MINGW_ABS" 2>/dev/null || echo "$LLVM_MINGW_ABS")"
            # For sysroot, keep Unix path (Clang handles this better in MSYS2)
            LLVM_MINGW_ROOT="$LLVM_MINGW_ABS"
        else
            echo "ERROR: llvm-mingw directory not found at $LLVM_MINGW_DIR"
            exit 1
        fi
        CMAKE_C_COMPILER="-DCMAKE_C_COMPILER=${LLVM_MINGW_ROOT_WIN}/bin/clang.exe"
        CMAKE_CXX_COMPILER="-DCMAKE_CXX_COMPILER=${LLVM_MINGW_ROOT_WIN}/bin/clang++.exe"
        CMAKE_SYSTEM_PROCESSOR="-DCMAKE_SYSTEM_PROCESSOR=aarch64"
        # Set flags as environment variables to avoid shell quoting issues
        # Use Windows-style path with forward slashes for sysroot - convert using cygpath -m
        SYSROOT_WIN="$(cygpath -m "$LLVM_MINGW_ABS")"
        export CFLAGS="--target=aarch64-w64-mingw32 --sysroot=${SYSROOT_WIN}"
        export CXXFLAGS="--target=aarch64-w64-mingw32 --sysroot=${SYSROOT_WIN}"
        export LDFLAGS="--sysroot=${SYSROOT_WIN}"
    fi
fi

# Linux cross-compilation for ARM64
if [[ "$OSTYPE" == "linux-gnu"* ]] && [ -n "$CMAKE_ARCH" ] && [ "$CMAKE_ARCH" = "aarch64" ]; then
    CMAKE_SYSTEM_PROCESSOR="-DCMAKE_SYSTEM_PROCESSOR=aarch64"
    CMAKE_C_COMPILER="-DCMAKE_C_COMPILER=aarch64-linux-gnu-gcc"
    CMAKE_CXX_COMPILER="-DCMAKE_CXX_COMPILER=aarch64-linux-gnu-g++"
fi

# Linux cross-compilation for RISC-V: linux-riscv64 on ubuntu-24.04, with
# Ubuntu's own cross toolchain (the workflow installs it), the same shape as
# the ARM64 hook above. CMAKE_SYSTEM_NAME tells CMake this is a cross build.
if [[ "$OSTYPE" == "linux-gnu"* ]] && [ -n "$CMAKE_ARCH" ] && [ "$CMAKE_ARCH" = "riscv64" ]; then
    CMAKE_SYSTEM_PROCESSOR="-DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=riscv64"
    CMAKE_C_COMPILER="-DCMAKE_C_COMPILER=riscv64-linux-gnu-gcc"
    CMAKE_CXX_COMPILER="-DCMAKE_CXX_COMPILER=riscv64-linux-gnu-g++"
fi

cmake .. \
    $CMAKE_GENERATOR \
    $CMAKE_ARCH_FLAG \
    $CMAKE_OSX_ARCH_FLAG \
    $CMAKE_SYSTEM_PROCESSOR \
    $CMAKE_C_COMPILER \
    $CMAKE_CXX_COMPILER \
    $CMAKE_LINKER \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DSPIRV_CROSS_SHARED=OFF \
    -DSPIRV_CROSS_STATIC=ON \
    -DSPIRV_CROSS_CLI=OFF \
    -DSPIRV_CROSS_ENABLE_TESTS=OFF

cmake --build . --config Release -j$NCPU

# Package output
PACKAGE_DIR="$OUTPUT_DIR/spirv-cross-$PLATFORM"
mkdir -p "$PACKAGE_DIR"

# Copy libraries
echo "Packaging libraries..."
find . -name "*.a" -exec cp {} "$PACKAGE_DIR/" \;
find . -name "*.lib" -exec cp {} "$PACKAGE_DIR/" \;
find . -name "*.so" -exec cp {} "$PACKAGE_DIR/" \;
find . -name "*.dylib" -exec cp {} "$PACKAGE_DIR/" \;

# Copy headers (preserving directory structure)
echo "Packaging headers..."
cd "$BUILD_DIR/spirv-cross"
find . -name "*.h" -o -name "*.hpp" | while read header; do
    mkdir -p "$PACKAGE_DIR/$(dirname "$header")"
    cp "$header" "$PACKAGE_DIR/$header"
done

# Copy licenses - preserve structure from source repo
echo "Packaging licenses..."
cd "$BUILD_DIR/spirv-cross"
# Main license
cp "LICENSE" "$PACKAGE_DIR/LICENSE"

# Copy LICENSES directory if it exists (contains additional license texts)
if [ -d "LICENSES" ]; then
    cp -r "LICENSES" "$PACKAGE_DIR/"
fi

# Create archive
cd "$OUTPUT_DIR"
tar -czf "spirv-cross-${PLATFORM}.tar.gz" "spirv-cross-$PLATFORM"
echo "Created: spirv-cross-${PLATFORM}.tar.gz"

echo "Build complete!"
