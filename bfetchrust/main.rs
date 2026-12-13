#![forbid(unsafe_code)]

use std::borrow::Cow;
use std::env;
use std::ffi::{OsStr, OsString};
use std::fmt::{self, Write as _};
use std::fs::{self, File};
use std::io::{self, BufRead, BufReader, Read, Write as _};
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

mod art {
    include!(env!("BFETCH_ARTWORK"));
}

const UNKNOWN: &[u8] = b"Unknown";
const HELP: &[u8] = b" [OPTIONS]\nOptions:\n  -v, --version    Show version\n  -h, --Help       Show this help\n  --gentoo         Force Gentoo mode\n  --cachyos        Force CachyOS mode\n  --endeavouros    Force EndeavourOS mode\n  --bedrock        Force Bedrock mode\n";

#[derive(Clone, Copy, PartialEq)]
enum Mode {
    Bedrock,
    Gentoo,
    Cachyos,
    Endeavouros,
}

struct Field {
    bytes: [u8; 255],
    len: usize,
}

impl Field {
    fn new() -> Self {
        Self {
            bytes: [0; 255],
            len: 0,
        }
    }

    fn from(text: &[u8]) -> Self {
        let mut field = Self::new();
        field.append(text.split(|&byte| byte == 0).next().unwrap_or_default());
        field
    }

    fn append(&mut self, text: &[u8]) {
        let count = text.len().min(self.bytes.len() - self.len);
        self.bytes[self.len..self.len + count].copy_from_slice(&text[..count]);
        self.len += count;
    }

    fn get(&self) -> &[u8] {
        &self.bytes[..self.len]
    }
}

impl fmt::Write for Field {
    fn write_str(&mut self, text: &str) -> fmt::Result {
        self.append(text.as_bytes());
        Ok(())
    }
}

struct System(Option<OsString>);

impl System {
    fn path<'a>(&self, path: &'a Path) -> Cow<'a, Path> {
        match &self.0 {
            None => Cow::Borrowed(path),
            Some(root) => Cow::Owned(Path::new(root).join(path.strip_prefix("/").unwrap_or(path))),
        }
    }

    fn open(&self, path: impl AsRef<Path>) -> io::Result<File> {
        File::open(self.path(path.as_ref()))
    }

    fn read<'a>(&self, path: impl AsRef<Path>, data: &'a mut [u8]) -> &'a [u8] {
        let count = self
            .open(path)
            .and_then(|mut file| file.read(data))
            .unwrap_or(0);
        let data = &data[..count];
        data.split(|&byte| byte == 0).next().unwrap_or_default()
    }

    fn read_link(&self, path: &str) -> Option<Field> {
        let target = fs::read_link(self.path(Path::new(path))).ok()?;
        Some(Field::from(base_name(target.as_os_str().as_bytes())))
    }

    fn directory(&self, path: &str) -> io::Result<fs::ReadDir> {
        fs::read_dir(self.path(Path::new(path)))
    }
}

fn find(text: &[u8], key: &[u8]) -> Option<usize> {
    text.windows(key.len()).position(|part| part == key)
}

fn trim(text: &[u8]) -> &[u8] {
    text.trim_ascii()
}

fn after<'a>(text: &'a [u8], key: &[u8]) -> Option<&'a [u8]> {
    let rest = &text[find(text, key)? + key.len()..];
    Some(trim(rest.split(|&byte| byte == b'\n').next()?))
}

fn base_name(value: &[u8]) -> &[u8] {
    value.rsplit(|&byte| byte == b'/').next().unwrap_or(value)
}

fn number(text: &[u8], base: u32) -> Option<u64> {
    let text = text.trim_ascii_start();
    let text = if base == 16 {
        text.strip_prefix(b"0x")
            .or_else(|| text.strip_prefix(b"0X"))
            .unwrap_or(text)
    } else {
        text
    };
    let mut value = 0u64;
    let mut found = false;
    for &byte in text {
        let Some(digit) = char::from(byte).to_digit(base) else {
            break;
        };
        found = true;
        value = value
            .checked_mul(u64::from(base))?
            .checked_add(u64::from(digit))?;
    }
    found.then_some(value)
}

