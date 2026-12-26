# RustDesk Low-Latency Enhanced Edition (Unofficial Community Fork)

> **开源声明 / License Notice**：本项目基于开源远程桌面软件 [RustDesk](https://github.com/rustdesk/rustdesk) 二次开发，严格遵循上游 **AGPL-3.0** 开源协议（详见仓库根目录 `LICENCE`）。本项目为**非官方社区增强分支**，不包含任何第三方商业软件二进制、反编译源码、私有素材或个人服务器密钥。

---

## 一、相比官方原版 RustDesk 的核心增强

### 1. 零积压低延迟渲染管线（Rust 核心）
- **零积压呈现闸门（`src/client/presentation.rs`）**：解码线程始终解码全部参考帧以防止参考链断裂花屏；当解码队列中已有更新帧等待时自动跳过陈旧中间帧的 UI 纹理上传，并以 `16ms`（~60fps）作为保底间隔防止高负载饿死。
- **IDR 关键帧即时清队 & 低积压快刷（`src/client/io_loop.rs`）**：收到新关键帧立即清空历史积压旧帧；低延迟模式下队列容忍上限收紧至 `4` 帧、刷新冷却由 `10s` 缩短至 `3s`。
- **60fps 智能协商（`src/client.rs` & `src/common.rs`）**：默认开启低延迟渲染选项（`allow-low-latency-rendering`）；连入自建中转服务器或 P2P 直连时自动放开并协商 `60fps`。

### 2. 双端极简界面与电脑真实壁纸展示
- **Windows 桌面端（`flutter/lib/desktop/widgets/modern_desktop_shell.dart`）**：冰川白极简双栏布局、侧边栏自动去重本机条目、本机卡片零延迟直读 Windows 实际渲染桌面壁纸（`%APPDATA%\Microsoft\Windows\Themes\TranscodedWallpaper`，每 15 秒感知变更自动刷新），并支持可选的自托管远端壁纸同步。
- **Android 移动端（`flutter/lib/mobile/widgets/modern_mobile_shell.dart`）**：极简三栏（我的设备 / 远程协助 / 我的）、实时在线状态探测分组、双栏设备封面大白卡（支持离线灰阶显示）。

### 3. 移动端触控与指针操控重构
- **全新手势逻辑（`flutter/lib/common/widgets/remote_input.dart` & `gestures.dart`）**：移除长按触发右键，改为 **300ms 单指长按进入左键按住拖拽 + 双指轻点零延迟右键**（指针与触控双模式兼容）。
- **零死区防断触指针直通 & 灵敏度调节（`mobile_pointer_tracker.dart`、`remote_input.dart`、`gestures.dart`）**：移动端指针模式采用自愈式底层 `Listener` 4dp 防抖直通，自动回收丢失 `PointerUp/Cancel` 的残留幽灵指针、误触第二指/手掌抬起 90ms 无跳变自动续滑、漏 `PointerDown` 自动接管、全指抬起强制自愈拖拽锁、禁止 `HoldTapMoveGestureRecognizer` 劫持点击后滑动，并将光标边界移动改为直接坐标钳制（彻底消除角落/切分辨率鼠标卡死）；屏蔽 250ms 内服务端滞后旧坐标回弹，内置 `0.5x–2.0x` 灵敏度滑块。
- **放大不晃屏（8dp 边缘推屏）+ 缩小自动回弹（`flutter/lib/models/model.dart`）**：放大画面后鼠标在视口内自由移动画面静止，仅顶至 8dp 边缘且边缘外存在隐藏画面时平滑推屏；缩小低于适配比例松手后自动弹性恢复适配屏幕。
- **悬浮模拟滚轮 + 原生语音转文字输入（`RemoteImeEditText.kt`、`mobile_remote_controls.dart`、`remote_page.dart`）**：右侧新增可开关悬浮模拟鼠标滚轮胶囊条；Android 端新增原生 `RemoteImeEditText` 通道直接拦截 `commitText` / `setComposingText` / `finishComposingText` / `deleteSurroundingText` / `sendKeyEvent`，支持手机系统输入法「语音转文字」整句自动输入电脑输入框，消除横屏全屏白框遮挡，同时保障退格/回车键稳定可用；识别远程 I-Beam 文本光标自动唤起系统输入法，并内置跨平台系统快捷键面板（`remote_shortcuts.dart`）。
- **远控传感器自动横竖屏 & 非远控页强制锁竖屏（`MainActivity.kt`、`mobile_remote_bridge.dart`）**：进入远控自动启用 `SCREEN_ORIENTATION_SENSOR`（手机横拿自动切横屏，支持控制中心手动切换并一键恢复自动旋转）；退出远控及返回主页三层兜底同步强制锁定竖屏（平板保持自由旋转），彻底杜绝非远控界面卡在横屏。

### 4. 双端「观看模式」铁壁级禁控
- **配置落盘修复（`src/ui_interface.rs`）**：修复 `set_peer_option` 对 `view_only` / `view-only` 写入 `PeerConfig.view_only.v`，确保从「观看模式」入口连接时握手阶段即生效。
- **Rust + Flutter 双重硬拦截（`src/ui_session_interface.rs` & `input_model.dart` & `remote_input.dart`）**：观看模式下强制丢弃一切鼠标点击、移动、拖拽、滚轮及键盘输入，仅保留移动端本地双指缩放与单指拖动画布浏览，顶部常驻可点击切换的「仅观看模式（禁止控制）」胶囊。

---

## 二、仓库目录结构

```text
.
├── src/                        # Rust 核心源码（低延迟呈现闸门、观看模式硬拦截、可选壁纸同步、可选自托管更新）
├── flutter/                    # Flutter 双端 UI、移动端手势/控制中心、单元测试
├── libs/                       # RustDesk 基础依赖子 crate
├── server-setup/               # ★ 自建低延迟中转服务器一键配置（Linux BBR + hbbs/hbbr + Key 教程 + 可选壁纸服务）
│   ├── 01-low-latency-sysctl.sh
│   ├── docker-compose.yml
│   ├── 03-relay-key-guide.sh
│   └── wallpaper-svc/          # 零依赖 Python 壁纸同步微服务端 + Nginx / systemd 示例
├── scripts/                    # Windows/Android 构建打包脚本与脱敏发版模板
├── website/                    # 响应式双端下载与技术文档单页模板（含脱敏 UI 对比图）
└── LICENCE                     # AGPL-3.0 开源许可证
```

---

## 三、自建低延迟中转服务器快速复现（5 分钟部署）

客户端已内置全部低延迟渲染与操控能力；部署您自己的中转服务器并开启 BBR，可让客户端自动解锁 **60fps** 高帧率与低抖动中继：

1. **Linux 内核低延迟调优 & 放行端口**（需在云厂商安全组同步放行 `TCP 21115–21119` 与 **`UDP 21116`**）：
   ```bash
   sudo bash server-setup/01-low-latency-sysctl.sh
   ```
2. **启动自建 `hbbs` / `hbbr`（带 `-k _` 强制公钥鉴权）**：
   编辑 `server-setup/docker-compose.yml`，将 `<YOUR_SERVER_IP_OR_DOMAIN>` 替换为您的公网 IP 或域名后运行：
   ```bash
   cd server-setup
   docker compose up -d
   bash 03-relay-key-guide.sh
   ```
3. **客户端填写中转 Key**：
   复制脚本输出的 `id_ed25519.pub` 公钥整行内容（**切勿填写私钥 `id_ed25519`**），在 Windows / Android 客户端 **「设置 → 网络 → ID/中继服务器」** 中填入您的 `ID 服务器`、`中继服务器` 与 `Key` 即可。

---

## 四、从零完整复现构建指南（不依赖任何私有本地环境）

### 获取完整源码（必须含 submodule）
```bash
git clone --recursive https://github.com/xiaoge-256/rustdesk-enhanced.git
cd rustdesk-enhanced
# 若克隆时漏加 --recursive，请补拉官方 hbb_common 子模块：
git submodule update --init --recursive
```

### 方式一：GitHub Actions 零环境云端一键构建（最推荐）
Fork 本仓库后，直接进入 **Actions → `RustDesk Windows and Android test packages` → `Run workflow`**（无需配置任何私有 Secrets），云端会自动产出 **Windows x64 安装包** 与 **Android arm64-v8a APK**。

### 方式二：本地从源码编译 Windows EXE 与 Android APK

#### 前置依赖
- **Rust** `1.75+`（Android 需执行 `rustup target add aarch64-linux-android`）
- **LLVM / Clang** `15+`（设置 `LIBCLANG_PATH`）
- **Flutter SDK** `3.24.5`（加入 `PATH` 或设置 `FLUTTER_ROOT`）
- **vcpkg**：检出仓库 `vcpkg.json` 锁定的 baseline `9e593bb18ea69cc5095e012465dcd675a822ed0d` 并设置 `VCPKG_ROOT`
- **Windows 编译**：Visual Studio 2022/2026 Build Tools（C++ 桌面开发）+ Python 3
- **Android 编译**：Android SDK + NDK `r28c`（设置 `ANDROID_HOME`、`ANDROID_NDK_HOME`）+ JDK 17（Linux/macOS 另需 `cargo install cargo-ndk`）

> 提示：仓库已预生成 FFI 桥接文件（`src/bridge_generated.rs`、`flutter/lib/generated_bridge.dart`），**切勿**重复运行 `flutter_rust_bridge_codegen`。

#### 1. 编译 Windows x64 单文件安装包
```powershell
# 首次构建加 -InstallDependencies 自动按根目录 vcpkg.json 安装 x64-windows-static 依赖
powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1 -InstallDependencies
# 产物输出至：dist/rustdesk-1.5.16-x64-install.exe
```

#### 2. 编译 Android arm64-v8a APK
- **在 Windows 上编译**（脚本会自动应用 `scripts/hwcodec-android.patch` 并自动探测 `vcpkg` 中的 `arm64-android` 依赖）：
  ```powershell
  # 1) 首次先用 vcpkg 安装 arm64-android 依赖（含 ffmpeg/opus/libvpx/libyuv/aom/libsodium）
  & "$env:VCPKG_ROOT\vcpkg.exe" install "--x-manifest-root=." --triplet arm64-android "--x-install-root=$env:VCPKG_ROOT\installed"

  # 2) 编译 Rust 核心 (liblibrustdesk.so)
  powershell -ExecutionPolicy Bypass -File scripts/build-android-core.ps1

  # 3) 打包并校验 arm64-v8a APK（默认使用 debug 测试签名；加 -UseReleaseKeystore 使用正式 keystore）
  powershell -ExecutionPolicy Bypass -File scripts/package-android.ps1
  # 产物输出至：dist/rustdesk-1.5.16-arm64.apk
  ```
- **在 Linux / macOS 上编译 Rust 核心**（无需 `hwcodec` 补丁）：
  ```bash
  bash scripts/build-android-core.sh
  cd flutter && flutter pub get && flutter build apk --release --target-platform android-arm64 --split-per-abi
  ```

### 运行单元测试验证
```bash
# 1. Flutter 手势、边缘推屏、壁纸解析、快捷键与 I-Beam 光标单元测试（34/34）
cd flutter
flutter pub get
flutter test test/mobile_gestures_test.dart test/remote_shortcuts_test.dart test/cursor_ibeam_test.dart test/mobile_orientation_and_ime_test.dart test/mobile_pointer_resilience_test.dart test/wallpaper_url_resolver_test.dart

# 2. Rust 零积压呈现闸门与壁纸同步单元测试
cd ..
cargo test --lib --features flutter,hwcodec,vram client::presentation::tests
cargo test --lib --features flutter,hwcodec,vram wallpaper_sync
```

### 可选：启用自托管壁纸同步与 Ed25519 应用内热更新
本开源版本默认**不向任何第三方服务器发起壁纸同步或自定义更新请求**：

- **壁纸同步（跟随用户自建中转服，无需重新编译客户端）**：
  1. 客户端会严格按用户在「设置 → 网络」填写的 `中继服务器 (relay-server)`（留空时回退 `ID 服务器 (custom-rendezvous-server)`）动态推导壁纸上传与拉取地址（裸 IP 自动走 `http://<IP>/rustdesk-wallpapers/...`，域名优先 `https://` 并回退 `http://`；未配置自建中转服时不发出任何网络请求）；
  2. 上传鉴权 HMAC 密钥自动基于用户填写的中转 `Key`（`id_ed25519.pub`）确定性派生：`sha256("rustdesk-wp-hmac-v1:" + key.trim())`；
  3. 只需在您的自建中转服务器上部署 `server-setup/wallpaper-svc/server.py`（默认自动读取 `/opt/rustdesk-relay/data/id_ed25519.pub` 同一把公钥）并按 `nginx-wallpaper.conf.example` 配置 Nginx 路由即可开箱生效。
- **自托管 Ed25519 签名热更新（可选）**：
  1. 生成自己的 Ed25519 密钥对，将 32 字节公钥写入 `src/update_metadata.rs` 的 `TRUSTED_CUSTOM_UPDATE_KEYS`；
  2. 编译 Rust 核心时设置 `RUSTDESK_CUSTOM_UPDATE_BASE_URL=https://<YOUR_DOMAIN>/rustdesk-updates/`；
  3. 使用 `scripts/deploy-update-template.ps1` 签发 `latest.json` 与 `latest.json.sig`。

---

## 五、开源协议与致谢

- 感谢 [RustDesk](https://github.com/rustdesk/rustdesk) 团队及社区贡献者提供的优秀开源底座。
- 本仓库代码遵循 **AGPL-3.0** 协议发布；请勿在任何发行版本中嵌入未授权的第三方商业素材或他人私有服务器密钥。
