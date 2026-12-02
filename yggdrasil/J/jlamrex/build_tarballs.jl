# BinaryBuilder recipe template for JuliaPackaging/Yggdrasil (`J/jlamrex/build_tarballs.jl`).
# Aligned with Yggdrasil's `A/AMReX/build_tarballs.jl` and `J/jlqml/build_tarballs.jl`.
#
# Before opening a PR on JuliaPackaging/Yggdrasil:
#   1. Copy this file to `J/jlamrex/build_tarballs.jl` in your Yggdrasil fork.
#   2. Replace `<REPLACE_WITH_v0.1.0_COMMIT_SHA>` with the full commit SHA of tag `v0.1.0`.
#   3. Update `AMReX_jll` compat if a newer AMReX_jll (e.g. 26.12) is registered.

using BinaryBuilder, Pkg
using Base.BinaryPlatforms

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "L", "libjulia", "common.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "mpi.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "jlamrex"
version = v"0.1.0"

# Match AMReX.jl's minimum Julia version (`julia = "1.11"`).
# `julia_versions` is provided by `L/libjulia/common.jl`.
julia_versions = filter(>=(v"1.11"), julia_versions)

sources = [
    GitSource(
        "https://github.com/henry2004y/jlamrex.git",
        "<REPLACE_WITH_v0.1.0_COMMIT_SHA>",
    ),
]

script = raw"""
cd ${WORKSPACE}/srcdir/jlamrex

# Require CMake >= 3.21.7 from CMake_jll (matching A/AMReX and J/jlqml)
apk del cmake

CMAKE_EXTRA_FLAGS=()

if [[ "${target}" == *-apple-darwin* ]]; then
    CMAKE_EXTRA_FLAGS+=(
        -DOpenMP_CXX_FLAGS="-fopenmp=libomp"
        -DOpenMP_CXX_LIB_NAMES="omp"
        -DOpenMP_omp_LIBRARY="${libdir}/libomp.dylib"
    )
fi

if [[ "${target}" == *-mingw* ]]; then
    CMAKE_EXTRA_FLAGS+=(-DJLAMREX_MPI_LIBRARIES="-lmsmpi")
else
    CMAKE_EXTRA_FLAGS+=(-DJLAMREX_MPI_LIBRARIES="-lmpi")
fi

cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_FIND_ROOT_PATH=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DJulia_PREFIX=${prefix} \
    -DJLAMREX_USE_AMREX_CONFIG=OFF \
    "${CMAKE_EXTRA_FLAGS[@]}"

cmake --build build --parallel ${nproc}
cmake --install build

install_license LICENSE
"""

sources, script = require_macos_sdk("14.0", sources, script; deployment_target = "14.0")

# 1. Expand across supported Julia minor versions and C++ string ABIs (as in `J/jlqml`).
platforms = vcat(libjulia_platforms.(julia_versions)...)
platforms = expand_cxxstring_abis(platforms)

# Align platform filters with `A/AMReX` and `libcxxwrap_julia_jll`.
filter!(p -> !Sys.iswindows(p), platforms)
filter!(p -> !Sys.isfreebsd(p), platforms)
filter!(p -> libc(p) != "musl", platforms)
filter!(p -> nbits(p) == 64, platforms)
filter!(p -> arch(p) != "riscv64", platforms)

# 2. Expand across MPI implementations so the wrapper matches `AMReX_jll`'s MPI ABI
#    (as in `A/AMReX`).
augment_platform_block = """
using Base.BinaryPlatforms
$(MPI.augment)
augment_platform!(platform::Platform) = augment_mpi!(platform)
"""

platforms, platform_dependencies = MPI.augment_platforms(platforms)

# Match `A/AMReX/build_tarballs.jl`: do not build for MPItrampoline.
filter!(p -> p["mpi"] != "mpitrampoline", platforms)
filter!(d -> d.pkg.name != "MPItrampoline_jll", platform_dependencies)

products = [
    LibraryProduct("libjlamrex", :libjlamrex),
]

dependencies = [
    HostBuildDependency("CMake_jll"),
    BuildDependency("libjulia_jll"),
    Dependency("libcxxwrap_julia_jll"; compat = "0.14.10"),
    Dependency("AMReX_jll"; compat = "26.7"),
    Dependency("HDF5_jll"; compat = "2"),
    Dependency(
        PackageSpec(; name = "CompilerSupportLibraries_jll", uuid = "e66e0078-7015-5450-92f7-15fbd957f2ae");
        platforms = filter(!Sys.isbsd, platforms),
    ),
    Dependency(
        PackageSpec(; name = "LLVMOpenMP_jll", uuid = "1d63c593-3942-5779-bab2-d838dc0a180e");
        platforms = filter(Sys.isbsd, platforms),
    ),
]
append!(dependencies, platform_dependencies)

# AMReX 26.x requires GCC >= 11; GCC 13 avoids GCC 14's CXXABI_1.3.15 requirement.
build_tarballs(
    ARGS,
    name,
    version,
    sources,
    script,
    platforms,
    products,
    dependencies;
    augment_platform_block,
    julia_compat = "1.11",
    preferred_gcc_version = v"13",
)
