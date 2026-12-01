using Test
using Libdl
using AMReX_jll
using CxxWrap

length(ARGS) == 1 || error("Usage: julia smoke_test.jl /path/to/libjlamrex.{so,dylib}")
const LIB_PATH = abspath(ARGS[1])
isfile(LIB_PATH) || error("Library not found: $LIB_PATH")

for libdir in AMReX_jll.LIBPATH_list
    isdir(libdir) && push!(Libdl.DL_LOAD_PATH, libdir)
end
jlcxx_lib = joinpath(CxxWrap.prefix_path(), "lib")
isdir(jlcxx_lib) && push!(Libdl.DL_LOAD_PATH, jlcxx_lib)

module JlAMReXSmoke
using CxxWrap
@wrapmodule(() -> Main.LIB_PATH)
function __init__()
    @initcxx
end
end

const VERBOSE = get(ENV, "JLAMREX_VERBOSE", "0") == "1"
_trace(msg) = VERBOSE && (println(stderr, "[smoke_test] ", msg); flush(stderr))

@testset "jlamrex smoke test" begin
    _trace("checking C-ABI symbols via dlopen")
    h = Libdl.dlopen(LIB_PATH, Libdl.RTLD_LOCAL | Libdl.RTLD_LAZY)
    try
        for sym in (
            :define_julia_module,
            :amrex_jl_is_gpu_build,
            :amrex_jl_is_host_accessible,
            :amrex_jl_mpi_request_sizeof,
            :amrex_jl_fab_view,
            :amrex_jl_set_omp_num_threads,
        )
            @test Libdl.dlsym(h, sym) != C_NULL
        end

        fn_gpu = Libdl.dlsym(h, :amrex_jl_is_gpu_build)
        @test (@ccall $fn_gpu()::UInt8) == 0

        fn_req = Libdl.dlsym(h, :amrex_jl_mpi_request_sizeof)
        @test Int(@ccall $fn_req()::Int32) > 0
    finally
        Libdl.dlclose(h)
    end

    _trace("calling amrex_init(false)")
    @test !JlAMReXSmoke.amrex_initialized()
    JlAMReXSmoke.amrex_init(false)
    try
        _trace("checking parallel_nprocs/myproc/barrier/reduce")
        @test JlAMReXSmoke.amrex_initialized()
        nprocs = JlAMReXSmoke.parallel_nprocs()
        myproc = JlAMReXSmoke.parallel_myproc()
        @test nprocs >= 1
        @test 0 <= myproc < nprocs
        if haskey(ENV, "JLAMREX_EXPECT_NPROCS")
            @test nprocs == parse(Int, ENV["JLAMREX_EXPECT_NPROCS"])
        end

        JlAMReXSmoke.parallel_barrier()
        expected_sum = Int64(nprocs * (nprocs + 1) ÷ 2)
        @test JlAMReXSmoke.parallel_reduce_sum_long(Int64(myproc + 1)) == expected_sum

        _trace("creating JlBox/JlRealBox/JlGeometry")
        dom = JlAMReXSmoke.JlBox(0, 0, 0, 7, 7, 7)
        @test JlAMReXSmoke.num_pts(dom) == 512

        rbox = JlAMReXSmoke.JlRealBox(0.0, 0.0, 0.0, 1.0, 1.0, 1.0)
        geom = JlAMReXSmoke.JlGeometry(dom, rbox, 0, true, true, true)
        @test JlAMReXSmoke.cell_size(geom, 0) ≈ 0.125

        _trace("creating JlBoxArray/JlDistributionMapping/JlMultiFab")
        ba = JlAMReXSmoke.JlBoxArray(dom)
        JlAMReXSmoke.max_size!(ba, 4, 4, 4)
        @test JlAMReXSmoke.size(ba) == 8

        dm = JlAMReXSmoke.JlDistributionMapping(ba)
        mf = JlAMReXSmoke.JlMultiFab(ba, dm, 1, 1)
        _trace("calling set_val! and norm0")
        JlAMReXSmoke.set_val!(mf, 3.5)
        @test JlAMReXSmoke.norm0(mf, 0, 0) ≈ 3.5

        _trace("final barrier before finalize")
        JlAMReXSmoke.parallel_barrier()
    finally
        _trace("GC.gc() and amrex_finalize()")
        GC.gc()
        if JlAMReXSmoke.amrex_initialized()
            JlAMReXSmoke.amrex_finalize()
        end
    end
    @test !JlAMReXSmoke.amrex_initialized()
    _trace("done")
end
