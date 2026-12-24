# 帧率怎样测

## 计数范围

1. Mac 的 ScreenCaptureKit 交付完整图像。编码器忙时用新图像替换排队的旧图像。
2. Mac 压缩一张 JPEG 并附上序号。成功写入连接才增加发送计数。
3. Safari 按序号接收独立图片，异步解码。每次浏览器刷新回调只画最新的一张，跳过过期帧。没有新图时不重复计数。
4. 下一次刷新回调确认上次绘制已经提交。Safari 每秒回报绘制数。浏览器仍可能在合成或显示面板阶段丢帧。验证物理显示需要外部高速摄影。

普通页不会把计数写入日志。打开同一接收地址的 <code>/fps</code> 路径时，Mac 最多记录约 15 分钟数值到 <code>~/Library/Logs/MiniUSB-fps-进程号.csv</code>。数据包含计数、字节数和分阶段用时，不含截图、窗口标题及用户输入。测试结束后可以直接打开根地址。

## 可复现的设备测试

请先确认只有一台 iPad、画质为流畅、Safari 处于前台。测试会在副屏上临时覆盖一个滚动的示例终端约一分钟，不移动其他窗口。提前保存重要工作。

~~~sh
mkdir -p build
swiftc -parse-as-library -swift-version 5 -O Tests/LiveMotion.swift -o build/LiveMotion
python3 Tests/compare.py "build/run-$(date +%s)"
~~~

脚本等待测速页接入，并在本机缓存目录里短暂写入 MiniUSB-test-mode 测试选项。每 12 秒切换一次设置。依次比较等待上一帧确认、允许两帧、允许三帧、三帧并缩小运动画面以及恢复三帧。排除切换期。重复汇总可运行 <code>python3 Tests/compare.py 之前的输出目录 --report</code>。

- capture、encode、send、recv、decode、draw 依次为每秒采集、编码、发送、收到、完成图片加载、实际绘制数。
- refresh 是浏览器动画回调频率。静止画面重复回调也会计入，不能用它代替画面帧率。
- encode_ms 是 Mac 编码时间，send_ms 是写入套接字的用时，二者都不等于 USB 端到端延迟。
- decode_ms 从收到图片算到浏览器触发加载事件。draw_call_ms 为绘图调用耗时。ready_to_draw_ms 从接收字节到开始绘图，包含解码和等待刷新。
- skipped 是过期图片计数。时间区间的首尾可能跨帧，短窗口中的相邻指标会有少量差异。

## 本机回归

~~~sh
python3 -m venv .venv
source .venv/bin/activate
python3 -m pip install Pillow playwright
python3 -m playwright install chromium
./build.sh
./Tests/check.sh
./Tests/preview.sh
~~~

回归使用本机回环地址和合成画面，验证编码、刷新、停传、恢复、兼容模式和画面计数。离屏 WebKit 测试使用定时回调模拟前台调度，仅验证传输和恢复逻辑。它的速度不代表 iPad 的速度。
