# RustDesk Low-Latency Enhanced Edition (Unofficial Community Fork)

> **开源声明 / License Notice**：本项目基于开源远程桌面软件 [RustDesk](https://github.com/rustdesk/rustdesk) 二次开发，严格遵循上游 **AGPL-3.0** 开源协议（详见仓库根目录 `LICENCE`）。本项目为**非官方社区增强分支**，不包含任何第三方商业软件二进制、反编译源码、私有素材或个人服务器密钥。

---

## 一、官方原版 RustDesk (`v1.5.5`) vs 本增强版 (`v1.5.16`) 各板块实拍对比

> 以下所有对比图均为**同一台 Windows 电脑与 Android 模拟器实机实拍**（设备 ID、验证码、主机名及桌面个人文件已做隐私脱敏）。

### 1. Windows 桌面端 — 主界面与电脑真实壁纸展示
- **官方原版**：传统三段布局，无电脑壁纸预览，未连接设备时仅显示空列表。
- **本增强版**：冰川白极简双栏布局，侧边栏自动去重本机条目，本机大卡零延迟直读 Windows 当前实际渲染桌面壁纸，顶部展示「低延迟加速已开」徽标，底部集成文件传输 / 观看模式 / 终端 / 端口映射快捷栏。

| 官方原版 RustDesk (`v1.5.5`) | 本增强版 (`v1.5.16`) |
| :---: | :---: |
| ![Windows 官方原版主界面](docs/screenshots/01-win-home-original.jpg) | ![Windows 增强版主界面与真实壁纸](docs/screenshots/01-win-home-enhanced.jpg) |

### 2. Windows 桌面端 — 独立「远程协助」板块
- 将原本挤在主页角落的本机 ID、一次性验证码与远程连接框拆分为独立的冰川白「远程协助」板块，支持一键开关被控权限、填写伙伴 ID / 可选验证码，并直达文件传输、终端与端口映射。

![Windows 增强版远程协助板块](docs/screenshots/02-win-assist-enhanced.jpg)

### 3. Android 移动端 — 主界面设备列表与电脑壁纸封面
- **官方原版**：四底部 Tab，连接过电脑后仅显示单调纯色方块 + Windows 图标。
- **本增强版**：精简为「我的设备 / 远程协助 / 我的」三栏，实时在线探测分组，双栏大白卡支持展示电脑真实桌面壁纸封面（部署自建中转壁纸微服务后自动 ETag 增量同步，离线自动灰阶）。

| 官方原版 RustDesk (`v1.5.5`) | 本增强版 (`v1.5.16`) |
| :---: | :---: |
| <img src="docs/screenshots/03-android-home-original.jpg" width="320" alt="Android 官方原版主界面" /> | <img src="docs/screenshots/03-android-home-enhanced.jpg" width="320" alt="Android 增强版主界面与壁纸封面" /> |

### 4. Android 移动端 — 共享屏幕 / 远程协助板块
- **官方原版**：连接与被控权限分散在不同旧式卡片页。
- **本增强版**：独立「远程协助」大卡片集中承载伙伴设备连接、最近连接 / 收藏设备快捷入口，底部常驻本机 ID 复制与本机被控入口。

| 官方原版 (`v1.5.5` 共享屏幕页) | 本增强版 (`v1.5.16` 远程协助页) |
| :---: | :---: |
| <img src="docs/screenshots/04-android-share-original.jpg" width="320" alt="Android 官方原版共享屏幕页" /> | <img src="docs/screenshots/04-android-assist-enhanced.jpg" width="320" alt="Android 增强版远程协助页" /> |

### 5. Android 移动端【横屏】— 远控操作主画面
- **官方原版**：底部常驻厚重纯蓝色工具栏遮挡任务栏与有效画面，缺少单手滚轮与快捷左右键。
- **本增强版**：全屏无遮挡沉浸视野，右侧新增可开关**悬浮模拟鼠标滚轮胶囊条**，底部配备半透明左右键悬浮按键，右上角保留磨砂贴边控制球，支持手机传感器自动横竖屏且退出远控立即锁回竖屏不卡横屏。

| 官方原版横屏远控主画面 (`v1.5.5`) | 本增强版横屏远控主画面 (`v1.5.16`) |
| :---: | :---: |
| ![Android 官方原版横屏远控](docs/screenshots/05-android-land-remote-original.jpg) | ![Android 增强版横屏远控](docs/screenshots/05-android-land-remote-enhanced.jpg) |

### 6. Android 移动端【横屏】— 操作手势与控制中心面板
- **官方原版**：占满大半屏幕的暗黑手势提示窗（单指长按 = 右键、双击拖动 = 左键拖拽、三指垂直滑动 = 滚轮），顶部叠放传统按键条。
- **本增强版**：右侧滑出**毛玻璃控制中心抽屉**，顶栏实时展示低延迟状态，四宫格一键切换「退出远控 / 旋转屏幕 / 声音 / 仅观看模式」，内置屏幕触控与鼠标指针双模式切换、悬浮按键与滚轮开关、`0.5x–2.0x` 指针灵敏度滑块，并重构为**单指 300ms 长按左键拖拽 + 双指轻点零延迟右键**及右侧快捷操作条。

| 官方原版横屏操作面板 (`v1.5.5`) | 本增强版横屏控制中心 (`v1.5.16`) |
| :---: | :---: |
| ![Android 官方原版横屏控制菜单](docs/screenshots/06-android-land-controls-original.jpg) | ![Android 增强版横屏控制中心抽屉](docs/screenshots/06-android-land-controls-enhanced.jpg) |

### 7. Android 移动端【横屏】— 悬浮连接延迟监测与同环境基准实拍
- **官方原版**：右上角大块半透明黑框展示 `Speed / FPS / Delay / Target Bitrate / Codec / Chroma`，遮挡远控区域较多。
- **本增强版**：左上角精简为不挡视野的紧凑绿色胶囊 `● 低延迟 · fps · ms`（可在控制中心「更多 → 网络状态（悬浮显示）」一键显隐）。

| 官方原版横屏质量监测 (`v1.5.5`) | 本增强版横屏低延迟悬浮胶囊 (`v1.5.16`) |
| :---: | :---: |
| ![Android 官方原版横屏延迟监测](docs/screenshots/07-android-land-latency-original.jpg) | ![Android 增强版横屏延迟胶囊](docs/screenshots/07-android-land-latency-enhanced.jpg) |

> **客观实测说明（v1.5.19 真机纯公网中转实测）**：
> 在**同一台 4K (`3840×2160@30Hz`) 混合双显卡 Windows 宿主机 + Android 骁龙真机（强制纯公网中转，不走局域网直连）** 运行同一份 60Hz 动态毫秒时钟基准页实拍对比：
>
> | 指标 | 官方原版 `v1.5.5` | 增强版 `v1.5.18`（修 DXGI/TUN） | **增强版 `v1.5.19`（5 项全落地）** |
> | --- | --- | --- | --- |
> | **纯公网中转实时帧率** | `3.3 fps` | `7.3 fps` | **`13–23 fps`**（4~7 倍提升，解码器上限解锁至 `60 fps`） |
> | **纯公网中转 RTT 延迟** | `95 ms` | `64.7 ms` | **`34–56 ms`**（逼近公网物理 ping 下限） |
> | **端到端视觉时钟滞后** | `558 ms` | `425 ms` | **`142–213 ms`（均值 `179 ms`，降幅 -68%）** |
> | **宿主机抓屏与编码** | 4K CPU GDI 软抓 | 4K VRAM `hevc_qsv` | **D3D11 GPU VPP 4K→1080p 显存零拷贝 + VRAM `hevc_qsv`** |
> | **Android 解码与渲染** | CPU 33MB RGBA 拷贝 | CPU 33MB RGBA 拷贝 | **`MediaCodec → SurfaceTexture` 真 GPU 零拷贝硬解直出** |

---

## 二、相比官方原版 RustDesk 的核心增强

### 1. 零积压与真 GPU 零拷贝低延迟管线（Rust + D3D11 VPP + Android MediaCodec）
- **画质优先原生 4K 与按需 D3D11 GPU VPP 下采样（`libs/scrap/src/dxgi/mod.rs`、`src/server/video_service.rs`、`src/server/video_qos.rs`）**：默认「高清」、以及「超清 (14M)」「原画 (30M)」均保持**原生 1:1 4K 分辨率**与高码率保底（原画 30M 实测原生 4K `~28.5 Mbps`，ABR 下限保底 ≥65% 绝不被砍糊）；仅当移动端主动切换至「自动流畅 (`Low`)」省流模式时，才通过 `ID3D11VideoProcessor` 显存零拷贝缩放至 `<=1920×1080` 再送 `VRamEncoder`（逻辑坐标始终 1:1 映射）。
- **Android `MediaCodec → SurfaceTexture` 真 GPU 零拷贝硬解直出与操控修复（`AndroidHardwareVideoDecoder.kt`、`libs/scrap/src/android/ffi.rs`、`src/client.rs`、`model.dart`、`remote_page.dart`）**：压缩 H.264/H.265 NAL 字节流经 JNI 直喂 Android `MediaCodec`（自动启用 API 30+ `KEY_LOW_LATENCY=1` 与厂商低延迟扩展，不支持时两阶段自动降级为标准零拷贝 `Surface` 模式），每帧排空输出缓冲只渲染最新帧并直出至 Flutter `Texture(textureId)`（同时支持 `hasVideoFrame` 缩放/回弹/鼠标移动零拦截）；彻底消除每帧 33MB 4K RGBA CPU 搬运与 `decodeImageFromPixels` 瓶颈，失败/录屏/VP9/AV1 自动无缝回退兼容路径。
- **公网 WebRTC/UDP + TURN 中转、150ms STUN 快速探测与并发竞速（`src/common.rs`、`src/client.rs`、`src/rendezvous_mediator.rs`、`server-setup/02-setup-coturn-udp.sh`）**：自建服务器基于用户填写的中继地址与 `Key` 自动以 RFC 2104 `HMAC-SHA256` 派生 `coturn` STUN/TURN 凭据，先经 150ms 缓存型 RFC 5389 UDP 探测确认 3478 可达再启用 WebRTC（实测放行 3478 后 45ms 完成分配；端口未放行时零等待直接走 TCP `hbbr`，不拖慢进入速度）。
- **键鼠控制通道隔离 & 零排队优先调度（`src/server/connection.rs`、`src/client/io_loop.rs`）**：服务端发视频帧前优先排空所有控制/光标/TestDelay 消息，拥塞时安全快进跳过积压旧帧到最新关键帧；客户端事件循环启用 `biased;` 优先发键鼠并自动合并连续纯鼠标移动事件。
- **双显卡 DXGI 自动恢复 & 虚拟 TUN 网卡规避（`src/platform/windows.rs`、`src/rendezvous_mediator.rs`）**：Windows 服务拉起桌面进程前自动识别 Intel 核显 + 独显混合架构并配置省电核显优先，避免 `DXGI DuplicateOutput` 返回 `0x887a0004` 退化为 CPU GDI 抓屏；局域网直连自动跳过 `198.18.0.0/15` 等虚拟 TUN 网卡改绑真实物理 LAN IPv4。
- **抗抖动快速恢复 QoS & 零积压呈现闸门（`src/server/video_qos.rs`、`src/client/presentation.rs`）**：起步即 `30 fps`、随机抖动容忍阈 `220 ms`、拥塞恢复首包半步回弹次包满血；客户端逐帧非对称 EWMA 统计与 `60 fps` 智能协商。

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

## 三、仓库目录结构

```text
.
├── src/                        # Rust 核心源码（低延迟呈现闸门、观看模式硬拦截、可选壁纸同步、可选自托管更新）
├── flutter/                    # Flutter 双端 UI、移动端手势/控制中心、单元测试
├── libs/                       # RustDesk 基础依赖子 crate
├── server-setup/               # ★ 自建低延迟中转服务器一键配置（Linux BBR + coturn UDP/TURN + hbbs/hbbr + Key 教程 + 可选壁纸服务）
│   ├── 01-low-latency-sysctl.sh
│   ├── 02-setup-coturn-udp.sh
│   ├── docker-compose.yml
│   ├── 03-relay-key-guide.sh
│   └── wallpaper-svc/          # 零依赖 Python 壁纸同步微服务端 + Nginx / systemd 示例
├── scripts/                    # Windows/Android 构建打包脚本与脱敏发版模板
├── website/                    # 响应式双端下载与技术文档单页模板（含脱敏 UI 对比图）
└── LICENCE                     # AGPL-3.0 开源许可证
```

---

## 四、自建低延迟中转服务器快速复现（5 分钟部署）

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
3. **（可选，强烈推荐）一键部署 `coturn` 公网 UDP/WebRTC TURN 中转**：
   ```bash
   sudo bash server-setup/02-setup-coturn-udp.sh
   ```
   并在云厂商安全组放行 **`UDP/TCP 3478`** 与 **`UDP 49152–65535`**。客户端（`>= v1.5.19`）会自动根据您填写的中继地址与 `Key` 派生同一份 `HMAC-SHA256` 凭据，无需手动配置 `ice-servers` 即可在公网中转时优先走抗丢包 UDP/WebRTC 链路（若未部署或端口未放行，350ms 内自动无缝回退 TCP `hbbr`）。
4. **客户端填写中转 Key**：
   复制脚本输出的 `id_ed25519.pub` 公钥整行内容（**切勿填写私钥 `id_ed25519`**），在 Windows / Android 客户端 **「设置 → 网络 → ID/中继服务器」** 中填入您的 `ID 服务器`、`中继服务器` 与 `Key` 即可。

---

## 五、从零完整复现构建指南（不依赖任何私有本地环境）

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
# 产物输出至：dist/rustdesk-1.5.20-x64-install.exe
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
  # 产物输出至：dist/rustdesk-1.5.20-arm64.apk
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
  3. 只需在您的自建中转服务器上部署 `server-setup/wallpaper-svc/server.py`（自动探测 `/opt/rustdesk-relay/data/id_ed25519.pub`、`/opt/rustdesk/data/id_ed25519.pub` 等常见路径，也可通过 `WALLPAPER_RELAY_KEY_FILE` 指定）并按 `nginx-wallpaper.conf.example` 配置 Nginx 路由即可开箱生效。
  4. **常见部署防踩坑提示**：
     - **已有 Nginx 站点防 `405`**：若中转服 80/443 端口已有其他网站，请将 `location = /rustdesk-wallpapers/upload` 与 `location ^~ /rustdesk-wallpapers/` 提取为独立 snippet 并 `include` 到匹配该 IP/域名的现有 `server {}` 块内（切勿对 `/upload` 做 301 跳转）；部署后运行 `curl -i -X POST http://<RELAY_IP>/rustdesk-wallpapers/upload` 应返回 `400 {"error":"invalid headers"}`（若返回 `405` 说明 Nginx 路由未命中）。
     - **公钥只读权限**：若 `rustdesk-wallpaper.service` 以 `www-data` 运行，请确认 `sudo -u www-data test -r <路径>/id_ed25519.pub` 返回成功（同时确保私钥 `id_ed25519` 始终保持 `chmod 600`）。
- **自托管 Ed25519 签名热更新（可选）**：
  1. 生成自己的 Ed25519 密钥对，将 32 字节公钥写入 `src/update_metadata.rs` 的 `TRUSTED_CUSTOM_UPDATE_KEYS`；
  2. 编译 Rust 核心时设置 `RUSTDESK_CUSTOM_UPDATE_BASE_URL=https://<YOUR_DOMAIN>/rustdesk-updates/`；
  3. 使用 `scripts/deploy-update-template.ps1` 签发 `latest.json` 与 `latest.json.sig`。

---

## 六、开源协议与致谢

- 感谢 [RustDesk](https://github.com/rustdesk/rustdesk) 团队及社区贡献者提供的优秀开源底座。
- 本仓库代码遵循 **AGPL-3.0** 协议发布；请勿在任何发行版本中嵌入未授权的第三方商业素材或他人私有服务器密钥。
