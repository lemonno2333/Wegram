// Channel / supergroup statistics, adapted from Telegram-iOS's ChannelStats /
// StatsController. TDLib returns a ChatStatistics object whose graphs are either
// inline JSON (statisticalGraphData) or an async token (statisticalGraphAsync) that
// must be resolved through getStatisticalGraph. Wegram parses the JSON itself and
// renders lightweight SwiftUI charts, wrapped in the WeUI cell vocabulary.

import SwiftUI
import UIKit

// MARK: - Model

/// A single statistical value with its previous value and growth rate.
struct StatsValue: Equatable {
    let value: Double
    let previousValue: Double
    let growthRate: Double

    static func from(_ raw: [String: Any]) -> StatsValue {
        StatsValue(value: raw.double("value"), previousValue: raw.double("previous_value"),
                   growthRate: raw.double("growth_rate_percentage"))
    }

    var formatted: String { Self.format(value) }

    /// "+12.3%" / "-4%" style growth label, or nil when there is nothing to compare.
    var growthText: String? {
        guard previousValue > 0 || value > 0 else { return nil }
        guard abs(growthRate) >= 0.05 else { return "持平" }
        let sign = growthRate > 0 ? "+" : "-"
        return sign + Self.trim(abs(growthRate)) + "%"
    }

    var isGrowing: Bool { growthRate > 0.05 }
    var isShrinking: Bool { growthRate < -0.05 }

    static func format(_ value: Double) -> String {
        if value.rounded() == value {
            return grouped(Int64(value))
        }
        return trim(value)
    }

    static func grouped(_ value: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func trim(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.05 { return String(Int(value.rounded())) }
        return String(format: "%.1f", value)
    }
}

/// A parsed Telegram statistics graph (the JSON payload of statisticalGraphData).
struct StatsChart: Equatable {
    struct Series: Equatable {
        let name: String
        let values: [Double]
        let colorHex: String
        let type: String
    }

    let labels: [String]
    let series: [Series]
    let xLabel: String
    let yLabel: String

    private static let palette = ["#3B82F6", "#F97316", "#10B981", "#8B5CF6", "#EF4444", "#0EA5E9"]

    var isBarChart: Bool { series.contains { $0.type.lowercased().contains("bar") } }
    var isStacked: Bool { series.contains { $0.type.lowercased().contains("stacked") } }
    var count: Int { labels.count }

    func color(for series: Series) -> Color { Color(hex: series.colorHex) }

    /// A short, human label for the x value at an index (dates are compacted).
    func label(at index: Int) -> String {
        guard index >= 0 && index < labels.count else { return "" }
        let raw = labels[index]
        if let date = Self.date(from: raw) {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M/d"
            return formatter.string(from: date)
        }
        return raw
    }

    private static func date(from raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if let stamp = Double(trimmed), stamp > 1_000_000_000 {
            return Date(timeIntervalSince1970: stamp)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        if let date = formatter.date(from: trimmed) { return date }
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: trimmed)
    }

    static func parse(_ json: String) -> StatsChart? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let columns = object["columns"] as? [[Any]], columns.count >= 2 else { return nil }
        let labels = columns[0].map(Self.stringValue)
        guard labels.count >= 2 else { return nil }
        let types = object["types"] as? [String: String] ?? [:]
        let names = object["names"] as? [String: String] ?? [:]
        let colors = object["colors"] as? [String: String] ?? [:]
        var series: [Series] = []
        for index in 1..<columns.count {
            let key = "y\(index - 1)"
            let values = columns[index].map(Self.doubleValue)
            guard values.count == labels.count else { continue }
            series.append(Series(name: names[key] ?? "", values: values,
                                 colorHex: colors[key] ?? palette[(index - 1) % palette.count],
                                 type: types[key] ?? "line"))
        }
        guard !series.isEmpty else { return nil }
        return StatsChart(labels: labels, series: series,
                          xLabel: object["x_label"] as? String ?? "",
                          yLabel: object["y_label"] as? String ?? "")
    }

    private static func doubleValue(_ any: Any) -> Double {
        if let number = any as? NSNumber { return number.doubleValue }
        if let string = any as? String { return Double(string) ?? 0 }
        return 0
    }

    private static func stringValue(_ any: Any) -> String {
        if let string = any as? String { return string }
        if let number = any as? NSNumber { return number.stringValue }
        return ""
    }
}

/// The async / inline state of one graph returned inside ChatStatistics.
enum StatsGraphState: Equatable {
    case loading(String)
    case chart(StatsChart)
    case error(String)
    case empty

    static func from(_ raw: [String: Any]) -> StatsGraphState {
        switch raw.string("@type") {
        case "statisticalGraphData":
            if let chart = StatsChart.parse(raw.string("json_data")) { return .chart(chart) }
            return .empty
        case "statisticalGraphAsync":
            let token = raw.string("token")
            return token.isEmpty ? .empty : .loading(token)
        case "statisticalGraphError":
            let message = raw.string("error_message")
            return .error(message.isEmpty ? "图表不可用" : message)
        default:
            return .empty
        }
    }
}

struct StatsTopSender: Equatable {
    let userID: Int64
    let messageCount: Int
    let averageCharacterCount: Int
}

struct StatsTopAdmin: Equatable {
    let userID: Int64
    let deletedCount: Int
    let bannedCount: Int
    let restrictedCount: Int
}

struct StatsTopInviter: Equatable {
    let userID: Int64
    let addedCount: Int
}

struct StatsRecentInteraction: Equatable {
    let title: String
    let viewCount: Int
    let forwardCount: Int
    let reactionCount: Int
}

/// A parsed ChatStatistics (supergroup or channel variant).
struct ChatStatisticsData: Equatable {
    enum Kind: Equatable { case supergroup, channel }

    struct ValueRow: Equatable {
        let title: String
        let symbol: String
        let value: StatsValue
    }

    struct GraphSection: Equatable, Identifiable {
        let key: String
        let title: String
        var state: StatsGraphState
        var id: String { key }
    }

    let kind: Kind
    let startDate: Date
    let endDate: Date
    let values: [ValueRow]
    var graphs: [GraphSection]
    let topSenders: [StatsTopSender]
    let topAdministrators: [StatsTopAdmin]
    let topInviters: [StatsTopInviter]
    let recentInteractions: [StatsRecentInteraction]
    /// For channels: the share of members with notifications enabled (0–100).
    let notificationsPercentage: Double

