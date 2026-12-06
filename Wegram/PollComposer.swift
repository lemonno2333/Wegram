// Poll creation, ported from Telegram-iOS's PollCreator (question, options, anonymous /
// multiple-answers / quiz settings) and rendered with the WeUI sheet vocabulary.
// WeChat itself has no native poll composer, so the flow follows the official client.

import SwiftUI

/// Auto-close choices; TDLib takes one `open_period` value at creation.
enum PollDuration: Int, CaseIterable, Identifiable {
    case never, hour, day, threeDays, week, custom
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .never: return "不限期"
        case .hour: return "1 小时"
        case .day: return "1 天"
        case .threeDays: return "3 天"
        case .week: return "1 周"
        case .custom: return "自定义"
        }
    }
    var seconds: Int32 {
        switch self {
        case .never, .custom: return 0
        case .hour: return 3_600
        case .day: return 86_400
        case .threeDays: return 259_200
        case .week: return 604_800
        }
    }
}

/// The editable state behind `PollComposerSheet`; converted to `inputMessagePoll` on send.
struct PollDraft: Equatable {
    var question = ""
    var options: [String] = ["", ""]
    var isAnonymous = true
    var allowsMultiple = false
    var allowsRevoting = true
    var shuffleOptions = false
    var hideResultsUntilCloses = false
    var membersOnly = false
    var duration: PollDuration = .never
    var customCloseDate: Date?
    var countries: [String] = []
    var isQuiz = false
    var correctOptionIndex = 0

    static let maximumOptions = 10
    static let maximumCountries = 30

    var trimmedQuestion: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedOptions: [String] {
        options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    var hasDeadline: Bool {
        duration == .custom ? customCloseDate != nil : duration != .never
    }
    /// Telegram requires a non-empty question, two options and a future custom close date.
    var canSend: Bool {
        !trimmedQuestion.isEmpty && trimmedOptions.count >= 2
            && !(isQuiz && correctOptionIndex >= trimmedOptions.count)
            && (duration != .custom || (customCloseDate ?? .distantPast) > Date().addingTimeInterval(60))
    }
}

/// Poll deadlines use the app's Chinese locale even when the device language is English.
private func pollCloseDateLabel(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        ? "M月d日 HH:mm" : "yyyy年M月d日 HH:mm"
    return formatter.string(from: date)
}

/// WeChat-style sheet for creating a poll; the fields mirror Telegram's PollCreator.
struct PollComposerSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    var topicID: Int32? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var draft = PollDraft()
    @State private var showCloseDatePicker = false
    @State private var showCountryPicker = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable { case question, option(Int) }

