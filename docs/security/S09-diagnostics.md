# S09 - Privacy-safe diagnostics

## Blueprint contract

S09 records technical metadata and stable error codes, including the app build
and database schema version. Logs must never contain names, CNR values, document
content, or plaintext keys.

## Implementation

- Diagnostic identifiers and component labels are enums; callers cannot pass
  arbitrary text as an error message or component.
- Each event includes a UTC timestamp, stable error code, fixed component,
  app version, build number, SQLCipher schema version, and Flutter target
  platform.
- Flutter framework and uncaught asynchronous errors are mapped to fixed codes.
  Raw exception objects and stack traces are not forwarded to the default
  Flutter error logger.
- Events are emitted only to the local Dart diagnostic log stream. There is no
  remote endpoint, crash-reporting service, analytics SDK, or case-database
  persistence.
- Events that occur before package metadata is ready are buffered in a bounded
  in-memory queue. If package metadata cannot be read, the event uses
  `unknown` rather than including the plugin exception.
- Package metadata values are restricted to a conservative token character
  allow-list before logging.

## Stable error codes

| Code | Meaning |
| --- | --- |
| S09-001 | Startup vault/database recovery failed |
| S09-002 | Startup recovery retry failed |
| S09-003 | Flutter framework error |
| S09-004 | Unhandled asynchronous runtime error |
| S09-005 | Health-check probe failed |

Component names are fixed enum labels such as `startupRecovery`,
`healthVault`, and `asyncRuntime`.

## Dependency and privacy notes

`package_info_plus 9.0.1` is used only to read app version and build number.
The repository CI currently uses Flutter 3.29.3; package_info_plus 10.x requires
Flutter 3.38.1 or newer, so the newer major line is intentionally not selected.
The plugin is BSD-3-Clause licensed. Its package metadata is read after the
first app frame; no install identifier or installer identity is collected.

No schema migration, permission, network request, analytics collection, or
server-side crash payload is introduced by S09.

## Verification

Flutter unit tests verify event shape, early-event buffering, bounded memory,
safe fallback when metadata retrieval fails, metadata token validation, and
that global error handlers never emit supplied exception or stack text.
A CI static contract check protects the allow-listed logging surface.
