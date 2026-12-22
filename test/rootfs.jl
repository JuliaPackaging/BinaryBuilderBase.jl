using Test
using Base.BinaryPlatforms
using BinaryBuilderBase
using BinaryBuilderBase: RustBuild, CompilerShard

@testset "Expand platforms" begin
    # expand_gfortran_versions
    @test expand_gfortran_versions(Platform("i686", "windows")) == [
        Platform("i686", "windows"; libgfortran_version=v"5"),
    ]
    @test expand_gfortran_versions(Platform("i686", "windows"); old_abis=true) == [
        Platform("i686", "windows"; libgfortran_version=v"3"),
        Platform("i686", "windows"; libgfortran_version=v"4"),
        Platform("i686", "windows"; libgfortran_version=v"5"),
    ]
    @test expand_gfortran_versions([Platform("i686", "windows"), Platform("x86_64", "windows")]) == [
        Platform("i686", "windows"; libgfortran_version=v"5"),
        Platform("x86_64", "windows"; libgfortran_version=v"5"),
    ]
    @test expand_gfortran_versions([Platform("i686", "windows"), Platform("x86_64", "windows")]; old_abis=true) == [
        Platform("i686", "windows"; libgfortran_version=v"3"),
        Platform("i686", "windows"; libgfortran_version=v"4"),
        Platform("i686", "windows"; libgfortran_version=v"5"),
        Platform("x86_64", "windows"; libgfortran_version=v"3"),
        Platform("x86_64", "windows"; libgfortran_version=v"4"),
        Platform("x86_64", "windows"; libgfortran_version=v"5"),
    ]
    @test expand_gfortran_versions([Platform("x86_64", "freebsd"; libgfortran_version=v"3")]) ==
        [Platform("x86_64", "freebsd"; libgfortran_version=v"3")]
    @test expand_gfortran_versions([Platform("x86_64", "macos"), Platform("aarch64", "macos")]) == [
        Platform("x86_64",  "macos"; libgfortran_version=v"5"),
        Platform("aarch64", "macos"; libgfortran_version=v"5"),
    ]
    @test expand_gfortran_versions([Platform("x86_64", "macos"), Platform("aarch64", "macos")]; old_abis=true) == [
        Platform("x86_64",  "macos"; libgfortran_version=v"3"),
        Platform("x86_64",  "macos"; libgfortran_version=v"4"),
        Platform("x86_64",  "macos"; libgfortran_version=v"5"),
        Platform("aarch64", "macos"; libgfortran_version=v"5"),
    ]
    @test expand_gfortran_versions(Platform("aarch64", "freebsd")) ==
        [Platform("aarch64", "freebsd"; libgfortran_version=v"5")]
    for sanitize in ("memory", "memory_origins", "memory_retval", "memory_retval_origins")
        @test expand_gfortran_versions([Platform("x86_64", "linux"; sanitize)]) ==
            [Platform("x86_64", "linux"; sanitize)]
    end
    @test expand_gfortran_versions(Platform[]) isa Vector{Platform}

    # expand_cxxstring_abis
    @test expand_cxxstring_abis(Platform("x86_64", "linux"; libc="musl")) == [
        Platform("x86_64", "linux", libc="musl", cxxstring_abi="cxx11"),
    ]
    @test expand_cxxstring_abis(Platform("x86_64", "linux"; libc="musl"); old_abis=true) == [
        Platform("x86_64", "linux", libc="musl", cxxstring_abi="cxx03"),
        Platform("x86_64", "linux", libc="musl", cxxstring_abi="cxx11"),
    ]
    @test expand_cxxstring_abis([Platform("x86_64", "freebsd"), Platform("x86_64", "macos")]) == [
        Platform("x86_64", "freebsd"),
        Platform("x86_64", "macos"),
    ]
    @test expand_cxxstring_abis([Platform("x86_64", "freebsd"), Platform("x86_64", "macos")]; skip=_->false) == [
        Platform("x86_64", "freebsd"; cxxstring_abi="cxx11"),
        Platform("x86_64", "macos"; cxxstring_abi="cxx11"),
    ]
    @test expand_cxxstring_abis([Platform("x86_64", "freebsd"), Platform("x86_64", "macos")]; skip=_->false, old_abis=true) == [
        Platform("x86_64", "freebsd"; cxxstring_abi="cxx03"),
        Platform("x86_64", "freebsd"; cxxstring_abi="cxx11"),
        Platform("x86_64", "macos"; cxxstring_abi="cxx03"),
        Platform("x86_64", "macos"; cxxstring_abi="cxx11"),
    ]
    @test expand_cxxstring_abis([Platform("x86_64", "freebsd"), Platform("x86_64", "linux")]; skip=Sys.islinux) == [
        Platform("x86_64", "freebsd"; cxxstring_abi="cxx11"),
        Platform("x86_64", "linux"),
    ]
    @test expand_cxxstring_abis([Platform("x86_64", "freebsd"), Platform("x86_64", "linux")]; skip=Sys.islinux, old_abis=true) == [
        Platform("x86_64", "freebsd"; cxxstring_abi="cxx03"),
        Platform("x86_64", "freebsd"; cxxstring_abi="cxx11"),
        Platform("x86_64", "linux"),
    ]
    @test expand_cxxstring_abis([Platform("i686", "linux"; cxxstring_abi="cxx11")]) ==
        [Platform("i686", "linux"; cxxstring_abi="cxx11")]
    for sanitize in ("memory", "memory_origins", "memory_retval", "memory_retval_origins")
        @test expand_cxxstring_abis([Platform("x86_64", "linux"; sanitize)]; old_abis=true) ==
            [Platform("x86_64", "linux"; sanitize, cxxstring_abi="cxx11")]
    end
    @test expand_cxxstring_abis(Platform[]) isa Vector{Platform}

    # expand_microarchitectures
    @test expand_microarchitectures([AnyPlatform()]) == [AnyPlatform()]
    @test sort(expand_microarchitectures(Platform("x86_64", "linux"; cuda="10.1")), by=triplet) == [
        Platform("x86_64", "linux"; libc="glibc", march="avx", cuda="10.1"),
        Platform("x86_64", "linux"; libc="glibc", march="avx2", cuda="10.1"),
        Platform("x86_64", "linux"; libc="glibc", march="avx512", cuda="10.1"),
        Platform("x86_64", "linux"; libc="glibc", march="x86_64", cuda="10.1"),
    ]
    @test sort(expand_microarchitectures(Platform("x86_64", "linux"), ["x86_64", "avx512"]), by=triplet) == [
        Platform("x86_64", "linux"; libc="glibc", march="avx512"),
        Platform("x86_64", "linux"; libc="glibc", march="x86_64"),
    ]
    @test expand_microarchitectures(Platform("i686", "linux"), ["x86_64", "avx512"]) == [Platform("i686", "linux")]
    @test expand_microarchitectures(Platform("aarch64", "linux"; libc="musl"), ["a64fx", "apple_m1"]) == [Platform("aarch64", "linux"; libc="musl")]
    @test expand_microarchitectures(Platform("aarch64", "macos"), ["a64fx"]) == [Platform("aarch64", "macos")]

    @test sort(expand_microarchitectures(filter!(p -> Sys.islinux(p) && libc(p) == "glibc", supported_platforms())), by=triplet) == [
        Platform("aarch64", "linux"; libc="glibc", march="a64fx"),
        Platform("aarch64", "linux"; libc="glibc", march="armv8_0"),
        Platform("aarch64", "linux"; libc="glibc", march="armv8_1"),
        Platform("aarch64", "linux"; libc="glibc", march="armv8_2_crypto"),
        Platform("armv6l", "linux"; libc="glibc", call_abi="eabihf", march="arm1176jzfs"),
        Platform("armv7l", "linux"; libc="glibc", call_abi="eabihf", march="armv7l"),
        Platform("armv7l", "linux"; libc="glibc", call_abi="eabihf", march="neonvfpv4"),
        Platform("i686", "linux"; libc="glibc", march="pentium4"),
        Platform("i686", "linux"; libc="glibc", march="prescott"),
        Platform("powerpc64le", "linux"; libc="glibc", march="power8"),
        Platform("riscv64", "linux"; libc="glibc", march="riscv64"),
        Platform("x86_64", "linux"; libc="glibc", march="avx"),
        Platform("x86_64", "linux"; libc="glibc", march="avx2"),
        Platform("x86_64", "linux"; libc="glibc", march="avx512"),
        Platform("x86_64", "linux"; libc="glibc", march="x86_64"),
    ]
    @test sort(expand_microarchitectures(filter!(p -> Sys.islinux(p) && libc(p) == "musl", supported_platforms()); filter=p->arch(p) == "aarch64"), by=triplet) == [
        Platform("aarch64", "linux"; libc="musl", march="armv8_0"),
        Platform("aarch64", "linux"; libc="musl", march="armv8_1"),
        Platform("aarch64", "linux"; libc="musl", march="armv8_2_crypto"),
        Platform("armv6l", "linux"; call_abi="eabihf", libc="musl"),
        Platform("armv7l", "linux"; call_abi="eabihf", libc="musl"),
        Platform("i686", "linux"; libc="musl"),
        Platform("x86_64", "linux"; libc="musl"),
    ]
    @test sort(expand_microarchitectures(filter!(p -> Sys.isapple(p), supported_platforms()), ["a64fx", "apple_m1", "x86_64", "avx2"]), by=triplet) == [
        Platform("aarch64", "macos"; march="apple_m1"),
        Platform("x86_64", "macos"; march="avx2"),
        Platform("x86_64", "macos"; march="x86_64"),
    ]
    @test expand_microarchitectures([Platform("x86_64", "windows"; march="avx", cuda="10.1")]) ==
        [Platform("x86_64", "windows"; march="avx", cuda="10.1")]

    # All of them together!
    @test all(in(expand_microarchitectures(expand_gfortran_versions(expand_cxxstring_abis(supported_platforms())))),
                 expand_cxxstring_abis(expand_gfortran_versions(expand_microarchitectures(supported_platforms()))))