    /// TDLib allows the one-day membership restriction for channel polls only.
    private var isChannel: Bool { store.chat(by: chatID)?.isChannel == true }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "发起投票", leadingTitle: "取消",
                              actionTitle: "发送", actionEnabled: draft.canSend) {
                store.sendPoll(draft, to: chatID, topicID: topicID)
                dismiss()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        questionSection
                        optionsSection
                        settingsSection.id("poll-settings")
                        if draft.isQuiz { correctAnswerSection }
                        Text("投票发出后不可转为普通消息；匿名投票不会公开投票人；设置有效期后，投票到期会自动结束。")
                            .font(.system(size: 12))
                            .foregroundStyle(WeColors.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 24)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                #if DEBUG
                .onAppear {
                    let arguments = ProcessInfo.processInfo.arguments
                    if arguments.contains("-WegramPreviewPollAdvanced") {
                        draft.question = "下次聚会去哪里？"
                        draft.options = ["火锅", "烧烤", "日料"]
                        draft.duration = .custom
                        draft.customCloseDate = Date().addingTimeInterval(2 * 86_400)
                        draft.countries = ["CN", "SG", "JP"]
                        draft.shuffleOptions = true
                        draft.hideResultsUntilCloses = true
                        draft.membersOnly = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            proxy.scrollTo("poll-settings", anchor: .top)
                        }
                        if arguments.contains("-WegramPreviewPollCountries") {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { showCountryPicker = true }
                        }
                        if arguments.contains("-WegramPreviewPollDate") {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { showCloseDatePicker = true }
                        }
                        return
                    }
                    guard arguments.contains("-WegramPreviewPollSettings") else { return }
                    draft.question = "下次聚会去哪里？"
                    draft.options = ["火锅", "烧烤", "日料"]
                    draft.shuffleOptions = true
                    draft.duration = .day
                    draft.hideResultsUntilCloses = true
                    draft.membersOnly = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        proxy.scrollTo("poll-settings", anchor: .top)
                    }
                }
                #endif
            }
        }
        .background(WeColors.canvas)
        .onAppear {
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-WegramPreviewPollSettings") || arguments.contains("-WegramPreviewPollAdvanced") { return }
            #endif
            focusedField = .question
        }
        .sheet(isPresented: $showCloseDatePicker) {
            PollCloseDatePicker(date: Binding(
                get: { draft.customCloseDate ?? Date().addingTimeInterval(86_400) },
                set: { draft.customCloseDate = $0; draft.duration = .custom }))
        }
        .sheet(isPresented: $showCountryPicker) {
            PollCountryPicker(selected: $draft.countries)
        }
    }

    private var questionSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "问题")
            VStack(spacing: 0) {
                TextField("输入投票问题", text: $draft.question, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...4)
                    .font(.system(size: 16))
                    .focused($focusedField, equals: .question)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(WeUIStyle.surface)
            }
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
        }
    }

    private var optionsSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "选项")
            VStack(spacing: 0) {
                ForEach(Array(draft.options.indices), id: \.self) { index in
                    HStack(spacing: 10) {
                        Text("\(index + 1).")
                            .font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                            .frame(width: 22, alignment: .trailing)
                        TextField("选项 \(index + 1)", text: binding(for: index))
                            .textFieldStyle(.plain)
                            .font(.system(size: 16))
                            .focused($focusedField, equals: .option(index))
                        if draft.options.count > 2 {
                            Button {
                                removeOption(index)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.system(size: 18)).foregroundStyle(Color.red.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除选项")
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(WeUIStyle.surface)
                    if index < draft.options.count - 1 {
                        WeChatSeparator(inset: 48)
                    }
                }
                if draft.options.count < PollDraft.maximumOptions {
                    WeChatSeparator(inset: 16)
                    Button {
                        draft.options.append("")
                        focusedField = .option(draft.options.count - 1)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill").foregroundStyle(WeColors.green)
                            Text("添加选项").font(.system(size: 16)).foregroundStyle(WeColors.green)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16).frame(height: 48)
                        .background(WeUIStyle.surface)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                }
            }
        }
    }

    private var settingsSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "设置")
            VStack(spacing: 0) {
                settingToggle("匿名投票",
                              detail: draft.isQuiz || isChannel
                              ? (isChannel ? "频道投票固定匿名" : "测验投票固定匿名") : "不显示投票人",
                              isOn: $draft.isAnonymous, enabled: !(draft.isQuiz || isChannel))
                WeChatSeparator(inset: 16)
                settingToggle("允许改票", detail: "参与者可重新选择答案", isOn: $draft.allowsRevoting)
                WeChatSeparator(inset: 16)
                settingToggle("允许多选", detail: "参与者可选择多个选项",
                              isOn: $draft.allowsMultiple, enabled: !draft.isQuiz)
                WeChatSeparator(inset: 16)
                settingToggle("测验模式", detail: "设置正确答案，答错时提示", isOn: $draft.isQuiz)
                WeChatSeparator(inset: 16)
                settingToggle("打乱选项", detail: "每位参与者看到固定的随机顺序", isOn: $draft.shuffleOptions)
                WeChatSeparator(inset: 16)
                settingToggle("隐藏结果", detail: draft.hasDeadline
                              ? "投票结束前不显示统计结果" : "设置有效期或截止时间后，可在投票结束时显示结果",
                              isOn: $draft.hideResultsUntilCloses, enabled: draft.hasDeadline)
                if isChannel {
                    WeChatSeparator(inset: 16)
                    settingToggle("仅限群成员", detail: "加入超过 1 天的成员才能投票",
                                  isOn: $draft.membersOnly)
                    WeChatSeparator(inset: 16)
                    settingDetailRow("限定国家/地区",
                                     detail: "仅所选国家的用户可投票，最多 \(PollDraft.maximumCountries) 个",
                                     value: draft.countries.isEmpty ? "所有国家/地区" : "\(draft.countries.count) 个国家/地区") {
                        showCountryPicker = true
                    }
                }
                WeChatSeparator(inset: 16)
                durationRow
            }
        }
        .onChange(of: draft.isQuiz) { _, isQuiz in
            if isQuiz { draft.isAnonymous = true }
        }
        .onChange(of: draft.duration) { _, duration in
            if duration == .never { draft.hideResultsUntilCloses = false }
            if duration != .custom { draft.customCloseDate = nil }
        }
    }

    private func settingToggle(_ title: String, detail: String, isOn: Binding<Bool>,
                               enabled: Bool = true) -> some View {
        Toggle(isOn: isOn) {
            settingLabel(title, detail: detail)
        }
        .tint(WeColors.green)
        .disabled(!enabled)
        .padding(.horizontal, 16).frame(height: 52)
        .background(WeUIStyle.surface)
        .opacity(enabled ? 1 : 0.5)
    }

    private var durationDetail: String {
        switch draft.duration {
        case .never: return "不会自动结束"
        case .custom:
            guard let date = draft.customCloseDate else { return "请选择截止时间" }
            return "截止 \(pollCloseDateLabel(date))"
        default: return "\(draft.duration.title)后自动结束"
        }
    }

    private var durationRow: some View {
        Menu {
            ForEach(PollDuration.allCases.filter { $0 != .custom }) { duration in
                Button {
                    draft.duration = duration
                } label: {
                    if draft.duration == duration {
                        Label(duration.title, systemImage: "checkmark")
                    } else {
                        Text(duration.title)
                    }
                }
            }
            Divider()
            Button {
                showCloseDatePicker = true
            } label: {
                Label(draft.duration == .custom ? "调整截止时间…" : "自定义截止时间…",
                      systemImage: "calendar")
            }
        } label: {
            HStack(spacing: 12) {
                settingLabel("投票有效期", detail: durationDetail)
                Spacer(minLength: 8)
                Text(draft.duration == .custom ? "自定义" : draft.duration.title)
                    .font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(WeColors.secondary.opacity(0.6))
            }
            .padding(.horizontal, 16).frame(height: 52)
            .background(WeUIStyle.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func settingDetailRow(_ title: String, detail: String, value: String,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                settingLabel(title, detail: detail)
                Spacer(minLength: 8)
                Text(value)
                    .font(.system(size: 15)).foregroundStyle(WeColors.secondary).lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(WeColors.secondary.opacity(0.6))
            }
            .padding(.horizontal, 16).frame(height: 52)
            .background(WeUIStyle.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var correctAnswerSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "正确答案")
            VStack(spacing: 0) {
                ForEach(Array(draft.options.indices), id: \.self) { index in
                    Button {
                        draft.correctOptionIndex = index
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: draft.correctOptionIndex == index ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 18))
                                .foregroundStyle(draft.correctOptionIndex == index ? WeColors.green : WeColors.secondary)
                            Text(draft.options[index].isEmpty ? "选项 \(index + 1)" : draft.options[index])
                                .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16).frame(height: 48)
                        .background(WeUIStyle.surface)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    if index < draft.options.count - 1 { WeChatSeparator(inset: 44) }
                }
            }
        }
    }

    private func settingLabel(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Text(detail).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
        }
    }

    private func binding(for index: Int) -> Binding<String> {
        Binding(get: { index < draft.options.count ? draft.options[index] : "" },
                set: { if index < draft.options.count { draft.options[index] = $0 } })
    }

    private func removeOption(_ index: Int) {
        guard draft.options.count > 2, index < draft.options.count else { return }
        draft.options.remove(at: index)
        if draft.correctOptionIndex >= draft.options.count { draft.correctOptionIndex = 0 }
    }
}