fn distro(system: &System) -> (Field, Mode) {
    let mut data = [0; 1023];
    let text = system.read("/etc/os-release", &mut data);
    let name = find(text, b"PRETTY_NAME=\"").and_then(|offset| {
        let tail = &text[offset + b"PRETTY_NAME=\"".len()..];
        Some(&tail[..find(tail, b"\"")?])
    });
    let has = |key: &[u8]| {
        text.windows(key.len())
            .any(|part| part.eq_ignore_ascii_case(key))
    };
    let mode = if has(b"cachyos") {
        Mode::Cachyos
    } else if has(b"gentoo") {
        Mode::Gentoo
    } else if has(b"bedrock") {
        Mode::Bedrock
    } else if has(b"endeavour") {
        Mode::Endeavouros
    } else {
        Mode::Bedrock
    };
    (
        Field::from(name.filter(|name| !name.is_empty()).unwrap_or(b"Linux")),
        mode,
    )
}

fn field_env(key: &str, fallback: impl FnOnce() -> Field) -> Field {
    env::var_os(key)
        .map(|v| Field::from(v.as_bytes()))
        .unwrap_or_else(fallback)
}

fn parent(system: &System, path: &str) -> Option<u32> {
    let mut buffer = [0; 511];
    let stat = system.read(path, &mut buffer);
    let close = stat.iter().rposition(|&byte| byte == b')')?;
    let pid = number(stat.get(close + 4..)?, 10)?;
    u32::try_from(pid).ok().filter(|&pid| pid != 0)
}

fn terminal(system: &System) -> Field {
    field_env("TERM_PROGRAM", || {
        let process = || {
            let pid = parent(system, "/proc/self/stat")?;
            let name = system.read_link(&format!("/proc/{pid}/exe"))?;
            if [b"bash".as_slice(), b"zsh", b"fish", b"sh"].contains(&name.get()) {
                let pid = parent(system, &format!("/proc/{pid}/stat"))?;
                system.read_link(&format!("/proc/{pid}/exe"))
            } else {
                Some(name)
            }
        };
        process().unwrap_or_else(|| field_env("TERM", || Field::from(UNKNOWN)))
    })
}

fn uptime(text: &[u8]) -> Field {
    if text.is_empty() {
        return Field::from(UNKNOWN);
    }
    let minutes = number(text, 10).unwrap_or(0) / 60;
    let hours = minutes / 60;
    let mut result = Field::new();
    if hours >= 24 {
        let _ = write!(result, "{}d ", hours / 24);
    }
    let _ = write!(result, "{}h {}m", hours % 24, minutes % 60);
    result
}

fn memory(text: &[u8]) -> Field {
    if text.is_empty() {
        return Field::from(UNKNOWN);
    }
    let read = |key: &[u8]| {
        after(text, key)
            .and_then(|value| number(value, 10))
            .unwrap_or(0)
    };
    let total = read(b"MemTotal:");
    let used = total.saturating_sub(read(b"MemAvailable:"));
    let mut result = Field::new();
    let _ = write!(
        result,
        "{:.2} GiB / {:.2} GiB",
        used as f64 / 1048576.0,
        total as f64 / 1048576.0
    );
    result
}

fn online_threads(text: &[u8]) -> u64 {
    let parse = |text: &[u8]| number(text, 10).filter(|&value| value < 1_048_576);
    text.split(|&byte| byte == b',')
        .filter_map(|part| {
            let mut ends = part.splitn(2, |&byte| byte == b'-');
            let low = parse(ends.next()?)?;
            let high = ends.next().map_or(Some(low), parse)?;
            Some(high.checked_sub(low)? + 1)
        })
        .sum::<u64>()
        .max(1)
}

