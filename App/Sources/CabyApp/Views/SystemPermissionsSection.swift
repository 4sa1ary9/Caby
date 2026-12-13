import AppKit
import ApplicationServices
import SwiftUI

/// 辅助功能与屏幕录制的授权状态和入口，设置页「通用」与首次启动引导共用。
struct SystemPermissionsSection: View {
    /// 引导中不显示分组标题；重启后按启动流程回到未完成的引导，而不是打开设置页。
    let inOnboarding: Bool

    @State private var granted = (accessibility: false, screenCapture: false)
    @State private var message: String?

    private enum Kind {
        case accessibility
        case screenCapture
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsSection(
                inOnboarding ? nil : "系统权限",
                footer: "点击「前往设置」后，在系统设置中打开 Caby 的开关。列表里没有 Caby 时，请点「＋」添加当前使用的 Caby.app；更新后仍显示未授权时，可移除旧条目再添加。"
            ) {
                row(
                    "辅助功能",
                    subtitle: "读取当前应用中选中的代码与选区位置",
                    granted: granted.accessibility,
                    kind: .accessibility
                )
                SettingsCardDivider()
                row(
                    "屏幕录制",
                    subtitle: "截取屏幕区域并通过本地 OCR 识别代码",
                    granted: granted.screenCapture,
                    kind: .screenCapture
                )
                if !granted.accessibility || !granted.screenCapture {
                    SettingsCardDivider()
                    SettingsRow("重启以生效", subtitle: "如果系统已开启屏幕录制，重启 Caby 后查看授权状态") {
                        Button("重启 Caby", action: relaunch)
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                    }
                }
            }
            if let message {
                SettingsStatusBanner(text: message, symbol: "info.circle", tone: .neutral)
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func row(_ title: String, subtitle: String, granted: Bool, kind: Kind) -> some View {
        SettingsRow(title, subtitle: subtitle) {
            HStack(spacing: 10) {
                SettingsSemanticBadge(
                    text: granted ? "已授权" : "未授权",
                    symbol: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                    tone: granted ? .green : .amber
                )
                Button("前往设置") { request(kind) }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .accessibilityLabel("前往\(title)设置")
            }
            .fixedSize()
        }
    }

    private func refresh() {
        granted = (AXIsProcessTrusted(), CGPreflightScreenCaptureAccess())
    }

    private func request(_ kind: Kind) {
        // 先向系统申请，macOS 会把 Caby 加入对应列表，用户只需打开开关。
        switch kind {
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screenCapture:
            _ = CGRequestScreenCaptureAccess()
        }
        let pane = kind == .accessibility ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)"),
              NSWorkspace.shared.open(url)
        else {
            message = "无法打开系统设置。请手动前往「隐私与安全性」。"
            return
        }
        if kind == .screenCapture, !inOnboarding {
            UserDefaults.standard.set(true, forKey: CabyApplication.permissionSettingsResumeKey)
        }
    }

    private func relaunch() {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else {
            message = "当前并非 .app 运行包，请手动重启。"
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            #"while kill -0 "$1" 2>/dev/null; do /bin/sleep 0.1; done; app=$2; shift 2; if [ $# -gt 0 ]; then exec /usr/bin/open "$app" --args "$@"; fi; exec /usr/bin/open "$app""#,
            "caby-relaunch", String(ProcessInfo.processInfo.processIdentifier), bundle.path,
        ] + (inOnboarding ? [] : [CabyApplication.showSettingsArgument])
        do {
            try process.run()
            NSApplication.shared.terminate(nil)
        } catch {
            message = error.localizedDescription
        }
    }
}
