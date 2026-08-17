# Contributing

Thanks for taking a look at this. It started as a self-contained
verification exercise (an AXI4-Lite slave + a class-based testbench for
it) rather than a live project with a big roadmap, so "contributing"
here mostly means bug reports, small fixes, and extending the test/
coverage plan - not a request for sweeping architectural changes, though
I'm happy to talk about those too if you've got a good reason.

## Before you open a PR

- If you're changing DUT behaviour in `rtl/axi_lite_slave_dut.sv`, mirror
  the change in `rtl/axi_lite_slave_dut_flat.sv` too. They're supposed to
  be functionally identical - one just has flat ports so it'll run on
  Icarus Verilog, which can't parse SystemVerilog interface ports (see
  the README for the gory details). Keeping them in sync is on you as
  part of the change, not something a script checks for you yet.
- If you touch the scoreboard's golden model (`ref_mem`, `ref_read_count`
  in `axi_lite_scoreboard.sv`), double check it still matches the *spec*
  in `docs/verification_plan.md`, not just whatever the DUT currently
  does - the whole point of a golden model is that it's independent of
  the DUT's implementation, so don't "fix" a scoreboard mismatch by
  making the model agree with a DUT bug.
- Run `make iverilog_flat` before you push. It's free, it's fast, and CI
  runs it too - no reason to find out it's broken after opening a PR.
- If you've got access to a real simulator (VCS/Questa/Xcelium), please
  also run `make regress SIM=<yours>` against the full class-based
  testbench before submitting anything that touches `tb/*.sv` or
  `rtl/axi_lite_if.sv` - none of that gets exercised by CI right now
  (see the CI workflow's comments for why), so it's on human reviewers
  and contributors to actually run it.

## Adding a new test

Tests live in `tb/axi_lite_tests.sv` as small classes extending
`axi_lite_base_test`. To add one:

1. Write a new class following the pattern of the existing ones -
   `run_phase()` is where you call `do_write()`/`do_read()` (or build and
   `env.submit()` a raw `txn_t` if you need something the helpers don't
   cover).
2. Add one line to the `case` statement in `tb/tb_top.sv` so `+TESTNAME=`
   can find it.
3. Add it to `DIRECTED_TESTS` in `scripts/run_regression.py` if it should
   run as part of every regression (skip this for anything seed-driven
   like `random_test`, which is already handled separately).
4. Add a row to the test plan table in `docs/verification_plan.md`
   explaining what it's actually checking and why - "what does this test
   for and why does that matter" is the useful part of a test plan, not
   just a list of class names.

## Coding style

Nothing formal - just match what's already there. A few things that
matter more than they might seem:

- Comments should explain *why*, not restate *what* the line already
  says. If you're fixing a bug, a one-line note on why the old version
  was wrong is worth more than a longer comment on how the new version
  works.
- Keep the golden model in the scoreboard independent of the DUT's RTL -
  see the note at the top of `axi_lite_scoreboard.sv`.
- Don't add SVA checks to `axi_lite_if.sv` that are specific to one
  particular DUT's internal behaviour - that file is meant to be reusable
  against any AXI4-Lite slave, not just the one in this repo. DUT-specific
  checks belong in the scoreboard instead.

## Reporting a bug

If you hit something that looks like a real DUT or testbench bug (not a
tooling limitation - see the README's compatibility table first), please
include:

- which test/seed reproduces it, and on which simulator
- the assertion or scoreboard `$error` text, if any fired
- if you can, a waveform dump (`+DUMP` on any Makefile target) around the
  failing transaction

That's usually enough to go straight to root cause without a long
back-and-forth.
