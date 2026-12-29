# Linux-to-Windows Dual Boot Guardian (experimental v0.1.0)

Ever had Windows move itself to the top of the UEFI boot order, leaving you without your usual GRUB menu?

I built a small watchdog for Linux/Windows dual-boot systems. It runs on both OSes and restores the configured boot order if it changes. It matches actual EFI partition GUIDs and loader paths, preserves other entries, and can optionally restart into the preferred Linux bootloader after an unexpected direct Windows boot and verified repair.

The initial version was tested end-to-end on my Manjaro/Windows 11 machine. I've turned it into a portable project with installers, dry runs, safety checks, logs and fixture tests. It doesn't replace or reinstall GRUB, and automatic restart is opt-in. The generalized version is experimental; I'm looking for volunteers to try the read-only checks and report compatibility across different UEFI setups.

Repository: [insert public GitHub URL after publishing]

Feedback and contributions are welcome, especially from people who have experienced Windows resetting their boot order.