fn cpu(system: &System) -> Field {
    const KEYWORDS: &[&[u8]] = &[
        b"Six-Core",
        b"Eight-Core",
        b"Quad-Core",
        b"Twelve-Core",
        b"Sixteen-Core",
        b"24-Core",
        b"32-Core",
        b"64-Core",
        b"6-Core",
        b"8-Core",
        b"12-Core",
        b"16-Core",
        b"-Core",
        b"Core",
        b"Processor",
        b"with Radeon Graphics",
        b"with Graphics",
    ];
    let mut data = [0; 4095];
    let text = system.read("/proc/cpuinfo", &mut data);
    let model = [b"model name".as_slice(), b"Hardware", b"Processor"]
        .into_iter()
        .find_map(|key| after(text, key).and_then(|tail| after(tail, b":")));
    let Some(mut tail) = model else {
        return Field::from(b"Unknown Processor");
    };
    let mut result = Field::new();
    while let Some((&byte, rest)) = tail.split_first() {
        if byte == b'@' || result.len == 192 {
            break;
        }
        if let Some(word) = KEYWORDS.iter().find(|word| {
            tail.get(..word.len())
                .is_some_and(|head| head.eq_ignore_ascii_case(word))
        }) {
            tail = &tail[word.len()..];
            continue;
        }
        if byte != b' ' || result.get().last().is_some_and(|&last| last != b' ') {
            result.append(&[byte]);
        }
        tail = rest;
    }
    while let Some((&last, before)) = result.get().split_last() {
        if b" -/".contains(&last) || (last.is_ascii_digit() && before.last() == Some(&b' ')) {
            result.len -= 1;
        } else {
            break;
        }
    }
    let mut count = [0; 1023];
    let threads = online_threads(system.read("/sys/devices/system/cpu/online", &mut count));
    let mut frequency = [0; 31];
    let frequency = number(
        system.read(
            "/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq",
            &mut frequency,
        ),
        10,
    )
    .unwrap_or(0);
    let _ = write!(result, " ({threads})");
    if frequency > 100_000 {
        let _ = write!(result, " @ {:.2} GHz", frequency as f64 / 1_000_000.0);
    }
    result
}

fn visit_lines(mut file: impl BufRead, mut visit: impl FnMut(&[u8]) -> bool) -> io::Result<()> {
    let mut line = [0; 4096];
    let mut length = 0;
    loop {
        let available = file.fill_buf()?;
        if available.is_empty() {
            if length > 0 && length < line.len() {
                visit(&line[..length]);
            }
            return Ok(());
        }
        let newline = available.iter().position(|&byte| byte == b'\n');
        let span = newline.unwrap_or(available.len());
        let count = span.min(line.len() - length);
        line[length..length + count].copy_from_slice(&available[..count]);
        length += count;
        file.consume(span + usize::from(newline.is_some()));
        if newline.is_some() {
            if length < line.len() && !visit(&line[..length]) {
                return Ok(());
            }
            length = 0;
        }
    }
}

fn gpu(system: &System) -> Field {
    for card in 0..10 {
        let path = format!("/sys/class/drm/card{card}/device");
        let id = |key| {
            let mut buffer = [0; 15];
            number(system.read(format!("{path}/{key}"), &mut buffer), 16)
                .and_then(|id| u16::try_from(id).ok())
                .unwrap_or(0)
        };
        let mut buffer = [0; 15];
        let vendor = system.read(format!("{path}/vendor"), &mut buffer);
        if vendor.is_empty() {
            let mut data = [0; 65535];
            if let Some(driver) =
                after(system.read(format!("{path}/uevent"), &mut data), b"DRIVER=")
            {
                if !driver.is_empty() {
                    let mut result = Field::from(driver);
                    result.bytes[0].make_ascii_uppercase();
                    return result;
                }
            }
        } else if let Some(vendor) = number(vendor, 16)
            .and_then(|id| u16::try_from(id).ok())
            .filter(|&id| id != 0)
        {
            return gpu_model(
                system,
                vendor,
                id("device"),
                id("subsystem_vendor"),
                id("subsystem_device"),
                id("revision"),
            );
        }
    }
    Field::from(b"Unknown GPU")
}

