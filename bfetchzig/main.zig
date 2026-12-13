const std = @import("std");
const artwork = @import("artwork");
const Io = std.Io;
const mem = std.mem;
const unknown = "Unknown";
const field_capacity = 255;
const output_capacity = 16_384;

const Mode = enum { bedrock, gentoo, cachyos, endeavouros };

const Field = struct {
    bytes: [field_capacity]u8 = @splat(0),
    len: usize = 0,

    fn from(value: []const u8) Field {
        var result: Field = .{};
        result.append(before(value, 0));
        return result;
    }

    fn get(field: *const Field) []const u8 {
        assert(field.len <= field.bytes.len);
        return field.bytes[0..field.len];
    }

    fn append(field: *Field, value: []const u8) void {
        assert(field.len <= field.bytes.len);
        const length = @min(value.len, field.bytes.len - field.len);
        @memcpy(field.bytes[field.len..][0..length], value[0..length]);
        field.len += length;
        assert(field.len <= field.bytes.len);
    }
};

const assert = std.debug.assert;

const System = struct {
    io: Io,
    root: []const u8,
    environment: std.process.Environ,

    fn path(system: System, buffer: []u8, absolute: []const u8) error{NameTooLong}![]const u8 {
        if (system.root.len == 0) return absolute;
        return std.fmt.bufPrint(buffer, "{s}{s}", .{ system.root, absolute }) catch error.NameTooLong;
    }

    fn open(system: System, absolute: []const u8) !Io.File {
        var path_buffer: [4096]u8 = undefined;
        return Io.Dir.openFileAbsolute(system.io, try system.path(&path_buffer, absolute), .{});
    }

    fn directory(system: System, absolute: []const u8) !Io.Dir {
        var path_buffer: [4096]u8 = undefined;
        return Io.Dir.openDirAbsolute(system.io, try system.path(&path_buffer, absolute), .{ .iterate = true });
    }

    fn read(system: System, absolute: []const u8, buffer: []u8) []const u8 {
        const file = system.open(absolute) catch return "";
        defer file.close(system.io);
        const length = file.readStreaming(system.io, &.{buffer}) catch return "";
        return before(buffer[0..length], 0);
    }

    fn link(system: System, absolute: []const u8) ?Field {
        var path_buffer: [4096]u8 = undefined;
        var target: [field_capacity]u8 = undefined;
        const name = system.path(&path_buffer, absolute) catch return null;
        const length = Io.Dir.readLinkAbsolute(system.io, name, &target) catch return null;
        return Field.from(base_name(target[0..length]));
    }

    fn env(system: System, key: []const u8) ?[]const u8 {
        return system.environment.getPosix(key);
    }
};

fn before(text: []const u8, byte: u8) []const u8 {
    return text[0 .. mem.indexOfScalar(u8, text, byte) orelse text.len];
}

fn trim(text: []const u8) []const u8 {
    return mem.trim(u8, text, " \t\r\n");
}

fn after(text: []const u8, key: []const u8) ?[]const u8 {
    const index = mem.indexOf(u8, text, key) orelse return null;
    return trim(before(text[index + key.len ..], '\n'));
}

fn base_name(text: []const u8) []const u8 {
    const slash = mem.lastIndexOfScalar(u8, text, '/') orelse return text;
    return text[slash + 1 ..];
}

fn number(text: []const u8, base: u8) ?u64 {
    assert(base == 10 or base == 16);
    var digits = trim(text);
    if (base == 16 and (mem.startsWith(u8, digits, "0x") or mem.startsWith(u8, digits, "0X"))) digits = digits[2..];
    var length: usize = 0;
    for (digits) |byte| {
        _ = std.fmt.charToDigit(byte, base) catch break;
        length += 1;
    }
    if (length == 0) return null;
    return std.fmt.parseInt(u64, digits[0..length], base) catch null;
}

fn mode_detect(text: []const u8) Mode {
    if (std.ascii.findIgnoreCase(text, "cachyos") != null) return .cachyos;
    if (std.ascii.findIgnoreCase(text, "gentoo") != null) return .gentoo;
    if (std.ascii.findIgnoreCase(text, "bedrock") != null) return .bedrock;
    if (std.ascii.findIgnoreCase(text, "endeavour") != null) return .endeavouros;
    return .bedrock;
}

fn distro_name(text: []const u8) []const u8 {
    const key = "PRETTY_NAME=\"";
    const index = mem.indexOf(u8, text, key) orelse return "Linux";
    const tail = text[index + key.len ..];
    const end = mem.indexOfScalar(u8, tail, '"') orelse return "Linux";
    return if (end > 0) tail[0..end] else "Linux";
}

