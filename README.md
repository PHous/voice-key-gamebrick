# Voice Key GameBrick

把良值 GameBrick 变成 Mac 上的语音输入按钮。按住 A 说话，松开让输入法把文字写进光标所在的位置。发送前，你可以先改几个字。

Voice Key 把手柄的六个按键映射成快捷键。麦克风负责收音，输入法负责识别和上屏。用 Mac 内置麦克风也能试，支架和外接麦克风都可选。

## 从源码运行

需要 macOS 14 或更新版本、Xcode 命令行工具，以及使用蓝牙键盘模式的良值 GameBrick（L1161 或 L1162）。在仓库根目录执行以下命令。

```sh
sh test.sh
open .build
```

把 Voice Key GameBrick.app 拖到用户的「应用程序」目录后再打开。若同名应用已存在，请先给新应用改名，保留旧版。公开源码版使用独立标识 `local.voicekey.gamebrick.oss`。构建脚本生成 Apple Silicon 和 Intel 通用应用，使用本地临时签名。它不读取个人签名证书。重新构建后，如果系统提示权限失效，请在「系统设置 → 隐私与安全性」中重新授权。已有其他版本的用户请先退出旧版，以免同时触发两次快捷键。

## 第一次用

1. 先在空白文档里用键盘试一下输入法的「按住说话」，确认松开后能看到文字。
2. 用蓝牙键盘模式把手柄配对到 Mac。打开应用，在设置里允许「输入监控」读取手柄按键，允许「辅助功能」发送快捷键。
3. 选中手柄，暂停映射，点 A 键录入刚才试过的快捷键。开启映射，回到文档里按住 A 说一句话。
4. 如果按 A 却亮起了别的键，暂停映射，在设置中做按键校准。能触发但没声音时，检查输入法和 Mac 的声音输入设备。

## 社区版与 Agent 安装

在 Mac 上安装 Python 3 后运行 `./community.sh`。脚本会编译源码包中的代码，检查双架构、签名和磁盘镜像，在临时用户目录测试安装，再把 DMG、源码、安装脚本及校验清单放入 `.build/community/` 下的新目录。社区版使用独立标识 `local.voicekey.gamebrick.community`，采用临时签名，未经 Apple 公证。详见 [安装说明](COMMUNITY.txt)。

仅在确认来源可信并需要安装时，进入生成的目录执行以下命令。Agent 可代为执行，系统授权由用户本人完成。脚本会核对内置的镜像摘要，默认安装到 /Applications，可追加 `--user` 安装到个人应用目录。

```sh
shasum -a 256 -c SHA256SUMS && /bin/sh ./install-community.sh
```

## 开发与测试

基于 0.4.11（build 20）。App.swift 是界面和启动入口，Model.swift 负责设备与权限，Control.swift 处理按键和映射。新增手柄时参考 Devices/GameBrick.swift，在 DeviceDefinition.swift 注册设备，通过 DeviceInput.swift 解析报告。Installation.swift 管理安装路径与版本校验。ControlTest.swift 单独编译，覆盖快捷键、断线重连、配置迁移、报告解析及豆包快捷键同步。

实机检查时，分别试一次短按、长按和按住时断开连接，确认快捷键及时释放。重新连接后检查按键映射是否恢复。

## 许可

[MIT](LICENSE) 适用于本仓库的配套软件。支架模型另行管理。
