const std = @import("std");

/// Null backend — headless test/CI backend with no graphics, audio, input,
/// or window subsystem. Every backend module exports the same surface area
/// the engine expects, but every operation is a silent no-op.
///
/// Use case: lifecycle / integration / determinism tests that don't exercise
/// rendering. The generated `main()` runs the tick loop for a bounded number
/// of frames (controlled by the LABELLE_NULL_FRAMES env var, default 5),
/// then exits cleanly. Removes the xvfb dependency for headless Linux CI.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const skip_foreign = b.option(bool, "skip-foreign", "Build but skip running tests for targets this host cannot execute") orelse false;
    const optimize = b.standardOptimizeOption(.{});

    // ── Gfx backend module ──────────────────────────────────────────
    const gfx_mod = b.addModule("gfx", .{
        .root_source_file = b.path("src/gfx.zig"),
        .target = target,
        .optimize = optimize,
    });

    // ── Input backend module ────────────────────────────────────────
    const input_mod = b.addModule("input", .{
        .root_source_file = b.path("src/input.zig"),
        .target = target,
        .optimize = optimize,
    });

    // ── Audio backend module ────────────────────────────────────────
    _ = b.addModule("audio", .{
        .root_source_file = b.path("src/audio.zig"),
        .target = target,
        .optimize = optimize,
    });

    // ── Window backend module ───────────────────────────────────────
    const window_mod = b.addModule("window", .{
        .root_source_file = b.path("src/window.zig"),
        .target = target,
        .optimize = optimize,
    });

    // ── Smoke tests for the no-op backend modules ──────────────────
    // Each module's import surface is exercised by a unit test so a
    // future change to the engine's contract is caught here rather
    // than only at link time inside a generated game binary.
    const test_step = b.step("test", "Run null backend unit tests");
    inline for (.{ "src/gfx.zig", "src/input.zig", "src/audio.zig", "src/window.zig" }) |path| {
        const t = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(path),
                .target = target,
                .optimize = optimize,
            }),
        });
        const run_t = b.addRunArtifact(t);
        // -Dskip-foreign (CI's macOS cross-compile): a test binary this host
        // cannot run is built, then its run is skipped. Off by default, so a
        // foreign -Dtarget without an emulator still fails instead of passing
        // with no test run.
        run_t.skip_foreign_checks = skip_foreign;
        test_step.dependOn(&run_t.step);
    }

    // ── labelle-core contract conformance self-check (#502) ─────────
    // Dedicated test-only module that imports labelle-core and compile-proves
    // this backend satisfies assertWindow/assertInput/assertBackend (the same
    // gates the assembler emits into every generated main.zig). The shipped
    // src/window.zig deliberately does NOT import labelle-core, keeping the
    // module graph consumed by generated games untouched. null links no C, so
    // the behavioral runWindowSuite RUNS host-side.
    //
    // labelle_core is a LAZY dependency (test-only). It is requested only when
    // this package is the build root (`b.isRoot()`): the build.zig a generated
    // game evaluates to expose the backend modules never asks for it, so
    // production/offline null-backend builds stay dependency-free. When it is
    // needed but not fetched yet, `dependencyLazy` reports
    // `error.LazyDependencyNeeded`; the build system then fetches it and runs
    // this script again, so the first pass just skips the contract check.
    if (!b.isRoot()) return;
    if (b.dependencyLazy("labelle_core", .{ .target = target, .optimize = optimize })) |core_dep| {
        const core_mod = core_dep.module("labelle-core");
        const contract_check = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/contract_check.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "labelle_core", .module = core_mod },
                    .{ .name = "window", .module = window_mod },
                    .{ .name = "input", .module = input_mod },
                    .{ .name = "gfx", .module = gfx_mod },
                },
            }),
        });
        const run_contract_check = b.addRunArtifact(contract_check);
        // -Dskip-foreign (CI's macOS cross-compile): a test binary this host
        // cannot run is built, then its run is skipped. Off by default, so a
        // foreign -Dtarget without an emulator still fails instead of passing
        // with no test run.
        run_contract_check.skip_foreign_checks = skip_foreign;
        test_step.dependOn(&run_contract_check.step);
    } else |err| switch (err) {
        error.LazyDependencyNeeded => {},
    }
}