end

@testset "Compiler Shards" begin
    @testset "MSAN ABI" begin
        # The ABI doesn't depend on the version of Clang that a recipe prefers, although Clang
        # 16 changed its default
        @testset "$(sanitize)" for sanitize in ("memory", "memory_origins", "memory_retval", "memory_retval_origins")
            platform = Platform("x86_64", "linux"; sanitize)
            retval = startswith(sanitize, "memory_retval")
            for preferred_llvm_version in (v"13.0.1", v"18.1.7")
                gcc_version, clang_version = BinaryBuilderBase.select_compiler_versions(
                    platform, [:c], BinaryBuilderBase.available_gcc_builds,
                    BinaryBuilderBase.available_llvm_builds, v"10", preferred_llvm_version)
                @test clang_version >= v"16" || (!retval && clang_version.major == 13)
                mktempdir() do bin_path
                    generate_compiler_wrappers!(platform; bin_path, gcc_version, clang_version)
                    clang = read(joinpath(bin_path, triplet(platform), "clang"), String)
                    @test occursin("-fsanitize=memory", clang)
                    @test occursin("-fsanitize-memory-track-origins", clang) == endswith(sanitize, "origins")
                    @test occursin("-fno-sanitize-memory-param-retval", clang) == (!retval && clang_version >= v"16")
                end
            end
        end
    end

    @testset "Concurrent initialization" begin
        # the shard list must never be observed partially filled by concurrent callers
        expected = length(BinaryBuilderBase.all_compiler_shards())
        @test expected > 0
        BinaryBuilderBase.ALL_SHARDS[] = nothing
        lengths = fetch.([Threads.@spawn length(BinaryBuilderBase.all_compiler_shards()) for _ in 1:64])
        @test all(==(expected), lengths)
    end

    @test_throws ErrorException CompilerShard("GCCBootstrap", v"4", Platform("x86_64", "linux"), :invalid_archive_type)

    @testset "Rust toolchain selection" begin
        platform = Platform("x86_64", "linux")
        common_opts = (preferred_gcc_version=v"9", compilers=[:c, :rust])

        shards = choose_shards(platform; preferred_rust_version = v"1.73", (common_opts)... )
        @test filter(s-> s.name == "RustBase", shards)[end].version == v"1.73"
        @test filter(s-> s.name == "RustToolchain", shards)[end].version == v"1.73"

        @test_throws ErrorException choose_shards(platform; preferred_rust_version = v"1.78", (common_opts)...)
    end

    @testset "Go toolchain selection" begin
        platform = Platform("x86_64", "linux")
        common_opts = (preferred_gcc_version=v"9", compilers=[:c, :go])

        shards = choose_shards(platform; preferred_go_version = v"1.13", (common_opts)... )
        @test filter(s-> s.name == "Go", shards)[end].version == v"1.13"

        # 1.14 was never added, so use that as the testcase here
        @test_throws ErrorException choose_shards(platform; preferred_go_version = v"1.14", (common_opts)...)
    end

    @testset "OCaml toolchain selection" begin
        platform = Platform("x86_64", "linux")
        common_opts = (preferred_gcc_version=v"9", compilers=[:c, :ocaml])

        shards = choose_shards(platform; preferred_ocaml_version = v"5.3", (common_opts)... )
        @test filter(s-> s.name == "OCaml", shards)[end].version == v"5.3"

        @test_throws ErrorException choose_shards(platform; preferred_ocaml_version = v"4.1", (common_opts)...)
    end

    @testset "GCC ABI matching" begin
        # Preferred libgfortran version and C++ string ABI
        platform = Platform("x86_64", "freebsd")
        shard = CompilerShard("GCCBootstrap", v"4.8.5", Platform("x86_64", "linux"; libc="musl"), :squashfs, target = platform)
        @test preferred_libgfortran_version(platform, shard) == v"3"
        @test preferred_cxxstring_abi(platform, shard) == "cxx03"
        shard = CompilerShard("GCCBootstrap", v"5.2.0", Platform("x86_64", "linux"; libc="musl"), :squashfs, target = platform)
        @test preferred_libgfortran_version(platform, shard) == v"3"
        @test preferred_cxxstring_abi(platform, shard) == "cxx11"
        shard = CompilerShard("GCCBootstrap", v"7.1.0", Platform("x86_64", "linux"; libc="musl"), :squashfs, target = platform)
        @test preferred_libgfortran_version(platform, shard) == v"4"
        @test preferred_cxxstring_abi(platform, shard) == "cxx11"
        shard = CompilerShard("GCCBootstrap", v"9.1.0", Platform("x86_64", "linux"; libc="musl"), :squashfs, target = platform)
        @test preferred_libgfortran_version(platform, shard) == v"5"
        @test preferred_cxxstring_abi(platform, shard) == "cxx11"
        shard = CompilerShard("LLVMBootstrap", v"4.8.5", Platform("x86_64", "linux"; libc="musl"), :squashfs)
        @test_throws ErrorException preferred_libgfortran_version(platform, shard)
        @test_throws ErrorException preferred_cxxstring_abi(platform, shard)
        platform = Platform("x86_64", "linux"; libc="musl")
        shard = CompilerShard("GCCBootstrap", v"4.8.5", Platform("x86_64", "linux"; libc="musl"), :squashfs, target = Platform("x86_64", "macos"))
        @test_throws ErrorException preferred_libgfortran_version(platform, shard)
        shard = CompilerShard("GCCBootstrap", v"4.8.5", Platform("x86_64", "linux"; libc="musl"), :squashfs, target = Platform("x86_64", "linux"; libc="glibc"))
        @test_throws ErrorException preferred_cxxstring_abi(platform, shard)
        shard = CompilerShard("GCCBootstrap", v"1.2.3", Platform("x86_64", "linux"; libc="musl"), :squashfs, target = Platform("x86_64", "windows"))
        @test_throws ErrorException preferred_cxxstring_abi(platform, shard)
        @test_throws ErrorException preferred_libgfortran_version(platform, shard)

        # With no constraints, we should get them all back
        @test gcc_version(Platform("x86_64", "linux"), available_gcc_builds) == getversion.(available_gcc_builds)

        # Filter for FreeBSD.  No version of LLVM is specified, all versions
        # should be available
        @test gcc_version(Platform("x86_64", "freebsd"), available_gcc_builds) == getversion.(available_gcc_builds)
        # With LLVM 11 all versions of GCC are still allowed
        @test gcc_version(Platform("x86_64", "freebsd"), available_gcc_builds; llvm_version=v"11") == getversion.(available_gcc_builds)
        # With LLVM 12 we can only use GCC 6+
        @test gcc_version(Platform("x86_64", "freebsd"), available_gcc_builds; llvm_version=v"12") ==
            filter(≥(v"6"), getversion.(available_gcc_builds))
        # We can only use GCC 9+ on AArch64
        @test gcc_version(Platform("aarch64", "freebsd"), available_gcc_builds) ==
            filter(≥(v"9"), getversion.(available_gcc_builds))

        # libgfortran v3 and libstdcxx 22 restrict us to only v4.8, v5.2 and v6.1
        p = Platform("x86_64", "linux"; libgfortran_version=v"3", libstdcxx_version=v"3.4.22")
        @test gcc_version(p, available_gcc_builds) == [v"4.8.5", v"5.2.0", v"6.1.0"]
        p["march"] = "avx"
        @test gcc_version(p, available_gcc_builds) == [v"5.2.0", v"6.1.0"]

        # Adding `"cxx11"` eliminates `v"4.X"`:
        p = Platform("x86_64", "linux"; libgfortran_version=v"3", cxxstring_abi="cxx11")
        @test gcc_version(p, available_gcc_builds) == [v"5.2.0", v"6.1.0"]
        # AVX-512 requires GCC 7
        p = Platform("x86_64", "linux"; cxxstring_abi="cxx11", march = "avx512")
        @test first(sort!(gcc_version(p, available_gcc_builds))) == v"7.1.0"

        # Just libgfortran v3 allows GCC 6 as well though
        p = Platform("x86_64", "linux"; libgfortran_version=v"3")
        @test gcc_version(p, available_gcc_builds) == [v"4.8.5", v"5.2.0", v"6.1.0"]

        # Test libgfortran version v4, then splitting on libstdcxx_version:
        p = Platform("x86_64", "linux"; libgfortran_version=v"4")
        @test gcc_version(p, available_gcc_builds) == [v"7.1.0"]
        p = Platform("x86_64", "linux"; libgfortran_version=v"4", libstdcxx_version=v"3.4.23")
        @test gcc_version(p, available_gcc_builds) == [v"7.1.0"]
        p = Platform("aarch64", "linux"; libgfortran_version=v"4", libstdcxx_version=v"3.4.23", march="thunderx2")
        @test gcc_version(p, available_gcc_builds) == [v"7.1.0"]

        p = Platform("armv7l", "linux"; march="neonvfpv4")
        @test gcc_version(p, available_gcc_builds) == [v"5.2.0", v"6.1.0", v"7.1.0", v"8.1.0", v"9.1.0", v"10.2.0", v"11.1.0", v"12.1.0", v"13.2.0", v"14.2.0", v"15.2.0", v"12.0.1-iains"]

        # When Rust is used on x86_64 Windows, we have to use at least binutils
        # 2.25, which we bundle with at least GCC 5.
        p = Platform("x86_64", "windows"; libgfortran_version=v"3")
        @test gcc_version(p, available_gcc_builds, [:c, :go]) == [v"4.8.5", v"5.2.0", v"6.1.0"]
        @test gcc_version(p, available_gcc_builds, [:c, :rust]) == [v"5.2.0", v"6.1.0"]
    end

    @testset "Compiler wrappers" begin
        platform = Platform("x86_64", "linux"; libc="musl")
        @testset "$(triplet(platform))" begin
            mktempdir() do bin_path
                platform_bin_dir = joinpath(bin_path, triplet(platform))
                generate_compiler_wrappers!(platform; bin_path = bin_path)
                # Make sure the C++ string ABI is not set
                @test !occursin("-D_GLIBCXX_USE_CXX11_ABI", read(joinpath(platform_bin_dir, "gcc"), String))
                # Make sure gfortran doesn't use ccache when BinaryBuilderBase.use_ccache is true
                BinaryBuilderBase.use_ccache[] && @test !occursin("ccache", read(joinpath(platform_bin_dir, "gfortran"), String))
            end
        end
        platform = Platform("x86_64", "linux"; libc="musl", cxxstring_abi="cxx03")
        @testset "$(triplet(platform))" begin
            mktempdir() do bin_path
                platform_bin_dir = joinpath(bin_path, triplet(platform))
                generate_compiler_wrappers!(platform; bin_path = bin_path)
                gcc = read(joinpath(platform_bin_dir, "gcc"), String)
                # Make sure the C++ string ABI is set as expected
                @test occursin("-D_GLIBCXX_USE_CXX11_ABI=0", gcc)
                # Make sure the unsafe flags check is there
                @test occursin("You used one or more of the unsafe flags", gcc)
            end
        end
        platform = Platform("x86_64", "linux"; libc="musl", cxxstring_abi="cxx11")
        @testset "$(triplet(platform))" begin
            mktempdir() do bin_path
                platform_bin_dir = joinpath(bin_path, triplet(platform))
                generate_compiler_wrappers!(platform; bin_path = bin_path, allow_unsafe_flags = true)
                gcc = read(joinpath(platform_bin_dir, "gcc"), String)
                # Make sure the C++ string ABI is set as expected
                @test occursin("-D_GLIBCXX_USE_CXX11_ABI=1", gcc)
                # Make sure the unsafe flags check is not there in this case
                @test !occursin("You used one or more of the unsafe flags", gcc)
            end
        end
        platform = Platform("aarch64", "macos")
        @testset "$(triplet(platform))" begin
            mktempdir() do bin_path
                platform_bin_dir = joinpath(bin_path, triplet(platform))
                generate_compiler_wrappers!(platform; bin_path = bin_path, gcc_version = v"4")
                if Sys.isunix()
                     cd(platform_bin_dir) do
                         @test readchomp(`./xcrun echo foo`) == "foo"
                         withenv("SDKROOT" => "/bar") do
                             @test readchomp(`./xcrun --show-sdk-path`) == "/bar"
                             @test readchomp(`./xcrun --show-sdk-path echo foo`) == "/bar\nfoo"
                             @test readchomp(`./xcrun --sdk /baz --show-sdk-path echo foo`) == "/baz\nfoo"
                        end
                    end
                end
            end
        end
        platform = Platform("x86_64", "freebsd")
        @testset "$(triplet(platform))" begin
            mktempdir() do bin_path
                platform_bin_dir = joinpath(bin_path, triplet(platform))
                generate_compiler_wrappers!(platform; bin_path = bin_path, compilers = [:c, :rust, :go])
                clang = read(joinpath(platform_bin_dir, "clang"), String)
                # Check link flags
                @test occursin("-L/opt/$(triplet(platform))/$(triplet(platform))/lib", clang)
                # Other compilers
                @test occursin("GOOS=\"freebsd\"", read(joinpath(platform_bin_dir, "go"), String))
                @test occursin("--target=x86_64-unknown-freebsd", read(joinpath(platform_bin_dir, "rustc"), String))
            end
        end
        platform = Platform("x86_64", "linux"; libc="glibc", cxxstring_abi="cxx11")
        @testset "$(triplet(platform))" begin
            mktempdir() do bin_path
                platform_bin_dir = joinpath(bin_path, triplet(platform))
                generate_compiler_wrappers!(platform; bin_path = bin_path, compilers = [:c], gcc_version=v"5")
                clang = read(joinpath(platform_bin_dir, "clang"), String)
                # Check link flags
                @test occursin("-L/opt/$(aatriplet(platform))/lib/gcc/opt/$(aatriplet(platform))/lib/gcc", clang)
            end
        end
    end
end
