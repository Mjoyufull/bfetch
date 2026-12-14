#!/usr/bin/env python3
"""Compare container growth, borrow traversal and strings with a checksum."""

import argparse
import json
import resource
import shutil
import subprocess
import time

from suite import BUILD, ROOT, dhat_metrics, environment, measure_run, run, summarize


def main():
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--iterations", type=int, default=100_000)
    parser.add_argument("--runs", type=int, default=7)
    parser.add_argument("--ports", nargs="+", choices=("rust", "inko", "milo"),
                        default=("rust", "inko", "milo"))
    args = parser.parse_args()
    if not 1 <= args.iterations <= 1_000_000 or args.runs < 1:
        parser.error("Provide 1 to 1,000,000 iterations and at least one run.")
    env = environment()
    work = BUILD / "micro"
    work.mkdir(parents=True, exist_ok=True)
    source = ROOT / "blbs/micro"
    helper = work / "measure"
    run(["cc", "-O2", ROOT / "blbs/measure.c", "-o", helper], env=env).check_returncode()
    results = {}
    for port in args.ports:
        directory = work / port
        directory.mkdir(parents=True, exist_ok=True)
        binary = directory / "ownership"
        if port == "rust":
            build = ["rustc", "--edition=2024", "-C", "opt-level=2", "-C", "overflow-checks=yes",
                     source / "ownership.rs", "-o", binary]
        elif port == "inko":
            shutil.copy2(source / "ownership.inko", directory / "ownership.inko")
            build = ["inko", "build", "--release", "ownership.inko"]
            binary = directory / "build/release/ownership"
        else:
            build = ["milo", "build", "--release", source / "ownership.milo", "-o", binary]
        run(build, cwd=directory, env=env, timeout=90).check_returncode()
        for mode in ("borrow", "owned", "bytes", "text"):
            given = [binary, mode, str(args.iterations)]
            expected = sum((i % 32 + 1) * 97 for i in range(args.iterations))
            if mode == "owned":
                expected += 120 * args.iterations
            result = run(given, env=env, capture_output=True)
            result.check_returncode()
            assert result.stdout == f"{expected}\n".encode(), (port, mode, result.stdout, expected)
            samples = []
            for _ in range(args.runs):
                start = time.perf_counter_ns()
                subprocess.run(given, env=env, stdout=subprocess.DEVNULL, check=True)
                samples.append({"wall_ns": time.perf_counter_ns() - start})
            report = {"checksum": expected, "wall_ns": summarize(samples)["wall_ns"],
                      "wait4_sample": measure_run(helper, binary, env, given[1:])}
            if shutil.which("valgrind", path=env["PATH"]):
                raw = directory / f"{mode}.dhat.json"
                log = directory / f"{mode}.dhat.log"
                with log.open("wb") as errors:
                    profile = run(["valgrind", "--tool=dhat", "--num-callers=2",
                                   f"--dhat-out-file={raw}", *given], env=env,
                                  stdout=subprocess.DEVNULL, stderr=errors, timeout=120)
                report["dhat"] = {"exit_code": profile.returncode, "metrics": dhat_metrics(log)}
            results.setdefault(port, {})[mode] = report
    (work / "results.json").write_text(json.dumps({
        "iterations": args.iterations, "runs": args.runs, "ports": results,
    }, indent=2) + "\n")


if __name__ == "__main__":
    main()
