import SwiftUI

struct UnconfirmedDeviceSession: Identifiable, Equatable {
    let id: Int64
    let device: String
    let location: String
    let date: Date?
    init?(raw: [String: Any]) {
        let type = raw.object("type")
        guard type.string("@type") == "sessionTypeDevice", type.int64("session_id") != 0 else { return nil }
        id = type.int64("session_id"); device = raw.string("device_model"); location = raw.string("location")
        date = raw.int64("date") > 0 ? Date(timeIntervalSince1970: TimeInterval(raw.int64("date"))) : nil
    }
}

struct ActiveSessionsView: View {
    @Bindable var store: TelegramStore
    @State private var selected: SessionItem?
    @State private var confirmTerminateAll = false
    @State private var showTTL = false
    @State private var operationError: String?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "设备")
            ScrollView {
                LazyVStack(spacing: 0) {
                    if store.sessionsLoading && store.activeSessions.isEmpty {
                        ProgressView("正在加载设备…").frame(maxWidth: .infinity).padding(24)
                    }
                    if let error = operationError ?? store.sessionsError {
                        Text(error).font(.footnote).foregroundStyle(WeUIStyle.warning).padding(16)
                        Button("重新加载") { operationError = nil; store.loadActiveSessions() }.frame(minHeight: 44)
                    }
                    WeChatSectionHeader(title: "已登录设备")
                    ForEach(store.activeSessions) { session in
                        Button { selected = session } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "laptopcomputer.and.iphone")
                                    .foregroundStyle(WeUIStyle.brand).frame(width: 32).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(session.application.isEmpty ? session.device : session.application)
                                            .font(.body).foregroundStyle(WeUIStyle.primaryText)
                                        if session.isCurrent { Text("此设备").font(.caption).foregroundStyle(WeUIStyle.brand) }
                                    }
                                    Text([session.platform, session.device, session.location].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                                    if session.isUnconfirmed {
                                        Text("新登录 · 待确认").font(.footnote).foregroundStyle(WeUIStyle.warning)
                                    } else if let date = session.lastActive {
                                        Text(session.isCurrent ? "当前在线" : "最后活动：\(date.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                                    }
                                }
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }.padding(16).frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                                .background(WeUIStyle.surface)
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 60) }
                        }
                    }
                    if !store.sessionsLoading && store.sessionsError == nil && store.activeSessions.isEmpty {
                        EmptyState(text: "暂无设备信息")
                    }
                    if store.activeSessions.contains(where: { !$0.isCurrent }) {
                        Button("终止所有其他设备会话", role: .destructive) { confirmTerminateAll = true }
                            .frame(maxWidth: .infinity, minHeight: 56).foregroundStyle(WeUIStyle.warning)
                            .background(WeUIStyle.surface).padding(.top, 16)
                            .disabled(store.terminatingOtherSessions || !store.sessionOperations.isEmpty)
                    }
                    if !store.activeSessions.isEmpty {
                        WeChatSectionHeader(title: "自动退出")
                        Button { showTTL = true } label: {
                            HStack {
                                Text("设备闲置超过").foregroundStyle(WeUIStyle.primaryText)
                                Spacer()
                                Text("\(store.inactiveSessionTTLDays) 天").foregroundStyle(WeUIStyle.secondaryText)
                                WeUIAccessory()
                            }.padding(16).frame(minHeight: 56).background(WeUIStyle.surface)
                        }.disabled(store.terminatingOtherSessions)
                        Text("在这段时间内没有使用 Telegram 的设备会自动退出登录。")
                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                    }
                }.padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
            .refreshable { store.loadActiveSessions() }
        }
        .buttonStyle(WeUICellButtonStyle()).toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadActiveSessions() }
        .sheet(item: $selected) { session in DeviceSessionSheet(store: store, initial: session) }
        .confirmationDialog("终止所有其他设备的会话？", isPresented: $confirmTerminateAll, titleVisibility: .visible) {
            Button("终止其他会话", role: .destructive) {
                store.terminateOtherSessions { operationError = $0 }
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("自动退出时间", isPresented: $showTTL, titleVisibility: .visible) {
            ForEach([7, 30, 90, 180, 365], id: \.self) { days in
                Button("\(days) 天") { store.setSessionTTL(days) }
            }
            Button("取消", role: .cancel) {}
        }
    }
}