    var periodText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日"
        return "\(formatter.string(from: startDate)) - \(formatter.string(from: endDate))"
    }

    static func from(_ raw: [String: Any]) -> ChatStatisticsData? {
        let type = raw.string("@type")
        let period = raw.object("period")
        let start = Date(timeIntervalSince1970: TimeInterval(period.int("start_date")))
        let end = Date(timeIntervalSince1970: TimeInterval(period.int("end_date")))

        func valueRow(_ title: String, _ symbol: String, _ key: String) -> ValueRow {
            ValueRow(title: title, symbol: symbol, value: StatsValue.from(raw.object(key)))
        }

        switch type {
        case "chatStatisticsSupergroup":
            let graphs: [GraphSection] = [
                ("member_count_graph", "成员数量"),
                ("join_graph", "加入与退出"),
                ("join_by_source_graph", "加入来源"),
                ("language_graph", "语言分布"),
                ("message_content_graph", "消息类型"),
                ("action_graph", "管理操作"),
                ("day_graph", "按小时浏览"),
                ("week_graph", "按星期浏览")
            ].map { GraphSection(key: $0.0, title: $0.1, state: StatsGraphState.from(raw.object($0.0))) }
            let senders = raw.array("top_senders").compactMap { value -> StatsTopSender? in
                guard let item = value as? [String: Any] else { return nil }
                return StatsTopSender(userID: item.object("user_id").int64("user_id"),
                                      messageCount: item.int("sent_message_count"),
                                      averageCharacterCount: item.int("average_character_count"))
            }
            let admins = raw.array("top_administrators").compactMap { value -> StatsTopAdmin? in
                guard let item = value as? [String: Any] else { return nil }
                return StatsTopAdmin(userID: item.object("user_id").int64("user_id"),
                                     deletedCount: item.int("deleted_message_count"),
                                     bannedCount: item.int("banned_user_count"),
                                     restrictedCount: item.int("restricted_user_count"))
            }
            let inviters = raw.array("top_inviters").compactMap { value -> StatsTopInviter? in
                guard let item = value as? [String: Any] else { return nil }
                return StatsTopInviter(userID: item.object("user_id").int64("user_id"),
                                       addedCount: item.int("added_member_count"))
            }
            return ChatStatisticsData(
                kind: .supergroup, startDate: start, endDate: end,
                values: [valueRow("成员", "person.2.fill", "member_count"),
                         valueRow("消息", "bubble.left.and.bubble.right.fill", "message_count"),
                         valueRow("浏览用户", "eye.fill", "viewer_count"),
                         valueRow("发消息用户", "square.and.pencil", "sender_count")],
                graphs: graphs, topSenders: senders, topAdministrators: admins,
                topInviters: inviters, recentInteractions: [], notificationsPercentage: 0)
        case "chatStatisticsChannel":
            let graphs: [GraphSection] = [
                ("member_count_graph", "成员数量"),
                ("join_graph", "加入与退出"),
                ("mute_graph", "静音与取消静音"),
                ("view_count_by_hour_graph", "按小时浏览"),
                ("view_count_by_source_graph", "浏览来源"),
                ("join_by_source_graph", "加入来源"),
                ("language_graph", "语言分布"),
                ("message_interaction_graph", "消息互动"),
                ("message_reaction_graph", "消息回应"),
                ("story_interaction_graph", "故事互动"),
                ("story_reaction_graph", "故事回应"),
                ("instant_view_interaction_graph", "即时预览互动")
            ].map { GraphSection(key: $0.0, title: $0.1, state: StatsGraphState.from(raw.object($0.0))) }
            let interactions = raw.array("recent_interactions").compactMap { value -> StatsRecentInteraction? in
                guard let item = value as? [String: Any] else { return nil }
                let objectType = item.object("object_type")
                let title: String
                switch objectType.string("@type") {
                case "chatStatisticsObjectTypeStory": title = "故事 #\(objectType.int("story_id"))"
                default: title = "消息 #\(objectType.int64("message_id"))"
                }
                return StatsRecentInteraction(title: title, viewCount: item.int("view_count"),
                                              forwardCount: item.int("forward_count"),
                                              reactionCount: item.int("reaction_count"))
            }
            return ChatStatisticsData(
                kind: .channel, startDate: start, endDate: end,
                values: [valueRow("订阅者", "person.2.fill", "member_count"),
                         valueRow("平均浏览量", "eye.fill", "mean_message_view_count"),
                         valueRow("平均分享", "arrowshape.turn.up.right.fill", "mean_message_share_count"),
                         valueRow("平均回应", "heart.fill", "mean_message_reaction_count"),
                         valueRow("平均故事浏览", "play.rectangle.fill", "mean_story_view_count"),
                         valueRow("平均故事分享", "square.and.arrow.up", "mean_story_share_count"),
                         valueRow("平均故事回应", "heart.text.square.fill", "mean_story_reaction_count")],
                graphs: graphs, topSenders: [], topAdministrators: [], topInviters: [],
                recentInteractions: interactions,
                notificationsPercentage: raw.double("enabled_notifications_percentage"))
        default:
            return nil
        }
    }
}

// MARK: - Chart rendering

/// A lightweight chart renderer for Telegram statistics graphs (line / area / bar).
struct StatsChartView: View {
    let chart: StatsChart
    var height: CGFloat = 150

    /// Bar charts are anchored at zero; line charts are padded around their own range so
    /// small variations stay visible (matching the official client's chart behaviour).
    private var bounds: (min: Double, max: Double) {
        let all = chart.series.flatMap(\.values)
        var minValue = all.min() ?? 0
        var maxValue = all.max() ?? 1
        if chart.isBarChart {
            if minValue > 0 { minValue = 0 }
            if maxValue < 0 { maxValue = 0 }
        } else {
            let span = maxValue - minValue
            if span < 0.0001 {
                minValue -= 1
                maxValue += 1
            } else {
                minValue -= span * 0.12
                maxValue += span * 0.12
            }
        }
        if maxValue - minValue < 0.0001 { maxValue = minValue + 1 }
        return (minValue, maxValue)
    }

    private var axisLabels: [Int] {
        let count = chart.count
        guard count > 2 else { return Array(0..<count) }
        let steps = min(count, 5)
        return (0..<steps).map { Int((Double($0) / Double(steps - 1) * Double(count - 1)).rounded()) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(StatsValue.format(bounds.max))
                        .font(.system(size: 10)).foregroundStyle(WeColors.secondary)
                    Spacer(minLength: 0)
                    Text(StatsValue.format(bounds.min))
                        .font(.system(size: 10)).foregroundStyle(WeColors.secondary)
                }
                .frame(width: 40, alignment: .trailing)
                GeometryReader { geo in
                    let size = geo.size
                    ZStack {
                        gridLines(size: size)
                        if chart.isBarChart {
                            bars(size: size)
                        } else {
                            lines(size: size)
                        }
                    }
                }
                .frame(height: height)
            }
            .frame(height: height)
            if chart.count > 1 {
                HStack(spacing: 0) {
                    ForEach(Array(axisLabels.enumerated()), id: \.offset) { _, index in
                        Text(chart.label(at: index))
                            .font(.system(size: 10)).foregroundStyle(WeColors.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.leading, 46)
            }
            if chart.series.contains(where: { !$0.name.isEmpty }) {
                legend
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(Array(chart.series.enumerated()), id: \.offset) { _, series in
                if !series.name.isEmpty {
                    HStack(spacing: 5) {
                        Circle().fill(chart.color(for: series)).frame(width: 8, height: 8)
                        Text(series.name).font(.system(size: 11)).foregroundStyle(WeColors.secondary)
                    }
                }
            }
        }
    }

    private func y(_ value: Double, _ size: CGSize) -> CGFloat {
        let (minValue, maxValue) = bounds
        let ratio = (value - minValue) / (maxValue - minValue)
        return size.height - CGFloat(ratio) * size.height
    }

    private func x(_ index: Int, _ size: CGSize) -> CGFloat {
        guard chart.count > 1 else { return size.width / 2 }
        return CGFloat(index) / CGFloat(chart.count - 1) * size.width
    }

    private func gridLines(size: CGSize) -> some View {
        Path { path in
            for step in 0...3 {
                let lineY = size.height * CGFloat(step) / 3
                path.move(to: CGPoint(x: 0, y: lineY))
                path.addLine(to: CGPoint(x: size.width, y: lineY))
            }
        }
        .stroke(WeUIStyle.separator, lineWidth: 0.5)
    }

    private func lines(size: CGSize) -> some View {
        ZStack {
            ForEach(Array(chart.series.enumerated()), id: \.offset) { index, series in
                let color = chart.color(for: series)
                if index == 0 && (series.type.lowercased().contains("area") || chart.series.count == 1) {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: size.height))
                        for i in series.values.indices {
                            path.addLine(to: CGPoint(x: x(i, size), y: y(series.values[i], size)))
                        }
                        path.addLine(to: CGPoint(x: size.width, y: size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.02)],
                                         startPoint: .top, endPoint: .bottom))
                }
                Path { path in
                    for i in series.values.indices {
                        let point = CGPoint(x: x(i, size), y: y(series.values[i], size))
                        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
            }
        }
    }

    private func bars(size: CGSize) -> some View {
        let seriesCount = max(chart.series.count, 1)
        let slot = size.width / CGFloat(max(chart.count, 1))
        let groupWidth = slot * 0.66
        let barWidth = groupWidth / CGFloat(seriesCount)
        let zeroY = y(0, size)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(chart.series.enumerated()), id: \.offset) { seriesIndex, series in
                let color = chart.color(for: series)
                ForEach(series.values.indices, id: \.self) { i in
                    let value = series.values[i]
                    let top = min(y(value, size), zeroY)
                    let barHeight = max(abs(y(value, size) - zeroY), 1)
                    let originX = CGFloat(i) * slot + (slot - groupWidth) / 2 + CGFloat(seriesIndex) * barWidth
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color)
                        .frame(width: max(barWidth - 1.5, 1), height: barHeight)
                        .offset(x: originX, y: top)
                }
            }
        }
    }
}

// MARK: - Page

