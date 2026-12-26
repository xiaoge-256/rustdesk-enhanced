# SignPath Foundation 免费正式 Windows 代码签名申请与接入指南

本仓库已预置完整的 SignPath 合规声明（`docs/CODE_SIGNING_POLICY.md`）与自动云签名工作流（`.github/workflows/signpath-windows-release.yml`）。按以下 5 步完成申请与绑定后，每次打 `v*` Tag 或手动触发 Actions 即可自动产出**微软受信任正式签名**的 Windows `.exe` 与 `.msi`。

---

## 第 1 步：满足 SignPath 审核前置条件（在 GitHub 完成）

1. **将 GitHub 仓库设为 Public（公开）**：
   - 打开 `https://github.com/xiaoge-256/rustdesk-enhanced/settings` → 页面最底部 **Danger Zone → Change repository visibility → Change to public**。
2. **确认 GitHub 账户已开启 2FA（双因素认证）**：
   - 打开 `https://github.com/settings/security` 确认 **Two-factor authentication** 为 Enabled（SignPath 审核强制要求）。
3. **先跑通一次公开 CI 构建并建一个初始 Release（可选但强烈建议）**：
   - 在仓库 **Actions → `Windows Release Build & SignPath Code Signing` → `Run workflow`**；
   - 未配密钥时它会自动跳过签名并验证完整公开构建链条，向 SignPath 审核员证明构建 100% 透明可复现。

---

## 第 2 步：向 SignPath Foundation 提交免费开源申请

1. 打开 SignPath 开源免费申请页面：**https://signpath.org/projects/**（点击 Apply / Sign up for Free Open Source Code Signing）。
2. 按下面内容填写申请表：
   - **Project Name**: `RustDesk Low-Latency Enhanced Edition`
   - **Repository URL**: `https://github.com/xiaoge-256/rustdesk-enhanced`
   - **License**: `AGPL-3.0`
   - **Code Signing Policy URL**: `https://github.com/xiaoge-256/rustdesk-enhanced/blob/main/docs/CODE_SIGNING_POLICY.md`
   - **Build System**: `GitHub Actions (GitHub-hosted windows-2022 runners)`
   - **Artifacts to sign**: Windows x64 `.exe` & `.msi` installers
3. 等待 SignPath Foundation 邮件审核通过（通常 3–10 个工作日）。

---

## 第 3 步：在 SignPath 控制台创建项目与 Artifact Configuration

审核通过并登录 SignPath（开启 SignPath 账户 2FA）后：

1. 安装 **SignPath GitHub App** 并授权访问 `xiaoge-256/rustdesk-enhanced`；
2. 新建 Project，Slug 填：`rustdesk-enhanced`；
3. 新建 Artifact Configuration，Slug 填：`windows-x64-installer`，配置签名规则为解包 ZIP 并对其中的 `*.exe` 与 `*.msi` 执行 Authenticode SHA-256 + RFC 3161 时间戳签名；
4. 新建 Signing Policy（例如 `release-signing`），关联你的 GitHub Actions 构建源与 Approver（`@xiaoge-256`）；
5. 创建一个 CI 专用 API Token（仅授予 `SubmitSigningRequest` 权限）。

---

## 第 4 步：在 GitHub 仓库配置 1 个 Secret 与 3 个 Variables

进入 `https://github.com/xiaoge-256/rustdesk-enhanced/settings/secrets/actions`：

- **Secrets → New repository secret**：
  - `SIGNPATH_API_TOKEN`：填入 SignPath 生成的 CI API Token
- **Variables → New repository variable**：
  - `SIGNPATH_ORGANIZATION_ID`：填入你的 SignPath Organization ID（GUID）
  - `SIGNPATH_PROJECT_SLUG`：`rustdesk-enhanced`
  - `SIGNPATH_ARTIFACT_CONFIGURATION_SLUG`：`windows-x64-installer`
  - `SIGNPATH_SIGNING_POLICY_SLUG`：`release-signing`

---

## 第 5 步：一键产出正式签名的 Windows 安装包

- **方式 A（推荐，发版自动出正式包）**：
  ```bash
  git tag v1.5.17
  git push origin v1.5.17
  ```
- **方式 B（手动触发）**：
  进入 GitHub **Actions → `Windows Release Build & SignPath Code Signing` → `Run workflow`**。
- 当工作流执行到 SignPath 步骤时，在 SignPath 控制台点击 **Approve** 批准本次签名请求；工作流会自动拉回签名后的 `.exe` / `.msi`，用 `Get-AuthenticodeSignature` 强制校验 `Status == Valid`，生成 `SHA256SUMS.txt` 并上传至 Artifacts / GitHub Release。
- 拿到已签名的 `rustdesk-<ver>-x64.exe` 后，即可直接替换部署到你的腾讯云更新源！