fn parent(system: System, path: []const u8) ?u32 {
    var buffer: [511]u8 = undefined;
    const data = system.read(path, &buffer);
    const close = mem.lastIndexOfScalar(u8, data, ')') orelse return null;
    if (close + 4 >= data.len) return null;
    const pid = number(data[close + 4 ..], 10) orelse return null;
    if (pid == 0) return null;
    return std.math.cast(u32, pid);
}

fn terminal_process(system: System) ?Field {
    var buffer: [64]u8 = undefined;
    const pid = parent(system, "/proc/self/stat") orelse return null;
    const name = system.link(std.fmt.bufPrint(&buffer, "/proc/{d}/exe", .{pid}) catch unreachable) orelse return null;
    const shells = [_][]const u8{ "bash", "zsh", "fish", "sh" };
    for (shells) |shell| {
        if (mem.eql(u8, shell, name.get())) {
            const stat = std.fmt.bufPrint(&buffer, "/proc/{d}/stat", .{pid}) catch unreachable;
            const grandparent = parent(system, stat) orelse return null;
            return system.link(std.fmt.bufPrint(&buffer, "/proc/{d}/exe", .{grandparent}) catch unreachable);
        }
    }
    return name;
}

fn terminal(system: System) Field {
    if (system.env("TERM_PROGRAM")) |term| return Field.from(term);
    return terminal_process(system) orelse Field.from(system.env("TERM") orelse unknown);
}

fn uptime(text: []const u8) Field {
    if (text.len == 0) return Field.from(unknown);
    const minutes = (number(text, 10) orelse 0) / 60;
    const hours = minutes / 60;
    var buffer: [64]u8 = undefined;
    const body = if (hours >= 24)
        std.fmt.bufPrint(&buffer, "{d}d {d}h {d}m", .{ hours / 24, hours % 24, minutes % 60 })
    else
        std.fmt.bufPrint(&buffer, "{d}h {d}m", .{ hours, minutes % 60 });
    return Field.from(body catch unreachable);
}

fn hundredths(value: u64, divisor: u64) u64 {
    assert(divisor >= 100 and divisor <= 1_048_576);
    const partial = (value % divisor) * 100;
    const whole = value / divisor * 100 + partial / divisor;
    const remainder = partial % divisor;
    return whole + @intFromBool(remainder > divisor / 2 or (remainder == divisor / 2 and whole % 2 != 0));
}

fn memory(text: []const u8) Field {
    if (text.len == 0) return Field.from(unknown);
    const total = number(after(text, "MemTotal:") orelse "", 10) orelse 0;
    const available = number(after(text, "MemAvailable:") orelse "", 10) orelse 0;
    const used = hundredths(total -| available, 1_048_576);
    const size = hundredths(total, 1_048_576);
    var buffer: [64]u8 = undefined;
    return Field.from(std.fmt.bufPrint(&buffer, "{d}.{d:0>2} GiB / {d}.{d:0>2} GiB", .{
        used / 100, used % 100, size / 100, size % 100,
    }) catch unreachable);
}

fn cpu(system: System) Field {
    var buffer: [4095]u8 = undefined;
    const info = system.read("/proc/cpuinfo", &buffer);
    const line = after(info, "model name") orelse after(info, "Hardware") orelse after(info, "Processor") orelse "";
    var model = after(line, ":") orelse return Field.from("Unknown Processor");
    const keywords = [_][]const u8{
        "Six-Core",             "Eight-Core",    "Quad-Core", "Twelve-Core", "Sixteen-Core",
        "24-Core",              "32-Core",       "64-Core",   "6-Core",      "8-Core",
        "12-Core",              "16-Core",       "-Core",     "Core",        "Processor",
        "with Radeon Graphics", "with Graphics",
    };
    var result: Field = .{};
    clean: while (model.len > 0 and model[0] != '@' and result.len < 192) {
        for (keywords) |word| {
            if (model.len >= word.len and std.ascii.eqlIgnoreCase(model[0..word.len], word)) {
                model = model[word.len..];
                continue :clean;
            }
        }
        if (model[0] != ' ' or (result.len > 0 and result.bytes[result.len - 1] != ' ')) result.append(model[0..1]);
        model = model[1..];
    }
    while (result.len > 0) {
        const last = result.bytes[result.len - 1];
        if (mem.indexOfScalar(u8, " -/", last) == null and
            !(std.ascii.isDigit(last) and result.len > 1 and result.bytes[result.len - 2] == ' ')) break;
        result.len -= 1;
    }
    var online_buffer: [1023]u8 = undefined;
    var online = mem.splitScalar(u8, system.read("/sys/devices/system/cpu/online", &online_buffer), ',');
    var threads: u64 = 0;
    while (online.next()) |item| {
        const low = number(before(item, '-'), 10) orelse continue;
        const high = if (after(item, "-")) |end| number(end, 10) orelse continue else low;
        if (high >= low and high < 1_048_576) threads += high - low + 1;
    }
    var frequency_buffer: [31]u8 = undefined;
    const frequency = number(system.read("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq", &frequency_buffer), 10) orelse 0;
    var suffix: [64]u8 = undefined;
    result.append(std.fmt.bufPrint(&suffix, " ({d})", .{@max(threads, 1)}) catch unreachable);
    if (frequency > 100_000) {
        const speed = hundredths(frequency, 1_000_000);
        result.append(std.fmt.bufPrint(&suffix, " @ {d}.{d:0>2} GHz", .{ speed / 100, speed % 100 }) catch unreachable);
    }
    return result;
}