/// Channel / supergroup statistics page, opened from the chat details.
struct ChatStatisticsView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let chat: ChatItem?

    private var data: ChatStatisticsData? { store.chatStatistics[chatID] }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "统计")
            ScrollView {
                VStack(spacing: 10) {
                    if let data {
                        periodCard(data)
                        if data.kind == .channel && data.notificationsPercentage > 0 {
                            notificationCard(data)
                        }
                        valuesSection(data)
                        graphsSection(data)
                        topSendersSection(data)
                        topAdminsSection(data)
                        topInvitersSection(data)
                        interactionsSection(data)
                    } else if store.chatStatisticsLoading.contains(chatID) {
                        ProgressView().padding(.top, 80)
                    } else if let error = store.chatStatisticsError[chatID] {
                        EmptyState(text: error)
                    } else {
                        EmptyState(text: "暂无统计数据")
                    }
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadChatStatistics(chatID: chatID) }
        .refreshable { store.loadChatStatistics(chatID: chatID, force: true) }
    }

    private func periodCard(_ data: ChatStatisticsData) -> some View {
        VStack(spacing: 6) {
            Image(systemName: data.kind == .channel ? "megaphone.fill" : "person.3.fill")
                .font(.system(size: 26)).foregroundStyle(WeColors.green)
            Text(chat?.title ?? (data.kind == .channel ? "频道统计" : "群组统计"))
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
            Text("统计周期：\(data.periodText)")
                .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(WeUIStyle.surface)
    }

    private func notificationCard(_ data: ChatStatisticsData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("通知开启比例").font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                Spacer(minLength: 0)
                Text(String(format: "%.1f%%", data.notificationsPercentage))
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(WeColors.green)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(WeColors.canvas)
                    Capsule().fill(WeColors.green)
                        .frame(width: geo.size.width * CGFloat(min(max(data.notificationsPercentage, 0), 100) / 100))
                }
            }
            .frame(height: 8)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(WeUIStyle.surface)
    }

    private func valuesSection(_ data: ChatStatisticsData) -> some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "概览")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 1), GridItem(.flexible(), spacing: 1)], spacing: 1) {
                ForEach(Array(data.values.enumerated()), id: \.offset) { _, row in
                    valueTile(row)
                }
                if data.values.count % 2 == 1 { WeUIStyle.surface }
            }
            .background(WeUIStyle.separator)
        }
    }

    private func valueTile(_ row: ChatStatisticsData.ValueRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: row.symbol).font(.system(size: 13)).foregroundStyle(WeColors.green)
                Text(row.title).font(.system(size: 13)).foregroundStyle(WeColors.secondary)
            }
            Text(row.value.formatted)
                .font(.system(size: 24, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
            if let growth = row.value.growthText {
                Text(growth)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(row.value.isShrinking ? WeUIStyle.warning
                                     : (row.value.isGrowing ? WeColors.green : WeColors.secondary))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(WeUIStyle.surface)
    }

    @ViewBuilder
    private func graphsSection(_ data: ChatStatisticsData) -> some View {
        ForEach(data.graphs) { graph in
            switch graph.state {
            case .chart(let chart):
                VStack(alignment: .leading, spacing: 12) {
                    Text(graph.title).font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                    StatsChartView(chart: chart)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WeUIStyle.surface)
            case .loading:
                HStack(spacing: 10) {
                    Text(graph.title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                    Spacer(minLength: 0)
                    ProgressView()
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(WeUIStyle.surface)
            case .error(let message):
                VStack(alignment: .leading, spacing: 4) {
                    Text(graph.title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                    Text(message).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WeUIStyle.surface)
            case .empty:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func topSendersSection(_ data: ChatStatisticsData) -> some View {
        if !data.topSenders.isEmpty {
            VStack(spacing: 0) {
                WeChatSectionHeader(title: "活跃成员（近一周）")
                ForEach(Array(data.topSenders.enumerated()), id: \.offset) { _, sender in
                    HStack(spacing: 12) {
                        Avatar(name: store.userNames[sender.userID] ?? "用户", group: false, size: 40,
                               photoPath: store.userAvatarPaths[sender.userID])
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.userNames[sender.userID] ?? "用户 \(sender.userID)")
                                .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                            if sender.averageCharacterCount > 0 {
                                Text("平均 \(sender.averageCharacterCount) 字")
                                    .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        Text("\(StatsValue.grouped(Int64(sender.messageCount))) 条")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(WeColors.green)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 60).background(WeUIStyle.surface)
                    .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
                }
            }
        }
    }

    @ViewBuilder
    private func topAdminsSection(_ data: ChatStatisticsData) -> some View {
        if !data.topAdministrators.isEmpty {
            VStack(spacing: 0) {
                WeChatSectionHeader(title: "活跃管理员（近一周）")
                ForEach(Array(data.topAdministrators.enumerated()), id: \.offset) { _, admin in
                    HStack(spacing: 12) {
                        Avatar(name: store.userNames[admin.userID] ?? "管理员", group: false, size: 40,
                               photoPath: store.userAvatarPaths[admin.userID])
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.userNames[admin.userID] ?? "管理员 \(admin.userID)")
                                .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                            Text("删除 \(admin.deletedCount) · 封禁 \(admin.bannedCount) · 限制 \(admin.restrictedCount)")
                                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 60).background(WeUIStyle.surface)
                    .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
                }
            }
        }
    }

    @ViewBuilder
    private func topInvitersSection(_ data: ChatStatisticsData) -> some View {
        if !data.topInviters.isEmpty {
            VStack(spacing: 0) {
                WeChatSectionHeader(title: "邀请达人（近一周）")
                ForEach(Array(data.topInviters.enumerated()), id: \.offset) { _, inviter in
                    HStack(spacing: 12) {
                        Avatar(name: store.userNames[inviter.userID] ?? "用户", group: false, size: 40,
                               photoPath: store.userAvatarPaths[inviter.userID])
                        Text(store.userNames[inviter.userID] ?? "用户 \(inviter.userID)")
                            .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                        Spacer(minLength: 0)
                        Text("邀请 \(inviter.addedCount) 人")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(WeColors.green)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 60).background(WeUIStyle.surface)
                    .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
                }
            }
        }
    }

    @ViewBuilder
    private func interactionsSection(_ data: ChatStatisticsData) -> some View {
        if !data.recentInteractions.isEmpty {
            VStack(spacing: 0) {
                WeChatSectionHeader(title: "近期内容互动")
                ForEach(Array(data.recentInteractions.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                        HStack(spacing: 16) {
                            interactionStat("eye.fill", item.viewCount, "浏览")
                            interactionStat("arrowshape.turn.up.right.fill", item.forwardCount, "转发")
                            interactionStat("heart.fill", item.reactionCount, "回应")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 12).background(WeUIStyle.surface)
                    .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                }
            }
        }
    }

    private func interactionStat(_ symbol: String, _ value: Int, _ label: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(WeColors.secondary)
            Text("\(StatsValue.grouped(Int64(value))) \(label)")
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
        }
    }
}

// MARK: - Message statistics (getMessageStatistics / getMessagePublicForwards)

/// A statistics payload that is just a pair of graphs: an interaction graph and a
/// reaction graph. Used by both message statistics (getMessageStatistics) and story
/// statistics (getStoryStatistics); each graph may arrive inline or as an async token
/// resolved through getStatisticalGraph.
struct GraphPairStatistics: Equatable {
    var interactionGraph: StatsGraphState
    var reactionGraph: StatsGraphState

    static func parse(_ raw: [String: Any], type: String,
                      interactionKey: String, reactionKey: String) -> GraphPairStatistics? {
        guard raw.string("@type") == type else { return nil }
        return GraphPairStatistics(interactionGraph: StatsGraphState.from(raw.object(interactionKey)),
                                   reactionGraph: StatsGraphState.from(raw.object(reactionKey)))
    }

    static func message(_ raw: [String: Any]) -> GraphPairStatistics? {
        parse(raw, type: "messageStatistics",
              interactionKey: "message_interaction_graph", reactionKey: "message_reaction_graph")
    }

    static func story(_ raw: [String: Any]) -> GraphPairStatistics? {
        parse(raw, type: "storyStatistics",
              interactionKey: "story_interaction_graph", reactionKey: "story_reaction_graph")
    }
}

/// One public forward / repost of a channel message (PublicForward).
struct PublicForwardItem: Identifiable, Equatable {
    enum Kind: Equatable { case message, story }

    let id: String
    let kind: Kind
    /// Chat that holds the forwarded copy (message) or posted the story (story).
    let chatID: Int64
    let messageID: Int64
    let storyID: Int
    let text: String
    let date: Date
    let viewCount: Int

    var destination: ForwardedContentTarget? {
        guard chatID != 0 else { return nil }
        switch kind {
        case .message:
            guard messageID > 0 else { return nil }
            return .message(chatID: chatID, messageID: messageID)
        case .story:
            guard let id = Int32(exactly: storyID), id > 0 else { return nil }
            return .story(StoryFullID(posterChatID: chatID, storyID: id))
        }
    }

    static func parse(_ raw: [String: Any]) -> PublicForwardItem? {
        switch raw.string("@type") {
        case "publicForwardMessage":
            guard let item = MessageItem.parse(raw.object("message")) else { return nil }
            return PublicForwardItem(id: "m\(item.chatID):\(item.id)", kind: .message,
                                     chatID: item.chatID, messageID: item.id, storyID: 0,
                                     text: item.previewText, date: item.date, viewCount: item.viewCount)
        case "publicForwardStory":
            let story = raw.object("story")
            let storyID = story.int("id")
            guard storyID != 0 else { return nil }
            let caption = story.object("caption").string("text")
            return PublicForwardItem(id: "s\(story.int64("poster_chat_id")):\(storyID)", kind: .story,
                                     chatID: story.int64("poster_chat_id"), messageID: 0, storyID: storyID,
                                     text: caption.isEmpty ? "故事" : caption,
                                     date: Date(timeIntervalSince1970: TimeInterval(story.int("date"))),
                                     viewCount: story.object("interaction_info").int("view_count"))
        default:
            return nil
        }
    }
}

/// Per-message statistics page (Telegram's message stats), opened from the message menu.
struct MessageStatisticsView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let messageID: Int64
    let message: MessageItem?
    @State private var selectedForward: ForwardedContentTarget?

    private var key: String { "\(chatID):\(messageID)" }
    private var data: GraphPairStatistics? { store.messageStatistics[key] }
    private var forwards: [PublicForwardItem] { store.messagePublicForwards[key] ?? [] }
    private var forwardsTotal: Int { store.messagePublicForwardsTotalCount[key] ?? forwards.count }
    private var loadingForwards: Bool { store.messagePublicForwardsLoading.contains(key) }
    private var canLoadMoreForwards: Bool { !(store.messagePublicForwardsNextOffset[key] ?? "").isEmpty }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "消息统计")
            ScrollView {
                VStack(spacing: 10) {
                    if let message { headerCard(message) }
                    if let data {
                        graphCard(title: "消息浏览与分享", state: data.interactionGraph)
                        graphCard(title: "消息回应", state: data.reactionGraph)
                    } else if store.messageStatisticsLoading.contains(key) {
                        ProgressView().padding(.top, 60)
                    } else if let error = store.messageStatisticsError[key] {
                        EmptyState(text: error)
                    } else {
                        EmptyState(text: "暂无统计数据")
                    }
                    forwardsSection
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            store.loadMessageStatistics(chatID: chatID, messageID: messageID)
            store.loadMessagePublicForwards(chatID: chatID, messageID: messageID)
        }
        .fullScreenCover(item: $selectedForward) { target in
            NavigationStack { ForwardedContentView(store: store, destination: target) }
        }
        .refreshable {
            store.loadMessageStatistics(chatID: chatID, messageID: messageID, force: true)
            store.loadMessagePublicForwards(chatID: chatID, messageID: messageID, force: true)
        }
    }

    private func headerCard(_ message: MessageItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis").font(.system(size: 18)).foregroundStyle(WeColors.green)
                Text(store.title(for: chatID))
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                Spacer(minLength: 0)
            }
            Text(message.previewText.isEmpty ? "消息" : message.previewText)
                .font(.system(size: 14)).foregroundStyle(WeUIStyle.primaryText).lineLimit(3)
            Text(Self.dateFormatter.string(from: message.date))
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)
    }

    @ViewBuilder
    private func graphCard(title: String, state: StatsGraphState) -> some View {
        switch state {
        case .chart(let chart):
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                StatsChartView(chart: chart)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)
        case .loading:
            HStack(spacing: 10) {
                Text(title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                Spacer(minLength: 0)
                ProgressView()
            }
            .padding(16).frame(maxWidth: .infinity).background(WeUIStyle.surface)
        case .error(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                Text(message).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)
        case .empty:
            EmptyView()
        }
    }

    @ViewBuilder
    private var forwardsSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: forwardsTotal > 0
                                ? "公开转发（\(StatsValue.grouped(Int64(forwardsTotal)))）" : "公开转发")
            if forwards.isEmpty {
                if loadingForwards {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24).background(WeUIStyle.surface)
                } else {
                    Text("暂无公开转发").font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 24).background(WeUIStyle.surface)
                }
            } else {
                ForEach(forwards) { item in forwardRow(item) }
                if canLoadMoreForwards {
                    Button {
                        store.loadMessagePublicForwards(chatID: chatID, messageID: messageID, loadMore: true)
                    } label: {
                        Text(loadingForwards ? "加载中…" : "加载更多")
                            .font(.system(size: 15)).foregroundStyle(WeColors.green)
                            .frame(maxWidth: .infinity).padding(.vertical, 14).background(WeUIStyle.surface)
                    }
                    .disabled(loadingForwards)
                }
            }
        }
    }

    @ViewBuilder private func forwardRow(_ item: PublicForwardItem) -> some View {
        if let destination = item.destination {
            Button { selectedForward = destination } label: { forwardRowContent(item) }
                .buttonStyle(WeUICellButtonStyle())
                .accessibilityHint(item.kind == .story ? "打开转发后的动态" : "定位转发后的消息")
        } else {
            forwardRowContent(item)
        }
    }

    private func forwardRowContent(_ item: PublicForwardItem) -> some View {
        HStack(spacing: 12) {
            Avatar(name: store.title(for: item.chatID), group: true, size: 40,
                   photoPath: store.avatarPath(for: item.chatID))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(store.title(for: item.chatID))
                        .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                    if item.kind == .story {
                        Text("故事").font(.system(size: 11)).foregroundStyle(WeColors.green)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(WeColors.green.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text(item.text).font(.system(size: 13)).foregroundStyle(WeColors.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if item.viewCount > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "eye.fill").font(.system(size: 11)).foregroundStyle(WeColors.secondary)
                    Text(StatsValue.grouped(Int64(item.viewCount)))
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                }
            }
            if item.destination != nil { WeUIAccessory().accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
        .padding(.horizontal, 16).frame(minHeight: 60).background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
    }
}

/// Per-story statistics page (Telegram's story stats), opened from the story viewer menu.
struct StoryStatisticsView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let storyID: Int
    let date: Date?

    private var key: String { "\(chatID):\(storyID)" }
    private var data: GraphPairStatistics? { store.storyStatistics[key] }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "动态统计")
            ScrollView {
                VStack(spacing: 10) {
                    headerCard
                    if let data {
                        graphCard(title: "动态浏览与分享", state: data.interactionGraph)
                        graphCard(title: "动态回应", state: data.reactionGraph)
                    } else if store.storyStatisticsLoading.contains(key) {
                        ProgressView().padding(.top, 60)
                    } else if let error = store.storyStatisticsError[key] {
                        EmptyState(text: error)
                    } else {
                        EmptyState(text: "暂无统计数据")
                    }
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadStoryStatistics(chatID: chatID, storyID: storyID) }
        .refreshable { store.loadStoryStatistics(chatID: chatID, storyID: storyID, force: true) }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis").font(.system(size: 18)).foregroundStyle(WeColors.green)
                Text(store.title(for: chatID))
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                Spacer(minLength: 0)
            }
            Text("动态 #\(storyID)")
                .font(.system(size: 14)).foregroundStyle(WeUIStyle.primaryText)
            if let date {
                Text(Self.dateFormatter.string(from: date))
                    .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)
    }

    @ViewBuilder
    private func graphCard(title: String, state: StatsGraphState) -> some View {
        switch state {
        case .chart(let chart):
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                StatsChartView(chart: chart)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)
        case .loading:
            HStack(spacing: 10) {
                Text(title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                Spacer(minLength: 0)
                ProgressView()
            }
            .padding(16).frame(maxWidth: .infinity).background(WeUIStyle.surface)
        case .error(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                Text(message).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)
        case .empty:
            EmptyView()
        }
    }
}

