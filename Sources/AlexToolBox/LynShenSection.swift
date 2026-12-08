import RelayControl
import SwiftUI

/// LynShen 中转站账号面板：账号胶囊 + 单个账号的余额 / 实时指标。
struct LynShenSection: View {
    @ObservedObject var model: LynShenModel
    @State private var pendingRemoval: LynShenAccount?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            accountRow

            if let login = model.login {
                waitingCard(login)
            } else if model.accounts.isEmpty {
                emptyCard
            } else if let account = selectedAccount {
                accountBody(account)
            }

            if let loginError = model.loginError, model.login == nil {
                Label(loginError, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let account = selectedAccount,
                      model.snapshots[account.id] != nil,
                      let errorText = model.errors[account.id] {
                // 刷新失败但保留已有数值，只提示。
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .onAppear { model.setPageVisible(true) }
        .onDisappear { model.setPageVisible(false) }
        .confirmationDialog("移除该 LynShen 账号？",
                            isPresented: Binding(
                                get: { pendingRemoval != nil },
                                set: { if !$0 { pendingRemoval = nil } }
                            ),
                            presenting: pendingRemoval) { account in
            Button("移除 \(account.username)", role: .destructive) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                    model.removeAccount(account.id)
                }
                pendingRemoval = nil
            }
            Button("取消", role: .cancel) { pendingRemoval = nil }
        } message: { _ in
            Text("设备密钥会从钥匙串中删除，可随时重新登录。")
        }
    }

    private var selectedAccount: LynShenAccount? {
        guard let selectedID = model.selectedID else { return nil }
        return model.accounts.first { $0.id == selectedID }
    }

    // MARK: - 账号胶囊

