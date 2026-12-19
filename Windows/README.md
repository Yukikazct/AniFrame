# AniFrame for Windows

## Windows 下载

适用于 Windows 10 / 11 x64。两种版本都已包含运行环境，无需安装 Node.js。

| 版本 | 下载 | 使用方法 |
| --- | --- | --- |
| 安装版 | [**下载 Windows 安装程序**](https://github.com/Yukikazct/AniFrame/releases/download/windows-v1.1.0/AniFrame-1.1.0-Windows-x64-Setup.exe) · 103 MiB | 双击运行，安装完成后从开始菜单打开 AniFrame。 |
| 免安装版 | [下载 ZIP 压缩包](https://github.com/Yukikazct/AniFrame/releases/download/windows-v1.1.0/AniFrame-1.1.0-Windows-x64.zip) · 140 MiB | 完整解压后，双击文件夹内的 `AniFrame.exe`。 |

当前版本为 **1.1.0**，尚未进行数字签名。可在 [发布页](https://github.com/Yukikazct/AniFrame/releases/tag/windows-v1.1.0) 查看 SHA-256 校验值。

安装版仅为当前用户安装，可从 Windows「设置 → 应用」中卸载。升级前请退出 AniFrame。卸载会保留本机的追番、评分和历史记录。更多操作见[使用说明](使用说明.txt)。

## 1.1.0 更新

- 每季预先检测画质，成功结果可跨集、跨重启复用 12 小时。失败结果仅在内存中保留 60 秒。缓存不包含视频地址或集数索引。
- 支持 HLS 画质上限、强制重测、切换同集配音、音轨选择和外挂字幕。播放器切换同集线路或配音时保留字幕、时间偏移和暂停状态。
- 每周放送显示本地时间、上期回顾及下一集倒计时。每秒更新倒计时，页面可见时每五分钟刷新排期。
- 仅允许在窗口顶部空白处拖动窗口，避免拖动播放器控件时移动窗口。

## 构建

本版基于 macOS 版 1.1.0（上游提交 `4bf80f4`），复用上级目录的图标与精选目录。Electron 主进程处理公开接口与本机记录，隔离的渲染进程通过 HTML Video 和 hls.js 播放。

在 Windows 10 / 11 x64 中使用 x64 Node.js 24 和 npm，系统应有 tar.exe。首次构建需要联网下载 Electron。进入 Windows 目录执行以下命令。

```powershell
npm ci
npm test
npm run build
```

解压目录为 `dist\AniFrame-Windows-x64`。可直接运行其中的 `AniFrame.exe`，也可分发同级的完整 ZIP。构建命令会重新生成上述应用目录，请将个人文件放在其他位置。包内含 Electron、Chromium、hls.js 和 Lucide 的许可证。此构建未签名。

### 生成安装程序

完成上述构建后，使用 [NSIS](https://nsis.sourceforge.io/Download) 3.13 或兼容版本的 Unicode 编译器。将 `makensis.exe` 加入 PATH，或把环境变量 `MAKENSIS` 设为该文件的完整路径，然后执行以下命令。

```powershell
node installer.mjs
```

脚本根据刚生成的应用目录创建卸载文件清单，输出 `dist\AniFrame-1.1.0-Windows-x64-Setup.exe`。打包前请确保应用目录内只有构建产物。

## 开发与验证

- `npm start` 生成本地资源并启动开发版。
- `npm test` 执行离线单元测试。
- `npm run smoke` 在生成资源后启动临时配置的实际应用，检查首页、追番、评分和重启。海报按正常行为联网加载。
- `npm run smoke -- --online` 额外验证多源检索、首帧解码、跨集复用、目录和放送表。附加 `--dub` 可验证普通话与原版来回切换。结果受网络、地区和服务可用性影响。
- 可将环境变量 `ANIFRAME_EXE` 设为打包后程序的绝对路径，`QA_VIDEO` 设为 20 秒以上的测试 MP4，以检查启动参数、全屏、滑块拖动、字幕导入、续播和多文件列表，`QA_ROOT` 设为已存在的测试目录以保留截图和测试配置。

## 兼容性

Windows 播放能力由内置 Chromium 及系统支持的解码器决定。部分 HEVC、MKV、特殊音轨与字幕可能不可用。只使用公开片源，无法使用需要登录、付费或 DRM 的播放链路。原项目的 macOS 数据目录与 Windows 本地记录互相独立。
