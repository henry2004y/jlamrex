cmake_minimum_required(VERSION 3.21.7)

project(jlamrex
    VERSION 0.1.1
    DESCRIPTION "C++20 libcxxwrap-julia wrapper library for AMReX.jl"
    LANGUAGES C CXX
)

include(GNUInstallDirs)
include(CheckLanguage)

option(JLAMREX_USE_AMREX_CONFIG
    "Locate AMReX via AMReXConfig.cmake (find_package(AMReX)). Disable for AMReX_jll / cross-compilation."
    ON
)
option(JLAMREX_ENABLE_FORTRAN
    "Enable Fortran if available (required by AMReXConfig.cmake when AMReX was built with AMReX_FORTRAN=ON)."
    ON
)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "Build type" FORCE)
endif()

# AMReXConfig.cmake errors if AMReX was built with AMReX_FORTRAN=ON and Fortran is not enabled.
if(JLAMREX_USE_AMREX_CONFIG AND JLAMREX_ENABLE_FORTRAN)
    check_language(Fortran)
    if(CMAKE_Fortran_COMPILER)
        enable_language(Fortran)
    endif()
endif()

# ---------------------------------------------------------------------------
# Dependencies: JlCxx (libcxxwrap-julia) and AMReX
# ---------------------------------------------------------------------------
find_package(JlCxx REQUIRED CONFIG)

set(JLAMREX_USE_CUDA OFF)
set(JLAMREX_USE_GPU_RDC OFF)
set(JLAMREX_CORE_INCLUDE_DIRS "${CMAKE_CURRENT_SOURCE_DIR}/src")
set(JLAMREX_CORE_COMPILE_DEFS "")
set(JLAMREX_CORE_LINK_LIBS "")

if(JLAMREX_USE_AMREX_CONFIG)
    find_package(AMReX REQUIRED CONFIG COMPONENTS 3D)
    list(APPEND JLAMREX_CORE_LINK_LIBS AMReX::amrex_3d)

    if(AMReX_CUDA)
        set(JLAMREX_USE_CUDA ON)
        if(AMReX_GPU_RDC OR AMReX_CUDA_RDC)
            set(JLAMREX_USE_GPU_RDC ON)
        endif()
        if(NOT DEFINED CMAKE_CUDA_ARCHITECTURES OR "${CMAKE_CUDA_ARCHITECTURES}" STREQUAL "")
            get_target_property(_amrex_cuda_archs AMReX::amrex_3d CUDA_ARCHITECTURES)
            if(_amrex_cuda_archs)
                set(CMAKE_CUDA_ARCHITECTURES "${_amrex_cuda_archs}")
            elseif(DEFINED AMREX_CUDA_ARCHS AND NOT "${AMREX_CUDA_ARCHS}" STREQUAL "")
                set(CMAKE_CUDA_ARCHITECTURES "${AMREX_CUDA_ARCHS}")
            endif()
        endif()
        enable_language(CUDA)
        find_package(CUDAToolkit REQUIRED)
        list(APPEND JLAMREX_CORE_LINK_LIBS CUDA::cudart)
        if(TARGET CUDA::curand)
            list(APPEND JLAMREX_CORE_LINK_LIBS CUDA::curand)
        endif()
    endif()
