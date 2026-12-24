# MiniUSB

用一根数据线，把旧 iPad 变成 Mac 的独立扩展屏。在 iPad 的 Safari 打开接收页，就能把终端、文档或聊天窗口拖到副屏上。鼠标和键盘仍由 Mac 控制。

<img width="350" src="media/panel.png" alt="MiniUSB 在 Mac 菜单栏显示连接状态、发送速度和 iPad 绘制速度">

*界面预览使用模拟地址和数字。实际连接请以 Mac 面板为准。*

## 适用设备

- Apple 芯片 Mac，构建目标为 macOS 14 或更高版本。需要图形桌面和录屏权限。
- 带 Safari 的 iPad 和能传数据的 USB 线。实测设备为 iPad mini 3、iOS 12.5.7。其他机型和系统组合仍需验证。
- Mac 要能为这台 iPad 建立独立的 USB 网络接口。工具只接受一个有链路本地地址的 iPad 接口。仅充电线、没有该接口或同时接入多台 iPad 时无法启动。

不需要在 iPad 安装应用、签名或越狱。当前版本不传音频，不支持触摸反控，也没有无线备用入口。

## 从源码构建

在 Mac 上安装 Xcode 和命令行工具，确认能运行 Swift、Clang 和 iconutil。首次安装运行以下命令。

~~~sh
git clone https://github.com/lukeliu95/MiniUSB.git
cd MiniUSB
./build.sh
mkdir -p "$HOME/Applications"
if [ ! -e "$HOME/Applications/MiniUSB.app" ]; then
  ditto dist/MiniUSB.app "$HOME/Applications/MiniUSB.app"
fi
open "$HOME/Applications/MiniUSB.app"
~~~

脚本使用本地临时签名，没有开发者公证。初次授权后尽量固定应用位置。升级时先把窗口移回主屏，退出工具，把旧应用移到备份目录，再安装新版本。重新构建后 macOS 可能要求再次允许录屏。

## 使用

1. 用数据线连接 iPad，解锁并信任这台 Mac。打开 MiniUSB，按提示在「系统设置 → 隐私与安全性 → 录屏与系统录音」中允许它。如有提示，退出并重新打开。
2. 在 iPad 的 Safari 输入面板显示的完整地址。Safari 接入后，Mac 才创建独立显示器。进入「系统设置 → 显示器 → 排列」调整位置，保持扩展显示。
3. 从对应屏幕边缘拖入窗口。关闭面板后，菜单栏的双屏图标仍可使用。短暂断线时窗口会保留，页面会自动重试。若 USB 地址改变，打开面板上的新地址。
4. 用完先把窗口移回 Mac，再点「停止副屏」或「退出工具」。只关闭 Safari 仍会保留虚拟显示器。

| 档位 | 传输尺寸 | 目标上限 | 建议用途 |
| --- | --- | --- | --- |
| 流畅 | 1280 × 960 | 60 帧/秒 | 拖动、滚动、聊天 |
| 均衡 | 1536 × 1152 | 40 帧/秒 | 日常文档 |
| 精细 | 2048 × 1536 | 30 帧/秒 | 静态小字与代码 |

桌面逻辑大小固定为 1024 × 768。移动时只保留最新的待编码画面，停下约 280 毫秒后补发更清晰的一张。静止时显示很低的帧率属于正常现象。

## 查看性能

面板分别显示 Mac 成功写入连接的帧数和 Safari 完成绘制后回报的帧数。后者只统计有独立编号的图像，并等待下一次浏览器刷新回调才计数。它能反映浏览器实际更新画面的速度，但不能验证液晶面板的物理刷新。

接收页默认通过 WebSocket 接收独立 JPEG 图像。浏览器解码、绘制并确认，Mac 限制同时在途的帧数。如果浏览器不支持该方式，可以在同一地址打开路径 <code>/classic</code> 使用原有的 MJPEG 接收方式。兼容模式仅有发送端计数。

[实机测试方法、计数口径和复测步骤](docs/performance.md)

## 数据和限制

画面走 iPad 专属 USB 网络接口上的 HTTP 或 WebSocket 连接，未另外加密或设置口令。只在自己信任的设备之间使用。工具不保存屏幕内容。测速页在 Mac 本地记录限时的数字指标，普通页仅回报实时统计。

工具只采集自己创建并确认编号的独立显示器。若发现已有同名副屏，会先保留现有连接。不要把虚拟显示器设为主屏或切换为镜像。若卡在连接页，先检查授权、USB 数据线、Safari 是否仍在前台，再运行只读诊断。

~~~sh
"$HOME/Applications/MiniUSB.app/Contents/MacOS/MiniUSB" --diagnose
~~~

## 开源许可

MiniUSB 使用 [MIT 许可](LICENSE)。虚拟显示器组件来自 [JWriter20/vfb](https://github.com/JWriter20/vfb/tree/04806fc704462c1336a60fff25002b29d8fa4965)，保留[上游 MIT 许可](ThirdParty/vfb/LICENSE)。该组件使用非公开的 macOS 虚拟显示接口，升级系统后需重新验证。
