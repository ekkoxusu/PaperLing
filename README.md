# 纸译 PaperLing

[官网](https://www.46666666.xyz/zhiyi/) · [下载 macOS 版](https://github.com/ekkoxusu/PaperLing/releases/latest/download/PaperLing-macOS-arm64.dmg) · [反馈](https://github.com/ekkoxusu/PaperLing/issues)

Rust 桌面预览版，支持 macOS 和 Windows。官网提供的是旧版 Mac 稳定包。

## 两端共用的逻辑

Rust 核心负责语言与引擎目录、五个云引擎请求签名和解析、默认翻译方向、失败切换顺序和最近 20 条去重。密钥由系统保管。切换云服务默认关闭。启用后原文可能发送给多个服务。安装 Rust stable 后运行 `cargo test --locked -p paperling-core`。

## Windows 预览版

目标为 Windows 10/11 x64，需 DirectX 12 支持。用 Rust stable MSVC 和 Visual Studio C++ 构建工具（含 Windows SDK），在仓库根目录执行 `cargo build --locked --release -p paperling`。程序在 `target/release/paperling.exe`。用户可直接运行 EXE，无需 Rust 环境。预览版未签名。

- 首次启动进入设置，选择百度、火山、有道、腾讯或 DeepL，点官方链接或复制 AI 提示词，填写密钥，测试、保存并设为默认。没有 Apple 引擎。
- Ctrl+Alt+Space 打开或隐藏，Ctrl+Alt+D 读取选中文字，Ctrl+Alt+S 进入截图翻译。也可用 Win+Shift+S 截图后点「识别剪贴板图片」，需本机安装 OCR 语言包。应用不持续监控剪贴板。
- Enter 翻译，Shift+Enter 换行，Ctrl+Enter 复制并隐藏，Ctrl+R 交换语言，空白时按 ↑ 恢复最近原文。托盘菜单可打开历史、设置和退出。
- 密钥保存在 Windows 凭据管理器，设置和历史在当前用户的 Software\PaperLing 注册表项。登录启动仅在用户打开开关后设置。更换 EXE 位置后需重新设置。Windows 与 Mac 数据互相独立。

## macOS 预览版

保留 SwiftUI、AppKit、Vision、Translation 和原有钥匙串标识。构建需要 Swift、macOS SDK 和 Rust stable。若签名变化，系统可能要求重新授权。

![纸译翻译窗口示例](site/window.png)

## 安装

macOS 15 或更高版本。当前二进制为 Apple Silicon 本机临时签名版本，未公证。双击 DMG，将左侧纸译拖到右侧的「应用程序」文件夹。复制完成后推出磁盘映像，从「应用程序」打开纸译。首次启动显示输入框。之后可用菜单栏折纸鸟图标或快捷键。移动应用后可能需要重新授权。

## macOS 操作

- ⌥ Space 打开或隐藏。优先尝试读取选区。若应用未通过辅助功能公开选中文字，可直接粘贴。
- ⌥ D 划词翻译。需要在系统设置的隐私与安全中允许辅助功能。浮窗靠近鼠标。
- ⌥ S 框选截图。需要允许屏幕录制。图片临时写入系统临时目录，Vision 本地识别完即删除。文字交给当前引擎。
- 回车翻译，⇧ 回车换行。⌘ R 交换语言，⌘ 回车复制译文并关闭，Esc 隐藏。空白时按 ↑ 重新翻译最近一条。
- 默认自动检测到简体中文，检测为中文时改译英语。手动选择目标语言后在本次窗口中优先使用该选择。
- 菜单栏设置中可重新组合快捷键。冲突会在菜单显示。图钉可防止点击窗口外时隐藏。

## 数据与引擎

Apple 翻译首次使用可能要求下载语言包。请按系统提示下载，或从系统设置的语言与地区中管理翻译语言。引擎可用语向取决于服务商。
第三方引擎请在设置中填入自己的官方 API 凭据，点测试连接后保存并设为默认。测试使用 Hello。密钥保存在本机钥匙串。选中云引擎后，停输约 300ms 即发送原文，包括选区和识别到的文字。自动切换默认关闭，开启后请求失败时会依次发给其他已配置的云引擎。Apple 不自动转发。
历史仅在本机偏好设置保存最近 20 个不同原文的成功结果，未另行加密。关闭保存不会清除既有历史，可从历史记录中清空。

## 本地构建与测试

在源文件目录执行 ./build.sh，使用本机 Swift 编译器、macOS SDK 和 codesign，产物在上一级。请先退出正在运行的旧版。构建会替换同名应用。无需安装第三方库。

运行 ./test-mac.sh 可测试 Swift 与 Rust 之间的调用。在独立副本中执行 ./build.sh -D PAPERLING_TEST 可启用 --verify 窗口自测。语言包缺失时自测使用示例译文，发布版不含该测试逻辑。

## 系统权限

菜单栏折纸鸟 → 设置 → 通用 → 系统权限。点击对应的「去授权」，在系统设置中打开纸译的开关。已授权时可点击「管理权限」。返回窗口自动检查，也可手动刷新。若录屏权限变更后仍未生效，请完全退出再打开纸译。仅键入或粘贴翻译无需开启这两项权限。

## 打包 DMG

在 macOS 运行 ./build.sh 后，在独立 Python 环境安装 dmgbuild==1.6.7，再运行 ./packaging/make-dmg.sh。脚本会生成带拖拽提示和 Applications 快捷方式的磁盘映像，并校验映像。

## 配置助手

在设置 → 翻译引擎中选择服务，点击官方入口直接查看开通页面，或点「复制 AI 提示词」后粘贴到你使用的 AI。复制内容只包含操作说明、官方链接和字段名称。请仅在纸译本机填写凭据，测试连接后保存。Apple 翻译无需 API 凭据，提供语言包指南。
