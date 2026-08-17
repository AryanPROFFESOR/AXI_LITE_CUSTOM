#!/usr/bin/env python3
"""
run_regression.py - runs the AXI4-Lite regression suite and tells you
whether it's safe to go home.

What it does, concretely: runs each directed test once, then runs
random_test across however many seeds you ask for, and calls out to
`make <sim> TEST=... SEED=... NUM_TXNS=...` for every single one of those
runs. It doesn't try to parse simulator log output - VCS, Questa and
Xcelium all format their transcripts differently and chasing that across
three tools is a losing game - instead every run in tb_top.sv writes a
one-word PASS/FAIL to sim/result_<test>.txt, and this script just reads
that file back. Much less fragile.

Typical usage:
    python3 scripts/run_regression.py --sim vcs
    python3 scripts/run_regression.py --sim questa --num-random-seeds 25
    python3 scripts/run_regression.py --sim vcs --tests smoke_test random_test
    python3 scripts/run_regression.py --sim vcs --fail-fast

Exit code is 0 if everything passed, 1 otherwise, so this plugs straight
into CI without any extra wrapping.
"""
import argparse
import subprocess
import sys
import os
import time
import json

# Every directed test except random_test, which gets handled separately
# below since it's the one that runs multiple times with different seeds
# rather than once.
DIRECTED_TESTS = [
    "smoke_test",
    "directed_regs_test",
    "byte_strobe_test",
    "error_response_test",
    "back_to_back_test",
    "read_side_effect_test",
    "reset_recovery_test",
]

RANDOM_TEST = "random_test"


def run_one(sim, test, seed, num_txns, root, watchdog_cycles):
    """Kick off a single test via `make`, and read back its result file.

    Returns a dict rather than some fancier object - this whole script is
    small enough that a dict is easier to eyeball in a debugger than a
    dataclass would be, and it serializes straight to JSON for free if you
    want to pipe --json-report somewhere.
    """
    cmd = ["make", sim, f"TEST={test}", f"SEED={seed}", f"NUM_TXNS={num_txns}",
           f"WATCHDOG_CYCLES={watchdog_cycles}"]
    t0 = time.time()
    proc = subprocess.run(cmd, cwd=root,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    elapsed = time.time() - t0

    result_path = os.path.join(root, "sim", f"result_{test}.txt")
    if os.path.exists(result_path):
        with open(result_path) as f:
            status = f.read().strip()
    else:
        # `make` itself might have failed before the sim even got far
        # enough to write a result file - e.g. no license available, or a
        # compile error. Don't pretend that's a clean PASS/FAIL, call it
        # out separately so it doesn't get lost in the summary table.
        status = "NO_RESULT_FILE"

    return {
        "test": test,
        "seed": seed,
        "status": status,
        "elapsed_s": round(elapsed, 2),
        "make_rc": proc.returncode,
        "log_tail": "\n".join(proc.stdout.splitlines()[-30:]),
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                  formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sim", default="vcs", choices=["vcs", "questa", "xrun"],
                     help="which make target (i.e. which simulator) to run everything on")
    ap.add_argument("--num-random-seeds", type=int, default=10,
                     help="how many distinct seeds to run random_test with")
    ap.add_argument("--num-txns", type=int, default=200,
                     help="transactions per random_test seed")
    ap.add_argument("--watchdog-cycles", type=int, default=20000,
                     help="forwarded to tb_top's +WATCHDOG_CYCLES")
    ap.add_argument("--tests", nargs="*", default=None,
                     help="override the directed test list (random_test is still run separately)")
    ap.add_argument("--fail-fast", action="store_true",
                     help="stop at the first failing test instead of running the whole suite")
    ap.add_argument("--json-report", default=None,
                     help="also write the full result set as JSON to this path")
    ap.add_argument("--root", default=os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                     help="project root (defaults to the repo this script lives in)")
    args = ap.parse_args()

    directed = args.tests if args.tests else DIRECTED_TESTS
    results = []

    print(f"=== AXI4-Lite regression :: simulator={args.sim} ===\n")

    def record(r):
        results.append(r)
        tag = "PASS" if r["status"] == "PASS" else r["status"]
        print(f"  -> {tag}  ({r['elapsed_s']}s)")
        return r["status"] == "PASS"

    stopped_early = False

    for t in directed:
        print(f"[running] {t} ...", end=" ", flush=True)
        ok = record(run_one(args.sim, t, seed=1, num_txns=args.num_txns,
                             root=args.root, watchdog_cycles=args.watchdog_cycles))
        if not ok and args.fail_fast:
            stopped_early = True
            break

    if not stopped_early:
        for i in range(args.num_random_seeds):
            seed = 1000 + i
            print(f"[running] {RANDOM_TEST} seed={seed} ...", end=" ", flush=True)
            ok = record(run_one(args.sim, RANDOM_TEST, seed=seed, num_txns=args.num_txns,
                                 root=args.root, watchdog_cycles=args.watchdog_cycles))
            if not ok and args.fail_fast:
                stopped_early = True
                break

    print("\n===================== REGRESSION SUMMARY =====================")
    n_pass = sum(1 for r in results if r["status"] == "PASS")
    n_fail = sum(1 for r in results if r["status"] != "PASS")
    for r in results:
        tag = "PASS" if r["status"] == "PASS" else f"FAIL ({r['status']})"
        seed_str = f" seed={r['seed']}" if r["test"] == RANDOM_TEST else ""
        print(f"  [{tag}] {r['test']}{seed_str}  ({r['elapsed_s']}s)")
        if r["status"] != "PASS":
            print("    --- last few lines of the make/sim log ---")
            for line in r["log_tail"].splitlines():
                print(f"    {line}")
    if stopped_early:
        print(f"\n  (stopped early due to --fail-fast - not every test/seed was run)")
    print(f"\n  TOTAL: {len(results)}   PASS: {n_pass}   FAIL: {n_fail}")
    print("================================================================")

    if args.json_report:
        with open(args.json_report, "w") as f:
            json.dump(results, f, indent=2)
        print(f"\nfull results also written to {args.json_report}")

    sys.exit(0 if n_fail == 0 else 1)


if __name__ == "__main__":
    main()
