using Test
using Pkg, Base.BinaryPlatforms
using Pkg.Artifacts: archive_artifact, artifact_exists, create_artifact, remove_artifact
using BinaryBuilderBase
using BinaryBuilderBase: getname, getpkg, dependencify, destdir, PKG_VERSIONS, get_addable_spec, cached_git_clone
using JSON
using LibGit2
using ObjectFile
using ConstructionBase

# Define equality between dependencies, in order to carry out the tests below.
# In some cases we want to test that only the PackageSpec match, instead of the full struct.
Base.:(==)(a::D, b::D) where {D<:AbstractDependency} = getproperties(a) == getproperties(b)
Base.isapprox(a::D, b::D)  where {D<:AbstractDependency} = getpkg(a) == getpkg(b)

function with_temp_project(f::Function)
    mktempdir() do dir
        Pkg.activate(dir) do
            f(dir)
        end
    end
end

function test_setup_dependencies(prefix, dependencies, platform)
    if VERSION >= v"1.11.0-"
        # A warning is issued in Julia v1.11:
        # <https://github.com/JuliaPackaging/BinaryBuilderBase.jl/issues/358>.
        setup_dependencies(prefix, dependencies, platform)
    else
        @test_logs setup_dependencies(prefix, dependencies, platform)
    end
end

@testset "Dependency artifact selection" begin
    mktempdir() do dir
        # The JLL declares the helper, but only the resolved project knows its path.
        project = mkpath(joinpath(dir, "project"))
        root = mkpath(joinpath(dir, "Example_jll"))
        pkg = mkpath(joinpath(root, ".pkg"))
        helper = mkpath(joinpath(project, "Helper", "src"))
        uuid = "e9c2c78f-9700-4ce5-8ac9-295f80d65670"
        write(joinpath(root, "Project.toml"), "[deps]\nSelectorHelper = \"$uuid\"\n")
        write(joinpath(project, "Project.toml"), "[deps]\n")
        write(joinpath(project, "Manifest.toml"), """
            manifest_format = "2.0"
            [[deps.SelectorHelper]]
            uuid = "$uuid"
            path = "Helper"
            """)
        write(joinpath(helper, "SelectorHelper.jl"), """
            module SelectorHelper
            function compatible(a, b, ar, br)
                build, host = ar ? (b, a) : (a, b)
                return VersionNumber(build) <= VersionNumber(host)
            end
            end
            """)

        toml = joinpath(root, "Artifacts.toml")
        write(toml, """
            [[Example]]
            arch = "x86_64"
            os = "macos"
            os_version = "20"
            libstdcxx_version = "3.4.22"
            toolkit = "12.0"
            lazy = true
            git-tree-sha1 = "0123456789012345678901234567890123456789"
                [[Example.download]]
                url = "https://example.invalid/Example.tar.gz"
            """)
        function select(version)
            p = Platform("x86_64", "macos"; os_version=v"21", libstdcxx_version=v"3.4.30",
                         toolkit=version)
            p = HostPlatform(BinaryBuilderBase.normalize_platform(p))
            BinaryBuilderBase.dependency_artifact_meta("Example", toml, p, project)
        end
        @test select("12.0")["lazy"]
        @test select("12.6") === nothing

        selector = joinpath(pkg, "select_artifacts.jl")
        write(selector, """
            using TOML, Artifacts, Base.BinaryPlatforms
            include("platform_augmentation.jl")
            artifacts_toml = joinpath(dirname(@__DIR__), "Artifacts.toml")
            platform = augment_platform!(HostPlatform(parse(Platform, only(ARGS))))
            artifacts = select_downloadable_artifacts(artifacts_toml; platform, include_lazy=true)
            TOML.print(stdout, artifacts)
            """)
        augmentation = joinpath(pkg, "platform_augmentation.jl")
        sanitize = BinaryBuilderBase.SANITIZE_TAG_IS_STRICT ? nothing : "none"
        write(augmentation, """
            using SelectorHelper
            function augment_platform!(p)
                @assert get(tags(p), "sanitize", nothing) == $(repr(sanitize))
                BinaryPlatforms.set_compare_strategy!(p, "toolkit", SelectorHelper.compatible)
                return p
            end
            """)
        @test select("12.6")["toolkit"] == "12.0"
        @test select("11.0") === nothing

        # Like Pkg, run the selector from its own directory.
        write(selector, """
            isfile("platform_augmentation.jl") || error("wrong directory")
            print("")
            """)
        @test select("12.0") === nothing

        # A custom selector can decline a mapping even if there is an exact match.
        rm(augmentation)
        write(selector, "")
        @test select("12.0") === nothing
        write(selector, "print(\"[invalid\")")
        @test_throws ErrorException select("12.0")
        write(selector, "print(\"[Example]\")")
        @test_throws ErrorException select("12.0")
        write(selector, "exit(1)")
        @test_throws ProcessFailedException select("12.0")
    end
