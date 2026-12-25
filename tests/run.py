# SPDX-License-Identifier: GPL-3.0-only
"""Run test suites side by side, each test in its own process.

    python3 tests/run.py [-j N] [--whole] [--log FILE] [suite ...]

Every line a suite prints goes to the log (build/test.log) as

    [Test-03][2026-12-19 14:55:02][INFO] test_tools: test_mem ... ok

where 03 is the suite's place in the list given, so it stays the same from run
to run. Each test (a method like Drives.test_subst) runs on its own, so a
suite with several long ones does not hold up the end; --whole runs each
suite in one process. ERROR: failures, errors and their tracebacks; WARN: skipped tests and
what goes wrong in a suite's process itself; INFO: the rest. The console
shows when suites start and end, and WARN and ERROR lines.

The longest tests start first, by their times from the last run (kept in
build/test-times.json, test-times-86box.json), so that the long ones do not end up running alone at
the end. Each suite makes its own disk images and VMs in its own temporary
directories, so they do not get in each other's way; only the screen
timings (a screen that is quiet for a while is done) need a machine that is
not overloaded: -j 1 runs them one after the other.

With PC=86box in the environment (make test's default) the PCs are 86Box's instead of QEMU's (see
tests/vm.py): slower hardware, but real BIOSes. Their clock is the emulated
one, so a busy machine does no harm.
"""
import argparse, datetime, importlib, json, os, pathlib, re, subprocess, sys, threading, \
    time, unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
PC = os.environ.get("PC") or "qemu"
BOX = PC == "86box"
TIMES = ROOT / "build" / ("test-times-86box.json" if BOX else "test-times.json")


class Log:
    def __init__(self, path):
        self.file = open(path, "w", encoding="utf-8", errors="replace")
        self.lock = threading.Lock()

    def line(self, number, level, text, console=False):
        stamp = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        entry = f"[Test-{number:02d}][{stamp}][{level}] {text}"
        with self.lock:
            self.file.write(entry + "\n")
            self.file.flush()
            if console or level != "INFO":
                print(entry, flush=True)


def level(line, state):
    """INFO, WARN or ERROR for a line of unittest's output; state["failing"]
    is set from the first "=====" of the failure reports to "Ran"."""
    if line.startswith("=" * 20):
        state["failing"] = True
    elif line.startswith("Ran "):
        state["failing"] = False
        return "INFO"
    if state["failing"]:
        return "ERROR"
    if re.search(r"\.\.\. (FAIL|ERROR)$", line) or re.match(r"(FAILED|Traceback)", line):
        return "ERROR"
    if re.search(r"\.\.\. skipped", line) or "OK (skipped" in line:
        return "WARN"
    return "INFO"


def tests(suite):
    """The ids of a suite's tests, like "Drives.test_subst"."""
    sys.path.insert(0, str(ROOT / "tests"))
    module = importlib.import_module(pathlib.Path(suite).stem)
    found = []
    def walk(s):
        for t in s:
            if isinstance(t, unittest.TestSuite):
                walk(t)
            else:
                found.append(t.id().split(".", 1)[1])
    walk(unittest.defaultTestLoader.loadTestsFromModule(module))
    return found


def run(number, job, log, results):
    suite, test = job
    name = pathlib.Path(suite).stem + (f" {test}" if test else "")
    log.line(number, "INFO", f"{name}: started", console=True)
    start = time.monotonic()
    proc = subprocess.Popen([sys.executable, "-u", suite, "-v"] + ([test] if test else []),
                            cwd=ROOT,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, errors="replace")
    state = {"failing": False}
    for line in proc.stdout:
        line = line.rstrip()
        if line:
            log.line(number, level(line, state), f"{name}: {line}")
    code = proc.wait()
    took = time.monotonic() - start
    results[job] = (code, took)
    log.line(number, "INFO" if code == 0 else "ERROR",
             f"{name}: {'passed' if code == 0 else f'FAILED (exit {code})'} in {took:.0f} s",
             console=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("-j", "--jobs", type=int,
                        default=max(1, min(8, (os.cpu_count() or 2) // 2)))
    parser.add_argument("--whole", action="store_true", help="a process per suite")
    parser.add_argument("--log", default=str(ROOT / "build" / "test.log"))
    parser.add_argument("suites", nargs="*")
    args = parser.parse_args()
    if PC not in ("86box", "qemu"):
        sys.exit(f"PC={PC}: 86box or qemu")
    if BOX and not (ROOT / ".emu/86box/build/src/86Box").exists():
        sys.exit("No 86Box: \"make 86box\" builds it, PC=qemu tests on QEMU (see README.md)")
    suites = args.suites or sorted(str(p.relative_to(ROOT))
                                   for p in (ROOT / "tests").glob("test_*.py"))
    numbers = {s: i + 1 for i, s in enumerate(suites)}
    try:
        times = json.loads(TIMES.read_text())
    except (OSError, ValueError):
        times = {}
    jobs = [(s, None) for s in suites] if args.whole else \
           [(s, t) for s in suites for t in tests(s)]
    key = lambda job: job[0] + (" " + job[1] if job[1] else "")
    queue = sorted(jobs, key=lambda j: -times.get(key(j), times.get(j[0], 0)))
    log = Log(args.log)
    log.line(0, "INFO", f"{len(jobs)} tests on {'86Box' if BOX else 'QEMU'}", console=True)
    results, running = {}, []
    start = time.monotonic()
    while queue or running:
        running = [t for t in running if t.is_alive()]
        while queue and len(running) < args.jobs:
            job = queue.pop(0)
            t = threading.Thread(target=run, args=(numbers[job[0]], job, log, results))
            t.start()
            running.append(t)
        time.sleep(0.2)
    times.update({key(j): took for j, (code, took) in results.items()})
    TIMES.write_text(json.dumps(times, indent=1, sort_keys=True))
    failed = [key(j) for j in jobs if results[j][0] != 0]
    log.line(0, "ERROR" if failed else "INFO",
             f"{len(jobs) - len(failed)} of {len(jobs)} passed in "
             f"{time.monotonic() - start:.0f} s"
             + (": failed " + ", ".join(f.removeprefix("tests/") for f in failed) if failed else ""),
             console=True)
    print(f"Log: {args.log}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
