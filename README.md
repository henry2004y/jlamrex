# jlamrex

[![CI](https://github.com/henry2004y/jlamrex/actions/workflows/CI.yml/badge.svg)](https://github.com/henry2004y/jlamrex/actions/workflows/CI.yml)

C++20 [`libcxxwrap-julia`](https://github.com/JuliaInterop/libcxxwrap-julia) wrapper library for [`AMReX.jl`](https://github.com/henry2004y/AMReX.jl), exposing [AMReX](https://amrex-codes.github.io/amrex/) classes (`Box`, `Geometry`, `MultiFab`, `AmrCore`, `MLMG`, `ParticleContainer`, `DenseBins`, etc.) and zero-allocation `extern "C"` C-ABI helpers in a single shared library (`libjlamrex`).

Prebuilt CPU + MPI binaries are distributed via Yggdrasil as `jlamrex_jll`. Most Julia users do not need to build this repository manually—simply install `AMReX.jl`.

## Repository Layout

- `src/amrex_jl_core.hpp` — Pure C++ PIMPL declarations and `extern "C"` C-ABI prototypes (zero AMReX or `jlcxx` headers).
- `src/amrex_jl_core.cpp` — AMReX implementation (compiled as host C++20 on CPU builds, or with `nvcc -x cu` via CMake `LANGUAGE CUDA` when AMReX has `AMReX_CUDA=ON`).
- `src/amrex_jl_cxxwrap.cpp` — `JLCXX_MODULE define_julia_module` bindings compiled with the host C++20 compiler.
- `CMakeLists.txt` — CMake build script supporting `AMReX_jll`, custom CPU/system-MPI builds, and CUDA builds (including RDC).
- `test/smoke_test.jl` — Minimal Julia smoke test verifying `CxxWrap` module loading, C-ABI symbols, and AMReX lifecycle.
- `yggdrasil/J/jlamrex/build_tarballs.jl` — Template BinaryBuilder recipe for `JuliaPackaging/Yggdrasil`.

## Building Manually (Custom CPU, GPU/CUDA, or System MPI)

### Prerequisites

- CMake ≥ 3.21.7
- C++20 compiler (GCC ≥ 10 or Clang with OpenMP support if AMReX uses OpenMP)
- A matching `AMReX` installation (3D)
- `libcxxwrap-julia` headers and libraries (provided by `CxxWrap.prefix_path()` in Julia)
- CUDA Toolkit (`nvcc`) if linking against a CUDA-enabled AMReX

### 1. Query `JlCxx` prefix from Julia

```bash
JLCXX_PREFIX=$(julia -e 'using CxxWrap; print(CxxWrap.prefix_path())')
```

### 2. Configure, build, and install

#### Against a custom CPU or CUDA AMReX installation

```bash
cmake -S . -B build \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$PWD/install" \
  -DCMAKE_PREFIX_PATH="/path/to/amrex;${JLCXX_PREFIX}"

cmake --build build --parallel
cmake --install build
```

For CUDA builds targeting a specific architecture (e.g. Ampere `sm_80`), pass `-DCMAKE_CUDA_ARCHITECTURES=80` (or rely on `AMREX_CUDA_ARCHS` exported by `AMReXConfig.cmake`).

#### Against `AMReX_jll` (local development)

Pass `-DJLAMREX_USE_AMREX_CONFIG=OFF` so CMake finds `libamrex_3d`, `mpi.h`/`libmpi`, and `hdf5.h` directly from the JLL artifacts without invoking `MPICH_jll`'s `mpicxx` wrapper script:

```bash
AMREX_PREFIX=$(julia -e 'using AMReX_jll; print(AMReX_jll.artifact_dir)')
JLL_EXTRA=$(julia -e 'using AMReX_jll; print(join(unique(dirname.(AMReX_jll.LIBPATH_list)), ";"))')

cmake -S . -B build \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$PWD/install" \
  -DJLAMREX_USE_AMREX_CONFIG=OFF \
  -DCMAKE_PREFIX_PATH="${AMREX_PREFIX};${JLCXX_PREFIX};${JLL_EXTRA}"

cmake --build build --parallel
cmake --install build
```

### 3. Point `AMReX.jl` / `jlamrex_jll` at your local build

In your Julia environment's `LocalPreferences.toml` (via `Preferences.jl`), point `AMReX.jl` or `jlamrex_jll` to the installed library:

```julia
using Preferences, AMReX
set_preferences!(AMReX, "custom_shim_lib" => "/path/to/install/lib/libjlamrex.so")
```

Or override the JLL artifact directly during local C++ iteration:

```toml
[jlamrex_jll]
libjlamrex_path = "/path/to/install/lib/libjlamrex.so"
```

## License

MIT License (see `LICENSE`). AMReX itself is licensed under the BSD-3-Clause License.