end

@testset "Host artifacts for dependency selectors" begin
    mktempdir() do dir
        # Example_jll's selector loads SelectorHelper, whose own selector loads
        # SelectorDependency. Both need a host artifact to initialize, so these have to
        # be installed dependencies first. Unrelated has an artifact too, but no
        # selector loads it.
        artifact(contents) = create_artifact(d -> write(joinpath(d, "file"), contents))
        hashes = Dict(name => artifact(name * string(rand(UInt64)))
                      for name in ("HelperData", "LazyData", "DependencyData", "UnrelatedData"))
        tarball(name) = joinpath(dir, name * ".tar.gz")
        sha256s = Dict(name => archive_artifact(hash, tarball(name)) for (name, hash) in hashes)
        foreach(remove_artifact, values(hashes))
        stanza(name, lazy=false) = """
            [$name]
            git-tree-sha1 = "$(hashes[name])"
            lazy = $lazy
                [[$name.download]]
                url = "file://$(tarball(name))"
                sha256 = "$(sha256s[name])"
            """

        names = ("Example_jll", "SelectorHelper", "SelectorDependency", "Unrelated")
        uuids = Dict(name => string(Base.UUID(rand(UInt128))) for name in names)
        artifacts_uuid = "56f22d72-fd6d-98f1-02f0-08ddc0907c33"
        project = mkpath(joinpath(dir, "project"))
        write(joinpath(project, "Project.toml"), "[deps]\n")
        manifest_file = joinpath(project, "Manifest.toml")
        write(manifest_file, """
            manifest_format = "2.0"
            [[deps.Artifacts]]
            uuid = "$artifacts_uuid"
            [[deps.Example_jll]]
            uuid = "$(uuids["Example_jll"])"
            deps = ["SelectorHelper"]
            path = "Example_jll"
            [[deps.SelectorHelper]]
            uuid = "$(uuids["SelectorHelper"])"
            deps = ["Artifacts", "SelectorDependency"]
            path = "SelectorHelper"
            [[deps.SelectorDependency]]
            uuid = "$(uuids["SelectorDependency"])"
            deps = ["Artifacts"]
            path = "SelectorDependency"
            [[deps.Unrelated]]
            uuid = "$(uuids["Unrelated"])"
            path = "Unrelated"
            """)
        function package(name, deps, artifact=nothing)
            mkpath(joinpath(project, name, "src"))
            write(joinpath(project, name, "Project.toml"), """
                name = "$name"
                uuid = "$(uuids[name])"
                [deps]
                $(join(("$dep = \"$(get(uuids, dep, artifacts_uuid))\"" for dep in deps), "\n"))
                """)
            write(joinpath(project, name, "src", name * ".jl"), artifact === nothing ?
                  "module $name end\n" :
                  "module $name\nusing Artifacts\n__init__() = artifact\"$artifact\"\nend\n")
        end
        # Select the package's artifacts, including lazy ones, only if `dep` loads.
        function selector(name, dep)
            mkpath(joinpath(project, name, ".pkg"))
            write(joinpath(project, name, ".pkg", "select_artifacts.jl"), """
                using TOML, Artifacts, Base.BinaryPlatforms
                try
                    using $dep
                catch
                end
                artifacts = if @isdefined($dep)
                    platform = HostPlatform(parse(Platform, only(ARGS)))
                    toml = joinpath(dirname(@__DIR__), "Artifacts.toml")
                    select_downloadable_artifacts(toml; platform, include_lazy=true)
                else
                    Dict()
                end
                TOML.print(stdout, artifacts)
                """)
        end
        package("Example_jll", ["SelectorHelper"])
        selector("Example_jll", "SelectorHelper")
        package("SelectorHelper", ["Artifacts", "SelectorDependency"], "HelperData")
        selector("SelectorHelper", "SelectorDependency")
        package("SelectorDependency", ["Artifacts"], "DependencyData")
        package("Unrelated", [])
        write(joinpath(project, "SelectorHelper", "Artifacts.toml"),
              stanza("HelperData") * stanza("LazyData", true))
        write(joinpath(project, "SelectorDependency", "Artifacts.toml"), stanza("DependencyData"))
        write(joinpath(project, "Unrelated", "Artifacts.toml"), stanza("UnrelatedData"))
        toml = joinpath(project, "Example_jll", "Artifacts.toml")
        write(toml, """
            [[Example]]
            arch = "aarch64"
            os = "linux"
            lazy = true
            git-tree-sha1 = "0123456789012345678901234567890123456789"
                [[Example.download]]
                url = "https://example.invalid/Example.tar.gz"
            """)

        select() = BinaryBuilderBase.dependency_artifact_meta(
            "Example", toml, Platform("aarch64", "linux"), project)
        manifest = Pkg.Types.read_manifest(manifest_file)
        jlls = Set([Base.UUID(uuids["Example_jll"])])
        install() = BinaryBuilderBase.install_selector_host_artifacts(manifest, manifest_file,
                                                                      jlls, project)
        # The artifacts are local, so don't ask a package server for them.
        withenv("JULIA_PKG_SERVER" => "") do
            try
                @test select() === nothing
                install()
                @test artifact_exists(hashes["DependencyData"])
                @test artifact_exists(hashes["HelperData"])
                @test !artifact_exists(hashes["LazyData"])
                @test !artifact_exists(hashes["UnrelatedData"])
                @test select()["git-tree-sha1"] == "0123456789012345678901234567890123456789"

                # A host artifact that can't be installed is an error, not an empty selection.
                remove_artifact(hashes["HelperData"])
                rm(tarball("HelperData"))
                @test_throws ErrorException install()
            finally
                foreach(remove_artifact, values(hashes))
            end
        end
    end