/// Poll vote statistics page (Telegram's poll stats), opened from a poll message's menu.
struct PollVoteStatisticsView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let messageID: Int64
    let question: String?

    private var key: String { "\(chatID):\(messageID)" }
    private var state: StatsGraphState { store.pollVoteStatistics[key] ?? .empty }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "投票统计")
            ScrollView {
                VStack(spacing: 10) {
                    if let question, !question.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: "chart.bar.xaxis").font(.system(size: 18))
                                    .foregroundStyle(WeColors.green)
                                Text(store.title(for: chatID))
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            Text(question).font(.system(size: 14)).foregroundStyle(WeUIStyle.primaryText).lineLimit(3)
                        }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)
                    }
                    graphCard
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadPollVoteStatistics(chatID: chatID, messageID: messageID) }
        .refreshable { store.loadPollVoteStatistics(chatID: chatID, messageID: messageID, force: true) }
    }

    @ViewBuilder
    private var graphCard: some View {
        switch state {
        case .chart(let chart):
            VStack(alignment: .leading, spacing: 12) {
                Text("投票分布").font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                StatsChartView(chart: chart)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)
        case .loading:
            HStack(spacing: 10) {
                Text("投票分布").font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                Spacer(minLength: 0)
                ProgressView()
            }
            .padding(16).frame(maxWidth: .infinity).background(WeUIStyle.surface)
        case .error(let message):
            EmptyState(text: message)
        case .empty:
            if store.pollVoteStatisticsLoading.contains(key) {
                ProgressView().padding(.top, 60)
            } else if let error = store.pollVoteStatisticsError[key] {
                EmptyState(text: error)
            } else {
                EmptyState(text: "暂无投票统计")
            }
        }
    }
}

