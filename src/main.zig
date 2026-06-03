const std = @import("std");
const Io = std.Io;

// --- CoreFoundation bindings (minimal) ---
const CFTypeRef = ?*anyopaque;
const CFStringRef = ?*anyopaque;
const CFAllocatorRef = ?*anyopaque;
const CFStringEncoding = u32;
const kCFStringEncodingUTF8: CFStringEncoding = 0x08000100;
const kCFAllocatorDefault: CFAllocatorRef = null;

extern "c" fn CFStringCreateWithCString(
    alloc: CFAllocatorRef,
    cStr: [*:0]const u8,
    encoding: CFStringEncoding,
) CFStringRef;

extern "c" fn CFRelease(cf: CFTypeRef) void;

// --- IOKit power-management bindings ---
const IOReturn = c_int;
const IOPMAssertionID = u32;
const IOPMAssertionLevel = u32;
const kIOPMAssertionLevelOn: IOPMAssertionLevel = 255;
const kIOReturnSuccess: IOReturn = 0;

extern "c" fn IOPMAssertionCreateWithName(
    AssertionType: CFStringRef,
    AssertionLevel: IOPMAssertionLevel,
    AssertionName: CFStringRef,
    AssertionID: *IOPMAssertionID,
) IOReturn;

extern "c" fn IOPMAssertionRelease(AssertionID: IOPMAssertionID) IOReturn;

// --- CoreGraphics event bindings (mouse jiggle) ---
const CGFloat = f64;
const CGPoint = extern struct { x: CGFloat, y: CGFloat };
const CGEventRef = ?*anyopaque;
const CGEventSourceRef = ?*anyopaque;
const CGEventType = u32;
const CGMouseButton = u32;
const CGEventTapLocation = u32;
const kCGEventMouseMoved: CGEventType = 5;
const kCGMouseButtonLeft: CGMouseButton = 0;
const kCGHIDEventTap: CGEventTapLocation = 0;

extern "c" fn CGEventCreate(source: CGEventSourceRef) CGEventRef;
extern "c" fn CGEventGetLocation(event: CGEventRef) CGPoint;
extern "c" fn CGEventCreateMouseEvent(
    source: CGEventSourceRef,
    mouseType: CGEventType,
    mouseCursorPosition: CGPoint,
    mouseButton: CGMouseButton,
) CGEventRef;
extern "c" fn CGEventPost(tap: CGEventTapLocation, event: CGEventRef) void;

// libc sleep — returns early on signal, which is fine for our loop.
extern "c" fn sleep(seconds: c_uint) c_uint;

const jiggle_interval_seconds: c_uint = 30;

fn jiggleOnce() void {
    const probe = CGEventCreate(null) orelse return;
    const origin = CGEventGetLocation(probe);
    CFRelease(probe);

    const nudged: CGPoint = .{ .x = origin.x + 1, .y = origin.y };
    postMove(nudged);
    postMove(origin);
}

fn postMove(p: CGPoint) void {
    const ev = CGEventCreateMouseEvent(null, kCGEventMouseMoved, p, kCGMouseButtonLeft) orelse return;
    defer CFRelease(ev);
    CGEventPost(kCGHIDEventTap, ev);
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    var stdout_buffer: [256]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;

    // "PreventUserIdleDisplaySleep" keeps the display awake, which
    // implicitly keeps the system awake too.
    const assertion_type = CFStringCreateWithCString(
        kCFAllocatorDefault,
        "PreventUserIdleDisplaySleep",
        kCFStringEncodingUTF8,
    ) orelse return error.CFStringCreateFailed;
    defer CFRelease(assertion_type);

    const assertion_name = CFStringCreateWithCString(
        kCFAllocatorDefault,
        "jiggleme keeping the system awake",
        kCFStringEncodingUTF8,
    ) orelse return error.CFStringCreateFailed;
    defer CFRelease(assertion_name);

    var assertion_id: IOPMAssertionID = 0;
    const rc = IOPMAssertionCreateWithName(
        assertion_type,
        kIOPMAssertionLevelOn,
        assertion_name,
        &assertion_id,
    );
    if (rc != kIOReturnSuccess) {
        try stdout.print("IOPMAssertionCreateWithName failed: 0x{x}\n", .{@as(u32, @bitCast(rc))});
        try stdout.flush();
        return error.AssertionFailed;
    }
    defer _ = IOPMAssertionRelease(assertion_id);

    try stdout.print(
        "jiggleme: display awake (assertion {d}), jiggling every {d}s. Ctrl+C to stop.\n",
        .{ assertion_id, jiggle_interval_seconds },
    );
    try stdout.flush();

    // The kernel drops the assertion on process exit, so SIGINT termination
    // (no deferred cleanup runs) still leaves no dangling assertion.
    while (true) {
        jiggleOnce();
        _ = sleep(jiggle_interval_seconds);
    }
}