fn gpu_model(
    system: &System,
    vendor: u16,
    device: u16,
    subvendor: u16,
    subdevice: u16,
    revision: u16,
) -> Field {
    let mut name = Field::new();
    if vendor == 0x1002 {
        if let Ok(file) = system.open("/usr/share/libdrm/amdgpu.ids") {
            let _ = visit_lines(BufReader::new(file), |line| {
                let mut parts = line.splitn(3, |&byte| byte == b',');
                if parts.next().and_then(|id| number(id, 16)) == Some(u64::from(device))
                    && parts.next().and_then(|id| number(id, 16)) == Some(u64::from(revision))
                {
                    name = Field::from(trim(parts.next().unwrap_or_default()));
                }
                name.len == 0
            });
        }
        if name.len > 0 {
            return name;
        }
    }
    let brand = match vendor {
        0x10de => "NVIDIA",
        0x1002 => "AMD",
        _ => "",
    };
    let file = system
        .open("/usr/share/hwdata/pci.ids")
        .or_else(|_| system.open("/usr/share/misc/pci.ids"));
    let Ok(file) = file else {
        if brand.is_empty() {
            let _ = write!(name, "GPU 0x{vendor:04x}:0x{device:04x}");
        } else {
            let _ = write!(name, "{brand} GPU 0x{device:04x}");
        }
        return name;
    };
    let vendor_key = format!("{vendor:04x} ");
    let device_key = format!("\t{device:04x} ");
    let subsystem_key = format!("\t\t{subvendor:04x} {subdevice:04x} ");
    let (mut in_vendor, mut in_device) = (false, false);
    let _ = visit_lines(BufReader::new(file), |line| {
        match line.first() {
            None | Some(b'#' | b' ') => {}
            Some(b'\t') if in_vendor => {
                if line.starts_with(b"\t\t") {
                    if in_device && subvendor != 0 && subdevice != 0 {
                        if let Some(model) = line.strip_prefix(subsystem_key.as_bytes()) {
                            name = Field::from(trim(model));
                            return false;
                        }
                    }
                } else {
                    if in_device {
                        return false;
                    }
                    if let Some(model) = line.strip_prefix(device_key.as_bytes()) {
                        in_device = true;
                        name = Field::from(trim(model));
                    }
                }
            }
            Some(b'\t') => {}
            Some(_) => {
                if in_vendor {
                    return false;
                }
                in_vendor = line.starts_with(vendor_key.as_bytes());
            }
        }
        true
    });
    if name.len == 0 {
        if brand.is_empty() {
            return Field::from(b"Unknown GPU");
        }
        let _ = write!(name, "{brand} GPU");
        return name;
    }
    let model = name.get();
    let model = find(model, b"[")
        .and_then(|open| {
            let tail = &model[open + 1..];
            Some(&tail[..find(tail, b"]")?])
        })
        .unwrap_or(model);
    let mut result = Field::new();
    if !brand.is_empty() && !matches!(model.first(), Some(b'N' | b'A')) {
        let _ = write!(result, "{brand} ");
    }
    result.append(&model[..model.len().min(120)]);
    result
}

fn count_directory(directory: io::Result<fs::ReadDir>, dpkg: bool) -> u64 {
    directory
        .into_iter()
        .flatten()
        .filter_map(Result::ok)
        .filter(|entry| {
            let name = entry.file_name();
            let name = name.as_bytes();
            !name.starts_with(b".") && (!dpkg || (name.len() > 5 && name.ends_with(b".list")))
        })
        .count() as u64
}

fn count_manifest(system: &System, path: impl AsRef<Path>, key: &[u8]) -> u64 {
    let Ok(mut file) = system.open(path) else {
        return 0;
    };
    let mut data = [0; 8192 + 13];
    let mut carry = 0;
    let mut total = 0u64;
    while let Ok(count) = file.read(&mut data[carry..]) {
        if count == 0 {
            break;
        }
        let end = carry + count;
        let mut start = 0;
        while let Some(offset) = find(&data[start..end], key) {
            total = total.saturating_add(1);
            start += offset + key.len();
        }
        start = start.max(end.saturating_sub(key.len() - 1));
        data.copy_within(start..end, 0);
        carry = end - start;
    }
    total
}