struct DeviceSessionSheet: View {
    @Bindable var store: TelegramStore
    let initial: SessionItem
    @Environment(\.dismiss) private var dismiss
    @State private var confirmTerminate = false
    @State private var error: String?
    private var session: SessionItem { store.activeSessions.first { $0.id == initial.id } ?? initial }
    private var busy: Bool { store.sessionOperations.contains(session.id) }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "设备详情", leadingTitle: "完成", cancelEnabled: !busy)
            ScrollView {
                VStack(spacing: 0) {
                    WeChatSectionHeader(title: session.isCurrent ? "当前设备" : "登录信息")
                    detail("应用", [session.application, session.applicationVersion].filter { !$0.isEmpty }.joined(separator: " "))
                    detail("设备", session.device)
                    detail("系统", [session.platform, session.systemVersion].filter { !$0.isEmpty }.joined(separator: " "))
                    detail("IP 地址", session.ipAddress)
                    detail("位置", session.location)
                    if let date = session.logInDate { detail("登录时间", date.formatted(date: .abbreviated, time: .shortened)) }
                    if let date = session.lastActive { detail("最后活动", date.formatted(date: .abbreviated, time: .shortened)) }
                    if session.isUnconfirmed {
                        Text("这是新登录的设备。请确认是你本人操作；如果不认识此设备，请终止会话。")
                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                        Button("是我本人登录") {
                            error = nil
                            store.confirmDeviceSession(session.id) { message in
                                if let message { error = message } else { dismiss() }
                            }
                        }.frame(maxWidth: .infinity, minHeight: 56).foregroundStyle(WeUIStyle.brand)
                            .background(WeUIStyle.surface).disabled(busy)
                    }
                    if !session.isCurrent {
                        Button("终止此设备会话", role: .destructive) { confirmTerminate = true }
                            .frame(maxWidth: .infinity, minHeight: 56).foregroundStyle(WeUIStyle.warning).background(WeUIStyle.surface)
                            .padding(.top, 16).disabled(busy)
                    }
                    if busy { ProgressView().padding(16) }
                    if let error { Text(error).font(.footnote).foregroundStyle(WeUIStyle.warning).padding(16) }
                }.padding(.bottom, 24)
            }.background(WeUIStyle.background)
        }
        .buttonStyle(WeUICellButtonStyle()).interactiveDismissDisabled(busy)
        .confirmationDialog("终止此设备的会话？", isPresented: $confirmTerminate, titleVisibility: .visible) {
            Button("终止会话", role: .destructive) {
                error = nil
                store.terminateSession(session.id) { message in
                    if let message { error = message } else { dismiss() }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }
    private func detail(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text(title).foregroundStyle(WeUIStyle.secondaryText).frame(width: 80, alignment: .leading)
            Text(value.isEmpty ? "未知" : value).foregroundStyle(WeUIStyle.primaryText).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.font(.body).padding(16).frame(minHeight: 56).background(WeUIStyle.surface)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }
}

struct UnconfirmedSessionSheet: View {
    @Bindable var store: TelegramStore
    let session: UnconfirmedDeviceSession
    @State private var error: String?
    @State private var confirmReject = false
    private var busy: Bool { store.sessionOperations.contains(session.id) }
    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "新设备登录", leadingTitle: "稍后", cancelEnabled: !busy)
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "lock.shield").font(.system(size: 48)).foregroundStyle(WeUIStyle.brand).accessibilityHidden(true)
                    Text("这是你本人的登录吗？").font(.title3.weight(.semibold))
                    Text([session.device, session.location, session.date?.formatted(date: .abbreviated, time: .shortened) ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: "\n"))
                        .multilineTextAlignment(.center).foregroundStyle(WeUIStyle.secondaryText)
                    Button("是我本人") {
                        store.confirmDeviceSession(session.id) { message in
                            if let message { error = message }
                        }
                    }.frame(maxWidth: .infinity, minHeight: 48).foregroundStyle(.white)
                        .background(WeUIStyle.brand, in: RoundedRectangle(cornerRadius: 8)).disabled(busy)
                    Button("不是我，终止会话", role: .destructive) { confirmReject = true }
                        .frame(minHeight: 44).disabled(busy)
                    if busy { ProgressView() }
                    if let error { Text(error).font(.footnote).foregroundStyle(WeUIStyle.warning) }
                }.padding(24)
            }.background(WeUIStyle.background)
        }
        .interactiveDismissDisabled(busy)
        .confirmationDialog("终止此设备的会话？", isPresented: $confirmReject, titleVisibility: .visible) {
            Button("终止会话", role: .destructive) {
                store.terminateSession(session.id) { message in
                    if let message { error = message }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }
}
