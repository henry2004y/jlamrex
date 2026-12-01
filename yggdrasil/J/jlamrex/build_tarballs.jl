# Template BinaryBuilder recipe for JuliaPackaging/Yggdrasil:
# Copy to `J/jlamrex/build_tarballs.jl` in your Yggdrasil fork, fill in the
# tagged commit SHA of `henry2004y/jlamrex`, and align the macOS SDK / platform
# filters with the current `A/AMReX/build_tarballs.jl` and `J/jlqml/build_tarballs.jl`.

using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "L", "libjulia", "common.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "mpi.jl"))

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
    # For macOS C++20 support, include the same MacOSX SDK ArchiveSource used in
    # `A/AMReX/build_tarballs.jl` (unpacked into `${WORKSPACE}/srcdir/MacOSX*.sdk`).
]

script = raw"""
cd ${WORKSPACE}/srcdir/jlamrex

CMAKE_EXTRA_FLAGS=()

if [[ "${target}" == *-apple-darwin* ]]; then
    # Point Clang at the newer macOS SDK (if unpacked above) and LLVMOpenMP_jll.
    # Mirror the exact `MACOSX_DEPLOYMENT_TARGET` / `SDKROOT` block from `A/AMReX/build_tarballs.jl`.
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
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DJulia_PREFIX=${prefix} \
    -DJLAMREX_USE_AMREX_CONFIG=OFF \
    "${CMAKE_EXTRA_FLAGS[@]}"

cmake --build build --parallel ${nproc}
cmake --install build

install_license LICENSE
"""

# 1. Expand across supported Julia minor versions and C++ string ABIs (as in `J/jlqml`).
platforms = vcat(libjulia_platforms.(julia_versions)...)
platforms = expand_cxxstring_abis(platforms)

# Align platform filters with `A/AMReX/build_tarballs.jl` and `libcxxwrap_julia_jll`.
filter!(p -> !Sys.iswindows(p), platforms)
filter!(p -> !Sys.isfreebsd(p), platforms)
filter!(p -> libc(p) != "musl", platforms)
filter!(p -> nbits(p) == 64, platforms)
filter!(p -> arch(p) != "riscv64", platforms)

# 2. Expand across MPI implementations so the wrapper matches `AMReX_jll`'s MPI ABI
#    (as in `A/AMReX/build_tarballs.jl`).
augment_platform_block = """
using Base.BinaryPlatforms
$(MPI.augment)
augment_platform!(platform::Platform) = augment_mpi!(platform)
"""

platforms, platform_dependencies = MPI.augment_platforms(platforms)

# Avoid platforms where `AMReX_jll` or `libcxxwrap_julia_jll` does not publish artifacts;
# cross-check against the exact MPI filters in `A/AMReX/build_tarballs.jl`.
filter!(p -> !(p["mpi"] == "mpitrampoline" && Sys.isapple(p) && arch(p) == "aarch64"), platforms)

products = [
    LibraryProduct("libjlamrex", :libjlamrex),
]

dependencies = [
    BuildDependency(PackageSpec(; name = "libjulia_jll", version = v"1.11.6")),
    Dependency("libcxxwrap_julia_jll"; compat = "~0.14.14"),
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
    preferred_gcc_version = v"10",
)