extension Color {
    /// Builds a Color from a "#RRGGBB" / "RRGGBB" hex string, falling back to green.
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased()
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            self = WeColors.green
            return
        }
        self = Color(red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}

// MARK: - Chat boost management

/// Read-only operations; applying or replacing a boost requires a separate explicit confirmation flow.
enum ChatBoostReadOperation {
    case status
    case slots
    case giveawayLimit(GiveawayLimitKind)
    case giveawayChat(String)
    case boosts(onlyGiftCodes: Bool, offset: String)
    case features
    case levelFeatures(Int)
    case link
}

/// Telegram's slot identifiers are int32; zero is a valid identifier.
struct ChatBoostSlotData: Identifiable, Equatable {
    let id: Int
    let chatID: Int64
    let startDate: Int64
    let expirationDate: Int64
    let cooldownUntilDate: Int64

    func canApply(to chatID: Int64, at date: Date) -> Bool {
        self.chatID != chatID && Double(expirationDate) > date.timeIntervalSince1970
            && Double(cooldownUntilDate) <= date.timeIntervalSince1970
    }

    static func parseList(_ raw: [String: Any]) -> [ChatBoostSlotData]? {
        guard raw.string("@type") == "chatBoostSlots", let rows = raw["slots"] as? [[String: Any]] else { return nil }
        var seen = Set<Int>()
        var result: [ChatBoostSlotData] = []
        for row in rows {
            let id = row.int("slot_id")
            guard row.string("@type") == "chatBoostSlot", row["slot_id"] != nil,
                  id >= 0, Int32(exactly: id) != nil, seen.insert(id).inserted,
                  row["currently_boosted_chat_id"] != nil, row.int64("expiration_date") > 0 else { return nil }
            result.append(ChatBoostSlotData(id: id, chatID: row.int64("currently_boosted_chat_id"),
                                            startDate: row.int64("start_date"), expirationDate: row.int64("expiration_date"),
                                            cooldownUntilDate: max(0, row.int64("cooldown_until_date"))))
        }
        return result.sorted { $0.id < $1.id }
    }
}

struct ChatBoostApplicationResult: Identifiable {
    let id = UUID()
    let chatID: Int64
    let succeeded: Bool
    let message: String
}

private struct ChatBoostConfirmation: Identifiable {
    let id = UUID()
    let slots: [ChatBoostSlotData]
}

/// Slot selection and transfer warnings follow Telegram's ReplaceBoostScreen. The page
/// shell, grouped rows and separators reuse Wegram's WeUI / SwiftUI-WeChat components.
struct ChatBoostAllocationView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @Environment(\.dismiss) private var dismiss
    @State private var slots: [ChatBoostSlotData]?
    @State private var selected = Set<Int>()
    @State private var loading = false
    @State private var error: String?
    @State private var notice: ChatBoostApplicationResult?
    @State private var token: String?
    @State private var loadID: UUID?
    @State private var confirmation: ChatBoostConfirmation?

    private var isSubmitting: Bool { store.chatBoostApplyingChatID != nil }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "选择助推名额", trailingSymbol: error == nil && !loading && !isSubmitting ? "arrow.clockwise" : nil,
                       trailingLabel: "刷新名额") {
                loadSlots()
            }
            TimelineView(.periodic(from: .now, by: 15)) { context in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        intro
                        if let notice {
                            Text(notice.message)
                                .font(.subheadline)
                                .foregroundStyle(notice.succeeded ? WeUIStyle.link : WeUIStyle.warning)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                                .accessibilityElement(children: .combine)
                        }
                        if loading {
                            ProgressView("正在读取助推名额").padding(28)
                        } else if let error {
                            VStack(spacing: 8) {
                                Text(error).font(.subheadline).foregroundStyle(WeUIStyle.warning)
                                Button("重试") { loadSlots() }.frame(minHeight: 44).disabled(isSubmitting)
                            }
                            .padding(20).frame(maxWidth: .infinity)
                        } else if let slots {
                            if slots.isEmpty {
                                emptySlots
                            } else {
                                slotSection("可用名额", items: slots.filter { $0.chatID == 0 }, date: context.date)
                                slotSection("转移其他聊天的助推", items: slots.filter { $0.chatID != 0 && $0.chatID != chatID }, date: context.date)
                                slotSection("已用于这里", items: slots.filter { $0.chatID == chatID }, date: context.date)
                            }
                        }
                    }
                    .padding(.bottom, 20)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { submitBar(date: context.date) }
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            if store.chatBoostApplicationResult?.chatID == chatID { notice = store.chatBoostApplicationResult }
            loadSlots()
        }
        .onDisappear { cancelLoading() }
        .onChange(of: store.chatBoostApplicationResult?.id) { _, _ in
            guard let result = store.chatBoostApplicationResult else { return }
            if result.chatID == chatID { notice = result }
            // A failed or partially confirmed response must also be reconciled from TDLib.
            selected.removeAll()
            confirmation = nil
            loadSlots()
        }
        .onChange(of: store.chatBoostApplyingChatID) { _, target in
            if target != nil { confirmation = nil }
        }
        .onChange(of: store.myUserID) { _, _ in clearAndDismiss() }
        .onChange(of: store.stage) { _, stage in if stage != .ready { clearAndDismiss() } }
        .sheet(item: $confirmation) { item in
            ChatBoostConfirmationSheet(store: store, chatID: chatID, slots: item.slots) {
                confirmation = nil
                store.applyChatBoosts(chatID: chatID, confirmedSlots: item.slots)
            }
        }
    }

    private var intro: some View {
        VStack(spacing: 12) {
            Image(systemName: "bolt.fill").font(.system(size: 32)).foregroundStyle(.purple).accessibilityHidden(true)
            Text(store.title(for: chatID)).font(.headline).multilineTextAlignment(.center)
            Text("选择要使用的名额。转移助推会减少原频道或群组的助推数，并可能影响其等级与已解锁功能。")
                .font(.subheadline).foregroundStyle(WeUIStyle.secondaryText).multilineTextAlignment(.center)
        }
        .padding(20).frame(maxWidth: .infinity).background(WeUIStyle.surface)
    }

    private var emptySlots: some View {
        VStack(spacing: 12) {
            Text("当前没有可用的助推名额")
            Text("助推名额由 Telegram 分配，以当前账号实际返回的名额为准。")
                .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
            if !store.isPremium {
                NavigationLink { PremiumView(store: store) } label: {
                    Text("了解 Telegram Premium").frame(minHeight: 44)
                }
            }
        }
        .multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func slotSection(_ title: String, items: [ChatBoostSlotData], date: Date) -> some View {
        if !items.isEmpty {
            WeChatSectionHeader(title: title)
            ForEach(items) { slot in
                let eligible = slot.canApply(to: chatID, at: date)
                Button {
                    guard eligible, !isSubmitting else { return }
                    if !selected.insert(slot.id).inserted { selected.remove(slot.id) }
                } label: {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: selected.contains(slot.id) && eligible ? "checkmark.circle.fill" :
                                (slot.chatID == chatID ? "checkmark.seal.fill" : "circle"))
                            .font(.system(size: 24)).foregroundStyle(eligible || slot.chatID == chatID ? Color.purple : WeUIStyle.tertiaryText)
                            .frame(width: 28).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(slot.chatID == 0 ? "未使用的名额" : sourceTitle(slot.chatID)).font(.body)
                                .foregroundStyle(WeUIStyle.primaryText)
                            Text("名额 #\(slot.id) · 到期：\(formatted(slot.expirationDate))")
                                .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                            if Double(slot.expirationDate) <= date.timeIntervalSince1970 {
                                Text("已到期，请刷新名额").font(.footnote).foregroundStyle(WeUIStyle.warning)
                            } else if slot.chatID == chatID {
                                Text("已为这里助推").font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                            } else if Double(slot.cooldownUntilDate) > date.timeIntervalSince1970 {
                                Text("冷却中，\(formatted(slot.cooldownUntilDate))后可转移")
                                    .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                            } else if slot.chatID != 0 {
                                Text("可转移至这里").font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(16).frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                    .background(WeUIStyle.surface)
                    .overlay(alignment: .bottom) { WeChatSeparator(inset: 56) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(WeUICellButtonStyle())
                .disabled(!eligible || isSubmitting)
                .accessibilityElement(children: .combine)
                .accessibilityValue(selected.contains(slot.id) && eligible ? "已选择" : "未选择")
                .accessibilityAddTraits(selected.contains(slot.id) && eligible ? .isSelected : [])
            }
        }
    }

    private func submitBar(date: Date) -> some View {
        let chosen = (slots ?? []).filter { selected.contains($0.id) }
        let eligible = !chosen.isEmpty && chosen.count == selected.count && chosen.allSatisfy { $0.canApply(to: chatID, at: date) }
        return VStack(spacing: 8) {
            if let target = store.chatBoostApplyingChatID {
                ProgressView(target == chatID ? "正在核实名额并等待助推结果" : "正在处理另一次助推")
                    .font(.footnote)
                Text("可以返回，结果由 Telegram 确认；请勿重复提交。")
                    .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
            }
            Button {
                guard eligible, !isSubmitting else { return }
                confirmation = ChatBoostConfirmation(slots: chosen)
            } label: {
                Text(chosen.isEmpty ? "请选择助推名额" : "助推 \(chosen.count) 次")
                    .font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent).tint(.purple)
            .disabled(!eligible || isSubmitting || loading || error != nil)
        }
        .multilineTextAlignment(.center).padding(16).background(WeUIStyle.surface)
    }

    private func loadSlots() {
        cancelLoading()
        selected.removeAll(); slots = nil; error = nil; loading = true
        let id = UUID()
        loadID = id
        var completed = false
        let pending = store.requestChatBoost(.slots, chatID: chatID) { raw, message in
            completed = true
            guard loadID == id else { return }
            token = nil; loadID = nil; loading = false
            guard let raw, let parsed = ChatBoostSlotData.parseList(raw) else {
                error = message ?? "Telegram 返回的助推名额无效，请重试"; return
            }
            slots = parsed
        }
        if !completed, loadID == id { token = pending }
    }

    private func cancelLoading() {
        loadID = nil
        if let token { store.cancelChatBoostReading(token) }
        token = nil
    }

    private func clearAndDismiss() {
        cancelLoading(); slots = nil; selected.removeAll(); confirmation = nil; notice = nil; dismiss()
    }

    private func sourceTitle(_ id: Int64) -> String { store.chat(by: id)?.title ?? "聊天 #\(id)" }
    private func formatted(_ timestamp: Int64) -> String {
        Date(timeIntervalSince1970: Double(timestamp)).formatted(date: .abbreviated, time: .shortened)
    }
}

private struct ChatBoostConfirmationSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let slots: [ChatBoostSlotData]
    let confirm: () -> Void

    private var transfers: [Int64: [ChatBoostSlotData]] { Dictionary(grouping: slots.filter { $0.chatID != 0 }, by: \.chatID) }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: transfers.isEmpty ? "确认助推" : "确认转移助推")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("为\(store.title(for: chatID))助推 \(slots.count) 次", systemImage: "bolt.fill")
                        .font(.headline).foregroundStyle(.purple)
                    if !transfers.isEmpty {
                        Text("以下聊天将失去对应的助推，可能降低等级并影响已解锁功能：").font(.body)
                        ForEach(transfers.keys.sorted(), id: \.self) { sourceID in
                            HStack(alignment: .firstTextBaseline) {
                                Text(store.chat(by: sourceID)?.title ?? "聊天 #\(sourceID)")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text("减少 \(transfers[sourceID]?.count ?? 0) 个助推")
                            }
                            .font(.subheadline).accessibilityElement(children: .combine)
                        }
                    }
                    Text("名额到期时间及转移冷却期以 Telegram 返回为准。转移后再次分配可能需要等待冷却。")
                        .font(.subheadline).foregroundStyle(WeUIStyle.secondaryText)
                    Text("确认时会重新核实名额，状态发生变化时需重新选择。")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(action: confirm) {
                    Text(transfers.isEmpty ? "确认助推" : "确认转移并助推")
                        .font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent).tint(.purple)
                .disabled(store.chatBoostApplyingChatID != nil)
                .padding(16).background(WeUIStyle.surface)
            }
        }
        .background(WeUIStyle.background)
    }
}