else()
    # Lightweight discovery path for BinaryBuilder/Yggdrasil cross-compilation
    # and local builds against AMReX_jll (avoids FindMPI invoking MPICH_jll's
    # mpicxx wrapper or AMReXConfig.cmake's Fortran OpenMP probes).
    find_path(AMREX_INCLUDE_DIR
        NAMES AMReX.H
        PATH_SUFFIXES include
        REQUIRED
    )
    find_library(AMREX_LIBRARY
        NAMES amrex_3d amrex
        PATH_SUFFIXES lib lib64
        REQUIRED
    )
    list(APPEND JLAMREX_CORE_INCLUDE_DIRS "${AMREX_INCLUDE_DIR}")
    list(APPEND JLAMREX_CORE_COMPILE_DEFS "AMREX_SPACEDIM=3")
    list(APPEND JLAMREX_CORE_LINK_LIBS "${AMREX_LIBRARY}")

    set(_amrex_cfg_text "")
    foreach(_cfg_name IN ITEMS AMReX_Config_3D.H AMReX_Config.H)
        if(EXISTS "${AMREX_INCLUDE_DIR}/${_cfg_name}")
            file(READ "${AMREX_INCLUDE_DIR}/${_cfg_name}" _amrex_cfg_text)
            break()
        endif()
    endforeach()

    # Note: CMake MATCHES uses POSIX ERE (no \b word-boundary escape).
    if(_amrex_cfg_text MATCHES "#[ \t]*define[ \t]+AMREX_USE_CUDA([ \t\r\n]|$)")
        message(FATAL_ERROR
            "Detected AMREX_USE_CUDA in AMReX headers; build with -DJLAMREX_USE_AMREX_CONFIG=ON for CUDA builds."
        )
    endif()

    if(_amrex_cfg_text MATCHES "#[ \t]*define[ \t]+AMREX_USE_OMP([ \t\r\n]|$)")
        find_package(OpenMP REQUIRED COMPONENTS CXX)
        list(APPEND JLAMREX_CORE_LINK_LIBS OpenMP::OpenMP_CXX)
    endif()

    if(_amrex_cfg_text MATCHES "#[ \t]*define[ \t]+AMREX_USE_MPI([ \t\r\n]|$)")
        find_path(JLAMREX_MPI_INCLUDE_DIR NAMES mpi.h PATH_SUFFIXES include)
        if(JLAMREX_MPI_INCLUDE_DIR)
            list(APPEND JLAMREX_CORE_INCLUDE_DIRS "${JLAMREX_MPI_INCLUDE_DIR}")
        endif()
        if(DEFINED JLAMREX_MPI_LIBRARIES AND NOT "${JLAMREX_MPI_LIBRARIES}" STREQUAL "")
            list(APPEND JLAMREX_CORE_LINK_LIBS ${JLAMREX_MPI_LIBRARIES})
        else()
            find_library(JLAMREX_MPI_LIBRARY NAMES mpi mpich msmpi64 msmpi PATH_SUFFIXES lib lib64)
            if(JLAMREX_MPI_LIBRARY)
                list(APPEND JLAMREX_CORE_LINK_LIBS "${JLAMREX_MPI_LIBRARY}")
            endif()
        endif()
    endif()

    if(_amrex_cfg_text MATCHES "#[ \t]*define[ \t]+AMREX_USE_HDF5([ \t\r\n]|$)")
        find_path(JLAMREX_HDF5_INCLUDE_DIR NAMES hdf5.h PATH_SUFFIXES include)
        if(JLAMREX_HDF5_INCLUDE_DIR)
            list(APPEND JLAMREX_CORE_INCLUDE_DIRS "${JLAMREX_HDF5_INCLUDE_DIR}")
        endif()
        find_library(JLAMREX_HDF5_LIBRARY NAMES hdf5 PATH_SUFFIXES lib lib64)
        if(JLAMREX_HDF5_LIBRARY)
            list(APPEND JLAMREX_CORE_LINK_LIBS "${JLAMREX_HDF5_LIBRARY}")
        endif()
    endif()
endif()

# ---------------------------------------------------------------------------
# Two-TU PIMPL build:
#   1) jlamrex_core: compiles amrex_jl_core.cpp (host C++20 on CPU, or CUDA via
#      LANGUAGE CUDA -> nvcc -x cu when AMReX_CUDA=ON) with zero <jlcxx/...> headers.
#   2) jlamrex: compiles amrex_jl_cxxwrap.cpp with the host C++20 compiler and
#      links jlamrex_core + JlCxx + AMReX into libjlamrex.{so,dylib,dll}.
# ---------------------------------------------------------------------------
if(JLAMREX_USE_CUDA)
    set_source_files_properties(src/amrex_jl_core.cpp PROPERTIES LANGUAGE CUDA)
endif()

