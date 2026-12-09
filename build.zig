const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("z_css", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    mod.addAnonymousImport("wpt_realworld_css", .{
        .root_source_file = b.path("fixtures/realworld.css"),
    });
    mod.addAnonymousImport("wpt_modern_2026_css", .{
        .root_source_file = b.path("fixtures/modern_2026.css"),
    });

    const c_mod = b.createModule(.{
        .root_source_file = b.path("src/c_api.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "z_css", .module = mod },
        },
    });

    const is_windows = target.result.os.tag == .windows;

    const static_lib = b.addLibrary(.{
        .name = if (is_windows) "zcss_static" else "zcss",
        .linkage = .static,
        .root_module = c_mod,
    });
    b.installArtifact(static_lib);

    const shared_lib = b.addLibrary(.{
        .name = "zcss",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/c_api.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "z_css", .module = mod },
            },
        }),
    });
    b.installArtifact(shared_lib);

    b.getInstallStep().dependOn(&b.addInstallHeaderFile(b.path("include/z_css.h"), "z_css.h").step);

    const pc_text = if (is_windows)
        \\prefix=${pcfiledir}/../..
        \\exec_prefix=${prefix}
        \\libdir=${prefix}/lib
        \\includedir=${prefix}/include
        \\
        \\Name: zcss
        \\Description: CSS Snapshot 2026 engine written in Zig
        \\Version: 1.0.1
        \\Cflags: -I${includedir}
        \\Libs: -L${libdir} -lzcss
        \\
    else
        \\prefix=${pcfiledir}/../..
        \\exec_prefix=${prefix}
        \\libdir=${prefix}/lib
        \\includedir=${prefix}/include
        \\
        \\Name: zcss
        \\Description: CSS Snapshot 2026 engine written in Zig
        \\Version: 1.0.1
        \\Cflags: -I${includedir}
        \\Libs: -L${libdir} -lzcss
        \\Libs.private: -lm
        \\
    ;
    const pc_wf = b.addWriteFiles();
    const pc_file = pc_wf.add("zcss.pc", pc_text);
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(pc_file, .lib, "pkgconfig/zcss.pc").step);

    const exe = b.addExecutable(.{
        .name = "z-css",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "z_css", .module = mod },
            },
        }),
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the z-css testing CLI");
    run_step.dependOn(&run_cmd.step);

    const mod_tests = b.addTest(.{
        .root_module = mod,
    });
    const run_mod_tests = b.addRunArtifact(mod_tests);

    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });
    const run_exe_tests = b.addRunArtifact(exe_tests);

    const c_tests = b.addTest(.{
        .root_module = c_mod,
    });
    const run_c_tests = b.addRunArtifact(c_tests);

    const c_check = b.addExecutable(.{
        .name = "zcss-c-check",
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    c_check.root_module.addCSourceFile(.{
        .file = b.path("src/c_check.c"),
        .flags = &.{ "-Wall", "-Wextra", "-Werror" },
    });
    c_check.root_module.addIncludePath(b.path("include"));
    c_check.root_module.linkLibrary(static_lib);
    const run_c_check = b.addRunArtifact(c_check);

    const test_step = b.step("test", "Run unit tests and C ABI check");
    test_step.dependOn(&run_mod_tests.step);
    test_step.dependOn(&run_exe_tests.step);
    test_step.dependOn(&run_c_tests.step);
    test_step.dependOn(&run_c_check.step);

    const bench_zcss = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = .ReleaseFast,
    });
    const bench_exe = b.addExecutable(.{
        .name = "zcss-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bench.zig"),
            .target = target,
            .optimize = .ReleaseFast,
            .imports = &.{
                .{ .name = "z_css", .module = bench_zcss },
            },
        }),
    });
    const bench_run = b.addRunArtifact(bench_exe);
    bench_run.addPassthruArgs();
    const bench_step = b.step("bench", "Run ReleaseFast z-css benchmarks");
    bench_step.dependOn(&bench_run.step);

    const fuzz_iters = b.option(u32, "fuzz-iters", "Iterations for deterministic fuzz runner (default: 5000)") orelse 5000;
    const fuzz_seed = b.option(u64, "fuzz-seed", "PRNG seed for deterministic fuzz runner (default: 0x5A17F00D)") orelse 0x5A17_F00D;
    const fuzz_opts = b.addOptions();
    fuzz_opts.addOption(u32, "iters", fuzz_iters);
    fuzz_opts.addOption(u64, "seed", fuzz_seed);

    const fuzz_exe = b.addExecutable(.{
        .name = "zcss-fuzz",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/fuzz_main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "z_css", .module = mod },
                .{ .name = "fuzz_options", .module = fuzz_opts.createModule() },
            },
        }),
    });
    const fuzz_run = b.addRunArtifact(fuzz_exe);
    fuzz_run.addPassthruArgs();
    const fuzz_step = b.step("fuzz", "Run configurable leak-checked fuzz stress runner");
    fuzz_step.dependOn(&fuzz_run.step);

    const examples_step = b.step("examples", "Build and run Zig and C examples");

    const ex_zig = b.addExecutable(.{
        .name = "zcss-example-zig",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/basic.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "z_css", .module = mod },
            },
        }),
    });
    const run_ex_zig = b.addRunArtifact(ex_zig);
    examples_step.dependOn(&run_ex_zig.step);

    const ex_c = b.addExecutable(.{
        .name = "zcss-example-c",
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    ex_c.root_module.addCSourceFile(.{
        .file = b.path("examples/basic.c"),
        .flags = &.{ "-Wall", "-Wextra", "-Werror" },
    });
    ex_c.root_module.addIncludePath(b.path("include"));
    ex_c.root_module.linkLibrary(static_lib);
    const run_ex_c = b.addRunArtifact(ex_c);
    examples_step.dependOn(&run_ex_c.step);
}