struct ChatBoostStatusData {
    let level: Int
    let boostCount: Int
    let currentLevelCount: Int
    let nextLevelCount: Int
    let giftCodeCount: Int
    let premiumMemberCount: Int
    let premiumMemberPercentage: Double
    let appliedSlotCount: Int
    let boostLink: URL?
    var prepaidGiveaways: [PrepaidGiveawayData] = []

    var remainingCount: Int { max(0, nextLevelCount - boostCount) }
    var progress: Double {
        guard nextLevelCount > currentLevelCount else { return 1 }
        return min(1, max(0, Double(boostCount - currentLevelCount) / Double(nextLevelCount - currentLevelCount)))
    }

    static func parse(_ raw: [String: Any]) -> ChatBoostStatusData? {
        guard raw.string("@type") == "chatBoostStatus" else { return nil }
        let percentage = raw.double("premium_member_percentage")
        var seen = Set<Int64>()
        let prepaid = raw.array("prepaid_giveaways").compactMap { ($0 as? [String: Any]).flatMap(PrepaidGiveawayData.parse) }
            .filter { seen.insert($0.id).inserted }
        return ChatBoostStatusData(
            level: max(0, raw.int("level")), boostCount: max(0, raw.int("boost_count")),
            currentLevelCount: max(0, raw.int("current_level_boost_count")),
            nextLevelCount: max(0, raw.int("next_level_boost_count")),
            giftCodeCount: max(0, raw.int("gift_code_boost_count")),
            premiumMemberCount: max(0, raw.int("premium_member_count")),
            premiumMemberPercentage: percentage.isFinite ? min(100, max(0, percentage)) : 0,
            appliedSlotCount: raw.array("applied_slot_ids").count,
            boostLink: validLink(raw.string("boost_url")), prepaidGiveaways: prepaid)
    }

    static func validLink(_ value: String) -> URL? {
        guard let url = URL(string: value), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), ["t.me", "telegram.me", "telegram.dog"].contains(host),
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

struct ChatBoostRecord: Identifiable {
    let id: String
    let count: Int
    let userID: Int64
    let sourceTitle: String
    let expirationDate: Date?
    let isUnclaimed: Bool

    static func parse(_ raw: [String: Any]) -> ChatBoostRecord? {
        guard raw.string("@type") == "chatBoost", !raw.string("id").isEmpty,
              raw.int("count") > 0 else { return nil }
        let source = raw.object("source")
        let title: String
        switch source.string("@type") {
        case "chatBoostSourcePremium": title = "Premium 助推"
        case "chatBoostSourceGiftCode": title = "Premium 礼品码"
        case "chatBoostSourceGiveaway": title = source.int64("star_count") > 0 ? "Stars 抽奖" : "Premium 抽奖"
        default: title = "助推"
        }
        let expiration = raw.int64("expiration_date")
        return ChatBoostRecord(id: raw.string("id"), count: raw.int("count"),
                               userID: source.int64("user_id"), sourceTitle: title,
                               expirationDate: expiration > 0 ? Date(timeIntervalSince1970: Double(expiration)) : nil,
                               isUnclaimed: source.bool("is_unclaimed"))
    }
}

struct ChatBoostRecordPage {
    let totalCount: Int
    let records: [ChatBoostRecord]
    let nextOffset: String

    static func parse(_ raw: [String: Any]) -> ChatBoostRecordPage? {
        guard raw.string("@type") == "foundChatBoosts" else { return nil }
        return ChatBoostRecordPage(totalCount: max(0, raw.int("total_count")),
                                   records: raw.array("boosts").compactMap { ($0 as? [String: Any]).flatMap(ChatBoostRecord.parse) },
                                   nextOffset: raw.string("next_offset"))
    }
}

struct ChatBoostFeatureSummary {
    struct Level: Identifiable {
        let id: Int
        let benefits: [String]
    }
    struct Requirement: Identifiable {
        let id: String
        let title: String
        let level: Int
    }
    var levels: [Level]
    let requirements: [Requirement]

    static func parse(_ raw: [String: Any]) -> ChatBoostFeatureSummary? {
        guard raw.string("@type") == "chatBoostFeatures" else { return nil }
        var seenLevels = Set<Int>()
        let levels = raw.array("features").compactMap { value -> Level? in
            guard let item = value as? [String: Any], let level = parseLevel(item),
                  seenLevels.insert(level.id).inserted else { return nil }
            return level
        }.sorted { $0.id < $1.id }
        let minimums = [("min_profile_background_custom_emoji_boost_level", "资料背景表情"),
                        ("min_background_custom_emoji_boost_level", "引用与预览背景表情"),
                        ("min_emoji_status_boost_level", "表情状态"),
                        ("min_chat_theme_background_boost_level", "聊天主题背景"),
                        ("min_custom_background_boost_level", "自定义聊天背景"),
                        ("min_custom_emoji_sticker_set_boost_level", "群组表情包"),
                        ("min_automatic_translation_boost_level", "自动翻译"),
                        ("min_speech_recognition_boost_level", "语音转文字"),
                        ("min_sponsored_message_disable_boost_level", "关闭赞助消息")]
        let requirements = minimums.compactMap { key, title -> Requirement? in
            guard raw.int(key) > 0 else { return nil }
            return Requirement(id: key, title: title, level: raw.int(key))
        }
        return ChatBoostFeatureSummary(levels: levels, requirements: requirements)
    }

