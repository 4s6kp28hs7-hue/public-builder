// Zig: programs and debugger. node z1.mjs <lab> [name] (see ../../test.mjs)
const { run, show, line } = await import('../../test.mjs');
const only = process.argv[3];
const R = async (n, f, main, o = {}) => { if (only && !n.includes(only)) return; console.log('== ' + n); const r = await run({ lang: 'zig', file: main, args: o.args || [], ...o.more }, f, o.dir || '', o.in || []); show(r); return r; };
const D = async (n, f, main, bps, cmds, o = {}) => { if (only && !n.includes(only)) return; console.log('== ' + n); const r = await run({ lang: 'zig', file: main, args: [], debug: { bps, first: !Object.keys(bps).length } }, f, o.dir || '', o.in || [], cmds); let had = ''; r.pauses.forEach(p => { const e = p.eval, l = line({ ...p, eval: null }); console.log(l === had && e ? '      ' + JSON.stringify(e) : '  @ ' + l + (e ? ' eval ' + JSON.stringify(e) : '')); had = l; }); show(r); return r; };
await R('hello', { 'a.zig': `const std = @import("std");\npub fn main() void {\n    std.debug.print("ciao {d}\\n", .{42});\n}\n` }, 'a.zig');
await R('files, input, arguments', { 'p/a.zig': `const std = @import("std");
const util = @import("sub/util.zig");
pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var buf: [256]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buf);
    const w = &out.interface;
    try w.print("{d}\\nName? ", .{util.sq(7)});
    try w.flush();
    var ib: [256]u8 = undefined;
    var in = std.Io.File.stdin().reader(init.io, &ib);
    if (try in.interface.takeDelimiter('\\n')) |l| try w.print("hi {s}\\n", .{l});
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    for (args) |a| try w.print("[{s}]", .{a});
    try w.writeByte('\\n');
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = "out.txt", .data = "written\\n" });
    const t = try std.Io.Dir.cwd().readFileAlloc(init.io, "data.txt", gpa, .limited(1000));
    defer gpa.free(t);
    try w.print("{s}", .{t});
    try w.flush();
}
`, 'p/sub/util.zig': `pub fn sq(x: i32) i32 {\n    return x * x;\n}\n`, 'p/data.txt': 'one two\n' }, 'a.zig', { dir: 'p', in: ['Ada'], args: ['x', 'y z'] });
await R('errors of the compiler', { 'p/a.zig': `const std = @import("std");\nconst b = @import("b.zig");\npub fn main() void {\n    const x: i32 = "a";\n    b.f(x);\n}\n`, 'p/b.zig': `pub fn f(x: i32) void {\n    var y = x;\n}\n` }, 'a.zig', { dir: 'p' });
await R('panic', { 'a.zig': `const std = @import("std");
fn get(a: []const i32, i: usize) i32 {
    return a[i];
}
pub fn main() void {
    const a = [_]i32{ 1, 2, 3 };
    var i: usize = 2;
    std.debug.print("{d}\\n", .{get(&a, i)});
    i += 1;
    std.debug.print("{d}\\n", .{get(&a, i)});
}
` }, 'a.zig');
await R('error of main', { 'a.zig': `const std = @import("std");
fn fail(n: i32) !i32 {
    if (n > 2) return error.TooBig;
    return n;
}
fn two(n: i32) !i32 {
    return try fail(n) + 1;
}
pub fn main() !void {
    _ = fail(8) catch 0;
    std.debug.print("{d}\\n", .{try two(1)});
    _ = try two(5);
}
` }, 'a.zig');
await R('overflow, @panic, unreachable', { 'a.zig': `const std = @import("std");\npub fn main() void {\n    var x: u8 = 250;\n    while (true) x += 1;\n}\n` }, 'a.zig');
await R('@panic', { 'a.zig': `pub fn main() void {\n    @panic("no way");\n}\n` }, 'a.zig');
await R('endless recursion', { 'a.zig': `fn f(n: u64) u64 {\n    return f(n + 1) + 1;\n}\npub fn main() void {\n    @import("std").debug.print("{d}\\n", .{f(0)});\n}\n` }, 'a.zig');
await R('test', { 'a.zig': `const std = @import("std");
fn sq(x: i32) i32 { return x * x; }
test "good" { try std.testing.expectEqual(9, sq(3)); }
test "bad" {
    try std.testing.expectEqual(8, sq(3));
}
test "leak" { _ = try std.testing.allocator.alloc(u8, 3); }
` }, 'a.zig');
await R('speed', { 'a.zig': `const std = @import("std");\nfn fib(n: u32) u32 {\n    return if (n < 2) n else fib(n - 1) + fib(n - 2);\n}\npub fn main() void {\n    std.debug.print("{d}\\n", .{fib(32)});\n}\n` }, 'a.zig');
await R('ReleaseFast', { 'a.zig': `const std = @import("std");\nfn fib(n: u32) u32 {\n    return if (n < 2) n else fib(n - 1) + fib(n - 2);\n}\npub fn main() void {\n    std.debug.print("{d}\\n", .{fib(32)});\n}\n` }, 'a.zig', { more: { flags: ['-OReleaseFast'] } });
await R('fmt', { 'a.zig': `pub fn main()void{var x:i32=1;x+=1;}\n`, 'b.zig': `pub fn main( {\n` }, '', { more: { mode: 'fmt', files: ['a.zig', 'b.zig'], write: true } });
const big = `const std = @import("std");
const Kind = enum { cat, dog };
const Shape = union(enum) { circle: f64, rect: struct { w: f64, h: f64 }, none };
const Dog = struct {
    name: []const u8,
    age: u32,
    kind: Kind = .dog,
    next: ?*Dog = null,
    fn older(self: *Dog, by: u32) u32 {
        self.age += by;
        return self.age;
    }
};
var counter: i32 = 7;
fn area(s: Shape) f64 {
    return switch (s) {
        .circle => |r| r * r * 3,
        .rect => |r| r.w * r.h,
        .none => 0,
    };
}
fn half(n: i32) !i32 {
    if (@mod(n, 2) != 0) return error.Odd;
    return @divTrunc(n, 2);
}
pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var list: std.ArrayList(i32) = .empty;
    defer list.deinit(gpa);
    try list.append(gpa, 5);
    try list.append(gpa, 7);
    var d: Dog = .{ .name = "Rex", .age = 3 };
    var d2 = Dog{ .name = "Bobby", .age = 1, .kind = .cat, .next = &d };
    _ = d.older(4);
    var s: Shape = .{ .rect = .{ .w = 2, .h = 3 } };
    var o: ?i32 = null;
    var e: anyerror!i32 = half(3);
    var arr = [_]u8{ 1, 2, 3 };
    var grid = [2][2]i32{ .{ 1, 2 }, .{ 3, 4 } };
    var big: u128 = 1 << 100;
    var small: i7 = -3;
    var f: f32 = 0.1;
    var m = std.StringHashMap(i32).init(gpa);
    defer m.deinit();
    try m.put("uno", 1);
    try m.put("due", 2);
    var am: std.AutoHashMap(u32, bool) = .init(gpa);
    defer am.deinit();
    try am.put(9, true);
    var sm: std.array_hash_map.String(i32) = .empty;
    defer sm.deinit(gpa);
    try sm.put(gpa, "k", 1);
    try sm.put(gpa, "j", 2);
    var text: []const u8 = "ciao è";
    const tup = .{ list.items.len, "x" };
    counter += 1;
    std.debug.print("{d} {d} {d}\\n", .{ area(s), d2.age, tup[0] });
    o = 4;
    e = half(8);
    s = .none;
    d2.age = 2;
    arr[0] = 9;
    grid[0][0] = 5;
    big += 1;
    small -= 1;
    f += 1;
    text = "fine";
    for (list.items, 0..) |x, i| {
        counter += x + @as(i32, @intCast(i));
    }
    std.debug.print("{d}\\n", .{counter});
}
`;
await D('values', { 'a.zig': big }, 'a.zig', { 'a.zig': [10, 56, 57, 67, 70] }, ['eval:self.age + by', 'eval:self.name', 'step', 'out', 'continue', 'eval:list.items[1] * 2', 'eval:d.kind == .dog', 'eval:s.rect.w', 'eval:o == null', 'eval:o = 12', 'eval:o.? + 1', 'eval:d.age = 50', 'eval:d2.next.?.age', 'eval:text.len', 'eval:grid[1][0]', 'eval:arr', 'eval:d.next == null', 'eval:d2.next != null', 'eval:list.items[5]', 'eval:d.zz', 'eval:zz', 'eval:half(2)', 'eval:d.kind = .cat', 'eval:counter > 3 and o != null', 'continue', 'continue']);
await D('steps', { 'p/a.zig': `const std = @import("std");\nconst u = @import("u.zig");\npub fn main() void {\n    var t: i32 = 0;\n    for (0..3) |i| {\n        t += u.dbl(@intCast(i));\n    }\n    var k: u32 = 0;\n    while (k < 3000000) : (k += 1) t ^= 1;\n    std.debug.print("{d}\\n", .{t});\n}\n`, 'p/u.zig': `pub fn dbl(x: i32) i32 {\n    const r = x * 2;\n    return r;\n}\n` }, 'a.zig', {}, ['over', 'into', 'into', 'into', 'over', 'out', 'back', 'over', 'over', 'continue'], { dir: 'p' });
await D('breakpoint in another file, panic', { 'a.zig': `const u = @import("u.zig");\npub fn main() void {\n    u.f(0);\n}\n`, 'u.zig': `pub fn f(x: i32) void {\n    var y = x;\n    y = @divTrunc(1, y);\n}\n` }, 'a.zig', { 'u.zig': [3] }, ['continue']);
await D('recursion', { 'a.zig': `const std = @import("std");\nfn fact(n: u64) u64 {\n    if (n < 2)\n        return 1;\n    return n * fact(n - 1);\n}\npub fn main() void {\n    std.debug.print("{d}\\n", .{fact(5)});\n}\n` }, 'a.zig', { 'a.zig': [4] }, ['out', 'out', 'stop']);
await D('test', { 'a.zig': `const std = @import("std");\ntest "t" {\n    var a: i32 = 1;\n    a += 1;\n    try std.testing.expectEqual(3, a);\n}\n` }, 'a.zig', { 'a.zig': [4] }, ['over', 'continue']);
process.exit(0);