    private var accountRow: some View {
        HStack(spacing: 6) {
            if model.accounts.isEmpty {
                Text("LynShen 中转")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.accounts) { account in
                            accountPill(account)
                        }
                    }
                    .padding(.vertical, 1)
                }
            }

            Button {
                model.beginLogin()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .disabled(model.login != nil)
            .help("添加 LynShen 账号")
        }
    }

    private func accountPill(_ account: LynShenAccount) -> some View {
        let isSelected = account.id == model.selectedID
        return Button {
            guard !isSelected else { return }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.76)) {
                model.select(account.id)
            }
        } label: {
            Text(account.username)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .contentShape(Capsule())
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color.accentColor.opacity(0.22))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.accentColor.opacity(0.32),
                                                  lineWidth: 0.5)
                            )
                    }
                }
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
        }
        .buttonStyle(.plain)
        .glassEffect(isSelected ? .regular : .regular.interactive(), in: .capsule)
    }

    // MARK: - 空态 / 登录中

    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.badge.key.fill")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(height: 24)

            Text("在浏览器完成授权，密钥只保存在本机钥匙串。")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                model.beginLogin()
            } label: {
                Label("登录 LynShen", systemImage: "qrcode")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.glassProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private func waitingCard(_ login: LynShenModel.LoginState) -> some View {
        let userCode: String
        let url: URL
        let expiresAt: Date
        switch login {
        case let .waiting(code, destination, expires):
            userCode = code
            url = destination
            expiresAt = expires
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("等待浏览器授权")
                    .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
                Text(remainingText(until: expiresAt))
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Text(Self.formattedCode(userCode))
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
                .kerning(1.5)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06),
                            in: .rect(cornerRadius: 10))

            HStack(spacing: 8) {
                Link("打开授权页", destination: url)
                    .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
                Button("取消") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        model.cancelLogin()
                    }
                }
                .buttonStyle(.glass)
                .font(.system(size: 11))
            }
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    // MARK: - 账号内容

    @ViewBuilder
    private func accountBody(_ account: LynShenAccount) -> some View {
        if let snapshot = model.snapshots[account.id] {
            snapshotCard(account, snapshot: snapshot)
            footer(account, snapshot: snapshot)
        } else if let errorText = model.errors[account.id] {
            errorCard(account, message: errorText)
        } else {
            loadingCard
        }
    }

    private var loadingCard: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("读取中转站数据…")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private func errorCard(_ account: LynShenAccount, message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("重试") {
                    model.select(account.id)
                    model.refreshSelected()
                }
                .buttonStyle(.glass)
                .font(.system(size: 11))

                if message == LynShenModel.unauthorizedMessage
                    || message == LynShenModel.missingKeyMessage {
                    Button("重新登录") { model.beginLogin() }
                        .buttonStyle(.glass)
                        .font(.system(size: 11))
                }

                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private func snapshotCard(_ account: LynShenAccount,
                              snapshot: LynShenSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(balanceText(snapshot.balance))
                    .font(.system(size: 20, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
                Text(bonusText(snapshot.balance))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 0) {
                metric("RPM", Self.compactCount(snapshot.live.rpm))
                metric("TPM", Self.compactCount(snapshot.live.tpm))
                metric("缓存命中", Self.percentText(snapshot.live.cacheHitRate))
            }

            HStack(spacing: 6) {
                Image(systemName: snapshot.plan.bucket == "plan"
                      ? "creditcard.fill" : "banknote.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                Text(planText(snapshot.plan))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func footer(_ account: LynShenAccount,
                        snapshot: LynShenSnapshot) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(model.errors[account.id] == nil
                      ? Color.green : Color.orange)
                .frame(width: 6, height: 6)

            Text("更新于 \(snapshot.fetchedAt.formatted(.dateTime.hour().minute().second()))")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            Button("移除账号") {
                pendingRemoval = account
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.red)
        }
    }

    // MARK: - 文案

    private func remainingText(until expiresAt: Date) -> String {
        let remaining = max(0, Int(expiresAt.timeIntervalSinceNow.rounded()))
        return "\(remaining / 60):" + String(format: "%02d", remaining % 60)
    }

    static func formattedCode(_ code: String) -> String {
        let chars = Array(code)
        guard chars.count == 12 else { return code }
        return [chars[0..<4], chars[4..<8], chars[8..<12]]
            .map { String($0) }
            .joined(separator: "-")
    }

    private func balanceText(_ balance: LynShenBalance) -> String {
        if balance.unlimited { return "无限余额" }
        guard let total = balance.totalUSD else { return "—" }
        return "$" + Self.twoDecimals(total)
    }

    private func bonusText(_ balance: LynShenBalance) -> String {
        guard let cny = balance.bonusCNY else { return " " }
        return "赠送 ¥" + Self.twoDecimals(cny)
    }

    private func planText(_ plan: LynShenPlan) -> String {
        let name = plan.bucket == "plan" ? (plan.planName ?? "套餐") : "余额计费"
        let funding: String
        switch plan.funding {
        case "plan": funding = "套餐优先"
        case "balance": funding = "余额优先"
        default: funding = plan.funding
        }
        return "\(name) · \(funding)"
    }

    static func twoDecimals(_ value: Decimal) -> String {
        var input = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &input, 2, .plain)
        let text = NSDecimalNumber(decimal: rounded).stringValue
        // 补齐 "2" → "2.00"，避免余额位数跳动。
        guard let dot = text.firstIndex(of: ".") else { return text + ".00" }
        let fraction = text.distance(from: text.index(after: dot), to: text.endIndex)
        return fraction >= 2 ? text : text + String(repeating: "0", count: 2 - fraction)
    }

    static func compactCount(_ value: Int) -> String {
        switch value {
        case 1_000_000...:
            return String(format: "%.1fM", Double(value) / 1_000_000)
        case 1_000...:
            return String(format: "%.1fk", Double(value) / 1_000)
        default:
            return "\(value)"
        }
    }

    static func percentText(_ rate: Double?) -> String {
        guard let rate, rate.isFinite else { return "—" }
        return String(format: "%.1f%%", min(max(rate, 0), 1) * 100)
    }
}
