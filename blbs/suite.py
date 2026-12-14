#!/usr/bin/env python3
"""Build, exercise, and measure bfetch without mixing fixture and live samples."""

import argparse
import csv
import json
import os
import platform
import random
import resource
import re
import shutil
import statistics
import subprocess
import tempfile
import time
from pathlib import Path

from artwork import MODES, ROOT, templates
from safety import run_safety

BUILD = ROOT / ".blbs"
PARITY = ("safe", "spark", "rust", "zig", "cx", "carp", "luma", "ante", "milo", "inko")
HISTORICAL = ("aust", "asm", "microc")
ALL = ("c", *PARITY, "koi", *HISTORICAL)
CASES = json.loads((ROOT / "blbs/fixtures/cases.json").read_text())
C_FIXTURES = {
    "base", "missing", "amd-revision", "drm-driver",
    "secondary-pci-database", "missing-pci-database", "system-and-user-packages",
}
FIELD_PATTERN = rb"(Uptime|Memory): [^\n]*"
EVENTS = "cycles,instructions,cache-misses,branch-misses,page-faults,context-switches"
TOOLS = {
    "c": ("gcc", "--version"), "safe": ("safecc", "--version"),
    "spark": ("gnat", "--version"), "rust": ("rustc", "-vV"),
    "zig": ("zig", "version"), "ante": ("ante", "--version"),
    "cx": ("cx", "--version"), "carp": ("carp", "--version"),
    "luma": ("luma", "--version"), "milo": ("milo", "--version"),
    "inko": ("inko", "--version"), "aust": ("austral", "--version"),
    "asm": ("as", "--version"), "microc": ("zig", "version"),
}
PORT_DIRECTORIES = {"asm": "Bfetchasm", "aust": "bfetchaust", "microc": "bfetchmicro"}
VERSION_SOURCES = {
    "c": "fetch.c", "safe": "fetch.c", "spark": "bfetchspark.adb",
    "rust": "main.rs", "zig": "main.zig", "cx": "fetch.cx", "carp": "fetch.carp",
    "luma": "fetch.lx", "ante": "fetch.an", "milo": "main.milo",
    "inko": "main.inko", "aust": "src/Fetch.aum", "microc": "fetch.c",
}


def run(command, **kwargs):
    return subprocess.run(command, check=False, timeout=kwargs.pop("timeout", 30), **kwargs)


def timed(command, *, cwd=None, env, stdout, stderr):
    started = time.perf_counter_ns()
    process = subprocess.Popen(command, cwd=cwd, env=env, stdout=stdout, stderr=stderr)
    _, status, usage = os.wait4(process.pid, 0)
    process.returncode = os.waitstatus_to_exitcode(status)
    return process.returncode, {
        "wall_ns": time.perf_counter_ns() - started,
        "user_s": usage.ru_utime, "system_s": usage.ru_stime,
        "max_rss_kib": usage.ru_maxrss, "minor_faults": usage.ru_minflt,
        "major_faults": usage.ru_majflt, "voluntary_switches": usage.ru_nvcsw,
        "involuntary_switches": usage.ru_nivcsw,
    }


def environment():
    env = os.environ.copy()
    env["PATH"] = os.pathsep.join(map(str, (
        *sorted((Path.home() / ".local/share/alire/toolchains").glob("*/bin")),
        Path.home() / ".cx", env.get("PATH", ""),
    )))
    for variable in ("BFETCH_ROOT", "MILO_RECORD", "MILO_REPLAY"):
        env.pop(variable, None)
    env["LC_ALL"] = "C"
    return env


def load_version(port, env):
    command = TOOLS.get(port)
    if port == "aust" and env.get("AUST_TREE"):
        command = (str(Path(env["AUST_TREE"]) / "austral"), "--version")
    if port == "carp" and env.get("CARP_DIR") and shutil.which("carp", path=env["PATH"]):
        path = Path(env["CARP_DIR"])
        version = run(["git", "-C", path, "describe", "--tags", "--always"], env=env,
                      text=True, capture_output=True)
        if version.returncode == 0:
            return version.stdout.strip()
    if port == "koi":
        command = (str(ROOT.parents[2] / "kyokailang/kyokai/kyokai"), "--version")
    if command is not None and shutil.which(command[0], path=env["PATH"]):
        result = run(command, env=env, text=True, capture_output=True)
        return result.stdout.strip() or result.stderr.strip()
    return None