    static func parseLevel(_ item: [String: Any]) -> Level? {
        guard item.string("@type") == "chatBoostLevelFeatures", item.int("level") >= 0 else { return nil }
        let counts = [("story_per_day_count", "每日动态"), ("custom_emoji_reaction_count", "自定义表情回应"),
                      ("title_color_count", "名称颜色"), ("profile_accent_color_count", "资料背景颜色"),
                      ("accent_color_count", "引用与预览颜色"), ("chat_theme_background_count", "聊天主题背景")]
        let switches = [("can_set_profile_background_custom_emoji", "资料背景表情"),
                        ("can_set_background_custom_emoji", "引用与预览背景表情"),
                        ("can_set_emoji_status", "表情状态"), ("can_set_custom_background", "自定义聊天背景"),
                        ("can_set_custom_emoji_sticker_set", "群组表情包"),
                        ("can_enable_automatic_translation", "自动翻译"), ("can_recognize_speech", "语音转文字"),
                        ("can_disable_sponsored_messages", "关闭赞助消息")]
        let benefits = counts.compactMap { key, title in item.int(key) > 0 ? "\(title)：\(item.int(key))" : nil }
            + switches.compactMap { key, title in item.bool(key) ? title : nil }
        return Level(id: item.int("level"), benefits: benefits)
    }
}

/// Telegram's boost overview, list filters and level benefits, using the existing WeUI page shell.
/// Viewing this page never applies a boost, purchases Premium or starts a giveaway.
struct ChatBoostManagementView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @Environment(\.dismiss) private var dismiss
    @State private var status: ChatBoostStatusData?
    @State private var statusError: String?
    @State private var loadingStatus = false
    @State private var features: ChatBoostFeatureSummary?
    @State private var featuresError: String?
    @State private var loadingFeatures = false
    @State private var boostLink: URL?
    @State private var linkError: String?
    @State private var loadingLink = false
    @State private var copiedLink = false
    @State private var records: [ChatBoostRecord] = []
    @State private var totalCount = 0
    @State private var nextOffset = ""
    @State private var consumedOffsets: Set<String> = []
    @State private var loadingRecords = false
    @State private var loadedRecords = false
    @State private var recordsError: String?
    @State private var onlyGiftCodes = false
    @State private var tokens: [String: String] = [:]
    @State private var requestIDs: [String: UUID] = [:]
    @State private var showingAllocation = false
    @State private var giveawayToConfigure: PrepaidGiveawayData?

