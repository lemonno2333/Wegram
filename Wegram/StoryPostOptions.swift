import SwiftUI

/// TDLib postStory settings, captured with the media draft when a submission starts.
struct StoryPostOptions: Equatable, Codable {
    static let activePeriods = [21_600, 43_200, 86_400, 172_800]
    var activePeriod = 86_400
    var protectContent = false
    var keepOnProfile = false

    func validationError(isPremium: Bool) -> String? {
        guard Self.activePeriods.contains(activePeriod) else { return "请选择 6、12、24 或 48 小时有效期" }
        guard isPremium || activePeriod == 86_400 else { return "当前账号仅支持 24 小时有效期，请在发布设置中重新选择" }
        return nil
    }
    var summary: String {
        (["\(activePeriod / 3_600) 小时"] + (protectContent ? ["内容保护"] : []) + (keepOnProfile ? ["保留在主页"] : []))
            .joined(separator: " · ")
    }
}

/// Edits a local copy; only Done commits the settings back to the composer.
struct StoryPostOptionsSheet: View {
    @Bindable var store: TelegramStore
    let telegramStyle: Bool
    let personalStory: Bool
    let onSelect: (StoryPostOptions) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: StoryPostOptions

    init(store: TelegramStore, initial: StoryPostOptions, telegramStyle: Bool = false, personalStory: Bool = true, onSelect: @escaping (StoryPostOptions) -> Void) {
        self.store = store; self.onSelect = onSelect; self.telegramStyle = telegramStyle; self.personalStory = personalStory
        _draft = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if telegramStyle {
                    TelegramMediaSheetHeader(title: "发布设置", actionEnabled: draft.validationError(isPremium: store.isPremium) == nil, action: commit)
                } else {
                    WeChatSheetHeader(title: "发布设置", actionTitle: "完成", actionEnabled: draft.validationError(isPremium: store.isPremium) == nil, action: commit)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("动态有效期").font(.subheadline).foregroundStyle(secondary)
                            .padding(.horizontal, 16)
                        VStack(spacing: 0) {
                            ForEach(StoryPostOptions.activePeriods, id: \.self) { period in
                                periodRow(period)
                                if period != StoryPostOptions.activePeriods.last {
                                    Divider().padding(.leading, 16)
                                }
                            }
                        }.background(surface)
                        Text("普通账号可选 24 小时；Telegram Premium 可选 6、12、24 或 48 小时。到期后动态会移入归档。")
                            .font(.footnote).foregroundStyle(secondary).padding(.horizontal, 16)
                        VStack(spacing: 0) {
                            Toggle("内容保护", isOn: $draft.protectContent)
                                .accessibilityIdentifier("storyProtectContent")
                                .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 54)
                            Divider().padding(.leading, 16)
                            Toggle(personalStory ? "过期后保留在个人主页" : "过期后保留在频道／群组主页", isOn: $draft.keepOnProfile)
                                .accessibilityIdentifier("storyKeepOnProfile")
                                .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 54)
                        }.font(.body).tint(accent).background(surface)
                        Text(personalStory ? "内容保护会限制通过 Telegram 转发和截屏。保留在个人主页后，动态过期仍可按所选可见范围访问；关闭时仅自己可从归档查看。" : "内容保护会限制通过 Telegram 转发和截屏。保留在频道／群组主页后，动态过期仍按该频道／群组的访问权限展示；关闭后不显示在主页。")
                            .font(.footnote).foregroundStyle(secondary).padding(.horizontal, 16)
                        if let error = draft.validationError(isPremium: store.isPremium) {
                            Text(error).font(.subheadline).foregroundStyle(.red).padding(.horizontal, 16)
                                .accessibilityLabel("设置无效：\(error)")
                        }
                    }.padding(.vertical, 16)
                }
            }
            .foregroundStyle(primary)
            .background(canvas).toolbar(.hidden, for: .navigationBar)
        }.preferredColorScheme(telegramStyle ? .dark : .light)
    }

    private var primary: Color { telegramStyle ? .white : WeUIStyle.primaryText }
    private var secondary: Color { telegramStyle ? .white.opacity(0.65) : WeUIStyle.secondaryText }
    private var surface: Color { telegramStyle ? TelegramMediaStyle.panel : WeUIStyle.surface }
    private var canvas: Color { telegramStyle ? Color(white: 0.04) : WeColors.canvas }
    private var accent: Color { telegramStyle ? TelegramMediaStyle.accent : WeColors.green }
    private func commit() {
        guard draft.validationError(isPremium: store.isPremium) == nil else { return }
        onSelect(draft); dismiss()
    }
    private func periodRow(_ period: Int) -> some View {
        let locked = period != 86_400 && !store.isPremium
        return Button { draft.activePeriod = period } label: {
            HStack(spacing: 12) {
                Text("\(period / 3_600) 小时").font(.body)
                Spacer(minLength: 8)
                if locked {
                    Label("Premium 专享", systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(secondary)
                }
                if draft.activePeriod == period {
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(accent)
                }
            }
            .foregroundStyle(primary)
            .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(WeUICellButtonStyle()).disabled(locked)
        .accessibilityIdentifier("storyActivePeriod\(period)")
        .accessibilityAddTraits(draft.activePeriod == period ? .isSelected : [])
    }
}