fn gpu_read_id(system: System, card: usize, key: []const u8) ?u16 {
    var path: [64]u8 = undefined;
    const filename = std.fmt.bufPrint(&path, "/sys/class/drm/card{d}/device/{s}", .{ card, key }) catch unreachable;
    var buffer: [15]u8 = undefined;
    const text = system.read(filename, &buffer);
    if (text.len == 0) return null;
    return std.math.cast(u16, number(text, 16) orelse 0) orelse 0;
}

fn gpu(system: System) Field {
    for (0..10) |card| {
        const vendor = gpu_read_id(system, card, "vendor") orelse {
            var path: [64]u8 = undefined;
            var data: [65535]u8 = undefined;
            const filename = std.fmt.bufPrint(&path, "/sys/class/drm/card{d}/device/uevent", .{card}) catch unreachable;
            if (after(system.read(filename, &data), "DRIVER=")) |driver| {
                if (driver.len > 0) {
                    var result = Field.from(driver);
                    result.bytes[0] = std.ascii.toUpper(result.bytes[0]);
                    return result;
                }
            }
            continue;
        };
        if (vendor == 0) continue;
        return gpu_model(system, vendor, gpu_read_id(system, card, "device") orelse 0, gpu_read_id(system, card, "subsystem_vendor") orelse 0, gpu_read_id(system, card, "subsystem_device") orelse 0, gpu_read_id(system, card, "revision") orelse 0);
    }
    return Field.from("Unknown GPU");
}

fn next_line(reader: *Io.Reader) ?[]const u8 {
    while (true) {
        return reader.takeDelimiter('\n') catch |err| switch (err) {
            error.ReadFailed => null,
            error.StreamTooLong => {
                _ = reader.discardDelimiterInclusive('\n') catch return null;
                continue;
            },
        };
    }
}

fn amd_model(system: System, device: u16, revision: u16) ?Field {
    const file = system.open("/usr/share/libdrm/amdgpu.ids") catch return null;
    defer file.close(system.io);
    var buffer: [4096]u8 = undefined;
    var reader = file.readerStreaming(system.io, &buffer);
    while (next_line(&reader.interface)) |line| {
        var parts = mem.splitScalar(u8, line, ',');
        if (number(parts.next() orelse continue, 16) != device) continue;
        if (number(parts.next() orelse continue, 16) != revision) continue;
        const name = trim(parts.rest());
        if (name.len > 0) return Field.from(name);
    }
    return null;
}

