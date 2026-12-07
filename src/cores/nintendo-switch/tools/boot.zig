const std = @import("std");
const pfs = @import("core/pfs.zig");
const nca = @import("core/nca.zig");
const keys_module = @import("core/keys.zig");
const kernel = @import("core/kernel.zig");
const services = @import("core/services.zig");
const vi = @import("core/vi.zig");
const vkctx = @import("vkctx.zig");

extern fn printf(fmt: [*:0]const u8, ...) c_int;
extern fn fflush(f: ?*anyopaque) c_int;
extern fn getenv(name: [*:0]const u8) ?[*:0]const u8;
extern fn malloc(size: usize) ?*anyopaque;
extern fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern fn fread(ptr: *anyopaque, size: usize, count: usize, file: *anyopaque) usize;
extern fn fseek(file: *anyopaque, offset: c_long, whence: c_int) c_int;
extern fn fwrite(p: *const anyopaque, s: usize, c: usize, f: *anyopaque) usize;
extern fn fclose(f: *anyopaque) c_int;
extern fn ftell(file: *anyopaque) c_long;

extern fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
extern fn mmap(address: ?*anyopaque, length: usize, protection: c_int, flags: c_int, descriptor: c_int, offset: i64) ?*anyopaque;
extern fn lseek(descriptor: c_int, offset: i64, whence: c_int) i64;

fn slurp(path: [*:0]const u8) ?[]u8 {
    const descriptor = open(path, 0);
    if (descriptor < 0) return null;
    const size: usize = @intCast(lseek(descriptor, 0, 2));
    const found = mmap(null, size, 3, 2, descriptor, 0) orelse return null;
    if (@intFromPtr(found) == ~@as(usize, 0)) return null;
    return @as([*]u8, @ptrCast(found))[0..size];
}

fn alive(ti: usize) bool {
    const t = kernel.kern.thread(@intCast(ti));
    return t.used and t.state != 3;
}

var watch_last: u64 = 0xdead;
var keys: keys_module.Keys = .{};
var shot_pixels: [1920 * 1080]u32 = undefined;
var program_nca: nca.Nca = undefined;

fn test_ctr(n: *const nca.Nca, sec: usize) u32 {
    var bad: u32 = 0;
    const offsets = [_]u64{ 0x16a1d940, 0x160f66f0, 0x11a8ff0, 0xfcc6c0, 0x17e56968, 0x200, 0x8f1cb0, 0x1 };
    const base: u64 = 0x1000;
    for (offsets) |off| {
        var whole: [0x8000]u8 = undefined;
        var piece: [0x8000]u8 = undefined;
        if (!n.read(sec, base + off, &whole)) {
            _ = printf("read failed at %llx\n", @as(c_ulonglong, off));
            bad += 1;
            continue;
        }
        var p: usize = 0;
        while (p < piece.len) : (p += 100) {
            const len = @min(100, piece.len - p);
            if (!n.read(sec, base + off + p, piece[p .. p + len])) {
                bad += 1;
            }
        }
        if (!std.mem.eql(u8, &whole, &piece)) {
            _ = printf("mismatch at %llx\n", @as(c_ulonglong, off));
            bad += 1;
        }
    }
    return bad;
}

