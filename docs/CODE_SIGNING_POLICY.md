# Code Signing Policy

Free code signing provided by [SignPath.io](https://about.signpath.io/), certificate by [SignPath Foundation](https://signpath.org/).

This document describes the code signing practices, team governance, build provenance, and privacy guarantees for **RustDesk Low-Latency Enhanced Edition** (`xiaoge-256/rustdesk-enhanced`).

---

## 1. Team Roles & Responsibilities

| Role | GitHub Account(s) | Responsibilities |
| :--- | :--- | :--- |
| **Committers / Maintainers** | `@xiaoge-256` | Author and maintain source code in the public repository. |
| **Reviewers** | `@xiaoge-256` | Review all pull requests and external contributions before merging into `main`. |
| **Signing Approvers** | `@xiaoge-256` | Verify release tags, build provenance, and approve production signing requests in SignPath. |

- All Committers, Reviewers, and Approvers have **Multi-Factor Authentication (MFA)** enabled on both GitHub and SignPath accounts.
- Private code-signing keys are exclusively held in SignPath Hardware Security Modules (HSMs) and are never exported or stored on developer workstations or in GitHub Secrets.

---

## 2. Build Provenance & Signing Workflow

- All signed Windows release artifacts (`.exe` / `.msi`) are built exclusively on **GitHub-hosted runners** directly from the public GitHub repository (`xiaoge-256/rustdesk-enhanced`) via `.github/workflows/signpath-windows-release.yml` (reusing `.github/workflows/flutter-build.yml`).
- Local developer builds are **never** submitted for SignPath production signing.
- Production signing requests are bound to immutable Git release tags (`v*`) or manually approved maintainer runs on `main`, and artifacts are transferred directly via GitHub Actions artifact provenance (`signpath/github-action-submit-signing-request@v3`).
- Every signed binary is verified via `Get-AuthenticodeSignature` (`Status == Valid`) and published alongside its `SHA256SUMS.txt`.

---

## 3. Privacy & User Safety Policy

- **Open Source (AGPL-3.0):** The entire project is licensed under GNU AGPL-3.0 (see `LICENCE`) and contains no proprietary, closed-source, or obfuscated components, malware, or adware.
- **No Unsolicited Telemetry or Data Collection:** This program does **not** transmit user data, screen contents, credentials, or device metadata to any third-party or developer-owned server without explicit user configuration.
  - Remote desktop connections use either the user's self-hosted RustDesk relay server (`hbbs`/`hbbr`) or standard public RustDesk infrastructure configured by the user.
  - Optional desktop wallpaper sync is strictly disabled unless the user configures their own self-hosted relay server and relay key in **Settings → Network**, in which case traffic goes exclusively to that user-configured server.
- **Clean Uninstallation:** Windows installations provide standard Windows uninstall support via **Apps & Features** / `rustdesk.exe --uninstall`.
