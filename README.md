# Caby

Caby 是 macOS 原生划词代码教学工具。开发版已接入菜单栏、划词和截图入口、流式教学、注释代码及本地知识库。产品范围和阶段验收见 [PLAN.md](Docs/PLAN.md)。

## 本机运行

命令行打包需要 Apple Swift 6.3 或更新版本，使用 Swift Build 将资源打进应用包。应用的部署目标为 macOS 14。

```zsh
./Scripts/bundle.sh
open build/Caby.app
```

首次启动可完成或跳过引导。进入「设置 → 服务」添加活动服务，填写 API Key 或选择已启动的本地模型。默认 `⌥C` 划词、`⌥⇧C` 手动输入、`⌥⇧S` 截图。划词和截图分别需要系统辅助功能与屏幕录制授权。

仅安装 Command Line Tools 且存在 26.5 SDK 时，脚本会选用该 SDK。可以用 `CABY_SWIFT_SDK` 指定 SDK，用 `CABY_SIGN_IDENTITY` 指定签名身份。默认生成 ad-hoc 签名的调试包，`./Scripts/bundle.sh release` 生成 Release 构建。

## 开发文档

1. [主计划](Docs/PLAN.md)
2. [知识清单、继承与复习](Docs/CURRICULUM_DESIGN.md)
3. [原生界面与交互](Docs/UI_UX_SPEC.md)
4. [Provider、流式协议、缓存与注释](Docs/PROTOCOL_SPEC.md)
5. [开源参考和本机验证](Docs/OPEN_SOURCE_REFERENCES.md)
