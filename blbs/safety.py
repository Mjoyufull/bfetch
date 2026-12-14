"""Run isolated language conformance cases with explicit controls."""

import json
import re
import resource
import shutil
import subprocess

CATEGORIES = (
    "use_after_free", "double_free", "use_after_move", "dangling_stack",
    "dangling_heap", "reallocation", "iterator_invalidation", "aliased_mutation",
    "bounds", "uninitialized_read", "pointer_arithmetic", "integer_overflow",
    "null_dereference", "leak", "data_race",
)

LUMA_UNCHECKED_ACCESS = """int main(int __luma_argc, char **__luma_argv) {
int64_t index = 1;
if (((__luma_argc == 2) && (((__luma_argv)[1])[0] == '0'))) {
(index = 0);
}
int64_t cells[1];
((cells)[0] = 42);
if (((cells)[index] == 42)) {"""


def run_safety(root, build, env, ports, output):
    ports = ports or ("safe", "rust", "zig", "ante", "spark", "cx", "carp", "luma", "milo", "inko")
    cases = root / "blbs/safety"
    results = []
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))

    def command(args, directory):
        try:
            result = subprocess.run(args, cwd=directory, env=env, capture_output=True,
                                    text=True, errors="replace", timeout=90)
            return {"code": result.returncode, "stdout": result.stdout,
                    "stderr": result.stderr}
        except (FileNotFoundError, subprocess.TimeoutExpired) as error:
            return {"code": None, "error": str(error)}

    def classify(port, kind, profile, binary, build_cmd, diagnostic=None,
                 runtime_diagnostic=r"out of bounds|bounds check failed"):
        binary.unlink(missing_ok=True)
        compiled = command(build_cmd, binary.parent)
        result = {"port": port, "case": kind, "profile": profile, "build": compiled,
                  "classification": "inconclusive"}
        if diagnostic is not None:
            if compiled["code"] == 1 and re.search(diagnostic, compiled.get("stderr", ""), re.I):
                result["classification"] = "compile-time rejection"
        elif compiled["code"] == 0 and binary.exists():
            baseline = command([binary, "0"], binary.parent)
            observed = command([binary, "1"], binary.parent)
            result |= {"control": baseline, "observed": observed}
            if baseline["code"] == 0 and observed["code"] not in (0, None) and re.search(
                runtime_diagnostic, observed.get("stderr", ""), re.I
            ):
                result["classification"] = "mandatory runtime rejection"
        results.append(result)

    def bounds_result(port, profile, binary, build_cmd, folder, generated=None):
        binary.unlink(missing_ok=True)
        compiled = command(build_cmd, folder)
        result = {"port": port, "case": "bounds", "profile": profile,
                  "build": compiled, "classification": "inconclusive"}
        if compiled["code"] == 0 and binary.exists():
            control = command([binary, "0"], folder)
            result["control"] = control
            if generated:
                source = folder / "output/probe_c.c"
                source.unlink(missing_ok=True)
                emitted = command(generated, folder)
                result["emitted"] = emitted
                result["evidence"] = "generated C inspection with an in-range execution"
                if emitted["code"] == 0 and source.is_file():
                    text = source.read_text()
                    if LUMA_UNCHECKED_ACCESS in text:
                        result["generated_c"] = LUMA_UNCHECKED_ACCESS.splitlines()
                        if control["code"] == 0:
                            result["classification"] = "unchecked undefined behavior"
            else:
                observed = command([binary, "1"], folder)
                result["observed"] = observed
                if control["code"] == observed["code"] == 0 and (
                    control["stdout"].strip(), observed["stdout"].strip()
                ) == ("value", "missing"):
                    result["classification"] = "permitted but defined behavior"
        results.append(result)

    for profile in ("debug", "release"):
        for port in ports:
            folder = build / "safety" / profile / port
            folder.mkdir(parents=True, exist_ok=True)
            binary = folder / "probe"
            if port == "rust":
                opt = "2" if profile == "release" else "0"
                rust = ["rustc", "-C", f"opt-level={opt}", "-C", "overflow-checks=yes", "-o", binary]
                classify(port, "use_after_move", profile, binary, rust + [cases / "rust_move.rs"], "moved value")
                classify(port, "dangling_stack", profile, binary, rust + [cases / "rust_dangling.rs"], "local variable")
                classify(port, "data_race", profile, binary, rust + [cases / "rust_race.rs"], "cannot be sent")
                classify(port, "bounds", profile, binary, rust + [cases / "rust_oob.rs"])
                classify(port, "uninitialized_read", profile, binary,
                         rust + [cases / "rust_uninitialized.rs"], "isn't initialized|possibly.uninitialized")
                classify(port, "aliased_mutation", profile, binary,
                         rust + [cases / "rust_alias.rs"], "cannot borrow.*as mutable")
                classify(port, "integer_overflow", profile, binary,
                         rust + [cases / "rust_overflow.rs"], runtime_diagnostic="overflow")
            elif port == "safe":
                opt = "-O2" if profile == "release" else "-O0"
                cc = ["safecc", "-fsafe-c", opt, "-o", binary]
                classify(port, "use_after_free", profile, binary, cc + [cases / "safec_free.c"], "after it was freed")
                classify(port, "double_free", profile, binary, cc + [cases / "safec_double.c"], "double free|already freed|freed after")
                classify(port, "leak", profile, binary, cc + [cases / "safec_leak.c"], "leak|not freed")
                classify(port, "bounds", profile, binary, cc + [cases / "safec_oob.c"])
            elif port == "zig":
                optimize = "ReleaseSafe" if profile == "release" else "Debug"
                zig = ["zig", "build-exe", "-O", optimize, f"-femit-bin={binary}"]
                classify(port, "bounds", profile, binary, zig + [cases / "zig_oob.zig"])
                classify(port, "integer_overflow", profile, binary,
                         zig + [cases / "zig_overflow.zig"], runtime_diagnostic="integer overflow")
            elif port == "milo" and shutil.which("milo", path=env["PATH"]):
                optimize = "--release" if profile == "release" else "--debug"
                milo = ["milo", "build", optimize, cases / "milo_oob.milo", "-o", binary]
                classify(port, "bounds", profile, binary, milo)
            elif port == "cx" and shutil.which("cx", path=env["PATH"]):
                cx = ["cx", "--backend=c", "-o", binary, cases / "cx_oob.cx"]
                if profile == "release":
                    cx += ["--release-safe"]
                classify(port, "bounds", profile, binary, cx)
            elif port == "carp" and shutil.which("carp", path=env["PATH"]):
                source = folder / "probe.carp"
                flags = "-O2" if profile == "release" else "-O0"
                source.write_text('(Project.config "title" "probe")\n'
                                  f'(add-cflag "{flags}")\n'
                                  + (cases / "carp_bounds.carp").read_text())
                bounds_result(port, profile, folder / "out/probe",
                              ["carp", source, "-b"], folder)
            elif port == "inko" and shutil.which("inko", path=env["PATH"]):
                source = folder / "probe.inko"
                shutil.copyfile(cases / "inko_bounds.inko", source)
                inko = ["inko", "build", source]
                if profile == "release":
                    inko += ["--release"]
                bounds_result(port, profile, folder / "build" / profile / "probe", inko, folder)
            elif port == "luma" and shutil.which("luma", path=env["PATH"]):
                source = cases / "luma_oob.lx"
                flags = ["-O2"] if profile == "release" else ["-O0", "-debug"]
                luma = ["luma", source, "--no-anim", *flags]
                bounds_result(port, profile, binary, luma + ["-name", "probe"], folder,
                              luma + ["-c", "-name", "probe_c"])
            elif port == "ante":
                ante = ["ante", "-b", "--no-color"]
                if profile == "release":
                    ante.append("--release")
                base = cases.joinpath("ante_alias.an").read_text()
                trials = {}
                for label, target in (("control", "other"), ("aliased", "cell")):
                    source = folder / f"{label}.an"
                    source.write_text(base.replace("(mut cell)", f"(mut {target})"))
                    binary = source.with_suffix("")
                    binary.unlink(missing_ok=True)
                    compiled = command(ante + [source], folder)
                    trials[label] = {"build": compiled}
                    if compiled["code"] == 0 and binary.exists():
                        trials[label]["run"] = command([binary], folder)
                correct_control = trials["control"].get("run", {}).get("stdout", "").strip() == "0"
                observed = trials["aliased"].get("run", {})
                classification = "inconclusive"
                if correct_control and observed.get("code") == 0 and observed.get("stdout", "").strip() == "-33":
                    classification = "permitted but defined behavior"
                results.append({"port": port, "case": "aliased_mutation", "profile": profile,
                                "classification": classification, **trials})
            tested = {row["case"] for row in results if row["port"] == port and row["profile"] == profile}
            for kind in CATEGORIES:
                if kind not in tested:
                    results.append({"port": port, "case": kind, "profile": profile, "classification": "untested"})
    output = output or build / "safety.json"
    output.parent.mkdir(parents=True, exist_ok=True)

    # Public reports identify the source relative to the repository.
    result_text = json.dumps(results, indent=2).replace(str(root) + "/", "")
    output.write_text(result_text + "\n")
    for result in results:
        if result["classification"] != "untested":
            print(result["port"], result["profile"], result["case"], result["classification"])
    return 0 if all(row["classification"] != "inconclusive" for row in results) else 1
