import SwiftUI
import UIKit
import UserNotifications

/// Receives URLs opened by the system (`tg://`, `https://t.me/…`) and APNs registration
/// and payload events, then hands them to the store.
///
/// SwiftUI's `.onOpenURL` only fires for scenes the framework owns; routing through the app
/// delegate as well makes cold launches and warm activations behave like Telegram's own client.
@MainActor
final class WegramAppDelegate: NSObject, UIApplicationDelegate, @MainActor UNUserNotificationCenterDelegate {
    static var notificationAction: (([AnyHashable: Any]) -> Void)?
    /// The account the user is looking at; its messages are shown by the in-app banner.
    static var selectedAccountID: (() -> String?)?
    static var openURL: ((URL) -> Void)?
    static var willTerminate: (() -> Void)?
    /// The APNs token arrives before the store's task runs, so the hooks are buffered:
    /// the token is stored until `pushToken` is wired, a cold-launch payload until
    /// `pushPayload` is wired.
    static var pushToken: ((Data) -> Void)?
    static var pushPayload: (([AnyHashable: Any], @escaping () -> Void) -> Void)?
    static var bufferedToken: Data?
    static var launchPushPayload: [AnyHashable: Any]?
    /// A notification tapped to launch the app reaches the delegate before the scene's task
    /// wires `notificationAction`; it is held until then.
    static var pendingNotificationTap: [AnyHashable: Any]?

    func application(_ app: UIApplication, open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        WegramAppDelegate.openURL?(url)
        return true
    }

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MiniAppOrientation.shared.supportedOrientations(for: window)
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if let payload = launchOptions?[.remoteNotification] as? [AnyHashable: Any] {
            WegramAppDelegate.launchPushPayload = payload
        }
        UNUserNotificationCenter.current().delegate = self
        UIApplication.shared.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        if let pushToken = WegramAppDelegate.pushToken {
            pushToken(deviceToken)
        } else {
            WegramAppDelegate.bufferedToken = deviceToken
        }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // 无推送能力（模拟器或签名缺少推送环境）时保持应用内通知，不打断使用。
    }

    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        let group = DispatchGroup()
        group.enter()
        if !SystemNotifications.processReadPush(userInfo, completion: { group.leave() }) { group.leave() }
        if let handler = WegramAppDelegate.pushPayload {
            group.enter()
            handler(userInfo) { group.leave() }
        }
        group.notify(queue: .main) { completionHandler(.newData) }
    }

    /// Foreground presentation, as Telegram-iOS decides it: TDLib is connected while the app
    /// is active, so the current account's messages arrive as updates and use the in-app
    /// banner. Pushes are therefore silenced, and only local notifications posted for another
    /// signed-in account (see `presentSystemNotification`) appear as system banners.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(Self.foregroundPresentationOptions(for: notification.request,
                                                              selectedAccountID: Self.selectedAccountID?()))
    }

    static func foregroundPresentationOptions(for request: UNNotificationRequest,
                                               selectedAccountID: String?) -> UNNotificationPresentationOptions {
        guard !(request.trigger is UNPushNotificationTrigger),
              let accountID = request.content.userInfo["wegram_account_id"] as? String,
              accountID != selectedAccountID else { return [] }
        return request.content.interruptionLevel == .passive ? [.list] : [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            if let action = Self.notificationAction { action(info) } else { Self.pendingNotificationTap = info }
        }
        completionHandler()
    }

    func applicationWillTerminate(_ application: UIApplication) {
        WegramAppDelegate.willTerminate?()
    }
}

@main
struct WegramApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var accounts = AccountManager()
    @UIApplicationDelegateAdaptor(WegramAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            AccountRootView(accounts: accounts)
                .task { [accounts] in
                    WegramAppDelegate.openURL = { [weak accounts] url in accounts?.current.handleDeepLink(url) }
                    WegramAppDelegate.willTerminate = { [weak accounts] in accounts?.close() }
                    WegramAppDelegate.pushToken = { [weak accounts] data in accounts?.setPushToken(data) }
                    WegramAppDelegate.pushPayload = { [weak accounts] payload, completion in
                        guard let accounts else { completion(); return }
                        accounts.processPush(payload, completion: completion)
                    }
                    WegramAppDelegate.notificationAction = { [weak accounts] info in accounts?.openNotification(info) }
                    WegramAppDelegate.selectedAccountID = { [weak accounts] in accounts?.selectedID }
                    if let token = WegramAppDelegate.bufferedToken {
                        WegramAppDelegate.bufferedToken = nil; accounts.setPushToken(token)
                    }
                    if let payload = WegramAppDelegate.launchPushPayload {
                        WegramAppDelegate.launchPushPayload = nil; accounts.processPush(payload)
                    }
                    accounts.start()
                    if let tap = WegramAppDelegate.pendingNotificationTap {
                        WegramAppDelegate.pendingNotificationTap = nil; accounts.openNotification(tap)
                    }
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { accounts.applicationDidBecomeActive() }
                }
                .onOpenURL { accounts.current.handleDeepLink($0) }
                .environment(\.openURL, OpenURLAction { url in
                    accounts.current.openLink(url)
                    return .handled
                })
        }
    }
}

/// 多账号根视图：观察 AccountManager，为当前账号渲染登录／主界面。切换账号时以
/// `selectedID` 重建整棵会话树，保证每个账号的界面状态互不残留；同时注入
/// `accountManager` 环境供「我」页的切换入口使用。
struct AccountRootView: View {
    @ObservedObject var accounts: AccountManager

    var body: some View {
        VStack(spacing: 0) {
            // 正在添加账号时的退出横条：取消会切回原账号并关闭未登录的新账号。
            if let addingID = accounts.addingAccountID, addingID == accounts.selectedID {
                HStack(spacing: 10) {
                    Image(systemName: "person.badge.plus")
                        .font(.system(size: 14)).foregroundStyle(WeColors.green)
                    Text("正在添加账号，完成后自动保留原账号")
                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Button {
                        accounts.cancelAddingAccount()
                    } label: {
                        Text("取消")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("取消添加账号并返回原账号")
                }
                .padding(.horizontal, 14).frame(height: 40)
                .background(WeUIStyle.surface)
                .overlay(alignment: .bottom) { WeChatSeparator() }
            }
            RootView(store: accounts.current)
        }
        .id(accounts.selectedID)
        .environment(\.accountManager, accounts)
    }
}