    private var canReadRecords: Bool {
        guard let chat = store.chat(by: chatID), chat.supergroupID != nil else { return false }
        return chat.rights.isOwner || chat.rights.isAdmin
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "助推", trailingSymbol: "arrow.clockwise", trailingLabel: "刷新", trailingAction: refresh)
            ScrollView {
                LazyVStack(spacing: 12) {
                    if loadingStatus {
                        ProgressView("正在读取助推状态").frame(maxWidth: .infinity).padding(28)
                    } else if let status {
                        overview(status)
                        linkSection
                        featuresSection
                        if canReadRecords {
                            prepaidSection(status)
                            recordsSection
                        } else {
                            Text("只有频道或群组管理员可以查看助推来源记录。")
                                .font(.footnote).foregroundStyle(WeColors.secondary).padding(.horizontal, 16)
                        }
                        // 助推的服务端主动对账无 TDLib 查询接口，保留入口指向官方客户端。
                        Button { store.showOfficialClientHint("助推结果对账") } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark.seal")
                                    .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
                                Text("对账").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54)
                            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    } else if let statusError {
                        errorRow(statusError, retry: loadStatus)
                    }
                }
                .padding(.vertical, 12)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showingAllocation) {
            ChatBoostAllocationView(store: store, chatID: chatID)
        }
        .navigationDestination(item: $giveawayToConfigure) { giveaway in
            PrepaidGiveawayView(store: store, chatID: chatID, giveaway: giveaway)
        }
        .onAppear { refresh() }
        .onDisappear { cancelAll() }
        .onChange(of: onlyGiftCodes) { _, _ in
            if status != nil && canReadRecords { loadRecords(reset: true) }
        }
        .onChange(of: canReadRecords) { _, allowed in
            if allowed && status != nil {
                loadRecords(reset: true)
            } else {
                cancel("records")
                records = []; totalCount = 0; nextOffset = ""
                recordsError = nil; loadingRecords = false; loadedRecords = false
            }
        }
        .onChange(of: store.chatBoostApplicationResult?.id) { _, _ in
            if !showingAllocation && giveawayToConfigure == nil && store.chatBoostApplicationResult?.succeeded == true { refresh() }
        }
        .onChange(of: store.prepaidGiveawayResult?.id) { _, _ in
            if !showingAllocation && giveawayToConfigure == nil && store.prepaidGiveawayResult?.key.chatID == chatID { refresh() }
        }
        .onChange(of: store.myUserID) { _, _ in
            cancelAll(); status = nil; records = []; boostLink = nil; dismiss()
        }
        .onChange(of: store.stage) { _, stage in
            if stage != .ready { cancelAll(); status = nil; records = []; boostLink = nil; dismiss() }
        }
    }

    private func overview(_ status: ChatBoostStatusData) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "bolt.fill").font(.system(size: 34)).foregroundStyle(.purple).accessibilityHidden(true)
            Text(store.title(for: chatID)).font(.headline).multilineTextAlignment(.center)
            Text("等级 \(status.level)").font(.title2.bold())
            ProgressView(value: status.progress).tint(.purple)
                .accessibilityLabel("助推等级进度")
                .accessibilityValue(status.nextLevelCount > 0 ? "还需 \(status.remainingCount) 个助推" : "已达当前最高等级")
            if status.nextLevelCount > 0 {
                Text("距离等级 \(status.level + 1) 还需 \(status.remainingCount) 个助推")
                    .font(.subheadline).foregroundStyle(WeColors.secondary).multilineTextAlignment(.center)
            } else {
                Text("已达当前最高等级").font(.subheadline).foregroundStyle(WeColors.secondary)
            }
            metric("当前助推", value: "\(status.boostCount)")
            if canReadRecords {
                metric("礼品码与抽奖助推", value: "\(status.giftCodeCount)")
                metric("Premium 成员", value: "\(status.premiumMemberCount)（\(String(format: "%.1f", status.premiumMemberPercentage))%）")
            }
            if status.appliedSlotCount > 0 {
                Text("你已为这里贡献 \(status.appliedSlotCount) 个助推")
                    .font(.footnote).foregroundStyle(WeColors.secondary)
            }
            if let result = store.chatBoostApplicationResult, result.chatID == chatID {
                Text(result.message).font(.footnote)
                    .foregroundStyle(result.succeeded ? WeUIStyle.link : WeUIStyle.warning)
                    .multilineTextAlignment(.center)
            }
            Button { showingAllocation = true } label: {
                Label("为这里助推", systemImage: "bolt.fill")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent).tint(.purple)
        }
        .padding(20).frame(maxWidth: .infinity).background(WeUIStyle.surface)
    }

    private func metric(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func prepaidSection(_ status: ChatBoostStatusData) -> some View {
        let available = status.prepaidGiveaways.filter {
            !store.consumedPrepaidGiveaways.contains(PrepaidGiveawayKey(chatID: chatID, giveawayID: $0.id))
        }
        if !available.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                WeChatSectionHeader(title: "预付抽奖")
                ForEach(available) { giveaway in
                    Button { giveawayToConfigure = giveaway } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "gift.fill").foregroundStyle(.purple).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(giveaway.title).font(.body).foregroundStyle(WeUIStyle.primaryText)
                                Text("已付款 · 配置后确认启动").font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            WeUIAccessory()
                        }
                        .padding(16).frame(maxWidth: .infinity, minHeight: 60)
                        .background(WeUIStyle.surface).contentShape(Rectangle())
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 48) }
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    .disabled(!giveaway.isSupported || !store.canLaunchPrepaidGiveaway(in: chatID))
                }
                if !store.canLaunchPrepaidGiveaway(in: chatID) {
                    Text("启动频道抽奖还需要发布消息权限。")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                }
            }
        }
        if let result = store.prepaidGiveawayResult, result.key.chatID == chatID {
            Text(result.message).font(.subheadline)
                .foregroundStyle(result.succeeded ? WeUIStyle.link : WeUIStyle.warning).padding(16)
        }
    }

    private var linkSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("助推链接").font(.headline)
            if let boostLink {
                Text(boostLink.absoluteString).font(.subheadline).textSelection(.enabled)
                HStack(spacing: 24) {
                    Button {
                        UIPasteboard.general.url = boostLink
                        copiedLink = true
                    } label: {
                        Label(copiedLink ? "已复制" : "复制链接", systemImage: "doc.on.doc")
                            .frame(minHeight: 44)
                    }
                    ShareLink(item: boostLink) {
                        Label("分享", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                    }
                }
                .buttonStyle(.borderless)
            } else if loadingLink {
                ProgressView("正在读取链接")
            } else {
                errorRow(linkError ?? "暂时无法读取助推链接", retry: loadLink)
            }
            Text("分享的是此频道或群组的助推链接，不会自动使用你的助推名额。")
                .font(.footnote).foregroundStyle(WeColors.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)
    }

    private var featuresSection: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 14) {
                if let features {
                    ForEach(features.levels) { level in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("等级 \(level.id)" + (level.id == status?.level ? " · 当前等级" : "")).font(.subheadline.bold())
                            Text(level.benefits.isEmpty ? "基础功能" : level.benefits.joined(separator: "\n"))
                                .font(.subheadline).foregroundStyle(WeColors.secondary)
                        }
                    }
                    if !features.requirements.isEmpty {
                        Text("功能解锁门槛").font(.subheadline.bold())
                        ForEach(features.requirements) { requirement in
                            metric(requirement.title, value: "等级 \(requirement.level)")
                        }
                    }
                    if requestIDs.keys.contains(where: { $0.hasPrefix("level-") }) {
                        ProgressView("正在读取当前与下一等级权益")
                    }
                    if let featuresError { errorRow(featuresError, retry: loadFeatures) }
                    Text("等级与权益以 Telegram 返回的数据为准；解锁条件不代替具体设置所需的管理权限。")
                        .font(.footnote).foregroundStyle(WeColors.secondary)
                } else if loadingFeatures {
                    ProgressView("正在读取等级权益")
                } else {
                    errorRow(featuresError ?? "无法读取等级权益", retry: loadFeatures)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
        } label: {
            Text("等级权益").font(.headline).frame(minHeight: 44)
        }
        .padding(.horizontal, 16).padding(.vertical, 8).background(WeUIStyle.surface)
    }

    @ViewBuilder private var recordsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("助推记录 · \(totalCount) 个助推").font(.headline)
            Picker("助推来源", selection: $onlyGiftCodes) {
                Text("全部").tag(false)
                Text("礼品码与抽奖").tag(true)
            }
            .pickerStyle(.segmented)
        }
        .padding(16).background(WeUIStyle.surface)
        ForEach(records) { record in
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(record.isUnclaimed ? "未分配的抽奖奖品" :
                            (record.userID > 0 ? (store.userNames[record.userID] ?? "用户 #\(record.userID)") : "抽奖助推"))
                        .font(.subheadline.bold())
                    Spacer(minLength: 12)
                    Text("×\(record.count)").font(.subheadline).foregroundStyle(.purple)
                }
                Text(record.sourceTitle).font(.footnote).foregroundStyle(WeColors.secondary)
                if let expiration = record.expirationDate {
                    Text("到期：" + expiration.formatted(date: .abbreviated, time: .shortened))
                        .font(.footnote).foregroundStyle(WeColors.secondary)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(WeUIStyle.surface).accessibilityElement(children: .combine)
        }
        if loadingRecords {
            ProgressView("正在读取助推记录").padding(16)
        } else if let recordsError {
            errorRow(recordsError) { loadRecords(reset: !loadedRecords || nextOffset.isEmpty) }
        } else if loadedRecords && records.isEmpty {
            Text(onlyGiftCodes ? "暂无礼品码或抽奖助推" : "暂无助推记录")
                .foregroundStyle(WeColors.secondary).padding(24)
        } else if !nextOffset.isEmpty {
            Button("加载更多") { loadRecords(reset: false) }
                .frame(maxWidth: .infinity, minHeight: 44).background(WeUIStyle.surface)
        }
    }

    private func errorRow(_ message: String, retry: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Text(message).font(.subheadline).foregroundStyle(.red).multilineTextAlignment(.center)
            Button("重试", action: retry).frame(minHeight: 44)
        }
        .padding(16).frame(maxWidth: .infinity).background(WeUIStyle.surface)
    }

    private func refresh() {
        cancelAll()
        status = nil; statusError = nil; features = nil; featuresError = nil
        boostLink = nil; linkError = nil; copiedLink = false; loadingLink = false
        records = []; totalCount = 0; nextOffset = ""; consumedOffsets = []
        recordsError = nil; loadingRecords = false; loadedRecords = false
        loadStatus()
    }

    private func loadStatus() {
        loadingStatus = true; statusError = nil
        request(.status, key: "status") { raw, error in
            loadingStatus = false
            guard let raw, let parsed = ChatBoostStatusData.parse(raw) else {
                statusError = error ?? "无法读取助推状态"; return
            }
            status = parsed
            loadFeatures()
            boostLink = parsed.boostLink
            if boostLink == nil { loadLink() }
            if canReadRecords { loadRecords(reset: true) }
        }
    }

    private func loadLink() {
        loadingLink = true; linkError = nil
        request(.link, key: "link") { raw, error in
            loadingLink = false
            guard let raw, let url = ChatBoostStatusData.validLink(raw.string("link")) else {
                linkError = error ?? "Telegram 未返回有效的助推链接"; return
            }
            boostLink = url
        }
    }

    private func loadFeatures() {
        for key in Array(tokens.keys).filter({ $0.hasPrefix("level-") }) { cancel(key) }
        features = nil; loadingFeatures = true; featuresError = nil
        request(.features, key: "features") { raw, error in
            loadingFeatures = false
            guard let raw, let parsed = ChatBoostFeatureSummary.parse(raw) else {
                featuresError = error ?? "无法读取等级权益"; return
            }
            features = parsed
            guard let status else { return }
            let levels = [status.level] + (status.nextLevelCount > 0 ? [status.level + 1] : [])
            for level in levels where !parsed.levels.contains(where: { $0.id == level }) {
                request(.levelFeatures(level), key: "level-\(level)") { raw, error in
                    guard let raw, let data = ChatBoostFeatureSummary.parseLevel(raw), data.id == level else {
                        featuresError = error ?? "无法读取等级 \(level) 的权益"; return
                    }
                    guard var current = features else { return }
                    current.levels.removeAll { $0.id == data.id }
                    current.levels.append(data)
                    current.levels.sort { $0.id < $1.id }
                    features = current
                }
            }
        }
    }

    private func loadRecords(reset: Bool) {
        guard canReadRecords else { return }
        if reset {
            cancel("records")
            records = []; totalCount = 0; nextOffset = ""; consumedOffsets = []
            recordsError = nil; loadingRecords = false; loadedRecords = false
        } else {
            guard !loadingRecords, !loadedRecords || !nextOffset.isEmpty else { return }
        }
        let offset = nextOffset
        loadingRecords = true; recordsError = nil
        request(.boosts(onlyGiftCodes: onlyGiftCodes, offset: offset), key: "records") { raw, error in
            loadingRecords = false
            guard let raw, let page = ChatBoostRecordPage.parse(raw) else {
                recordsError = error ?? "无法读取助推记录"; return
            }
            var ids = Set(records.map(\.id))
            records.append(contentsOf: page.records.filter { ids.insert($0.id).inserted })
            totalCount = page.totalCount; loadedRecords = true
            consumedOffsets.insert(offset)
            if !page.nextOffset.isEmpty && consumedOffsets.contains(page.nextOffset) {
                nextOffset = ""
                recordsError = "Telegram 返回了重复的分页位置，请重试以重新读取记录"
            } else {
                nextOffset = page.nextOffset
            }
        }
    }

    private func request(_ operation: ChatBoostReadOperation, key: String,
                         completion: @escaping ([String: Any]?, String?) -> Void) {
        cancel(key)
        let id = UUID()
        requestIDs[key] = id
        var completed = false
        let token = store.requestChatBoost(operation, chatID: chatID) { raw, error in
            completed = true
            guard requestIDs[key] == id else { return }
            requestIDs[key] = nil; tokens[key] = nil
            completion(raw, error)
        }
        if let token, !completed, requestIDs[key] == id { tokens[key] = token }
    }

    private func cancel(_ key: String) {
        requestIDs[key] = nil
        if let token = tokens.removeValue(forKey: key) { store.cancelChatBoostReading(token) }
    }

    private func cancelAll() {
        requestIDs.removeAll()
        for token in tokens.values { store.cancelChatBoostReading(token) }
        tokens.removeAll()
    }
}