add_library(jlamrex_core OBJECT src/amrex_jl_core.cpp)
target_include_directories(jlamrex_core PRIVATE ${JLAMREX_CORE_INCLUDE_DIRS})
if(JLAMREX_CORE_COMPILE_DEFS)
    target_compile_definitions(jlamrex_core PRIVATE ${JLAMREX_CORE_COMPILE_DEFS})
endif()
target_compile_features(jlamrex_core PRIVATE cxx_std_20)
set_target_properties(jlamrex_core PROPERTIES
    CXX_STANDARD 20
    CXX_STANDARD_REQUIRED ON
    CXX_EXTENSIONS OFF
    POSITION_INDEPENDENT_CODE ON
)
target_link_libraries(jlamrex_core PRIVATE ${JLAMREX_CORE_LINK_LIBS})

if(JLAMREX_USE_CUDA)
    set_target_properties(jlamrex_core PROPERTIES
        CUDA_STANDARD 20
        CUDA_STANDARD_REQUIRED ON
        CUDA_EXTENSIONS OFF
        CUDA_SEPARABLE_COMPILATION ${JLAMREX_USE_GPU_RDC}
    )
    if(NOT DEFINED CMAKE_CUDA_ARCHITECTURES AND DEFINED AMREX_CUDA_ARCHS AND NOT "${AMREX_CUDA_ARCHS}" STREQUAL "")
        set_target_properties(jlamrex_core PROPERTIES CUDA_ARCHITECTURES "${AMREX_CUDA_ARCHS}")
    endif()
    target_compile_options(jlamrex_core PRIVATE
        $<$<COMPILE_LANGUAGE:CUDA>:
            --extended-lambda
            --expt-relaxed-constexpr
            -Xcudafe=--diag_suppress=esa_on_defaulted_function_ignored
        >
    )
endif()

add_library(jlamrex SHARED
    src/amrex_jl_cxxwrap.cpp
    $<TARGET_OBJECTS:jlamrex_core>
)
target_include_directories(jlamrex PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
target_compile_features(jlamrex PRIVATE cxx_std_20)
set_target_properties(jlamrex PROPERTIES
    CXX_STANDARD 20
    CXX_STANDARD_REQUIRED ON
    CXX_EXTENSIONS OFF
    POSITION_INDEPENDENT_CODE ON
)
if(JLAMREX_USE_CUDA)
    set_target_properties(jlamrex PROPERTIES
        CUDA_SEPARABLE_COMPILATION ${JLAMREX_USE_GPU_RDC}
        CUDA_RESOLVE_DEVICE_SYMBOLS ${JLAMREX_USE_GPU_RDC}
    )
    if(NOT DEFINED CMAKE_CUDA_ARCHITECTURES AND DEFINED AMREX_CUDA_ARCHS AND NOT "${AMREX_CUDA_ARCHS}" STREQUAL "")
        set_target_properties(jlamrex PROPERTIES CUDA_ARCHITECTURES "${AMREX_CUDA_ARCHS}")
    endif()
endif()

# Link JlCxx directly and AMReX/CUDA as LINK_ONLY so amrex_jl_cxxwrap.cpp never
# pulls in AMReX or CUDA compile flags.
set(_jlamrex_link_only "")
foreach(_lib IN LISTS JLAMREX_CORE_LINK_LIBS)
    list(APPEND _jlamrex_link_only "$<LINK_ONLY:${_lib}>")
endforeach()

target_link_libraries(jlamrex PRIVATE
    JlCxx::cxxwrap_julia
    JlCxx::cxxwrap_julia_stl
    ${_jlamrex_link_only}
)

# ---------------------------------------------------------------------------
# Install rules
# ---------------------------------------------------------------------------
install(TARGETS jlamrex
    LIBRARY DESTINATION "${CMAKE_INSTALL_LIBDIR}"
    ARCHIVE DESTINATION "${CMAKE_INSTALL_LIBDIR}"
    RUNTIME DESTINATION "${CMAKE_INSTALL_BINDIR}"
)
