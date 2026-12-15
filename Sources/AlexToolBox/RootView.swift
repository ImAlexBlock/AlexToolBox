import AppKit
import HeadsetControl
import SwiftUI

struct RootView: View {
    @ObservedObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var section: Section = .mouse
    @State private var isPresented = false
    @Namespace private var tabNamespace

    private enum Section: String, CaseIterable, Identifiable {
        case mouse
        case headset
        case usage

        var id: String { rawValue }

        var title: String {
            switch self {
            case .mouse: return "鼠标"
            case .headset: return "耳机"
            case .usage: return "额度"
            }
        }

        var symbol: String {
            switch self {
            case .mouse: return "computermouse.fill"
            case .headset: return "headphones"
            case .usage: return "chart.bar.fill"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            switcher

            ZStack(alignment: .top) {
                switch section {
                case .mouse:
                    MouseSection(model: model.mouse)
                        .transition(.blurReplace)
                case .headset:
                    HeadsetSection(link: model.headset)
                        .transition(.blurReplace)
                case .usage:
                    UsageSection(model: model.usage, relay: model.relay)
                        .transition(.blurReplace)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 274, alignment: .top)
            .animation(.snappy(duration: 0.34, extraBounce: 0.06), value: section)

            Divider()
                .opacity(0.6)

            footer
        }
        .padding(16)
        .frame(width: 356)
        .opacity(isPresented ? 1 : 0)
        .scaleEffect(isPresented ? 1 : 0.84, anchor: .top)
        .offset(y: isPresented ? 0 : -10)
        .onAppear {
            withAnimation(.spring(response: 0.42,
                                  dampingFraction: 0.64,
                                  blendDuration: 0.04)) {
                isPresented = true
            }
        }
        .onDisappear {
            isPresented = false
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                isPresented = false
            }
        }
    }

    // MARK: - 顶部

    /// 单行身份 + 实时耳机状态。原来的两行标题 + 「指针 · 耳机 · 额度」罗列 + 玻璃胶囊
    /// 三者信息重复（下方分段控件已经说明分区），挤在同一行里既拥挤又抢视觉，改成一行。
    private var header: some View {
        HStack(spacing: 8) {
            MenuBarIcon.image
                .frame(width: 15, height: 15)
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(
                    LinearGradient(colors: [.accentColor, .accentColor.opacity(0.62)],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing),
                    in: .rect(cornerRadius: 7)
                )
                .shadow(color: .accentColor.opacity(0.28), radius: 5, y: 1)

            Text("AlexToolBox")
                .font(.system(size: 13, weight: .semibold))

            Spacer(minLength: 6)

            HeadsetStatusLine(link: model.headset)
        }
        .frame(height: 24)
    }

    // MARK: - 分段切换

    private var switcher: some View {
        HStack(spacing: 2) {
            ForEach(Section.allCases) { item in
                Button {
                    guard section != item else { return }
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.76)) {
                        section = item
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 11, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .contentShape(Capsule())
                    .background {
                        if section == item {
                            Capsule()
                                .fill(Color.accentColor.opacity(0.22))
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.accentColor.opacity(0.32),
                                                      lineWidth: 0.5)
                                )
                                .matchedGeometryEffect(id: "section-pill", in: tabNamespace)
                        }
                    }
                    .foregroundStyle(section == item ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.8)) {
                    model.mouse.restoreSystemDefault()
                }
            } label: {
                Label("恢复鼠标默认", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.glass)

            Spacer(minLength: 0)

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Label("退出", systemImage: "power")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.glass)
        }
    }
}

// MARK: - 耳机状态行

/// 顶部的实时耳机状态。`AppModel` 本身不发布耳机状态，所以这里单独观察 `HeadsetLink`。
/// 只有一个圆点 + 一行字，不再用玻璃胶囊：胶囊和下方分段控件抢视觉，也挤掉了标题行。
private struct HeadsetStatusLine: View {
    @ObservedObject var link: HeadsetLink

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 5, height: 5)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .contentTransition(.opacity)
        }
        .animation(.easeOut(duration: 0.2), value: text)
        .accessibilityElement(children: .combine)
    }

    private var text: String {
        switch link.state {
        case .noHeadset: return "未配对 OPPO 耳机"
        case .disconnected: return "耳机未连接"
        case .connecting: return "正在连接耳机…"
        case .connected: return "耳机已连接"
        }
    }

    private var dotColor: Color {
        switch link.state {
        case .connected: return .green
        case .connecting: return .orange
        case .disconnected: return .orange.opacity(0.55)
        case .noHeadset: return .secondary.opacity(0.5)
        }
    }
}

