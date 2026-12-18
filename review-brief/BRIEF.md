# Brief for independent reviewers of Cuckoo 3 (master 8b8c902)

Repo: nmcc24/Cuckoo, a fork of Brightify/Cuckoo being modernized into Cuckoo 3 for Swift 6
(Swift 6.3 minimum, Xcode 27 minimum, iOS 17 / macOS 14 / tvOS 17 / watchOS 10).
Pristine checkout: a git worktree of origin/master at 8b8c902 (the coordinating session gives its path).
Read CLAUDE.md and docs/SWIFT6_ROADMAP.md there first for context and decisions.

## Rules
- DO NOT modify the pristine worktree. To experiment, copy it into your own scratch dir (cp -c on APFS is cheap).
- Toolchains: Xcode 27 / Swift 6.4 natively (swift test, xcodebuild, iOS simulators incl. iOS 17.5);
  Linux via Docker swift:6.3 / swift:6.4 (see CLAUDE.md's notes on arm64 Docker hangs: build all cores, test with taskset -c 0 under timeout).
  Fixture matrix: `scripts/swift6-matrix.sh` (see CLAUDE.md). Keep each command under ~10 minutes with `timeout`.
- Never push, never open PRs, never post on GitHub.
- Reproduce every finding you can (a minimal fixture/test + the exact error). Say "verified" or "unverified" for each.
- Prior reviews (already handled; don't re-report unless you can show it regressed or was never fixed):
  prior-fable-review.md next to this brief (50 findings, fixed or decided in PRs #107-#117).
- Settled decisions — do NOT propose reversing them: keep the name Cuckoo; Swift 6.3 minimum (revisit after 6.5);
  no CocoaPods; no OCMock; rebase merging; keep tvOS/watchOS CI builds; Intel macOS unsupported;
  typed-throws mocks need macOS 15/iOS 18 runtime; keep generated struct/enum default values; keep static mocking,
  `.cuckoo()` trait, `inOrder`, spy; `eventually` removed; `createMock` is class-only; Cuckoo 3 is exception-free;
  keep `filenameFormat`; keep the "branch up to date" ruleset rule; no image digest pinning; the generator can still be run by hand in 3.x;
  `sending`-result iOS 17 crash is a known compiler bug with a planned follow-up; NSObject/out-of-source superclass
  requirement clash is documented; method generic named like an associated type is documented.
- The maintainer prefers REMOVING things and is wary of added complexity. For every finding, propose the
  simplest change, and when removing/narrowing a feature or documenting the limitation is a viable alternative, say so.
- Zero-warning policy and "use modern Swift APIs, not NS*/ObjC-era" are project rules: violations count as findings.

## Output (your final message, nothing else needed)
A list of findings, most severe first. Each finding:
- **Title** — Severity (High / Medium / Low)
- Where: file:line (on master 8b8c902)
- What's wrong + evidence (repro snippet and the exact error/output; verified/unverified)
- Proposed change (simplest) and alternatives (remove / document), each with complexity S / M / L
Also a one-paragraph "what I checked" so coverage gaps are visible. Be rigorous: no speculative findings without evidence; report fewer, solid findings over many weak ones.
