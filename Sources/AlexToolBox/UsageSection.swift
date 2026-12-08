import SwiftUI
import UsageControl

struct UsageSection: View {
    @ObservedObject var model: UsageModel
    @ObservedObject var relay: LynShenModel
    @FocusState private var keyFieldFocused: Bool
    @State private var source: UsageSource = .openCode
    @Namespace private var sourceNamespace

    private enum UsageSource: String, CaseIterable, Identifiable {
        case openCode
        case lynShen

        var id: String { rawValue }

        var title: String {
            switch self {
            case .openCode: return "OpenCode Go"
            case .lynShen: return "LynShen 中转"
            }
        }

        var symbol: String {
            switch self {
            case .openCode: return "chart.bar.fill"
            case .lynShen: return "arrow.left.arrow.right"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            if source == .openCode {
                openCodeBody
                    .onAppear { model.setPageVisible(true) }
                    .onDisappear { model.setPageVisible(false) }
            } else {
                LynShenSection(model: relay)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: source)
    }

    // MARK: - OpenCode Go

    private var openCodeBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.hasStoredKey && !model.isEditingKey {
                if let snapshot = model.snapshot {
                    UsageQuotaCard(snapshot: snapshot)
                } else if model.isLoading {
                    loadingCard
                } else {
                    emptyCard
                }
            } else {
                keyForm
            }

            if let errorText = model.errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            footer
            Spacer(minLength: 0)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: model.hasStoredKey)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: model.isEditingKey)
    }

    // MARK: - 顶部

    /// 单行顶部：图标 + 来源胶囊 + 刷新。弹窗高度 274 是硬约束，标题与来源合并成一行。
    private var header: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.16))
                    .frame(width: 28, height: 28)
                Image(systemName: source.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }

            sourceSwitcher

            if source == .lynShen {
                refreshButton(isRefreshing: !relay.refreshingIDs.isEmpty) {
                    relay.refreshSelected()
                }
            } else if model.hasStoredKey {
                if model.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 26, height: 26)
                } else {
                    refreshButton(isRefreshing: false) { model.refresh() }
                }
            }
        }
    }

    private func refreshButton(isRefreshing: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 26)
                .contentShape(Circle())
                .opacity(isRefreshing ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .disabled(isRefreshing)
        .help("立即刷新")
    }

    // MARK: - 来源切换

    private var sourceSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(UsageSource.allCases) { item in
                Button {
                    guard source != item else { return }
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.76)) {
                        source = item
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 9, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .contentShape(Capsule())
                    .background {
                        if source == item {
                            Capsule()
                                .fill(Color.accentColor.opacity(0.22))
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.accentColor.opacity(0.32),
                                                      lineWidth: 0.5)
                                )
                                .matchedGeometryEffect(id: "usage-source-pill",
                                                       in: sourceNamespace)
                        }
                    }
                    .foregroundStyle(source == item ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .capsule)
    }

    // MARK: - API Key

    private var keyForm: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "key.fill")
                    .font(.system(size: 10))
                Text("API Key")
                    .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
                Link("打开 Console", destination: Self.consoleURL)
                    .font(.system(size: 10))
            }

            SecureField("oc_sk_…", text: $model.keyDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.06),
                            in: .rect(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
                .focused($keyFieldFocused)
                .privacySensitive()
                .onSubmit { saveKey() }

            HStack(spacing: 8) {
                Button("保存并刷新") { saveKey() }
                    .buttonStyle(.glassProminent)
                    .font(.system(size: 11, weight: .medium))
                    .disabled(model.keyDraft.trimmingCharacters(
                        in: .whitespacesAndNewlines).isEmpty)

                if model.hasStoredKey {
                    Button("取消") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            model.cancelEditingKey()
                        }
                    }
                    .buttonStyle(.glass)
                    .font(.system(size: 11))

                    Spacer(minLength: 0)

                    Button("清除") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            model.clearKey()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.red)
                } else {
                    Spacer(minLength: 0)
                }
            }

            Text("Key 只保存在本机钥匙串，并只发送到 opencode.ai。")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .onAppear { keyFieldFocused = true }
    }

    private func saveKey() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
            model.saveDraftKey()
        }
    }

    // MARK: - 额度卡片

    private var loadingCard: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("读取额度…")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private var emptyCard: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                model.refresh()
            }
        } label: {
            Label("读取额度", systemImage: "arrow.clockwise")
                .font(.system(size: 11, weight: .medium))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(model.snapshot == nil
                      ? Color.secondary.opacity(0.5)
                      : Color.green)
                .frame(width: 6, height: 6)

            if let lastUpdated = model.lastUpdated {
                Text("更新于 \(lastUpdated.formatted(.dateTime.hour().minute().second()))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                Text("尚未刷新")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if model.hasStoredKey && !model.isEditingKey {
                Button("更换 Key") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        model.beginEditingKey()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
    }

    private static let consoleURL = URL(string: "https://opencode.ai/console")!
}

// MARK: - 额度行

struct UsageQuotaCard: View {
    let snapshot: GoUsageSnapshot

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(spacing: 0) {
                ForEach(Array(snapshot.windows.enumerated()),
                        id: \.element.id) { index, window in
                    UsageQuotaRow(window: window, now: context.date)
                    if index < snapshot.windows.count - 1 {
                        Divider()
                            .opacity(0.45)
                    }
                }
            }
            .padding(8)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
        }
    }
}

private struct UsageQuotaRow: View {
    let window: GoUsageWindow
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(window.kind.title)
                    .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
                Text(window.percent >= 99.5
                     ? "已用尽"
                     : "\(Int(window.percent.rounded()))%")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .contentTransition(.numericText(value: window.percent))
            }

            HStack(spacing: 8) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.10))
                        Capsule()
                            .fill(LinearGradient(colors: [tint, tint.opacity(0.62)],
                                                 startPoint: .leading,
                                                 endPoint: .trailing))
                            .frame(width: fillWidth(in: proxy.size.width))
                            .shadow(color: tint.opacity(0.35), radius: 4)
                    }
                }
                .frame(height: 6)

                Text(resetText)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.8),
                       value: window.percent)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private func fillWidth(in width: CGFloat) -> CGFloat {
        guard window.percent > 0 else { return 0 }
        return max(width * window.percent / 100, 4)
    }

    private var tint: Color {
        switch window.percent {
        case 85...: return .red
        case 60..<85: return .orange
        default: return .green
        }
    }

    private var resetText: String {
        guard let resetsAt = window.resetsAt else { return "重置时间未知" }
        let interval = resetsAt.timeIntervalSince(now)
        if interval <= 0 { return "等待重置" }
        if interval < 3600 {
            return "\(max(1, Int(interval / 60))) 分钟后重置"
        }
        if interval < 86_400 {
            let hours = Int(interval / 3600)
            let minutes = Int(interval.truncatingRemainder(dividingBy: 3600) / 60)
            return minutes == 0
                ? "\(hours) 小时后重置"
                : "\(hours) 小时 \(minutes) 分后重置"
        }
        if interval < 7 * 86_400 {
            let days = Int(interval / 86_400)
            let hours = Int(interval.truncatingRemainder(dividingBy: 86_400) / 3600)
            return hours == 0
                ? "\(days) 天后重置"
                : "\(days) 天 \(hours) 小时后重置"
        }
        return resetsAt.formatted(.dateTime.month().day().hour().minute()) + " 重置"
    }
}