def executable(port, profile):
    return BUILD / profile / port / ("bfetch" if port == "c" else f"bfetch{port}")


def build(port, profile, env, directory=None, source_root=ROOT):
    target = executable(port, profile)
    directory = directory or target.parent
    directory.mkdir(parents=True, exist_ok=True)
    record = {"port": port, "profile": profile, "tool": load_version(port, env)}
    if port == "c":
        # The same canonical C source, with its repository's default production recipe.
        source = directory / "fetch.c"
        original = source_root / "fetch.c"
        if not source.exists() or source.read_bytes() != original.read_bytes():
            shutil.copy2(original, source)
        command = ["make", "-f", str(source_root / "Makefile"), "bfetch"]
        cwd = directory
    else:
        cwd = source_root / PORT_DIRECTORIES.get(port, f"bfetch{port}")
        if not (cwd / "Makefile").exists():
            return record | {"status": "missing_recipe"}
        command = ["make", f"BUILD={directory}", f"PROFILE={profile}"]
        if port in PORT_DIRECTORIES:
            # Preserve the existing ports and keep generated code under .blbs.
            files = {"asm": ("fetch.s",), "microc": ("fetch.c",), "aust": ("runtime", "src")}
            for name in ("Makefile", *files[port]):
                source = cwd / name
                if source.is_dir():
                    shutil.copytree(source, directory / name, dirs_exist_ok=True)
                else:
                    shutil.copy2(source, directory / name)
            cwd = directory
        if port == "aust":
            tree = Path(env.get("AUST_TREE", ROOT / "austral")).resolve()
            compiler = tree / "austral"
            if not compiler.is_file():
                compiler = tree / "_build/default/bin/austral.exe"
            if not compiler.is_file() or not (tree / "standard/src").is_dir():
                return record | {"status": "missing_toolchain", "detail": "Set AUST_TREE to an Austral checkout with a built compiler and standard library."}
            modules = ("Tuples", "Bounded", "Equality", "Order", "Box", "Buffer", "String",
                       "StringBuilder", "IO/IO", "IO/Terminal")
            standard = " ".join(",".join(str(tree / "standard/src" / f"{name}.{ext}")
                                          for ext in ("aui", "aum")) for name in modules)
            command += [f"AUSTRAL_BIN={compiler}", f"STDLIB={standard}"]
        elif port == "microc":
            command.append("TARGET=bfetchmicroc")
    log = directory / "build.log"
    with log.open("wb") as output:
        status_code, metrics = timed(command, cwd=cwd, env=env, stdout=output,
                                     stderr=subprocess.STDOUT)
    binary = directory / target.name
    status = "failed" if status_code else "built" if binary.is_file() else "checked"
    return record | {
        "status": status, "exit_code": status_code,
        "time": metrics, "log": str(log.relative_to(ROOT)),
    }


def profile_build(port, profile, env, work):
    source_root = work / "sources"
    source_root.mkdir(exist_ok=True)
    shared = source_root / "blbs"
    shared.mkdir(exist_ok=True)
    for path in ("fetch.c", "Makefile", "blbs/artwork.py", "blbs/posix.c", "blbs/posix.h"):
        shutil.copy2(ROOT / path, source_root / path)
    folder = PORT_DIRECTORIES.get(port, f"bfetch{port}")
    if port not in ("c", "koi"):
        shutil.copytree(ROOT / folder, source_root / folder, dirs_exist_ok=True)
    directory = work / "build" / port
    sources = ROOT if port == "koi" else source_root
    stages = {
        "fresh_build_directory": build(port, profile, env, directory, sources),
        "unchanged_rebuild": build(port, profile, env, directory, sources),
    }
    if stages["fresh_build_directory"]["status"] != "built":
        return stages

    if port in VERSION_SOURCES:
        relative = Path(VERSION_SOURCES[port])
        edited = source_root / relative if port == "c" else source_root / folder / relative
        original = edited.read_text()
        modified = original.replace("2.4.0-fastasf", "2.4.1-fastasf", 1)
        if modified != original:
            edited.write_text(modified)
            rebuild = build(port, profile, env, directory, sources)
            if rebuild["status"] == "built":
                program = executable(port, profile).name
                version = run([directory / program, "--version"], env=env, capture_output=True)
                rebuild["edit_verified"] = version.returncode == 0 and b"2.4.1-fastasf" in version.stdout
            stages["single_function_edit"] = rebuild
            edited.write_text(original)
            build(port, profile, env, directory, sources)

    if port in PARITY:
        dependency, language = ("core.adb", "--") if port == "spark" else ("blbs/artwork.py", "#")
        path = (source_root / folder if port == "spark" else source_root) / dependency
        with path.open("a") as stream:
            stream.write(f"\n{language} Dependency rebuild probe.\n")
        stages["dependency_edit"] = build(port, profile, env, directory, sources)
    return stages


