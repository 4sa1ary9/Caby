# Caby

Caby 是 macOS 原生划词代码教学工具。开发版已接入菜单栏、划词和截图入口、流式教学、注释代码及本地知识库。产品范围和阶段验收见 [PLAN.md](Docs/PLAN.md)。

## 本机运行

命令行打包需要 Apple Swift 6.3 或更新版本，使用 Swift Build 将资源打进应用包。应用的部署目标为 macOS 14。

```zsh
./Scripts/bundle.sh --install && open /Applications/Caby.app
```

安装脚本先构建并验签，再退出正在运行的 Caby，整包替换 `/Applications/Caby.app`。后续更新沿用同一条命令。应用数据保存在应用包之外。同一台 Mac 上固定从 `/Applications/Caby.app` 启动和授权，避免系统设置中选到开发目录里的旧副本。

首次启动可完成或跳过引导。进入「设置 → 服务」添加活动服务，填写 API Key 或选择已启动的本地模型。默认 `⌥C` 划词、`⌥⇧C` 手动输入、`⌥⇧S` 截图。划词和截图分别需要系统辅助功能与屏幕录制授权。

### 手动授权

1. 点击 Caby 的菜单栏图标，打开「设置… → 通用」，在「系统权限」中点击对应项目的「前往设置」。
2. 在系统设置的「隐私与安全」或「隐私与安全性」中，分别打开「辅助功能」和「录屏与系统录音」中的 Caby 开关。部分 macOS 版本将后者显示为「屏幕与系统音频录制」或「屏幕录制」。
3. 如果更新后 Caby 仍显示未授权，先选中旧条目并点击「−」。若列表没有 Caby，点击「＋」，选中 `/Applications/Caby.app` 后打开开关。录屏与系统录音页面如果分组显示，添加到可同时录屏和录音的列表。
4. 授予屏幕录制权限后，如果 macOS 提示「退出并重新打开」，按提示确认。也可以回到 Caby 的「系统权限」点「重启 Caby」，重启后查看两项权限状态。

### 本机签名

`./Scripts/bundle.sh` 只打包到 `build/Caby.app`，追加 `release` 可生成 Release 构建。仅安装 Command Line Tools 且存在 26.5 SDK 时，脚本会使用该 SDK，也可通过 `CABY_SWIFT_SDK` 指定。

脚本优先使用 `CABY_SIGN_IDENTITY` 指定的签名身份，其次查找本机的 `Caby Local Dev`，最后使用 ad-hoc 签名。ad-hoc 签名依赖本次构建的代码，重新构建后即使安装路径不变，macOS 也可能要求重新授权。经常更新时，固定使用同一个签名身份和安装路径。参见 [Apple 对屏幕录制授权和签名身份的说明](https://developer.apple.com/forums/thread/695689)。

已有 Apple Development 证书时，可使用 `security find-identity -v -p codesigning` 查看完整签名身份，并通过 `CABY_SIGN_IDENTITY` 指定。如果仅在自己的 Mac 上开发，也可在「钥匙串访问 → 证书助理 → 创建证书」中创建名为 `Caby Local Dev` 的「自签名根证书」，将证书类型设为「代码签名」。如果签名身份列表未显示该证书，在钥匙串的证书详情中将「代码签名」的信任设为「始终信任」，再确认列表中能找到它。参见 [Apple 创建自签名证书的步骤](https://support.apple.com/guide/keychain-access/kyca8916/mac)。

```zsh
CABY_SIGN_IDENTITY='Caby Local Dev' ./Scripts/bundle.sh --install && open /Applications/Caby.app
```

首次更换签名身份时，按上面的步骤移除旧条目并重新授权。从 ad-hoc 调试版切换为证书签名版后，API Key 改由钥匙串读取。如果服务提示缺少 API Key，在「设置 → 服务」重新填写。

## 开发文档

1. [主计划](Docs/PLAN.md)
2. [知识清单、继承与复习](Docs/CURRICULUM_DESIGN.md)
3. [原生界面与交互](Docs/UI_UX_SPEC.md)
4. [Provider、流式协议、缓存与注释](Docs/PROTOCOL_SPEC.md)
5. [开源参考和本机验证](Docs/OPEN_SOURCE_REFERENCES.md)