fn packages(system: &System, mode: Mode) -> Field {
    let mut result = Field::new();
    if mode == Mode::Gentoo {
        if let Ok(entries) = system.directory("/var/db/pkg") {
            let count = entries
                .filter_map(Result::ok)
                .filter(|entry| {
                    !entry.file_name().as_bytes().starts_with(b".")
                        && entry.file_type().is_ok_and(|kind| kind.is_dir())
                })
                .map(|entry| count_directory(fs::read_dir(entry.path()), false))
                .sum::<u64>();
            let _ = write!(result, "{count} (emerge)");
            return result;
        }
    }
    let home = env::var_os("HOME").map(PathBuf::from);
    let active = b"\"active\":true";
    let (mut nix, mut flatpak) = (
        0u64,
        count_directory(system.directory("/var/lib/flatpak/app"), false),
    );
    if let Some(home) = &home {
        flatpak = flatpak.saturating_add(count_directory(
            fs::read_dir(system.path(&home.join(".local/share/flatpak/app"))),
            false,
        ));
        nix = count_manifest(system, home.join(".nix-profile/manifest.json"), active);
        if nix == 0 {
            nix = count_manifest(system, home.join(".nix-profile/manifest.nix"), b"name = \"");
        }
        nix = nix.saturating_add(count_manifest(
            system,
            home.join(".local/state/nix/profiles/home-manager/manifest.json"),
            active,
        ));
    }
    for path in [
        "/nix/var/nix/profiles/default/manifest.json",
        "/run/current-system/sw/manifest.json",
    ] {
        nix = nix.saturating_add(count_manifest(system, path, active));
    }
    for (name, count) in [
        (
            "pacman",
            count_directory(system.directory("/var/lib/pacman/local"), false),
        ),
        (
            "dpkg",
            count_directory(system.directory("/var/lib/dpkg/info"), true),
        ),
        ("flatpak", flatpak),
        (
            "snap",
            count_directory(system.directory("/var/lib/snapd/snaps"), false),
        ),
        ("nix", nix),
    ] {
        if count == 0 {
            continue;
        }
        if result.len > 0 {
            result.append(b", ");
        }
        let _ = write!(result, "{count} ({name})");
    }
    if result.len == 0 {
        Field::from(UNKNOWN)
    } else {
        result
    }
}

fn render(mode: Mode, fields: &[Field; 10]) -> io::Result<()> {
    let template = match mode {
        Mode::Bedrock => art::BEDROCK,
        Mode::Gentoo => art::GENTOO,
        Mode::Cachyos => art::CACHYOS,
        Mode::Endeavouros => art::ENDEAVOUROS,
    };
    let mut data = [0; 16_384];
    let mut output = io::Cursor::new(data.as_mut_slice());
    for (i, chunk) in template.split(|&byte| byte == 0).enumerate() {
        output.write_all(chunk)?;
        if let Some(value) = fields.get(i) {
            output.write_all(value.get())?;
        }
    }
    let length = output.position() as usize;
    io::stdout().lock().write_all(&data[..length])
}

fn main() -> io::Result<()> {
    let mut args = env::args_os();
    let command = args.next().unwrap_or_else(|| OsString::from("bfetchrust"));
    let mut mode = None;
    for arg in args {
        mode = match arg.as_bytes() {
            b"-v" | b"--version" => {
                return io::stdout()
                    .lock()
                    .write_all(b"bfetch version 2.4.0-fastasf\n");
            }
            b"-h" | b"--help" | b"--Help" => {
                let mut output = Vec::with_capacity(command.len() + HELP.len() + 7);
                output.extend(b"Usage: ");
                output.extend(command.as_bytes());
                output.extend(HELP);
                return io::stdout().lock().write_all(&output);
            }
            b"--gentoo" => Some(Mode::Gentoo),
            b"--bedrock" => Some(Mode::Bedrock),
            b"--cachyos" => Some(Mode::Cachyos),
            b"--endeavouros" => Some(Mode::Endeavouros),
            _ => mode,
        };
    }
    let system = System(env::var_os("BFETCH_ROOT").filter(|root| !root.is_empty()));
    let (distro, detected) = distro(&system);
    let mode = mode.unwrap_or(detected);
    let mut kernel = [0; 255];
    let kernel = trim(system.read("/proc/sys/kernel/osrelease", &mut kernel));
    let mut up = [0; 63];
    let mut mem = [0; 2047];
    let shell = env::var_os("SHELL");
    render(
        mode,
        &[
            distro,
            Field::from(if kernel.is_empty() { UNKNOWN } else { kernel }),
            uptime(system.read("/proc/uptime", &mut up)),
            field_env("XDG_CURRENT_DESKTOP", || {
                field_env("DESKTOP_SESSION", || Field::from(UNKNOWN))
            }),
            packages(&system, mode),
            terminal(&system),
            memory(system.read("/proc/meminfo", &mut mem)),
            Field::from(
                shell
                    .as_deref()
                    .map(OsStr::as_bytes)
                    .map_or(UNKNOWN, base_name),
            ),
            cpu(&system),
            gpu(&system),
        ],
    )
}