def populate(root, contents):
    for name, value in contents.items():
        path = root / name.lstrip("/")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(value.encode() if isinstance(value, str) else value)


def fixed_env(env):
    return env | {"HOME": "/home/test", "TERM_PROGRAM": "Fixture Terminal", "SHELL": "/bin/bash",
                  "XDG_CURRENT_DESKTOP": "Fixture WM", "TERM": "fallback-terminal"}


def fixture_output(mode, values):
    # The CLI shape and values are fixture data. The canonical C art is checked live.
    chunks = "".join(templates()[mode]).encode().split(b"\0")
    return b"".join(chunk + (values[i].encode() if i < len(values) else b"")
                    for i, chunk in enumerate(chunks))


def capture(binary, env, args=()):
    # Supply a stable argv[0] without modifying the actual executable or its path.
    return run(["./bfetch", *args], executable=binary, env=env, capture_output=True)


def normalize(output):
    return re.sub(FIELD_PATTERN, lambda match: match[1] + b": <live>", output)


def assert_output(actual, expected, label):
    if actual.returncode or actual.stderr or actual.stdout != expected:
        from difflib import unified_diff
        lines = unified_diff(
            expected.decode(errors="backslashreplace").splitlines(),
            actual.stdout.decode(errors="backslashreplace").splitlines(),
            fromfile="expected", tofile="actual", lineterm="",
        )
        raise AssertionError(f"{label} exited {actual.returncode}, stderr = {actual.stderr!r}\n"
                             + "\n".join(lines))