fn gpu_model(system: System, vendor: u16, device: u16, subvendor: u16, subdevice: u16, revision: u16) Field {
    if (vendor == 0x1002) {
        if (amd_model(system, device, revision)) |model| return model;
    }
    const brand: []const u8 = switch (vendor) {
        0x10de => "NVIDIA",
        0x1002 => "AMD",
        else => "",
    };
    var formatted: [64]u8 = undefined;
    const file = system.open("/usr/share/hwdata/pci.ids") catch system.open("/usr/share/misc/pci.ids") catch {
        return Field.from(if (brand.len == 0)
            std.fmt.bufPrint(&formatted, "GPU 0x{x:0>4}:0x{x:0>4}", .{ vendor, device }) catch unreachable
        else
            std.fmt.bufPrint(&formatted, "{s} GPU 0x{x:0>4}", .{ brand, device }) catch unreachable);
    };
    defer file.close(system.io);
    var buffer: [4096]u8 = undefined;
    var reader = file.readerStreaming(system.io, &buffer);
    var in_vendor = false;
    var in_device = false;
    var name: Field = .{};
    while (next_line(&reader.interface)) |line| {
        if (line.len == 0 or line[0] == '#' or line[0] == ' ') continue;
        if (line[0] != '\t') {
            if (in_vendor) break;
            in_vendor = line.len >= 5 and line[4] == ' ' and number(line[0..4], 16) == vendor;
        } else if (in_vendor) {
            if (mem.startsWith(u8, line, "\t\t")) {
                if (in_device and subvendor != 0 and subdevice != 0 and line.len > 11 and
                    line[6] == ' ' and line[11] == ' ' and number(line[2..6], 16) == subvendor and
                    number(line[7..11], 16) == subdevice)
                {
                    name = Field.from(trim(line[12..]));
                    break;
                }
            } else {
                if (in_device) break;
                in_device = line.len >= 6 and line[5] == ' ' and number(line[1..5], 16) == device;
                if (in_device) name = Field.from(trim(line[6..]));
            }
        }
    }
    if (name.len == 0) return Field.from(if (brand.len == 0) "Unknown GPU" else std.fmt.bufPrint(&formatted, "{s} GPU", .{brand}) catch unreachable);
    var model = name.get();
    if (mem.indexOfScalar(u8, model, '[')) |open| {
        const tail = model[open + 1 ..];
        if (mem.indexOfScalar(u8, tail, ']')) |close| model = tail[0..close];
    }
    var result: Field = .{};
    if (brand.len > 0 and (model.len == 0 or (model[0] != 'A' and model[0] != 'N'))) {
        result.append(brand);
        result.append(" ");
    }
    result.append(model[0..@min(model.len, 120)]);
    return result;
}

fn count_directory(io: Io, directory: Io.Dir, dpkg: bool) u64 {
    var iterator = directory.iterate();
    var total: u64 = 0;
    while (iterator.next(io) catch null) |entry| {
        if (entry.name.len == 0 or entry.name[0] == '.') continue;
        if (dpkg and (entry.name.len <= 5 or !mem.endsWith(u8, entry.name, ".list"))) continue;
        total +|= 1;
    }
    return total;
}

fn count_path(system: System, path: []const u8, dpkg: bool) u64 {
    const directory = system.directory(path) catch return 0;
    defer directory.close(system.io);
    return count_directory(system.io, directory, dpkg);
}

fn count_gentoo(system: System) ?u64 {
    const root = system.directory("/var/db/pkg") catch return null;
    defer root.close(system.io);
    var iterator = root.iterate();
    var total: u64 = 0;
    while (iterator.next(system.io) catch null) |entry| {
        if (entry.kind != .directory or entry.name.len == 0 or entry.name[0] == '.') continue;
        const category = root.openDir(system.io, entry.name, .{ .iterate = true }) catch continue;
        defer category.close(system.io);
        total +|= count_directory(system.io, category, false);
    }
    return total;
}

fn count_manifest(system: System, path: []const u8, key: []const u8) u64 {
    assert(key.len > 0 and key.len <= 13);
    const file = system.open(path) catch return 0;
    defer file.close(system.io);
    var buffer: [8192 + 13]u8 = undefined;
    var carry: usize = 0;
    var total: u64 = 0;
    while (true) {
        const length = file.readStreaming(system.io, &.{buffer[carry..]}) catch break;
        if (length == 0) break;
        const end = carry + length;
        var start: usize = 0;
        while (mem.indexOfPos(u8, buffer[0..end], start, key)) |hit| {
            total +|= 1;
            start = hit + key.len;
        }
        start = @max(start, end -| (key.len - 1));
        carry = end - start;
        mem.copyForwards(u8, buffer[0..carry], buffer[start..end]);
    }
    return total;
}

