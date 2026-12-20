# Security policy

Diszig 0.1.0 is the current stable release. Security fixes target the latest
stable version; there is no long-term support branch. Compiler versions are listed in
COMPATIBILITY.md and docs/compatibility.mdx.

Report suspected vulnerabilities privately through GitHub's private vulnerability
reporting, which is enabled for this repository. Include affected versions,
impact, minimal reproduction, environment, and any suggested fix. Redact bot
tokens, webhook and interaction tokens, OAuth secrets, user data and logs. Do not
test against other people's bots or guilds without permission. Coordinate
disclosure with maintainers. No response-time guarantee is made.

We treat TLS, credential handling, memory safety, untrusted inputs, Discord signatures/rate limits, sharding IPC and release integrity as security boundaries. Do not disable them for convenience. See [the security documentation](docs/security.mdx), CONTRIBUTING.md and AI_POLICY.md for review expectations.

A release is blocked while private reporting is unverified, a credential can reach an error/IPC argv/package/log, a dependency hash is unchecked, the package allowlist fails, or human review of the security-sensitive diff is missing.