def fixtures(variants):
    base = CASES["base"]
    yield "base", base["files"], base["mode"], base["values"], ()
    missing = CASES["missing"]
    yield "missing", {}, missing["mode"], missing["values"], ()
    for mode in MODES:
        values = base["values"].copy()
        if mode == "gentoo":
            values[4] = "2 (emerge)"
        yield f"forced-{mode}", base["files"], mode, values, ("--gentoo", f"--{mode}")
    files = base["files"].copy()
    values = base["values"].copy()
    files["/proc/meminfo"] = "MemTotal: 1048576 kB\nMemAvailable: 2097152 kB\n"
    files["/proc/uptime"] = "not a number"
    files["/etc/os-release"] = 'PRETTY_NAME="truncated'
    files["/usr/share/hwdata/pci.ids"] = "# fixture\n10de  Driver\n\t0021  Wrong\n2222  Other\n\t0020  Foreign vendor"
    values[0], values[2], values[6], values[9] = "Linux", "0h 0m", "0.00 GiB / 1.00 GiB", "NVIDIA GPU"
    yield "malformed", files, "bedrock", values, ()
    files = base["files"].copy()
    values = base["values"].copy()
    files["/etc/os-release"] = 'PRETTY_NAME="' + "a" * 900 + '"\nID=cachyos'
    files["/home/test/.nix-profile/manifest.json"] = " " * 8189 + '{"active":true}'
    files["/proc/meminfo"] = ""
    files["/usr/share/hwdata/pci.ids"] = "X" * 9000 + "\n" + files["/usr/share/hwdata/pci.ids"]
    values[0], values[4], values[6] = "a" * 255, "2 (pacman), 1 (dpkg), 2 (flatpak), 1 (snap), 2 (nix)", "Unknown"
    yield "oversized", files, "cachyos", values, ()
    files = base["files"] | {
        "/sys/class/drm/card0/device/vendor": "junk",
        "/sys/class/drm/card1/device/uevent": "DRIVER=panfrost\n",
    }
    values = base["values"].copy()
    values[9] = "Panfrost"
    yield "drm-driver", files, base["mode"], values, ()
    files = base["files"] | {
        "/sys/class/drm/card0/device/vendor": "0x1002",
        "/sys/class/drm/card0/device/revision": "0xa0",
        "/usr/share/libdrm/amdgpu.ids": "0020,\tA0,\tAMD Fixture GPU\n",
    }
    values = base["values"].copy()
    values[9] = "AMD Fixture GPU"
    yield "amd-revision", files, base["mode"], values, ()
    files = base["files"].copy()
    files["/usr/share/misc/pci.ids"] = files.pop("/usr/share/hwdata/pci.ids")
    yield "secondary-pci-database", files, base["mode"], base["values"], ()
    files = base["files"].copy()
    del files["/usr/share/hwdata/pci.ids"]
    values = base["values"].copy()
    values[9] = "NVIDIA GPU 0x0020"
    yield "missing-pci-database", files, base["mode"], values, ()
    files = base["files"] | {
        "/home/test/.nix-profile/manifest.json": '{"active":true}',
        "/nix/var/nix/profiles/default/manifest.json": '{"active":true}',
        "/run/current-system/sw/manifest.json": '{"active":true}',
        "/var/lib/dpkg/info/.hidden.list": "",
        "/var/lib/snapd/snaps/.hidden": "",
    }
    values = base["values"].copy()
    values[4] = "2 (pacman), 1 (dpkg), 2 (flatpak), 1 (snap), 4 (nix)"
    yield "system-and-user-packages", files, base["mode"], values, ()
    rng = random.Random(4321)
    for i in range(variants):
        total = rng.randrange(1 << 42)
        available = rng.randrange(1 << 42)
        seconds = rng.randrange(100 * 24 * 60 * 60)
        values = base["values"].copy()
        minutes, hours, days = seconds // 60 % 60, seconds // 3600 % 24, seconds // 86400
        values[2] = (f"{days}d " if days else "") + f"{hours}h {minutes}m"
        values[6] = f"{max(total - available, 0) / 1048576:.2f} GiB / {total / 1048576:.2f} GiB"
        files = base["files"] | {
            "/proc/meminfo": f"MemTotal: {total} kB\nMemAvailable: {available} kB\n".encode() + bytes(rng.randrange(256) for _ in range(i * 7)),
            "/proc/uptime": f"{seconds}.47 junk",
        }
        yield f"seed-4321-{i}", files, base["mode"], values, ()


def fixture_reference(binary, root, env, args):
    # Linux x86-64 user namespace with the host ELF loader and libc. The
    # reference still obtains CPU identity and kernel release from the host.
    if platform.machine() != "x86_64" or not shutil.which("bwrap"):
        return None
    (root / "usr/lib").mkdir(parents=True, exist_ok=True)
    (root / "lib").symlink_to("usr/lib")
    (root / "lib64").symlink_to("usr/lib")
    (root / "bfetch").touch()
    return run(["bwrap", "--ro-bind", root, "/", "--ro-bind", "/usr/lib", "/usr/lib",
                "--ro-bind", binary, "/bfetch", "--chdir", "/", "--", "/bfetch", *args],
               env=env, capture_output=True)