/// Picks an exact auto-close date; TDLib accepts either open_period or close_date.
private struct PollCloseDatePicker: View {
    @Binding var date: Date
    @State private var draftDate: Date
    @Environment(\.dismiss) private var dismiss

    init(date: Binding<Date>) {
        _date = date
        let lower = Date().addingTimeInterval(300)
        let upper = Date().addingTimeInterval(30 * 86_400)
        _draftDate = State(initialValue: min(max(date.wrappedValue, lower), upper))
    }

    private var range: ClosedRange<Date> {
        Date().addingTimeInterval(300)...Date().addingTimeInterval(30 * 86_400)
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "截止时间", leadingTitle: "取消", actionTitle: "完成") {
                date = draftDate
                dismiss()
            }
            Text("投票将在所选时间自动结束，最长 30 天。")
                .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(WeUIStyle.surface)
            DatePicker("", selection: $draftDate, in: range,
                       displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(WeUIStyle.surface)
            Spacer(minLength: 0)
        }
        .background(WeUIStyle.background)
        .presentationDetents([.height(360)])
    }
}

private struct PollCountry: Identifiable {
    let code: String
    let name: String
    var id: String { code }
}

private let pollCountries: [PollCountry] = {
    let locale = Locale(identifier: "zh_Hans_CN")
    // isoRegions also carries currency unions and exceptionally reserved codes
    // that the poll API doesn't accept; keep ISO 3166-1 countries plus Kosovo.
    let excluded: Set<String> = ["ZZ", "EU", "EZ", "UN", "QO",
                                 "AC", "CP", "DG", "EA", "IC", "TA", "CQ"]
    return Locale.Region.isoRegions
        .map(\.identifier)
        .filter { $0.count == 2 && $0.allSatisfy { $0.isLetter } && !excluded.contains($0) }
        .compactMap { code in
            guard let name = locale.localizedString(forRegionCode: code) else { return nil }
            return PollCountry(code: code, name: name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}()

/// Channel-only country restriction for polls (inputMessagePoll.country_codes).
private struct PollCountryPicker: View {
    @Binding var selected: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [PollCountry] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return pollCountries }
        return pollCountries.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.code.localizedCaseInsensitiveContains(query)
        }
    }

    private var selectedCountryNames: String {
        selected.compactMap { code in pollCountries.first { $0.code == code }?.name }
            .joined(separator: "、")
    }

    private func toggle(_ code: String) {
        if selected.contains(code) {
            selected.removeAll { $0 == code }
        } else if selected.count < PollDraft.maximumCountries {
            selected.append(code)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "限定国家/地区", leadingTitle: "完成")
            Text("只有所选国家的用户可参与投票；不选择时所有国家/地区均可参与。")
                .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(WeUIStyle.surface)
            SearchBox(text: $query, prompt: "搜索国家或地区")
            ScrollView {
                LazyVStack(spacing: 0) {
                    if !selected.isEmpty {
                        HStack {
                            Text("已选 \(selected.count)/\(PollDraft.maximumCountries)：\(selectedCountryNames)")
                                .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                                .lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 8)
                            Button("清除全部") { selected = [] }
                                .font(.system(size: 13)).foregroundStyle(WeUIStyle.warning)
                        }
                        .padding(.horizontal, 16).frame(height: 40)
                    }
                    ForEach(filtered) { country in
                        let isSelected = selected.contains(country.code)
                        Button {
                            toggle(country.code)
                        } label: {
                            HStack(spacing: 12) {
                                Text(country.name)
                                    .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(country.code)
                                    .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(WeColors.green)
                                }
                            }
                            .padding(.horizontal, 16).frame(minHeight: 50)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        .disabled(!isSelected && selected.count >= PollDraft.maximumCountries)
                        .opacity(!isSelected && selected.count >= PollDraft.maximumCountries ? 0.4 : 1)
                    }
                    if filtered.isEmpty { EmptyState(text: "没有匹配的国家或地区") }
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
    }
}