extern "c" fn clock_gettime(clock: c_int, ts: *[2]i64) c_int;
var audio_frames: usize = 0;
var audio_peak: u32 = 0;
pub fn main() u8 {
    if (getenv("JIT") != null) { kernel.a64.jit_module.start(); kernel.a64.jit_module.verify = getenv("VERIFY") != null; if (getenv("VERIFY_PC")) |vp| kernel.a64.jit_module.verify_only = std.fmt.parseInt(u64, std.mem.span(vp), 16) catch 0; if (getenv("VERIFY_AT")) |va| kernel.a64.jit_module.verify_start = std.fmt.parseInt(u64, std.mem.span(va), 10) catch 0; kernel.a64.jit_module.profile = getenv("PROFILE") != null; }
    if (getenv("DUMPTEX")) |dt| { @import("core/render.zig").debug_dump = std.fmt.parseInt(u64, std.mem.span(dt), 16) catch 0; }
    if (getenv("DRAWCHECK") != null) { @import("core/render.zig").debug_check = true; @import("core/render.zig").debug_white = getenv("WHITE") != null; if (getenv("DRAWSTART")) |ds| @import("core/render.zig").debug_start = std.fmt.parseInt(u64, std.mem.span(ds), 10) catch 0; }
    const nsp = slurp(getenv("NSP").?) orelse return 1;
    const text = slurp(getenv("KEYS").?) orelse return 1;
    keys.load(text);
    const container = pfs.open(nsp) orelse return 3;
    var ticket: ?nca.Ticket = null;
    for (0..container.count) |i| {
        if (pfs.ends_with(container.name(@intCast(i)), ".tik")) {
            ticket = nca.parse_ticket(container.bytes(@intCast(i)));
        }
    }
    var title_key: ?[16]u8 = null;
    if (ticket) |t| {
        title_key = t.title_key;
    }
    var exefs: ?pfs.Container = null;
    for (0..container.count) |i| {
        const index: u32 = @intCast(i);
        if (!pfs.ends_with(container.name(index), ".nca")) {
            continue;
        }
        const n = nca.open(container.bytes(index), &keys, title_key) orelse continue;
        if (n.content_type != 0) {
            continue;
        }
        program_nca = n;
        for (0..4) |s| {
            if (n.sections[s].present and n.sections[s].fs_type == nca.FS_ROMFS) {
                services.set_romfs(&program_nca, s);
            }
        }
        for (0..4) |s| {
            _ = printf("section %zu present=%d fs=%u hash=%u enc=%u\n", s, @as(c_int, @intFromBool(n.sections[s].present)), n.sections[s].fs_type, n.sections[s].hash_type, n.sections[s].encryption);
            const region = nca.pfs_region(&n.sections[s]) orelse continue;
            const buffer: [*]u8 = @ptrCast(malloc(@intCast(region[1])) orelse return 9);
            if (!n.read(s, region[0], buffer[0..@intCast(region[1])])) {
                continue;
            }
            exefs = pfs.open(buffer[0..@intCast(region[1])]);
            if (exefs != null and exefs.?.find("main.npdm") != null) {
                break;
            }
            exefs = null;
        }
    }
    const ex = exefs orelse return 4;
    _ = printf("romfs set=%d\n", @as(c_int, @intFromBool(services.romfs != null)));
    if (getenv("CTRTEST") != null) {
        var sec: usize = 0;
        for (0..4) |s2| {
            if (program_nca.sections[s2].present and program_nca.sections[s2].fs_type == nca.FS_ROMFS) sec = s2;
        }
        const bad = test_ctr(&program_nca, sec);
        _ = printf("ctrtest mismatches=%u\n", bad);
        return 0;
    }
    services.init();
    if (!kernel.boot(&ex)) {
        return 5;
    }
    @import("core/am.zig").start(kernel.program_id);
    if (getenv("RING_START")) |rs| @import("core/nvdrv.zig").ring_start_at = std.fmt.parseInt(usize, std.mem.span(rs), 10) catch 0xFFFFFFFF;
    if (getenv("CHAIN_AT")) |ca| @import("core/nvdrv.zig").chain_at = std.fmt.parseInt(usize, std.mem.span(ca), 10) catch 0xFFFFFFFF;
    if (getenv("RINGPC") != null) @import("core/cpu/x86_64/a64.zig").ring_on = true;
    if (getenv("WWATCH")) |ww| {
        const wa = std.fmt.parseInt(u64, std.mem.span(ww), 16) catch 0;
        kernel.wwatch_lo = wa;
        kernel.wwatch_hi = wa + (if (getenv("WLEN")) |wl| (std.fmt.parseInt(u64, std.mem.span(wl), 16) catch 8) else 8);
    }
    if (getenv("BP_PC")) |bp| @import("core/cpu/x86_64/a64.zig").bp_pc = std.fmt.parseInt(u64, std.mem.span(bp), 16) catch 0;
    @import("core/render.zig").start(vkctx.create());
    const budget = std.fmt.parseInt(u64, std.mem.span(getenv("BUDGET").?), 10) catch 1000000;
    var ring: [4096]u64 = @splat(0);
    var ring_n: usize = 0;
    _ = &ring;
    _ = &ring_n;
    var result: kernel.RunResult = .running;
    if (getenv("RING") != null) {
        const stop = std.fmt.parseInt(usize, std.mem.span(getenv("STOP_IOCTL").?), 10) catch 0;
        const nvd3 = @import("core/nvdrv.zig");
        var executed: u64 = 0;
        while (executed < 4000000000) {
            result = kernel.run(20000);
            executed += 20000;
            if (result != .running or nvd3.ioctl_count >= stop) break;
        }
        _ = printf("phase1 executed=%llu ioctls=%zu\n", @as(c_ulonglong, executed), nvd3.ioctl_count);
        var steps: u64 = 0;
        while (getenv("NOSTEP") == null and steps < 3000000 and nvd3.ioctl_count < stop + 1) : (steps += 1) {
            ring[ring_n % 4096] = kernel.threads[kernel.current].core.pc;
            ring_n += 1;
            result = kernel.run(1);
            if (result != .running) break;
        }
        _ = printf("phase2 steps=%llu ioctls=%zu\n", @as(c_ulonglong, steps), nvd3.ioctl_count);
        for (0..4096) |q| _ = printf("pc %llx\n", @as(c_ulonglong, ring[(ring_n + q) % 4096]));
        } else if (getenv("WATCH_GPU")) |wg| {
        const nvd4 = @import("core/nvdrv.zig");
        const gva = std.fmt.parseInt(u64, std.mem.span(wg), 16) catch 0;
        var done: u64 = 0;
        while (done < budget) {
            result = kernel.run(20000);
            done += 20000;
            if (kernel.watch_hi == 0) {
                if (nvd4.gpu_to_cpu(gva)) |cpu| {
                    kernel.watch_lo = cpu & ~@as(u64, 0xFFF);
                    kernel.watch_hi = kernel.watch_lo + 0x1000;
                    _ = printf("watching cpu %llx for gpu %llx\n", @as(c_ulonglong, kernel.watch_lo), @as(c_ulonglong, gva));
                }
            }
            if (result != .running) break;
        }
        for (0..kernel.watch_count) |q| _ = printf("watch pc=%llx addr=%llx value=%llx\n", @as(c_ulonglong, kernel.watch_log[q][0]), @as(c_ulonglong, kernel.watch_log[q][1]), @as(c_ulonglong, kernel.watch_log[q][2]));
    } else {
        const chunk = if (getenv("CHUNK")) |c| (std.fmt.parseInt(u64, std.mem.span(c), 10) catch budget) else budget;
        var done: u64 = 0;
        var shot: u32 = 0;
        var last_present: u64 = 0;
        while (done < budget) {
            var t0: [2]i64 = undefined; _ = clock_gettime(1, &t0);
            result = kernel.run(chunk);
            var t1: [2]i64 = undefined; _ = clock_gettime(1, &t1);
            if (getenv("RUNMS") != null) { _ = printf("RUNMS %lld fl=%llu tr=%llu\n", @as(c_longlong, @divTrunc((t1[0] - t0[0]) * 1000000000 + t1[1] - t0[1], 1000000)), @as(c_ulonglong, kernel.a64.jit_module.flushes), @as(c_ulonglong, kernel.a64.jit_module.translated)); }
            if (getenv("AUDIOSTAT") != null) { const au = @import("core/audio.zig"); var nf: usize = 0; const sp = au.take(&nf); var pk: u32 = 0; var ii: usize = 0; while (ii < nf * 2) : (ii += 1) { const v: i32 = sp[ii]; const a: u32 = @intCast(if (v < 0) -v else v); if (a > pk) pk = a; } audio_frames += nf; if (pk > audio_peak) audio_peak = pk; }
            done += chunk;
            if (getenv("WATCH")) |wv| {
                const wa = std.fmt.parseInt(u64, std.mem.span(wv), 16) catch 0;
                const cur = kernel.memory.read(wa, 4);
                if (cur != watch_last) { _ = printf("WATCH %llx = %llx done=%llu\n", @as(c_ulonglong, wa), @as(c_ulonglong, cur), @as(c_ulonglong, done)); watch_last = cur; }
            }
            if (getenv("PCS") != null) { _ = printf("PC %llx lr=%llx\n", @as(c_ulonglong, kernel.threads[0].core.pc), @as(c_ulonglong, kernel.threads[0].core.x[30])); }
            const rd = @import("core/render.zig");
            if (rd.present_count != last_present and getenv("SHOTS") != null and (getenv("SHOTEVERY") == null or rd.present_count % (std.fmt.parseInt(u64, std.mem.span(getenv("SHOTEVERY").?), 10) catch 1) == 0)) {
                last_present = rd.present_count;
                if (rd.read_front(&shot_pixels, 1920)) {
                    var nonblack: u32 = 0;
                    for (0..1920 * 1080) |q| {
                        if ((shot_pixels[q] & 0xFFFFFF) != 0) nonblack += 1;
                    }
                    _ = printf("shot %u present=%llu nonblack=%u ticks=%llu\n", shot, @as(c_ulonglong, rd.present_count), nonblack, @as(c_ulonglong, kernel.ticks));
                    if (shot == 10 or shot == 30) {
                        var ti: usize = 0;
                        while (ti < 48) : (ti += 1) {
                            var inf: [6]u64 = undefined;
                            if (rd.debug_scan(ti, &inf)) {
                                _ = printf("  tgt %zu gpu=%llx %llux%llu fmt=%llx rgb=%llu alpha=%llu draws=%u cnt=%u vp=%.0f,%.0f,%.0f,%.0f\n", ti, @as(c_ulonglong, inf[0]), @as(c_ulonglong, inf[1]), @as(c_ulonglong, inf[2]), @as(c_ulonglong, inf[3]), @as(c_ulonglong, inf[4]), @as(c_ulonglong, inf[5]), rd.debug_extra(ti).dbg_draws, rd.debug_extra(ti).dbg_count, @as(f64, rd.debug_extra(ti).dbg_vp[0]), @as(f64, rd.debug_extra(ti).dbg_vp[1]), @as(f64, rd.debug_extra(ti).dbg_vp[2]), @as(f64, rd.debug_extra(ti).dbg_vp[3]));
                            }
                        }
                    }
                    _ = fflush(null);
                    if (nonblack > 0) {
                        var name: [32]u8 = undefined;
                        const nm = std.fmt.bufPrint(&name, "fr_{d:0>3}.ppm\x00", .{shot}) catch continue;
                        const sf = fopen(@ptrCast(nm.ptr), "wb").?;
                        _ = fwrite("P6\n1920 1080\n255\n", 1, 17, sf);
                        for (0..1920 * 1080) |q| {
                            const px = shot_pixels[q];
                            const rgb = [3]u8{ @truncate(px), @truncate(px >> 8), @truncate(px >> 16) };
                            _ = fwrite(&rgb, 1, 3, sf);
                        }
                        _ = fclose(sf);
                    }
                }
                shot += 1;
            }
            if (result != .running) break;
        }
    }
    if (kernel.a64.jit_module.enabled) { _ = printf("jit translated=%llu flushes=%llu fallbacks=%llu verify_failures=%u\n", @as(c_ulonglong, kernel.a64.jit_module.translated), @as(c_ulonglong, kernel.a64.jit_module.flushes), @as(c_ulonglong, kernel.a64.jit_module.fallbacks), kernel.a64.jit_module.verify_failures); for (0..8) |q| { const rep = kernel.a64.jit_module.verify_report[q]; if (rep[0] != 0) { _ = printf("jit verify pc=%llx what=%llu count_inst=%llx\n", @as(c_ulonglong, rep[0]), @as(c_ulonglong, rep[1]), @as(c_ulonglong, rep[2])); const vq = kernel.a64.jit_module.verify_q[q]; _ = printf("  q shadow=%llx:%llx real=%llx:%llx\n", @as(c_ulonglong, vq[2]), @as(c_ulonglong, vq[0]), @as(c_ulonglong, vq[3]), @as(c_ulonglong, vq[1])); } } }
    if (kernel.a64.jit_module.profile) { var rounds: usize = 0; while (rounds < 80) : (rounds += 1) { var best: usize = 0; var bv: u64 = 0; for (0..2048 * 64) |q| { if (kernel.a64.jit_module.profile_counts[q] > bv) { bv = kernel.a64.jit_module.profile_counts[q]; best = q; } } if (bv == 0) break; _ = printf("fb class=%x op=%x count=%llu inst=%08x\n", @as(c_uint, @intCast(best / 64)), @as(c_uint, @intCast(best % 64)), @as(c_ulonglong, bv), @as(c_uint, kernel.a64.jit_module.profile_inst[best])); kernel.a64.jit_module.profile_counts[best] = 0; } }
    if (getenv("AUDIOSTAT") != null) { _ = printf("AUDIO frames=%zu peak=%u\n", audio_frames, audio_peak); }
    if (getenv("HIDDUMP") != null) {
        const hh = @import("core/hid.zig");
        _ = printf("HID base=%llx style_set=%x\n", @as(c_ulonglong, hh.base), hh.style_set);
        if (hh.base != 0) {
            var o: u64 = 0;
            while (o < 0x30) : (o += 4) {
                _ = printf("hdr+%llx=%x\n", @as(c_ulonglong, o), @as(c_uint, @intCast(kernel.memory.read(hh.base + 0x9A00 + o, 4))));
            }
            const offs = [5]u64{ 0x28, 0x378, 0x6C8, 0xA18, 0xD68 };
            var k: usize = 0;
            while (k < 5) : (k += 1) {
                const la = hh.base + 0x9A00 + offs[k];
                _ = printf("lifo%zu tail=%llu count=%llu ts=%llu\n", k, @as(c_ulonglong, kernel.memory.read(la + 0x10, 8)), @as(c_ulonglong, kernel.memory.read(la + 0x18, 8)), @as(c_ulonglong, kernel.memory.read(la, 8)));
            }
        }
    }
    if (getenv("DRAWCHECK") != null) { for (0..40) |q| { const dl = @import("core/render.zig").debug_log[q]; _ = printf("draw %zu tgt=%llx rgb=%llu alpha=%llu verts=%llu mask=%llx reg4d8=%llx vs=%llx fs=%llx unsup=%llu/%llu tex0=%llux%llu fmt=%llx nz=%llu rt=%llu ntex=%llu\n", q, @as(c_ulonglong, dl[0]), @as(c_ulonglong, dl[1]), @as(c_ulonglong, dl[2]), @as(c_ulonglong, dl[3]), @as(c_ulonglong, dl[5]), @as(c_ulonglong, dl[6]), @as(c_ulonglong, dl[4]), @as(c_ulonglong, dl[7]), @as(c_ulonglong, dl[8]), @as(c_ulonglong, dl[9]), @as(c_ulonglong, dl[10]), @as(c_ulonglong, dl[11]), @as(c_ulonglong, dl[12]), @as(c_ulonglong, dl[13]), @as(c_ulonglong, dl[14]), @as(c_ulonglong, dl[15])); } }
    if (getenv("DRAWCHECK") != null) { const rr = @import("core/render.zig").debug_regs; for (0..24) |q| _ = printf("reg[%zu]=%x ", q, rr[q]); _ = printf("\n"); }
    { const dm = @import("core/dma.zig"); _ = printf("dma launches=%llu unsupported=%llu bytes=%llu\n", @as(c_ulonglong, dm.launches), @as(c_ulonglong, dm.unsupported), @as(c_ulonglong, dm.bytes_copied)); }
    { const rd2 = @import("core/render.zig"); const vk2 = @import("core/vk.zig"); _ = printf("prof draw=%llums tex=%llums submit=%llums submits=%llu draws=%llu\n", @as(c_ulonglong, rd2.prof_draw_ns / 1000000), @as(c_ulonglong, rd2.prof_tex_ns / 1000000), @as(c_ulonglong, vk2.submit_ns / 1000000), @as(c_ulonglong, vk2.submit_count), @as(c_ulonglong, rd2.draws_done)); }
    if (getenv("DRAWCHECK") != null) { const rd3 = @import("core/render.zig"); var ti: usize = 0; while (ti < 48) : (ti += 1) { var inf: [6]u64 = undefined; if (rd3.debug_scan(ti, &inf)) { _ = printf("FINALTGT %zu gpu=%llx %llux%llu fmt=%llx rgb=%llu draws=%u\n", ti, @as(c_ulonglong, inf[0]), @as(c_ulonglong, inf[1]), @as(c_ulonglong, inf[2]), @as(c_ulonglong, inf[3]), @as(c_ulonglong, inf[4]), rd3.debug_extra(ti).dbg_draws); } } const vv = @import("core/vi.zig"); _ = printf("VI frame %ux%u serial=%llu\n", vv.frame_width, vv.frame_height, @as(c_ulonglong, vv.frame_serial)); }
    { const rd4 = @import("core/render.zig"); _ = printf("colordraws=%llu first: draw=%llu gpu=%llx %llux%llu mask=%llx\n", @as(c_ulonglong, rd4.color_draws), @as(c_ulonglong, rd4.first_color[0]), @as(c_ulonglong, rd4.first_color[1]), @as(c_ulonglong, rd4.first_color[2]), @as(c_ulonglong, rd4.first_color[3]), @as(c_ulonglong, rd4.first_color[4])); }
    if (getenv("ENGINES") != null) { const gg = @import("core/gpu.zig"); var ci: usize = 1; while (ci < 4) : (ci += 1) { var m: usize = 0; while (m < 0x2000) : (m += 1) { if (gg.hist[ci][m] != 0) _ = printf("engine %zu method %zx count %u\n", ci, m, gg.hist[ci][m]); } } }
    _ = printf("result=%d ticks=%llu frames=%llu vi_transactions=%u\n", @as(c_int, @intFromEnum(result)), @as(c_ulonglong, kernel.ticks), @as(c_ulonglong, vi.frames), vi.transactions);
    _ = printf("fault info faulted=%d addr=%llx write=%d undefined=%d\n", @as(c_int, @intFromBool(kernel.memory.faulted)), @as(c_ulonglong, kernel.memory.fault_address), @as(c_int, @intFromBool(kernel.memory.fault_write)), @as(c_int, @intFromBool(kernel.threads[kernel.current].core.undefined_instruction)));
    _ = printf("current thread pc=%llx lr=%llx sp=%llx\n", @as(c_ulonglong, kernel.threads[kernel.current].core.pc), @as(c_ulonglong, kernel.threads[kernel.current].core.x[30]), @as(c_ulonglong, kernel.threads[kernel.current].core.sp));
    _ = printf("lastreq type=%u cmd=%u len=%zu raw0=%x raw1=%x\n", services.last_request.command_type, services.last_request.command, services.last_request.raw_length, services.last_request.u32_at(0), services.last_request.u32_at(4));
    {
        var fp = kernel.threads[kernel.current].core.x[29];
        _ = printf("main chain lr=%llx:", @as(c_ulonglong, kernel.threads[kernel.current].core.x[30]));
        for (0..10) |_| {
            if (fp == 0) break;
            _ = printf(" %llx", @as(c_ulonglong, kernel.memory.read(fp + 8, 8)));
            fp = kernel.memory.read(fp, 8);
        }
        _ = printf("\n");
    }
    if (getenv("IPCTAIL") != null) { var qt: usize = if (services.log_count > services.log.len) services.log_count - services.log.len else 0; while (qt < services.log_count) : (qt += 1) { const e = services.log[qt % services.log.len]; _ = printf("tail svc=%u type=%u cmd=%u result=%x\n", e.service, e.kind, e.command, e.result); } }
    for (0..@min(services.log_count, services.log.len)) |q| {
        const e = services.log[q];
        if (e.result != 0) _ = printf("ipcerr svc=%u type=%u cmd=%u result=%x\n", e.service, e.kind, e.command, e.result);
    }
    if (getenv("QWALK")) |qa0| {
        var qa: u64 = std.fmt.parseInt(u64, std.mem.span(qa0), 16) catch 0;
        for (0..14) |_| {
            const rg = kernel.memory.query(qa);
            _ = printf("qwalk %llx: base=%llx size=%llx state=%x attr=%x perm=%x\n", @as(c_ulonglong, qa), @as(c_ulonglong, rg.base), @as(c_ulonglong, rg.size), rg.state, rg.attr, rg.perm);
            qa = rg.base + rg.size;
        }
    }
    {
        const nvd = @import("core/nvdrv.zig");
        var q: usize = 0;
        while (q < nvd.ioctl_count and q < 1000) : (q += 1) {
            const e = nvd.ioctl_log[q];
            _ = printf("ioctl first dev=%u cmd=%08x res=%x\n", e[0], e[1], e[2]);
        }
    }
    {
        const nvd2 = @import("core/nvdrv.zig");
        for (0..@min(nvd2.fence_count, 40)) |q| _ = printf("fence log kind=%u a=%x b=%x c=%x\n", nvd2.fence_log[q][0], nvd2.fence_log[q][1], nvd2.fence_log[q][2], nvd2.fence_log[q][3]);
    }
    if (getenv("TRACE_FROM")) |tf| {
        const nvd5 = @import("core/nvdrv.zig");
        const from = std.fmt.parseInt(usize, std.mem.span(tf), 10) catch 0;
        const lo = nvd5.ioctl_trace[from];
        const hi = nvd5.ioctl_trace[from + 12];
        var q: usize = lo;
        while (q < hi and q < lo + 400) : (q += 1) {
            const e = kernel.trace[q % kernel.trace.len];
            _ = printf("between ioctls svc %02x thr=%u x0=%llx x1=%llx x2=%llx -> %llx\n", e.number, e.thread, @as(c_ulonglong, e.x0), @as(c_ulonglong, e.x1), @as(c_ulonglong, e.x2), @as(c_ulonglong, e.result));
        }
    }
    if (getenv("CHAIN_AT") != null) {
        _ = printf("ioctl chain:");
        for (@import("core/nvdrv.zig").chain) |c| _ = printf(" %llx", @as(c_ulonglong, c));
        _ = printf("\n");
    }
    if (getenv("RINGPC") != null) {
        const a64m = @import("core/cpu/x86_64/a64.zig");
        const total = if (a64m.ring_n < 8192) a64m.ring_n else 8192;
        const startq = if (a64m.ring_n < 8192) 0 else a64m.ring_n;
        for (0..total) |q| _ = printf("rpc %llx\n", @as(c_ulonglong, a64m.ring[(startq + q) & 8191]));
    }
    {
        var rm: u32 = 0;
        var rm_ok: u32 = 0;
        for (0..@min(services.log_count, services.log.len)) |q| {
            const e = services.log[q];
            if (e.service == 8 and e.command == 1) { rm += 1; if (e.result == 0) rm_ok += 1; }
        }
        _ = printf("amcount receive_message calls=%u ok=%u (of last %zu ipc)\n", rm, rm_ok, @as(usize, @min(services.log_count, services.log.len)));
    }
    if (getenv("TAIL") != null) {
        var counts: [256]u32 = @splat(0);
        for (0..kernel.trace.len) |q| {
            const e = kernel.trace[q];
            if (e.thread == 32) counts[e.number] += 1;
        }
        for (0..256) |q| { if (counts[q] != 0) { _ = printf("t32 svc %02x x%u\n", @as(c_uint, @intCast(q)), counts[q]); } }
        var shown: u32 = 0;
        for (0..kernel.trace.len) |q| {
            const e = kernel.trace[(kernel.trace_count - 1 - q) % kernel.trace.len];
            if (e.number == 0x1a or e.number == 0x1b) {
                _ = printf("lock svc %02x thr=%u x0=%llx x1=%llx x2=%llx -> %llx\n", e.number, e.thread, @as(c_ulonglong, e.x0), @as(c_ulonglong, e.x1), @as(c_ulonglong, e.x2), @as(c_ulonglong, e.result));
                shown += 1;
                if (shown == 16) break;
            }
        }
        for (0..0) |q| {
            const e = kernel.trace[(kernel.trace_count - 40 + q) % kernel.trace.len];
            _ = printf("tail svc %02x thr=%u x0=%llx x1=%llx x2=%llx -> %llx\n", e.number, e.thread, @as(c_ulonglong, e.x0), @as(c_ulonglong, e.x1), @as(c_ulonglong, e.x2), @as(c_ulonglong, e.result));
        }
    }
    if (getenv("IPCTAIL") != null) {
        const n = @min(services.log_count, services.log.len);
        const from = if (services.log_count > 30) services.log_count - 30 else 0;
        _ = n;
        for (from..services.log_count) |q| {
            const e = services.log[q % services.log.len];
            _ = printf("ipctail service=%u cmd=%u kind=%u result=%u\n", e.service, e.command, e.kind, e.result);
        }
    }
    if (getenv("BADSVC") != null) {
        var shown: u32 = 0;
        for (0..kernel.trace.len) |q| {
            const e = kernel.trace[(kernel.trace_count - 1 - q) % kernel.trace.len];
            if (e.result != 0 and e.number != 0x1c and e.number != 0x1d and e.number != 0x19 and e.number != 0x21) {
                _ = printf("badsvc %02x thr=%u x0=%llx x1=%llx x2=%llx -> %llx\n", e.number, e.thread, @as(c_ulonglong, e.x0), @as(c_ulonglong, e.x1), @as(c_ulonglong, e.x2), @as(c_ulonglong, e.result));
                shown += 1;
                if (shown == 25) break;
            }
        }
    }
    if (getenv("SHDUMP")) |sd| {
        const nvd = @import("core/nvdrv.zig");
        var it = std.mem.splitScalar(u8, std.mem.span(sd), ',');
        while (it.next()) |part| {
            const ga = std.fmt.parseInt(u64, part, 16) catch continue;
            var name: [32]u8 = undefined;
            const nm = std.fmt.bufPrint(&name, "sh_{x}.bin\x00", .{ga}) catch continue;
            const f = fopen(@ptrCast(nm.ptr), "wb").?;
            var q: u64 = 0;
            while (q < 0x1000) : (q += 4) {
                var w: [4]u8 = .{ 0, 0, 0, 0 };
                if (nvd.gpu_to_cpu(ga + q)) |cpu| std.mem.writeInt(u32, &w, @intCast(kernel.memory.read(cpu, 4)), .little);
                _ = fwrite(&w, 1, 4, f);
            }
            _ = fclose(f);
        }
    }
    {
        const rd = @import("core/render.zig");
        _ = printf("render bad_format=%x tic %x %x %x %x %x %x\n", rd.bad_format, rd.bad_tic[0], rd.bad_tic[1], rd.bad_tic[2], rd.bad_tic[3], rd.bad_tic[4], rd.bad_tic[5]);
        _ = printf("render skip rt=%llu vs=%llu fs=%llu index=%llu vertex=%llu pipeline=%llu\n", @as(c_ulonglong, rd.skip_reasons[0]), @as(c_ulonglong, rd.skip_reasons[1]), @as(c_ulonglong, rd.skip_reasons[2]), @as(c_ulonglong, rd.skip_reasons[3]), @as(c_ulonglong, rd.skip_reasons[4]), @as(c_ulonglong, rd.skip_reasons[5]));
        for (0..128) |fm| {
            if (rd.format_misses[fm] != 0) _ = printf("render format_miss 0x%zx x%u\n", fm, rd.format_misses[fm]);
        }
        _ = printf("render rt_reuse=%llu\n", @as(c_ulonglong, rd.rt_reuse));
        for (0..rd.rt_miss_count) |m| {
            const x = rd.rt_misses[m];
            _ = printf("render rt_miss %zu: addr=%x:%x w=%u h=%u fmt=%x rtctl=%x idx=%u\n", m, x[0], x[1], x[2], x[3], x[4], x[5], x[6]);
        }
        _ = printf("render draws_done=%llu skipped=%llu unsupported=%llu\n", @as(c_ulonglong, rd.draws_done), @as(c_ulonglong, rd.draws_skipped), @as(c_ulonglong, rd.unsupported));
    }
    if (getenv("DUMP")) |dp| {
        var it = std.mem.splitScalar(u8, std.mem.span(dp), ',');
        const base = std.fmt.parseInt(u64, it.next().?, 16) catch 0;
        const len = std.fmt.parseInt(u64, it.next().?, 16) catch 0;
        const f = fopen(if (getenv("DUMPFILE")) |df| df else "dump.bin", "wb").?;
        var q: u64 = 0;
        while (q < len) : (q += 4) {
            var w: [4]u8 = undefined;
            std.mem.writeInt(u32, &w, @intCast(kernel.memory.read(base + q, 4)), .little);
            _ = fwrite(&w, 1, 4, f);
        }
        _ = fclose(f);
    }
    if (getenv("PEEKS")) |ps| {
        var it = std.mem.splitScalar(u8, std.mem.span(ps), ',');
        while (it.next()) |part| {
            const address = std.fmt.parseInt(u64, part, 16) catch continue;
            _ = printf("peeks %llx = %llx\n", @as(c_ulonglong, address), @as(c_ulonglong, kernel.memory.read(address, 8)));
        }
    }
    if (getenv("RING_START") != null) {
        for (0..12) |rank| {
            var best: usize = 0;
            var bc: u32 = 0;
            for (0..8192) |q| {
                if (kernel.hist_count[q] > bc) {
                    bc = kernel.hist_count[q];
                    best = q;
                }
            }
            if (bc == 0) break;
            _ = printf("hist top%zu addr=%llx count=%u firstpc=%llx value=%llx\n", rank, @as(c_ulonglong, kernel.hist_addr[best]), bc, @as(c_ulonglong, kernel.hist_pc[best]), @as(c_ulonglong, kernel.hist_val[best]));
            kernel.hist_count[best] = 0;
        }
    }
    for (0..kernel.wwatch_count) |q| _ = printf("wwatch pc=%llx addr=%llx value=%llx thread=%llu\n", @as(c_ulonglong, kernel.wwatch_log[q][0]), @as(c_ulonglong, kernel.wwatch_log[q][1]), @as(c_ulonglong, kernel.wwatch_log[q][2]), @as(c_ulonglong, kernel.wwatch_log[q][3]));
    {
        const tc = kernel.threads[kernel.current].core;
        if (tc.undefined_instruction) {
            for ([_]usize{ 1, 2, 4, 5 }) |ri| {
                const ptr = tc.x[ri];
                var msg: [160]u8 = @splat(0);
                for (0..159) |i| {
                    const ch: u8 = @truncate(kernel.memory.read(ptr + i, 1));
                    if (ch == 0) break;
                    msg[i] = if (ch >= 32 and ch < 127) ch else '.';
                }
                _ = printf("assert args x%zu=%llx: %s\n", ri, @as(c_ulonglong, ptr), &msg);
            }
            _ = printf("assert args line=%llu\n", @as(c_ulonglong, tc.x[3] & 0xFFFFFFFF));
            _ = printf("undef regs x0=%llx x1=%llx x8=%llx x19=%llx x20=%llx\n", @as(c_ulonglong, tc.x[0]), @as(c_ulonglong, tc.x[1]), @as(c_ulonglong, tc.x[8]), @as(c_ulonglong, tc.x[19]), @as(c_ulonglong, tc.x[20]));
            _ = printf("undefined inst pc=%llx word=%08x thread=%u\n", @as(c_ulonglong, tc.pc), @as(c_uint, @truncate(kernel.memory.read(tc.pc, 4))), kernel.threads[kernel.current].id);
        }
    }
    {
        var q: usize = if (services.lm_count > 8) services.lm_count - 8 else 0;
        while (q < services.lm_count) : (q += 1) {
            _ = printf("lm text: ");
            for (services.lm_text[q % 16]) |ch| {
                if (ch >= 32 and ch < 127) _ = printf("%c", @as(c_int, ch));
            }
            _ = printf("\n");
        }
    }
    if (getenv("BP_PC") != null) {
        const a64b = @import("core/cpu/x86_64/a64.zig");
        _ = printf("bp hits=%u lr=%llx\n", a64b.bp_hits, @as(c_ulonglong, a64b.bp_lr));
        for (0..@min(a64b.bp_hits, 16)) |hi| {
            const fmtp = a64b.bp_all[hi][0];
            var fm: [160]u8 = @splat(0);
            for (0..159) |i| {
                const ch: u8 = @truncate(kernel.memory.read(fmtp + i, 1));
                if (ch == 0) break;
                fm[i] = if (ch >= 32 and ch < 127) ch else '.';
            }
            var a1: [100]u8 = @splat(0);
            for (0..99) |i| {
                const ch: u8 = @truncate(kernel.memory.read(a64b.bp_all[hi][1] + i, 1));
                if (ch == 0) break;
                a1[i] = if (ch >= 32 and ch < 127) ch else '.';
            }
            _ = printf("bp hit %zu fmt=%s | x1=%llx %s x2=%llx x3=%llx\n", hi, &fm, @as(c_ulonglong, a64b.bp_all[hi][1]), &a1, @as(c_ulonglong, a64b.bp_all[hi][2]), @as(c_ulonglong, a64b.bp_all[hi][3]));
        }
        for (0..0) |ri| {
            const ptr = a64b.bp_regs[ri];
            var msg2: [200]u8 = @splat(0);
            for (0..199) |i| {
                const ch: u8 = @truncate(kernel.memory.read(ptr + i, 1));
                if (ch == 0) break;
                msg2[i] = if (ch >= 32 and ch < 127) ch else '.';
            }
            _ = printf("bp x%zu=%llx %s\n", ri, @as(c_ulonglong, ptr), &msg2);
        }
    }
    {
        var shown: u32 = 0;
        for (0..@min(services.log_count, services.log.len)) |q| {
            const e = services.log[q];
            if (e.service == 22 and shown < 40) {
                _ = printf("storage reads: cmd=%u result=%x\n", e.command, e.result);
                shown += 1;
            }
        }
    }
    _ = printf("storage total=%zu\n", services.storage_count);
    for (0..@min(services.storage_count, 16)) |q| _ = printf("storage read offset=%llx size=%llx buffer=%llx desc=%llu\n", @as(c_ulonglong, services.storage_log[q][0]), @as(c_ulonglong, services.storage_log[q][1]), @as(c_ulonglong, services.storage_log[q][2]), @as(c_ulonglong, services.storage_log[q][3]));
    _ = printf("terminate_result=%x\n", services.terminate_result);
    _ = printf("unimplemented svc=%x ipc=%d last service=%u cmd=%u\n", kernel.unimplemented_svc, @as(c_int, @intFromBool(kernel.unimplemented_ipc)), services.last_service, services.last_command);
    for (0..kernel.MAX_THREADS) |ti| { if (alive(ti) and kernel.threads[ti].core.undefined_instruction) { { const q = kernel.memory.query(kernel.threads[ti].core.sp + 224); _ = printf("UNDEF sp=%llx region base=%llx size=%llx state=%x perm=%x\n", @as(c_ulonglong, kernel.threads[ti].core.sp), @as(c_ulonglong, q.base), @as(c_ulonglong, q.size), q.state, q.perm); } _ = printf("UNDEF thread %zu pc=%llx inst=%08x\n", ti, @as(c_ulonglong, kernel.threads[ti].core.pc), @as(c_uint, @truncate(kernel.memory.read(kernel.threads[ti].core.pc, 4)))); } }
    if (getenv("REGS") != null) { const cur = kernel.threads[kernel.current].core; for (0..31) |ri| _ = printf("REG x%zu=%llx\n", ri, @as(c_ulonglong, cur.x[ri])); }
    _ = printf("last name %s seen=%u\n", &services.last_name, services.unknown_count);
    for (0..services.unknown_count) |q| _ = printf("unknown service %s\n", &services.unknown_names[q]);
    for (0..kernel.MAX_THREADS) |ti| {
        if (alive(ti)) {
            const kt = kernel.kern.thread(@intCast(ti));
            const th = kernel.threads[ti];
            _ = printf("thread %u state=%u queue=%u pending=%d prio=%d core=%d pc=%llx sp=%llx wait_objects=%u wake=%llu now=%llu\n", th.id, @as(c_uint, kt.state), @as(c_uint, kt.wait_queue), @as(c_int, @intFromEnum(th.pending)), kernel.kern.get_priority(@intCast(ti)), kernel.kern.get_active_core(@intCast(ti)), @as(c_ulonglong, th.core.pc), @as(c_ulonglong, th.core.sp), @as(c_uint, kt.wait_object_count), @as(c_ulonglong, kt.wake_time), @as(c_ulonglong, kernel.now_ns()));
        }
    }
    for (0..kernel.kern.locks.len) |li| {
        const lk = kernel.kern.locks[li];
        if (lk.used) {
            _ = printf("LOCK addr=%llx kernel=%d owner=%u waiters=%u:", @as(c_ulonglong, lk.address_key), @as(c_int, @intFromBool(lk.is_kernel_address_key)), lk.owner, lk.waiter_count);
            for (0..lk.waiter_count) |wi| _ = printf(" %u", lk.waiters[wi]);
            _ = printf("\n");
        }
    }
    for (0..kernel.kern.cv_trees.len) |ci| {
        const tr = kernel.kern.cv_trees[ci];
        for (0..tr.count) |ii| {
            const kt = kernel.kern.thread(@intCast(tr.items[ii]));
            _ = printf("CVTREE %zu thread=%u key=%llx addr=%llx tag=%x wake=%llu\n", ci, tr.items[ii], @as(c_ulonglong, kt.condvar_key), @as(c_ulonglong, kt.address_key), kt.address_key_value, @as(c_ulonglong, kt.wake_time));
        }
    }
    {
        const total = kernel.trace_count;
        const svcn: usize = if (getenv("SVCN")) |v| (std.fmt.parseInt(usize, std.mem.span(v), 10) catch 60) else 60;
        var q: usize = if (total > svcn) total - svcn else 0;
        while (q < total) : (q += 1) {
            const e = kernel.trace[q % kernel.trace.len];
            _ = printf("svc %02x thr=%u x0=%llx x1=%llx x2=%llx -> %llx\n", e.number, e.thread, @as(c_ulonglong, e.x0), @as(c_ulonglong, e.x1), @as(c_ulonglong, e.x2), @as(c_ulonglong, e.result));
        }
    }
    for (0..kernel.MAX_THREADS) |ti| {
        const th = kernel.threads[ti];
        if (true) {
            var fp = th.core.x[29];
            _ = printf("chain thread %u lr=%llx:", th.id, @as(c_ulonglong, th.core.x[30]));
            for (0..8) |_| {
                if (fp == 0) break;
                _ = printf(" %llx", @as(c_ulonglong, kernel.memory.read(fp + 8, 8)));
                fp = kernel.memory.read(fp, 8);
            }
            _ = printf("\n");
        }
    }
    if (getenv("PEEK")) |p| {
        const address = std.fmt.parseInt(u64, std.mem.span(p), 16) catch 0;
        for (0..48) |q| _ = printf("peek %llx = %llx\n", @as(c_ulonglong, address + q * 8), @as(c_ulonglong, kernel.memory.read(address + q * 8, 8)));
    }
    for (0..kernel.MAX_THREADS) |ti| {
        const th = kernel.threads[ti];
        if (true) {
            _ = printf("handle thread %u = %x\n", th.id, th.handle);
        }
    }
    return 0;
}