def test(ports, profile, env, variants):
    fixed = fixed_env(env) | {"HOME": env.get("HOME", "/")}
    canonical = executable("c", profile)
    binaries = {port: executable(port, profile) for port in ports if port in PARITY}
    if not binaries:
        raise SystemExit("Select at least one port with differential coverage.")
    for args in ((), ("--invalid",), ("--bedrock",), ("--gentoo",), ("--cachyos",),
                 ("--endeavouros",), ("--gentoo", "--cachyos"), ("-v",), ("--version",),
                 ("-h",), ("--help",), ("--Help",), ("--version", "--help"),
                 ("--help", "--version"), ("--", "--version")):
        expected = capture(canonical, fixed, args)
        assert_output(expected, expected.stdout, f"C {args}")
        for port, binary in binaries.items():
            actual = capture(binary, fixed, args)
            actual.stdout = normalize(actual.stdout)
            assert_output(actual, normalize(expected.stdout), f"{port} live {args}")
    tested = dict.fromkeys(binaries, 0)
    c_fixtures = 0
    with tempfile.TemporaryDirectory(prefix="blbs-fixtures-") as work:
        for name, files, mode, values, args in fixtures(variants):
            root = Path(work) / name
            root.mkdir()
            populate(root, files)
            if name in C_FIXTURES or name.startswith("forced-"):
                c_args = args or ((f"--{mode}",) if mode != "bedrock" else ())
                reference = fixture_reference(canonical, root, fixed_env(env), c_args)
                if reference is not None:
                    if reference.returncode and reference.stderr.startswith(b"bwrap:"):
                        print("C namespace fixture unavailable:", reference.stderr.decode().strip())
                    else:
                        pattern = rb"(Kernel|CPU): [^\n]*"
                        reference.stdout = re.sub(pattern, rb"\1: <host>", reference.stdout)
                        expected = re.sub(pattern, rb"\1: <host>", fixture_output(mode, values))
                        assert_output(reference, expected, f"C/{name}")
                        c_fixtures += 1
            for port, binary in binaries.items():
                result = capture(binary, fixed_env(env) | {"BFETCH_ROOT": str(root)}, args)
                assert_output(result, fixture_output(mode, values), f"{port}/{name}")
                tested[port] += 1
        root = Path(work) / "terminal"
        populate(root, CASES["base"]["files"] | {
            "/proc/self/stat": "42 (bfetch (fixture)) S 99 0 0 0",
            "/proc/99/stat": "99 (bash) S 101 0 0 0",
            "/proc/99/comm": "different-name\n",
            "/proc/101/comm": "truncated\n",
        })
        (root / "proc/99/exe").symlink_to("/bin/bash")
        (root / "proc/101/exe").symlink_to("/usr/bin/fixture-terminal")
        terminal_env = fixed_env(env) | {"BFETCH_ROOT": str(root)}
        terminal_env.pop("TERM_PROGRAM")
        values = CASES["base"]["values"].copy()
        values[5] = "fixture-terminal"
        for port, binary in binaries.items():
            result = capture(binary, terminal_env)
            assert_output(result, fixture_output(CASES["base"]["mode"], values), f"{port}/terminal")
            tested[port] += 1
        if os.geteuid() != 0:
            root = Path(work) / "no-permission"
            populate(root, {"/proc/uptime": "120"})
            (root / "proc/uptime").chmod(0)
            for port, binary in binaries.items():
                result = capture(binary, fixed_env(env) | {"BFETCH_ROOT": str(root)})
                assert_output(result, fixture_output("bedrock", CASES["missing"]["values"]),
                              f"{port}/unreadable")
                tested[port] += 1
    for port, count in tested.items():
        print(f"{port} passed 15 live comparisons and {count} deterministic cases.")
    print(f"Canonical C matched {c_fixtures} deterministic cases in a mount namespace.")
    print("The C fixture comparison supplies a theme for fixture names without a distro identifier.")


