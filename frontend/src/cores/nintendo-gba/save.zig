// The parts of the machine that hold pointers, and the order of the save state.
const std = @import("std");
const State = @import("state");
const audio = @import("audio.zig");
const bios = @import("bios_data.zig");
const dma = @import("dma.zig");
const gba = @import("gba.zig");
const gpio = @import("gpio.zig");
const io = @import("io.zig");
const memory = @import("memory.zig");
const psg = @import("psg.zig");
const renderer = @import("renderer.zig");
const savedata = @import("savedata.zig");
const sio = @import("sio.zig");
const timer = @import("timer.zig");
const timing = @import("timing.zig");
const video = @import("video.zig");

fn all_events() [11]*timing.Event {
    return audio.events() ++ timer.scheduled() ++ [5]*timing.Event{
        dma.scheduled_event(),   gba.scheduled_event(), savedata.scheduled_event(),
        video.scheduled_event(), &sio.complete_event,
    };
}

// A link of the event list, stored as the number of the event it points to.
fn link(stream: *State.Stream, target: *?*timing.Event) void {
    const events = all_events();
    var number: u32 = 0;
    for (events, 1..) |event, position| {
        if (target.* == event) {
            number = @intCast(position);
        }
    }
    stream.fields(.{&number});
    if (stream.mode == .load) {
        target.* = if (number == 0 or number > events.len) null else events[number - 1];
    }
}

fn processor(stream: *State.Stream) void {
    const cpu = &gba.cpu;
    stream.fields(.{
        &cpu.registers,        &cpu.cpsr,          &cpu.spsr,             &cpu.cycles,          &cpu.next_event,
        &cpu.halted,           &cpu.banked_registers, &cpu.banked_spsrs,  &cpu.shifter_operand, &cpu.shifter_carry,
        &cpu.prefetch,         &cpu.execution_mode, &cpu.privilege_mode,
        &cpu.memory.active_mask,
        &cpu.memory.active_sequential_32,
        &cpu.memory.active_sequential_16,
        &cpu.memory.active_nonsequential_32,
        &cpu.memory.active_nonsequential_16,
    });
    stream.pointer(&cpu.memory.active_region, &.{ &memory.wram, &memory.iwram, &bios.hle_bios, memory.rom, &video.vram, &video.palette, &video.oam, memory.dead_region() });
    cpu.idle_busy = true;
}

pub fn walk(stream: *State.Stream) void {
    processor(stream);
    for (&[_]*const fn (*State.Stream) void{
        audio.serialize, dma.serialize,      gba.serialize,      gpio.serialize, io.serialize,    memory.serialize, psg.serialize,
        renderer.serialize, savedata.serialize, sio.serialize, timer.serialize, video.serialize,
    }) |module| {
        module(stream);
    }
    // the clock chip of a cartridge answers by writing into its ROM
    if (memory.rom.len >= 0xCA) {
        stream.slice(memory.rom[0xC4..0xCA]);
    }
    for (all_events()) |event| {
        stream.fields(.{ &event.when, &event.priority });
        link(stream, &event.next);
    }
    stream.fields(.{&gba.timing_state.master_cycles});
    link(stream, &gba.timing_state.root);
    link(stream, &gba.timing_state.reroot);
    if (stream.mode == .load) {
        renderer.invalidate_all();
    }
}
