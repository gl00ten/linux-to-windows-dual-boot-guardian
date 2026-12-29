# Contributing

PRs and reproducible bug reports are welcome. This utility modifies a shared firmware setting, so prefer conservative behavior, exact device-path matches, read-back verification, dry runs, and failure without writes if identity or state is ambiguous. Do not create firmware entries, modify EFI files or make forced restarts the default without a separate, clearly reviewed design.

Run the fixture tests described in the README. New tests must not access the host's real UEFI variables. Hardware integration tests should be opt-in and performed only on a machine with a verified recovery route. Tell us which real configurations have been tested rather than inferring compatibility from a unit test.

Report potential security issues without publishing private machine identifiers or attack-enabling details; use GitHub's private vulnerability reporting if the repository owner enables it, or contact the maintainer through an appropriate private channel.
