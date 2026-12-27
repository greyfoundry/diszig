# Contributing to Diszig

Thanks for taking a look. We're building a native Zig SDK that people can depend on, and useful bug reports, tests, documentation and small improvements are as welcome as new features.

## Before starting

Check existing issues and the roadmap. For changes to public APIs, transports, sharding, ownership, dependencies or architecture, discuss the approach with maintainers before starting a substantial implementation. For small fixes, a focused PR is fine. Please don't open a large generated PR just to demonstrate activity.

Use the compiler listed in COMPATIBILITY.md. Run `zig fmt`, `zig build test`,
`zig build check` and `zig build examples` before opening a pull request. Check
the exact compiler version and installed stdlib rather than relying on a snippet
written for another version.

## Making a change

Keep the diff focused. Read the relevant code and tests. Prefer the existing implementation and native tooling before adding packages or dependencies. Public API naming should be idiomatic Zig; document allocator ownership, errors, lifetimes, cancellation and synchronization. For Discord protocol changes, link the applicable official docs, add fixtures and negative cases, update coverage and document permission/intents requirements. Handle unknown inbound fields and validate outbound requests. For bugs, add a regression test that would have failed before the fix.

Run the relevant tests and compiled examples; state exactly which commands ran and which did not. Don't disable assertions, skip security checks or widen CI exclusions to obtain a green result. Don't submit untested generated code as finished. Live tests need a dedicated test bot/guild and permission; do not put tokens in PRs or CI from forks. Native vs cross-compiled test results are separate.

## Pull requests and review

The default branch is `master`. Contributors use pull requests with at least one approving review; new commits dismiss stale approvals, and review conversations must be resolved. Repository administrators can bypass these requirements for urgent direct pushes, including security fixes. That exception does not replace responsibility for verification and follow-up human review. Required CI checks run in GitHub Actions; keep them required rather than bypassing a failing job.

Explain the problem, approach, compatibility, evidence and remaining risks in your own words. Keep unrelated refactors separate. Reviewers consider correctness, design, complexity, tests, names, docs, security, maintainability and code health. Address review comments directly; avoid unattended AI-generated discussions. A maintainer may request smaller scope or more evidence. Human approval is required before merge; high-risk changes (auth, crypto, ownership, concurrency, networking, sharding, release/security) need additional qualified review. If only one maintainer is available, record actual human review; do not fabricate an independent approval. Never bypass branch protections to ship.

## AI-assisted work

We welcome it. You remain responsible for the complete diff: read it, understand it, check provenance, and run tests yourself before opening a PR or clearly mark it as draft/unverified. Disclose material AI use in the PR template, including tool/model where known, scope and verification. AI review is supplementary, not human approval. See AI_POLICY.md and AI_DISCLOSURE.md. This applies to maintainers too.

## Documentation

Public documentation is written for developers using Diszig. Explain what a
feature does, how to use it and the constraints that matter. Update the affected
guide, reference page and example in the same change when behavior, defaults,
errors, ownership or compatibility change.

- Run `zig build docs` (or the snippet and repository checks directly).
- A changed Zig snippet must match its compiled `examples/docs_*.zig` file.
- Keep internal plans, work-package IDs, approval records, parity ledgers,
  fixture inventories and private local planning paths out of consumer-facing
  pages.
- Contributor and release pages may explain testing and verification; do not
  turn a user guide into a review report.
- Never publish a credential, private path or unreleased roadmap claim.

## Licensing

Contributions are under Apache-2.0 unless a separately identified compatible third-party licence applies. Only submit material you have rights to contribute; preserve copyright and licence notices. Check all generated and reused code. DCO sign-off is not currently enforced; do not claim it is. If it is adopted, contributors must sign their own work. Do not commit private research or reference clones.

## Security and conduct

Use SECURITY.md for vulnerabilities rather than a public issue. Follow CODE_OF_CONDUCT.md in project discussions. Don't post tokens, private Discord data or unredacted logs. Maintainers can close unreviewed, insecure, duplicated or unsupported submissions regardless of whether AI was used.

## Dependency maintenance

Renovate owns routine GitHub Actions version updates. Patch and minor releases
are grouped, aged for three days and eligible for automatic PR merging only
after required CI passes on an up-to-date branch. Release-age checks finish
before the PR is opened, and GitHub enforces native auto-merge gates. Two concurrent PRs and one
new PR per hour bound CI demand. Actions remain pinned by SHA. Major updates
require dashboard approval and manual review; digest-only updates are manual
because a moving major tag does not identify a semantic patch/minor release.

This maintainer-authorized policy is the limited review exception for the
Renovate GitHub App. Other contributions still need human review. The bot can
bypass required PR review, not required CI. There is no auto-approval bot and
no `pull_request_target` workflow executing dependency changes with secrets.
Compiler/toolchain archives, Zig package hashes, native voice dependencies and
protocol research pins remain deliberate maintainer updates. Dependabot keeps
security alerts and security PRs without duplicating Renovate's routine PRs.