def measure_run(helper, binary, env, args, trace=False):
    flags = ["--trace"] if trace else []
    result = run([helper, *flags, binary, *args], env=env, capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError(f"{binary.name} returned {result.returncode}: {result.stderr}")
    return {key: float(value) for key, value in
            (line.split("=", 1) for line in result.stdout.splitlines())}


def summarize(rows):
    result = {}
    for metric in rows[0]:
        values = [row[metric] for row in rows if metric in row]
        result[metric] = {"median": statistics.median(values), "minimum": min(values),
                          "maximum": max(values), "stdev": statistics.pstdev(values)}
    return result


def binary_stats(binary, work):
    stripped = work / (binary.name + ".stripped")
    shutil.copy2(binary, stripped)
    strip = run(["strip", "--strip-all", stripped], capture_output=True)
    deps = run(["readelf", "-d", binary], text=True, capture_output=True)
    stripped_size = stripped.stat().st_size if strip.returncode == 0 else None
    return {"bytes": binary.stat().st_size, "stripped_bytes": stripped_size,
            "needed": re.findall(r"NEEDED.*?\[(.*?)\]", deps.stdout)}


def bench(ports, profile, env, count, output, instrument, prototypes):
    rows = []
    report = {"platform": {"system": platform.system(), "kernel": platform.release(),
                          "machine": platform.machine()}, "profile": profile, "ports": {}}
    report["method"] = {"wall": "perf_counter_ns around direct process spawn with stdout to /dev/null",
                        "memory": "native wait4 helper in separate runs, with optional exec/exit smaps snapshots", "round_order_seed": 1944, "runs": count}
    rng = random.Random(1944)
    supported = ("c", *PARITY, *(HISTORICAL if prototypes else ()))
    candidates = [port for port in ports if port in supported and executable(port, profile).is_file()]
    report["excluded"] = {}
    for port in ports:
        if port not in candidates:
            reason = "missing executable" if port in supported else "historical workload excluded"
            report["excluded"][port] = "frontend check only" if port == "koi" else reason
    if not candidates:
        raise SystemExit("Select at least one completed port.")
    with tempfile.TemporaryDirectory(prefix="blbs-bench-") as tmp:
        work = Path(tmp)
        helper = work / "measure"
        run(["cc", "-O2", "-Wall", "-Wextra", "-Werror", ROOT / "blbs/measure.c", "-o", helper],
            env=env, timeout=60).check_returncode()
        fixture = work / "fixture"
        populate(fixture, CASES["base"]["files"])
        live = fixed_env(env) | {"HOME": env.get("HOME", "/")}
        prepared = fixed_env(env) | {"BFETCH_ROOT": str(fixture)}
        for scenario, scenario_env, args in (
            ("startup-version", live, ("--version",)), ("live", live, ()), ("fixture", prepared, ()),
        ):
            selected = [port for port in candidates if scenario != "fixture" or port in PARITY]
            for port in selected:
                run([executable(port, profile), *args], env=scenario_env, stdout=subprocess.DEVNULL).check_returncode()
            for trial in range(count):
                rng.shuffle(selected)
                for port in selected:
                    binary = executable(port, profile)
                    start = time.perf_counter_ns()
                    subprocess.run([binary, *args], env=scenario_env,
                                   stdout=subprocess.DEVNULL, check=True)
                    rows.append({"port": port, "scenario": scenario, "trial": trial,
                                 "wall_ns": time.perf_counter_ns() - start})
            for port in selected:
                binary = executable(port, profile)
                measurements = [measure_run(helper, binary, scenario_env, args) for _ in range(count)]
                data = report["ports"].get(port)
                if data is None:
                    data = {"compiler": load_version(port, env),
                            "workload": "parity-tested" if port in ("c", *PARITY) else "historical",
                            "binary": binary_stats(binary, work)}
                    report["ports"][port] = data
                data[scenario] = {"time_samples": measurements, "time_summary": summarize(measurements)}
                wall = [{"wall_ns": row["wall_ns"]} for row in rows
                        if row["port"] == port and row["scenario"] == scenario]
                data[scenario]["wall_summary"] = summarize(wall)
                if instrument and scenario == "live":
                    data["profiles"] = profile_run(binary, scenario_env, output.parent / "profiles")
                    try:
                        data["proc_snapshots"] = measure_run(helper, binary, scenario_env, args, trace=True)
                    except RuntimeError as error:
                        data["proc_snapshots"] = {"status": "unavailable", "detail": str(error)}
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, indent=2) + "\n")
    with output.with_suffix(".csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=["port", "scenario", "trial", "wall_ns"])
        writer.writeheader()
        writer.writerows(rows)


def profile_run(binary, env, folder):
    folder.mkdir(parents=True, exist_ok=True)
    commands = {
        "perf": ["perf", "stat", "-x", ",", "-e", EVENTS],
        "strace": ["strace", "-c"],
        "massif": ["valgrind", "--tool=massif", "--stacks=yes",
                   f"--massif-out-file={folder / (binary.name + '.massif')}"],
        "dhat": ["valgrind", "--num-callers=2", "--tool=dhat",
                 f"--dhat-out-file={folder / (binary.name + '.dhat.json')}"],
        "descriptors": ["valgrind", "--tool=none", "--num-callers=2", "--track-fds=yes"],
    }
    result = {}
    for name, command in commands.items():
        if not shutil.which(command[0], path=env["PATH"]):
            result[name] = {"status": "unavailable"}
            continue
        log = folder / f"{binary.name}.{name}.log"
        with log.open("wb") as stream:
            completed = run([*command, binary], env=env, stdout=subprocess.DEVNULL, stderr=stream)
        result[name] = {"status": "ok" if completed.returncode == 0 else "failed",
                        "exit_code": completed.returncode, "log": log.name}
        if completed.returncode == 0 and name == "dhat":
            result[name]["metrics"] = dhat_metrics(log)
        if completed.returncode == 0 and name == "descriptors":
            result[name].update(descriptor_metrics(log))
        if completed.returncode == 0 and name == "strace":
            calls = {}
            for row in log.read_text().splitlines():
                fields = row.split()
                if len(fields) in (5, 6) and fields[0].replace(".", "", 1).isdigit():
                    calls[fields[-1]] = {"seconds": float(fields[1]), "calls": int(fields[3]),
                                        "errors": int(fields[4]) if len(fields) == 6 else 0}
            result[name]["syscalls"] = calls
        if completed.returncode == 0 and name == "perf":
            counters = {fields[2]: int(fields[0]) for row in log.read_text().splitlines()
                        if len(fields := row.split(",")) > 2 and fields[0].isdigit()}
            cycles = counters.get("cycles:u", counters.get("cycles", 0))
            instructions = counters.get("instructions:u", counters.get("instructions", 0))
            result[name]["metrics"] = counters | {"ipc": instructions / cycles if cycles else None}
        if completed.returncode == 0 and name == "massif":
            raw = folder / f"{binary.name}.massif"
            peaks = {"mem_heap_B": 0, "mem_heap_extra_B": 0, "mem_stacks_B": 0}
            for key, value in re.findall(r"^(mem_\w+_B)=(\d+)$", raw.read_text(), re.M):
                peaks[key] = max(peaks.get(key, 0), int(value))
            result[name]["observed_maxima_bytes"] = peaks
    return result


def descriptor_metrics(log):
    inventory = re.search(
        r"FILE DESCRIPTORS: (\d+) open \((\d+) (inherited|std)\) at exit",
        log.read_text(),
    )
    if not inventory:
        return {}
    total, baseline, kind = inventory.groups()
    return {"open_at_exit": int(total), kind: int(baseline)}


def dhat_metrics(path):
    labels = {
        "Total": "allocated", "At t-gmax": "peak_live", "At t-end": "exit_live",
    }
    metrics = {}
    for label, key in labels.items():
        match = re.search(rf"{label}:\s+([0-9,]+) bytes in ([0-9,]+) blocks", path.read_text())
        if match:
            metrics[key] = dict(zip(("bytes", "blocks"),
                                    (int(value.replace(",", "")) for value in match.groups())))
    return metrics


def main():
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("build", "build-profile", "test", "bench", "safety"))
    parser.add_argument("--ports", nargs="+", choices=ALL)
    parser.add_argument("--profile", choices=("debug", "release"), default="release")
    parser.add_argument("--runs", type=int, default=20)
    parser.add_argument("--fuzz", type=int, default=16)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--instrument", action="store_true")
    parser.add_argument("--prototypes", action="store_true", help="Include the historical Austral, assembly, and micro C workloads.")
    args = parser.parse_args()
    if args.runs < 1 or args.fuzz < 0:
        parser.error("Runs must be positive and fuzz case count must be nonnegative.")
    env = environment()
    ports = args.ports or ("c", *PARITY)
    if args.action == "safety":
        return run_safety(ROOT, BUILD, env, args.ports, args.output)
    if args.action == "build-profile":
        BUILD.mkdir(exist_ok=True)
        diagnostics = {}
        with tempfile.TemporaryDirectory(prefix="build-profile-", dir=BUILD) as temp:
            for port in ports:
                work = Path(temp) / port
                work.mkdir()
                stages = profile_build(port, args.profile, env, work)
                for stage in stages.values():
                    stage.pop("log", None)
                diagnostics[port] = stages
        output = args.output or BUILD / "build-profile.json"
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(json.dumps(diagnostics, indent=2) + "\n")
        return int(any(stage["status"] == "failed" or stage.get("edit_verified") is False
                       for stages in diagnostics.values() for stage in stages.values()))
    if args.action in ("build", "test"):
        selected = dict.fromkeys(("c", *ports) if args.action == "test" else ports)
        records = [build(port, args.profile, env) for port in selected]
        for record in records:
            print(f"{record['port']:8} {record['status']}", flush=True)
        output = args.output or BUILD / args.profile / "build.json"
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(json.dumps(records, indent=2) + "\n")
        if any(row["status"] == "failed" for row in records):
            return 1
        if args.action == "test":
            test(ports, args.profile, env, args.fuzz)
    else:
        bench(ports, args.profile, env, args.runs, args.output or BUILD / "bench.json", args.instrument, args.prototypes)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
