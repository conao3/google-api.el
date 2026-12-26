# CI execution time

**0 verified wins. 0 seconds saved by this audit.** No workflow or action lock changes.

The sole workflow, `.github/workflows/test.yml`, runs one `make check` per Emacs version (27.1, 31.1, snapshot). The Makefile runs lint then test with one explicit build. Each version provides different coverage. No Nix, Cargo, single-job cap or explicit tool compilation appears. All three action tags match actions.lock.

Each job shallow-clones Keg without an explicit dependency cache. Clone, restore and package installation timings are unavailable. A cache needs measured net savings and invalidation for Emacs version, dependency declarations and Keg revision.

PR concurrency and an explicit job timeout are absent. PR-scoped cancellation could skip **1.423 seconds** of median local suite work per superseded job cancelled before testing (1.422709848 s x 3 = 4.268129544 runner-seconds for a full matrix at the same rate). This estimate excludes queueing, setup, lint and compilation. It does not measure hosted runner speed or improve an isolated run. A timeout bounds hangs with zero savings for successful jobs within the limit.
