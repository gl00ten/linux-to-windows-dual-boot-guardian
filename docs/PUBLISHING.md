# Publishing the source repository

This is a repository-ready initial experimental release. No public repository is implied merely by receiving the archive.

1. Review the source, README, test limitations, and GNU GPL version 3 license; change the copyright-holder wording if you prefer. Do not copy your real `guardian.json`, EFI backups, private logs, or prototype machine IDs into the repository.
2. From the extracted repository root, initialize Git and run the local fixture tests:

```bash
python3 -m unittest discover -s tests -v
git init -b main
git add .
git status --short
git commit -m "Initial experimental Dual Boot Guardian release"
```

3. Install the GitHub CLI (`gh`) if needed and authenticate using your own account. The following creates a **public** repository in the authenticated account and pushes the reviewed source. Do not run it until you are ready to publish publicly:

```bash
gh auth login
gh repo create linux-to-windows-dual-boot-guardian --public --source=. --remote=origin --push --description "A Linux/Windows UEFI boot-order watchdog with opt-in automatic recovery reboot"
```

4. Open the repository on GitHub and check the Actions results. Treat the Windows fixture workflow or any real-hardware limitation as unverified until demonstrated. Fix failures before tagging a release. When ready, label the first release as a **pre-release** (e.g. `v0.1.0-alpha`).

5. Copy the announcement in [ANNOUNCEMENT.md](ANNOUNCEMENT.md), replace the repository placeholder with the actual public repository URL, and share it with a relevant community following that community's posting rules. Ask for feedback and cautious dry-run testing, not indiscriminate firmware modification.
