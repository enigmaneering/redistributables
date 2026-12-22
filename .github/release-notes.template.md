<picture>
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/enigmaneering/assets/refs/heads/main/redistributables/redistributables_light.png">
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/enigmaneering/assets/refs/heads/main/redistributables/redistributables_dark.png">
    <img alt="redistributables logo" src="https://raw.githubusercontent.com/enigmaneering/assets/refs/heads/main/redistributables/redistributables_light.png" >
</picture>

# `__VERSION__`

Complete cross-platform shader compilation toolchain with support for GLSL, HLSL, WGSL, SPIR-V, OpenCL, and CUDA. Pre-built binaries for all supported platforms.

## 🛠️ Included Tools

| Tool | Description | Capabilities |
|------|-------------|--------------|
| **glslang** | Reference GLSL/ESSL validator and compiler | GLSL/ESSL → SPIRV, with SPIRV optimizer |
| **SPIRV-Cross** | SPIRV reflection and transpiler | SPIRV → GLSL/HLSL/MSL/WGSL |
| **spirv-to-dxil** | Mesa's SPIR-V → DXIL compiler (carve-out, no LLVM dep) | SPIR-V → DXIL for D3D12 (Windows amd64/arm64 + Linux build-cover) |
| **Naga** | Rust-based WebGPU shader compiler | WGSL/GLSL/SPIRV ↔ SPIRV/WGSL/MSL/HLSL/GLSL |
| **clspv** | OpenCL C to Vulkan SPIR-V compiler | OpenCL C → SPIR-V for cross-backend compute |
| **llvm** | LLVM + Clang + LLD dev kit (X86, ARM, AArch64, RISC-V, LoongArch, PowerPC, SystemZ, WebAssembly, NVPTX, AMDGPU, SPIRV) | Foundation for clspv, SPIRV-LLVM-Translator and libmental |
| **clang** | The slim pinned toolchain for [enigmatic](https://git.enigmaneering.org/enigmatic): `bin/clang`, `bin/lld`, `bin/llvm-objdump`, builtin headers, from the same build as **llvm** | `e fetch clang` — one compiler on every host, byte-identical codegen |
| **spirv-llvm-translator** | SPIR-V ↔ LLVM IR bridge (built against llvm) | Cross-hub translation |
| **wgpu-native** | Cross-platform WebGPU implementation | GPU compute via Metal/Vulkan/D3D12/OpenGL |
| **libfido2** | Yubico's FIDO2/CTAP2 stack (+ libcbor, hidapi on Linux, libcrypto) | Enumerate + drive external security keys for WebAuthn attestation |

## 💻 Supported Platforms

Eight targets: seven native platforms and WebAssembly. The name in backticks is the `{platform}` part of an asset's file name.

- ✅ macOS ARM64 (Apple Silicon M1/M2/M3/M4) — `darwin-arm64`
- ✅ macOS x86_64 (Intel) — `darwin-amd64`
- ✅ Linux x86_64 — `linux-amd64`
- ✅ Linux ARM64 — `linux-arm64`
- ✅ Linux RISC-V (riscv64) — `linux-riscv64`
- ✅ Windows x86_64 — `windows-amd64`
- ✅ Windows ARM64 — `windows-arm64`
- ✅ WebAssembly — `wasm`

Not every tool is built for every target: `clang`, `wgpu` and `libfido2` have no WebAssembly build, and `spirv-to-dxil` is built for Linux x86_64/ARM64 and Windows x86_64/ARM64 only.

**glibc on Linux:** what is built here for Linux is built on Ubuntu 24.04 (glibc 2.39). The slim clang needs glibc 2.38 or newer — the highest glibc symbol version its `bin/clang` references, measured on every build — so it does not start on Ubuntu 22.04 (glibc 2.35) or Debian 12 (2.36); the `llvm` kit's `bin/clang` is the same binary before stripping. No glibc floor is measured for the other archives.

Each tool is packaged separately (every asset is a `.tar.gz`, on Windows too):
- `glslang-{platform}.tar.gz`
- `spirv-cross-{platform}.tar.gz`
- `spirv-to-dxil-{platform}.tar.gz` (Linux x86_64/ARM64 + Windows x86_64/ARM64; macOS and WASM omitted — no D3D12 consumer there; not built for Linux RISC-V)
- `naga-{platform}.tar.gz`
- `clspv-{platform}.tar.gz`
- `llvm-{platform}.tar.gz` (the dev kit: static archives, headers, tools; no source tree — `VERSION` holds the pinned LLVM commit)
- `clang-{platform}.tar.gz` (the slim pinned toolchain for `e fetch clang`: `bin/clang`, `bin/lld` (+ `ld.lld`/`wasm-ld` symlinks on unix, none on Windows), `bin/llvm-objdump`, `lib/clang/<ver>/include`, `VERSION`, `LICENSES/`; seven native platforms, no WASM; statically linked apart from the OS's own libraries (glibc on Linux), and stripped)
- `spirv-llvm-translator-{platform}.tar.gz`
- `wgpu-{platform}.tar.gz` (seven native platforms, no WASM; gfx-rs's own release binaries, repackaged — except `linux-riscv64`, which gfx-rs does not publish and is built here from source)
- `libfido2-{platform}.tar.gz` (seven native platforms, no WASM; bundles static libfido2.a + libcbor.a + libcrypto.a + fido/openssl headers; libhidapi-hidraw.a too on Linux; Windows source-built with MinGW so it links cleanly into MinGW-family consumers)

## 📝 License

All tools maintain their original licenses. See individual tool directories for license information.

## 🪟 Windows Note

Our Windows artifacts are MinGW-w64 builds (mostly static `.a` archives), not MSVC, and the two architectures do not share a C runtime:

- `windows-amd64`: the C and C++ code is compiled by MSYS2's MINGW64 GCC, whose C runtime is `msvcrt.dll`; the slim clang's executables import `msvcrt.dll`. Naga is Rust's `x86_64-pc-windows-gnu` target.
- `windows-arm64`: UCRT toolchains throughout — MSYS2's CLANGARM64 environment for `llvm`, `clang`, `clspv`, `spirv-llvm-translator`, `libfido2` and `spirv-to-dxil` (the slim clang's executables import `api-ms-win-crt-*`), llvm-mingw's UCRT build for `glslang` and `spirv-cross` and for linking `naga` (Rust's `aarch64-pc-windows-gnullvm` target).
- `wgpu-windows-*` is the exception on both: gfx-rs's own MSVC build, repackaged.

To link the `.a` archives, use a matching MinGW-w64 toolchain — MSYS2's MINGW64 on x86_64, its CLANGARM64 on ARM64; they are not built for MSVC.