end

@testset "Dependencies" begin
    name = "Foo_jll"
    dep = Dependency(PackageSpec(; name = name); platforms=supported_platforms(; experimental=true, exclude=!Sys.isapple))
    @test Dependency(name) ≈ dep
    @test !is_host_dependency(dep)
    @test is_target_dependency(dep)
    @test is_build_dependency(dep)
    @test is_runtime_dependency(dep)
    @test !is_top_level_dependency(dep)
    @test getname(dep) == name
    @test getname(PackageSpec(; name = name)) == name
    @test getpkg(dep) == PackageSpec(; name = name)
    @test getcompat(dep) == ""

    build_version = v"1.2.3"
    dep_buildver = Dependency(PackageSpec(; name = name), build_version)
    @test Dependency(name, build_version) == dep_buildver
    @test getname(dep_buildver) == name
    @test getpkg(dep_buildver) == PackageSpec(; name = name, version = PKG_VERSIONS.VersionSpec(build_version))
    @test getcompat(dep_buildver) == ""

    # the same but with compat info
    dep_buildver = Dependency(PackageSpec(; name = name), build_version; compat = "~1.2", platforms=[Platform("x86_64", "linux"; cxxstring_abi="cxx11")])
    @test Dependency(name, build_version) ≈ dep_buildver
    @test getname(dep_buildver) == name
    @test getpkg(dep_buildver) == PackageSpec(; name = name, version = PKG_VERSIONS.VersionSpec(build_version))
    @test getcompat(dep_buildver) == "~1.2"

    # the same but only with compat specifier
    dep_compat = Dependency(PackageSpec(; name); compat = "2, ~$(build_version)")
    @test Dependency(name, build_version) ≈ dep_compat
    @test getname(dep_compat) == name
    @test getpkg(dep_compat) == PackageSpec(; name, version = PKG_VERSIONS.VersionSpec(build_version))
    @test getcompat(dep_compat) == "2, ~$(build_version)"

    # if build_version and compat don't match, an error should be thrown
    @test_throws ArgumentError Dependency(PackageSpec(; name = name), build_version; compat = "2.0")

    run_dep = RuntimeDependency(PackageSpec(; name); compat="3.14")
    @test RuntimeDependency(name) ≈ run_dep
    @test !is_host_dependency(run_dep)
    @test is_target_dependency(run_dep)
    @test !is_build_dependency(run_dep)
    @test is_runtime_dependency(run_dep)
    @test !is_top_level_dependency(run_dep)
    @test getname(run_dep) == name
    @test getname(PackageSpec(; name)) == name
    @test getpkg(run_dep) == PackageSpec(; name)
    @test getcompat(run_dep) == "3.14"
    # We should be able to convert a `Vector{RuntimeDependency}` to `Vector{Dependency}`
    @test Dependency[RuntimeDependency(name; compat="~1.8", platforms=[Platform("aarch64", "macos"; cxxstring_abi="cxx03")])] ==
        [Dependency(name; compat="~1.8", platforms=[Platform("aarch64", "macos"; cxxstring_abi="cxx03")])]
    @test @test_logs((:warn, r"was defined as top-level"), Dependency[RuntimeDependency(name; top_level=true)]) ==
        [@test_logs((:warn, r"was defined as top-level"), Dependency(name; top_level=true))]
    # If the version in the PackageSpec and the compat don't match, an error should be thrown
    @test_throws ArgumentError RuntimeDependency(PackageSpec(; name, version=v"1.2.3"); compat = "2.0")

    build_name = "Foo_headers_jll"
    build_dep = BuildDependency(PackageSpec(; name = build_name))
    @test BuildDependency(build_name) == build_dep
    @test !is_host_dependency(build_dep)
    @test is_target_dependency(build_dep)
    @test is_build_dependency(build_dep)
    @test !is_runtime_dependency(build_dep)
    @test !is_top_level_dependency(build_dep)
    @test getname(build_dep) == build_name
    @test getname(PackageSpec(; name = build_name)) == build_name
    @test getpkg(build_dep) == PackageSpec(; name = build_name)

    host_name = "Patchelf_jll"
    host_dep = HostBuildDependency(PackageSpec(; name = host_name))
    @test HostBuildDependency(host_name) == host_dep
    @test is_host_dependency(host_dep)
    @test !is_target_dependency(host_dep)
    @test is_build_dependency(host_dep)
    @test !is_runtime_dependency(host_dep)
    @test !is_top_level_dependency(host_dep)
    @test getname(host_dep) == host_name
    @test getname(PackageSpec(; name = host_name)) == host_name
    @test getpkg(host_dep) == PackageSpec(; name = host_name)

    top_level_name = "MPIPreferences"
    @test_logs (:warn, r"deprecated") @test_throws ArgumentError Dependency(PackageSpec(; name=top_level_name); platforms=supported_platforms(; exclude=!Sys.isapple), top_level=true)
    @test_throws ArgumentError RuntimeDependency(PackageSpec(; name=top_level_name); platforms=supported_platforms(; exclude=!Sys.isapple), top_level=true)

    top_level_dep = @test_logs (:warn, r"deprecated") Dependency(PackageSpec(; name = top_level_name); top_level=true)
    @test is_top_level_dependency(top_level_dep)
    top_level_dep = RuntimeDependency(PackageSpec(; name = top_level_name); top_level=true)
    @test is_top_level_dependency(top_level_dep)

    plat_nosan = Platform("x86_64", "linux")
    plat_msan = Platform("x86_64", "linux"; sanitize="memory")
    plat_asan = Platform("x86_64", "linux"; sanitize="address")
    dep_nosan = Dependency(name; platforms=[plat_nosan])
    dep_msan = Dependency(name; platforms=[plat_msan])
    dep_asan = Dependency(name; platforms=[plat_asan])
    dep_allsans = Dependency(name; platforms=[plat_nosan, plat_msan, plat_asan])
    @testset "Filter dependencies by platform" begin
        @test filter_platforms([dep, dep_buildver, dep_compat], Platform("x86_64", "linux"; cxxstring_abi="cxx03")) == [dep_compat]
        @test filter_platforms([dep, dep_buildver, dep_compat], Platform("x86_64", "macos")) == [dep, dep_compat]
        @test filter_platforms([dep_nosan, dep_msan, dep_asan, dep_allsans], plat_nosan) == [dep_nosan, dep_allsans]
        @test filter_platforms([dep_nosan, dep_msan, dep_asan, dep_allsans], plat_msan) == [dep_msan, dep_allsans]
        @test filter_platforms([dep_nosan, dep_msan, dep_asan, dep_allsans], plat_asan) == [dep_asan, dep_allsans]
    end

    @testset "JSON (de)serialization" begin
        jdep = JSON.lower(dep)
        @test jdep == Dict("type" => "dependency", "name" => name, "uuid" => nothing, "compat" => "", "version-major" => 0x0, "version-minor" => 0x0, "version-patch" => 0x0, "platforms" => ["x86_64-apple-darwin", "aarch64-apple-darwin"], "top_level" => false)
        @test dependencify(jdep) == dep

        jrun_dep = JSON.lower(run_dep)
        @test jrun_dep == Dict("type" => "runtimedependency", "name" => name, "uuid" => nothing, "compat" => "3.14", "version-major" => 0x0, "version-minor" => 0x0, "version-patch" => 0x0, "platforms" => ["any"], "top_level" => false)
        @test dependencify(jrun_dep) == run_dep

        jdep_buildver = JSON.lower(dep_buildver)
        @test jdep_buildver == Dict("type" => "dependency", "name" => name, "uuid" => nothing, "compat" => "~1.2", "version-major" => 0x0, "version-minor" => 0x0, "version-patch" => 0x0, "platforms" => ["x86_64-linux-gnu-cxx11"], "top_level" => false, "build_version" => string(build_version))
        @test dependencify(jdep_buildver) == dep_buildver

        # A package added from git, as `get_addable_spec` returns it
        git_dep = BuildDependency(PackageSpec(; name = "Baz_jll", uuid = "00000000-1111-2222-3333-444444444444",
                                              url = "https://github.com/JuliaBinaryWrappers/Baz_jll.jl.git",
                                              rev = "0123456789abcdef0123456789abcdef01234567",
                                              tree_hash = Base.SHA1("89abcdef0123456789abcdef0123456789abcdef")))
        jgit_dep = JSON.lower(git_dep)
        @test jgit_dep["url"] == "https://github.com/JuliaBinaryWrappers/Baz_jll.jl.git"
        @test jgit_dep["rev"] == "0123456789abcdef0123456789abcdef01234567"
        @test jgit_dep["tree_hash"] == "89abcdef0123456789abcdef0123456789abcdef"
        @test dependencify(jgit_dep) == git_dep
        # ...also after a round trip through a JSON string
        @test dependencify(JSON.parse(JSON.json(git_dep); dicttype=Dict)) == git_dep

        jbuild_dep = JSON.lower(build_dep)
        @test jbuild_dep == Dict("type" => "builddependency", "name" => build_name, "uuid" => nothing, "compat" => "", "version-major" => 0x0, "version-minor" => 0x0, "version-patch" => 0x0, "platforms" => ["any"], "top_level" => false)
        @test dependencify(jbuild_dep) == build_dep

        jhost_dep = JSON.lower(host_dep)
        @test jhost_dep == Dict("type" => "hostdependency", "name" => host_name, "uuid" => nothing, "compat" => "", "version-major" => 0x0, "version-minor" => 0x0, "version-patch" => 0x0, "platforms" => ["any"], "top_level" => false)
        @test dependencify(jhost_dep) == host_dep

        full_dep = Dependency(PackageSpec(; name = "Baz_jll", uuid = "00000000-1111-2222-3333-444444444444", version = PKG_VERSIONS.VersionSpec("3.1.4")))
        jfull_dep = JSON.lower(full_dep)
        @test jfull_dep == Dict("type" => "dependency", "name" => "Baz_jll", "uuid" => "00000000-1111-2222-3333-444444444444", "compat" => "", "version-major" => 0x3, "version-minor" => 0x1, "version-patch" => 0x4, "platforms" => ["any"], "top_level" => false)
        @test dependencify(jfull_dep) == full_dep
        @test_throws ErrorException dependencify(Dict("type" => "git"))

        jtop_level_dep = JSON.lower(top_level_dep)
        @test jtop_level_dep == Dict("type" => "runtimedependency", "name" => "MPIPreferences", "uuid" => nothing, "compat" => "", "version-major" => 0x0, "version-minor" => 0x0, "version-patch" => 0x0, "platforms" => ["any"], "top_level" => true)
        @test dependencify(jtop_level_dep) == top_level_dep
    end

    @testset "Setup" begin
        @test BinaryBuilderBase.get_addable_spec("LLVM_jll", v"13.0.0+2") ==
            PackageSpec(
                name="LLVM_jll",
                uuid="86de99a1-58d6-5da7-8064-bd56ce2e322c",
                tree_hash=Base.SHA1("83481d62501cf2ef22bed745dbcedc4e75fa6e95"),
                version=PKG_VERSIONS.VersionSpec("*"),
                url="https://github.com/JuliaBinaryWrappers/LLVM_jll.jl.git",
                rev="2772761b330d51146ace3125b26acdad0df4f30f",
            )

        with_temp_project() do dir
            prefix = Prefix(dir)
            dependencies = [
                Dependency("Zlib_jll")
            ]
            platform = HostPlatform()
            ap = test_setup_dependencies(prefix, getpkg.(dependencies), platform)
            @test "libz." * platform_dlext(platform) in readdir(last(libdirs(Prefix(destdir(dir, platform)))))
            @test sort!(readdir(joinpath(destdir(dir, platform), "include"))) == ["zconf.h", "zlib.h"]

            # Since Julia v1.9 Zlib_jll doesn't have logs directory at all
            @static if VERSION < v"1.9-DEV"
                zlib_log_files = if os(platform) == "macos"
                    ["Zlib.log.gz", "fix_identity_mismatch_libz.1.2.12.dylib.log.gz", "ldid_libz.1.2.12.dylib.log.gz"]
                else
                    ["Zlib.log.gz"]
                end
                zlib_log_dir = @static if VERSION ≥ v"1.7.3"
                    joinpath(destdir(dir, platform), "logs", "Zlib")
                else
                    joinpath(destdir(dir, platform), "logs")
                end
                @test sort!(readdir(zlib_log_dir)) == zlib_log_files
            end

            # Make sure the directories are emptied by `cleanup_dependencies`
            @test_nowarn cleanup_dependencies(prefix, ap, platform)
            @test readdir(joinpath(destdir(dir, platform), "include")) == []
            # Since Julia v1.7.3 we use builds of Zlib which have logs in
            # subdirectories of `${prefix}/logs`, so those subdirectories are
            # left there empty, cannot be removed by `cleanup_dependencies`.
            @test readdir(joinpath(destdir(dir, platform), "logs")) == [] broken=VERSION≥v"1.7.3"
        end

        # Setup a dependency of a JLL package which is also a standard library
        with_temp_project() do dir
            prefix = Prefix(dir)
            dependencies = [
                Dependency("LibCURL_jll")
            ]
            platform = HostPlatform()
            ap = test_setup_dependencies(prefix, getpkg.(dependencies), platform)
            @test "libcurl." * platform_dlext(platform) in readdir(last(libdirs(Prefix(destdir(dir, platform)))))
            @test "curl.h" in readdir(joinpath(destdir(dir, platform), "include", "curl"))
            @test "libssh2." * platform_dlext(platform) in readdir(last(libdirs(Prefix(destdir(dir, platform)))))

            # Make sure the directories are emptied by `cleanup_dependencies`
            @test_nowarn cleanup_dependencies(prefix, ap, platform)
            # This should be empty, but the `curl/` directory is left here, empty
            @test readdir(joinpath(destdir(dir, platform), "include")) == [] broken=true
            # Since Julia v1.7.3 we use builds of LibCURL and its dependencies which have logs
            # in subdirectories of `${prefix}/logs`, so we have the same problem as above:
            # those subdirectories are left there empty, cannot be removed by
            # `cleanup_dependencies`.
            @test readdir(joinpath(destdir(dir, platform), "logs")) == [] broken=VERSION≥v"1.7.3"
        end

        # Setup a dependency that doesn't have a mapping for the given platform
        with_temp_project() do dir
            prefix = Prefix(dir)
            dependencies = [
                Dependency("LibOSXUnwind_jll")
            ]
            platform = Platform("i686", "linux"; libc="musl")
            # `match_mode=:any` is a workaround for
            # <https://github.com/JuliaPackaging/BinaryBuilderBase.jl/issues/358>.
            @test_logs (:warn, r"^Missing direct dependencies for platform i686-linux-musl: LibOSXUnwind_jll v[0-9.+]+\n") match_mode=(VERSION >= v"1.11.0-" ? :any : :all) begin
                setup_dependencies(prefix, getpkg.(dependencies), platform)
            end
            @test "destdir" ∉ readdir(dirname(destdir(dir, platform)))
        end

        # GLFW_jll supports Windows, but the X11 libraries it uses on other platforms don't
        with_temp_project() do dir
            prefix = Prefix(dir)
            dependencies = [PackageSpec(; name="GLFW_jll", version="3.4.0")]
            platform = Platform("x86_64", "windows")
            logs, artifact_paths = Test.collect_test_logs() do
                setup_dependencies(prefix, dependencies, platform)
            end
            @test !isempty(artifact_paths)
            messages = [string(log.message) for log in logs]
            @test !any(contains("Missing direct dependencies"), messages)
            transitive = filter(contains("Missing transitive dependencies for platform x86_64-w64-mingw32: "), messages)
            @test length(transitive) == 1
            @test contains(only(transitive), "Xorg_libXcursor_jll v")
        end

        # Test setup of dependencies that depend on the Julia version
        with_temp_project() do dir
            prefix = Prefix(dir)
            dependencies = [Dependency("GMP_jll")]
            platform = Platform("x86_64", "linux"; julia_version=v"1.5")

            # Test that a particular version of GMP is installed
            @test !isempty(test_setup_dependencies(prefix, getpkg.(dependencies), platform))
            @test isfile(joinpath(destdir(dir, platform), "lib", "libgmp.so.10.3.2"))
        end

        # Next, test on Julia v1.6
        with_temp_project() do dir
            prefix = Prefix(dir)
            dependencies = [Dependency("GMP_jll")]
            platform = Platform("x86_64", "linux"; julia_version=v"1.6")

            # Test that a particular version of GMP is installed
            test_setup_dependencies(prefix, getpkg.(dependencies), platform)
            @test isfile(joinpath(destdir(dir, platform), "lib", "libgmp.so.10.4.0"))
        end

        # Next, build a set of dependencies that are not instantiatable as-is:
        with_temp_project() do dir
            prefix = Prefix(dir)
            dependencies = [
                 Dependency("GMP_jll", v"6.1.2"),
                 Dependency("MPFR_jll",v"4.1.0"),
            ]

            # Test that this is not instantiatable with either Julia v1.5 or v1.6
            platform = Platform("x86_64", "linux"; julia_version=v"1.5")
            @test_throws Pkg.Resolve.ResolverError setup_dependencies(prefix, getpkg.(dependencies), platform)
            platform = Platform("x86_64", "linux"; julia_version=v"1.6")
            @test_throws Pkg.Resolve.ResolverError setup_dependencies(prefix, getpkg.(dependencies), platform)

            # If we don't give a `julia_version`, then we are FULLY UNSHACKLED.
            platform = Platform("x86_64", "linux")
            test_setup_dependencies(prefix, getpkg.(dependencies), platform)
            @test isfile(joinpath(destdir(dir, platform), "lib", "libgmp.so.10.3.2"))
            @test isfile(joinpath(destdir(dir, platform), "lib", "libmpfr.so.6.1.0"))
        end

        # Dependency as a local directory
        for remote_url in (
            "https://github.com/JuliaBinaryWrappers/HelloWorldC_jll.jl",
            "ssh://git@github.com/JuliaBinaryWrappers/HelloWorldC_jll.jl"
        )
            for progressbar in (true, false)
                with_temp_project() do dir
                    mktempdir() do pkgdir
                        prefix = Prefix(dir)
                        # Clone if necessary the remote repository and check out its
                        # working directory in a temporary space.
                        cache_dir = cached_git_clone(remote_url; progressbar)
                        LibGit2.with(LibGit2.clone(cache_dir, pkgdir)) do repo
                            LibGit2.checkout!(repo, "c7f2e95d9c04e218931c14954ecd31ebde72cca5")
                        end
                        dependencies = [
                            PackageSpec(
                                name="HelloWorldC_jll",
                                path=pkgdir,
                            ),
                        ]
                        platform = Platform("x86_64", "linux"; libc="glibc")
                        test_setup_dependencies(prefix, dependencies, platform)
                        @test readdir(joinpath(destdir(dir, platform), "bin")) == ["hello_world"]
                    end
                end
            end
        end

        # Dependency as a remote repository
        with_temp_project() do dir
            prefix = Prefix(dir)
            dependencies = [
                PackageSpec(
                    name="HelloWorldC_jll",
                    url="https://github.com/JuliaBinaryWrappers/HelloWorldC_jll.jl",
                    rev="c7f2e95d9c04e218931c14954ecd31ebde72cca5",
                ),
            ]
            platform = Platform("x86_64", "linux"; libc="glibc")
            test_setup_dependencies(prefix, dependencies, platform)
            @test readdir(joinpath(destdir(dir, platform), "bin")) == ["hello_world"]
        end

        @testset "Sanitize" begin
            with_temp_project() do dir
                prefix = Prefix(dir)
                dependencies = [
                    get_addable_spec("Zlib_jll", v"1.2.12+4")
                ]
                platform = Platform("x86_64", "linux")
                test_setup_dependencies(prefix, dependencies, platform)
                readmeta(joinpath(destdir(dir, platform), "lib", "libz.so")) do ohs
                    foreach(ohs) do oh
                        symbols = symbol_name.(Symbols(oh))
                        # The platform didn't specify the sanitizer, the library shouldn't contain
                        # "asan", "msan", or "tsan" symbols
                        @test !any(contains("asan_"), symbols)
                        @test !any(contains("msan_"), symbols)
                        @test !any(contains("tsan_"), symbols)
                    end
                end
            end
            with_temp_project() do dir
                prefix = Prefix(dir)
                dependencies = [
                    get_addable_spec("Zlib_jll", v"1.2.12+4")
                ]
                platform = Platform("x86_64", "linux"; sanitize="memory")
                test_setup_dependencies(prefix, dependencies, platform)
                readmeta(joinpath(destdir(dir, platform), "lib", "libz.so")) do ohs
                    foreach(ohs) do oh
                        symbols = symbol_name.(Symbols(oh))
                        # Make sure the library contains only "msan" symbols
                        @test !any(contains("asan_"), symbols)
                        @test any(contains("msan_"), symbols)
                        @test !any(contains("tsan_"), symbols)
                    end
                end
            end
        end

        @testset "PackageSpec with version" begin
            # Install a dependency with a specific version number.
            @testset for version in (v"3.24.3+0", "3.24.3")
                with_temp_project() do dir
                    prefix = Prefix(dir)
                    dependencies = [
                        PackageSpec(; name="CMake_jll", version = version)
                    ]
                    platform = Platform("x86_64", "linux"; libc="musl", cxxstring_abi="cxx11")
                    test_setup_dependencies(prefix, dependencies, platform)
                    # The directory contains also executables from CMake dependencies.
                    @test readdir(joinpath(destdir(dir, platform), "bin")) == ["c_rehash", "cmake", "cpack", "ctest", "openssl"]
                end
            end
            if VERSION >= v"1.9.0-0"
                @testset "should error if build is missing from a specific VersionNumber, with `julia_version=nothing`" begin
                    with_temp_project() do dir
                        prefix = Prefix(dir)
                        dependencies = [
                            PackageSpec(; name="CMake_jll", version = v"3.24.3")
                        ]
                        platform = Platform("x86_64", "linux"; libc="musl", cxxstring_abi="cxx11", julia_version=nothing)

                        # Pkg needs to improve its error message here, but assume that it will still throw a pkgerror
                        # https://github.com/JuliaLang/Pkg.jl/issues/4159
                        # Before https://github.com/JuliaLang/Pkg.jl/pull/4151 this would throw a MethodError for `abspath(::Nothing)`
                        # So this test will need fixing if/when that gets backported
                        error_type = if VERSION >= v"1.12.0-0"
                            Pkg.Types.PkgError
                        elseif VERSION >= v"1.10.0-0"
                            MethodError
                        else
                            KeyError
                        end
                        @test_throws error_type setup_dependencies(prefix, dependencies, platform)
                    end
                end
            else
                # The above test doesn't throw before v1.9. Unclear why. Pkg misinterpreting a specific (incorrect)
                # VersionNumber spec as a VersionSpec?
                @test_broken false
            end
        end

        if VERSION >= v"1.10"
            @testset "OS version as upper bound: $(triplet(platform))" for platform in (
                    parse(Platform, "x86_64-apple-darwin14-libgfortran5-cxx11"),
                    parse(Platform, "x86_64-unknown-freebsd14.1-libgfortran5-cxx11"),
                )
                # The artifacts of Zlib_jll v1.4.3 are tagged with the OS version they were
                # built for (darwin14, freebsd14.1).  A target with a newer OS version, like a
                # host platform, can use them too.
                newer_platform = deepcopy(platform)
                newer_platform["os_version"] = Sys.isapple(platform) ? "21" : "15.0"
                for p in (platform, newer_platform)
                    with_temp_project() do dir
                        prefix = Prefix(dir)
                        dependencies = [PackageSpec(; name="Zlib_jll", version="1.4.3")]
                        test_setup_dependencies(prefix, dependencies, p)
                        @test any(startswith("libz."), readdir(joinpath(destdir(dir, p), "lib")))
                    end
                end
            end
        end
    end