fn packages(system: System, mode: Mode) Field {
    var result: Field = .{};
    var text: [64]u8 = undefined;
    if (mode == .gentoo) {
        if (count_gentoo(system)) |count| {
            return Field.from(std.fmt.bufPrint(&text, "{d} (emerge)", .{count}) catch unreachable);
        }
    }
    const active = "\"active\":true";
    var nix: u64 = count_manifest(system, "/nix/var/nix/profiles/default/manifest.json", active) +|
        count_manifest(system, "/run/current-system/sw/manifest.json", active);
    var flatpak = count_path(system, "/var/lib/flatpak/app", false);
    if (system.env("HOME")) |home| {
        if (home.len > 0 and home.len <= 4000) {
            var path: [4096]u8 = undefined;
            flatpak +|= count_path(system, std.fmt.bufPrint(&path, "{s}/.local/share/flatpak/app", .{home}) catch unreachable, false);
            var home_nix = count_manifest(system, std.fmt.bufPrint(&path, "{s}/.nix-profile/manifest.json", .{home}) catch unreachable, active);
            if (home_nix == 0) home_nix = count_manifest(system, std.fmt.bufPrint(&path, "{s}/.nix-profile/manifest.nix", .{home}) catch unreachable, "name = \"");
            nix +|= home_nix +| count_manifest(system, std.fmt.bufPrint(&path, "{s}/.local/state/nix/profiles/home-manager/manifest.json", .{home}) catch unreachable, active);
        }
    }
    const counts = [_]u64{ count_path(system, "/var/lib/pacman/local", false), count_path(system, "/var/lib/dpkg/info", true), flatpak, count_path(system, "/var/lib/snapd/snaps", false), nix };
    const names = [_][]const u8{ "pacman", "dpkg", "flatpak", "snap", "nix" };
    for (counts, names) |count, name| {
        if (count == 0) continue;
        if (result.len > 0) result.append(", ");
        result.append(std.fmt.bufPrint(&text, "{d} ({s})", .{ count, name }) catch unreachable);
    }
    return if (result.len == 0) Field.from(unknown) else result;
}

fn render(io: Io, mode: Mode, fields: *const [10]Field) !void {
    const template: []const u8 = switch (mode) {
        .bedrock => artwork.bedrock,
        .gentoo => artwork.gentoo,
        .cachyos => artwork.cachyos,
        .endeavouros => artwork.endeavouros,
    };
    assert(template.len + field_capacity * fields.len < output_capacity);
    var buffer: [output_capacity]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    var chunks = mem.splitScalar(u8, template, 0);
    for (fields) |*field| {
        try writer.writeAll(chunks.next().?);
        try writer.writeAll(field.get());
    }
    try writer.writeAll(chunks.next().?);
    assert(chunks.next() == null);
    try Io.File.stdout().writeStreamingAll(io, writer.buffered());
}

const help = " [OPTIONS]\nOptions:\n" ++
    "  -v, --version    Show version\n  -h, --Help       Show this help\n" ++
    "  --gentoo         Force Gentoo mode\n  --cachyos        Force CachyOS mode\n" ++
    "  --endeavouros    Force EndeavourOS mode\n  --bedrock        Force Bedrock mode\n";

pub fn main(init: std.process.Init.Minimal) !void {
    const io = Io.Threaded.global_single_threaded.io();
    const system: System = .{ .io = io, .environment = init.environ, .root = init.environ.getPosix("BFETCH_ROOT") orelse "" };
    var args = init.args.iterate();
    const command = args.next() orelse "bfetchzig";
    var forced: ?Mode = null;
    while (args.next()) |arg| {
        if (mem.eql(u8, arg, "--gentoo")) forced = .gentoo else if (mem.eql(u8, arg, "--bedrock")) forced = .bedrock else if (mem.eql(u8, arg, "--cachyos")) forced = .cachyos else if (mem.eql(u8, arg, "--endeavouros")) forced = .endeavouros else if (mem.eql(u8, arg, "-v") or mem.eql(u8, arg, "--version"))
            return Io.File.stdout().writeStreamingAll(io, "bfetch version 2.4.0-fastasf\n")
        else if (mem.eql(u8, arg, "-h") or mem.eql(u8, arg, "--help") or mem.eql(u8, arg, "--Help")) {
            var buffer: [output_capacity]u8 = undefined;
            const message = try std.fmt.bufPrint(&buffer, "Usage: {s}{s}", .{ command, help });
            return Io.File.stdout().writeStreamingAll(io, message);
        }
    }
    var os_release_buffer: [1023]u8 = undefined;
    var kernel_buffer: [255]u8 = undefined;
    var uptime_buffer: [63]u8 = undefined;
    var memory_buffer: [2047]u8 = undefined;
    const release = system.read("/etc/os-release", &os_release_buffer);
    const mode = forced orelse mode_detect(release);
    const kernel = trim(system.read("/proc/sys/kernel/osrelease", &kernel_buffer));
    try render(io, mode, &.{
        Field.from(distro_name(release)),                     Field.from(if (kernel.len > 0) kernel else unknown),
        uptime(system.read("/proc/uptime", &uptime_buffer)),  Field.from(system.env("XDG_CURRENT_DESKTOP") orelse system.env("DESKTOP_SESSION") orelse unknown),
        packages(system, mode),                               terminal(system),
        memory(system.read("/proc/meminfo", &memory_buffer)), Field.from(base_name(system.env("SHELL") orelse unknown)),
        cpu(system),                                          gpu(system),
    });
}
