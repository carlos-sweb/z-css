//! Configurable deterministic fuzz runner for `zig build fuzz`.
const std = @import("std");
const Io = std.Io;
const z_css = @import("z_css");
const fuzz_opts = @import("fuzz_options");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);

    var iters: u32 = fuzz_opts.iters;
    var seed: u64 = fuzz_opts.seed;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--iters") and i + 1 < args.len) {
            i += 1;
            iters = try std.fmt.parseInt(u32, args[i], 10);
        } else if (std.mem.eql(u8, args[i], "--seed") and i + 1 < args.len) {
            i += 1;
            seed = try std.fmt.parseInt(u64, args[i], 0);
        }
    }

    var debug_alloc: std.heap.DebugAllocator(.{}) = .init;
    const gpa = debug_alloc.allocator();

    try z_css.fuzz_test.runPathological(gpa);
    try z_css.fuzz_test.runStress(gpa, iters, seed);

    if (debug_alloc.deinit() == .leak) {
        return error.MemoryLeakDetected;
    }

    var buf: [256]u8 = undefined;
    var w: Io.File.Writer = .init(.stdout(), io, &buf);
    try w.interface.print("fuzz: {d} deterministic + pathological inputs passed (seed=0x{x}, 0 leaks)\n", .{ iters, seed });
    try w.interface.flush();
}