end

@testset "resolve_jlls" begin
    # Deps given by name::String
    dependencies = ["OpenSSL_jll",]
    @test_logs (:warn, r"use Dependency instead") begin
        truefalse, resolved_deps = resolve_jlls(dependencies)
        @test truefalse
        @test all(x->getpkg(x).uuid !== nothing, resolved_deps)
    end
    # Deps given by name::PackageSpec
    @test_logs (:warn, r"use Dependency instead") begin
        dependencies = [PackageSpec(name="OpenSSL_jll"),]
        truefalse, resolved_deps = resolve_jlls(dependencies)
        @test truefalse
        @test all(x->getpkg(x).uuid !== nothing, resolved_deps)
    end
    # Deps given by (name,uuid)::PackageSpec
    dependencies = [Dependency(PackageSpec(name="OpenSSL_jll", uuid="458c3c95-2e84-50aa-8efc-19380b2a3a95")),]
    truefalse, resolved_deps = resolve_jlls(dependencies)
    @test truefalse
    @test all(x->getpkg(x).uuid !== nothing, resolved_deps)
    # Deps given by combination of name::String, name::PackageSpec and (name,uuid)::PackageSpec
    dependencies = [
        Dependency("Zlib_jll"),
        Dependency(PackageSpec(name="Bzip2_jll")),
        Dependency(PackageSpec(name="OpenSSL_jll", uuid="458c3c95-2e84-50aa-8efc-19380b2a3a95")),
    ]
    truefalse, resolved_deps = resolve_jlls(dependencies)
    @test truefalse
    @test all(x->getpkg(x).uuid !== nothing, resolved_deps)
end
