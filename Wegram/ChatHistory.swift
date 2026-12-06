import SwiftUI
import UIKit
import Observation

/// UI readers observe one conversation, rather than the account-wide message dictionary.
@MainActor @Observable
final class ChatMessageProjection {
    var items: [MessageItem]
    @ObservationIgnored private var cachedIDs: [Int64]?
    @ObservationIgnored private var cachedItems: [MessageItem] = []
    init(_ items: [MessageItem]) { self.items = items }
    func update(_ value: [MessageItem]) {
        guard items != value else { return }
        cachedIDs = nil
        items = value
    }
    func history(_ ids: [Int64]) -> [MessageItem] {
        let source = items // Track this read even when the projection is cached.
        if cachedIDs == ids { return cachedItems }
        let included = Set(ids)
        cachedItems = source.filter { included.contains($0.id) }.sorted { $0.id < $1.id }
        cachedIDs = ids
        return cachedItems
    }
}

struct ChatReadingPosition: Equatable {
    let messageID: Int64
    let offset: Double
}

enum ChatHistoryDestination: Equatable {
    case latest
    case unread(after: Int64)
    case message(Int64, offset: Double?, highlight: Bool)

    var anchorID: Int64 {
        switch self {
        case .latest: return 0
        case let .unread(id): return max(1, id)
        case let .message(id, _, _): return id
        }
    }
}

struct ChatHistoryScrollRequest: Equatable {
    let id = UUID()
    let messageID: Int64? // nil means the genuine newest edge.
    let offset: Double? // nil centers a message; otherwise its distance from the viewport top.
    let animated: Bool
    let highlight: Bool
    var alignUnreadBoundary = false
}

struct ChatHistoryWindow {
    var generation = UUID()
    var messageIDs: [Int64] = []
    var reachedOldest = false
    var reachedNewest = false
    var loadingInitial = false
    var loadingOlder = false
    var loadingNewer = false
    var scrollRequest: ChatHistoryScrollRequest?
    var unreadBoundary: Int64?
    var awaitingUnread = false
    var error: String?
    var retryDestination: ChatHistoryDestination?
}

struct ChatHistoryRequest {
    enum Direction { case initial(ChatHistoryDestination), older, newer }
    let chatID: Int64
    let generation: UUID
    let direction: Direction
    let anchorID: Int64
    let offset: Int
}

struct ChatHistoryRow: Identifiable, Equatable {
    let id: String
    let messages: [MessageItem]
    var album: [MessageItem]? = nil
    var expandedAlbum = false
    var continuesSender = false
    var showAvatar = true
    var heading: String? = nil
}

#if DEBUG
/// `-WegramPreviewScrollProbe` trace: offsets and geometry corrections, written to
/// Documents/scroll-trace.log so UI tests can diagnose jumps without a debugger.
enum ScrollTrace {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-WegramPreviewScrollProbe")
    private static let start = CACurrentMediaTime()
    private static let handle: FileHandle? = {
        let name = ProcessInfo.processInfo.arguments.contains("-WegramPreviewHistoryStress")
            ? "history-stress-trace.log" : "scroll-trace.log"
        guard enabled, let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(name) else { return nil }
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try? FileHandle(forWritingTo: url)
    }()
    static func log(_ text: @autoclosure () -> String) {
        guard enabled, let handle else { return }
        handle.write(Data(String(format: "%.3f %@\n", CACurrentMediaTime() - start, text()).utf8))
    }
}
#endif

/// What the list reports about its viewport. `settled` is false for the throttled
/// updates sent while the finger or deceleration owns the offset.
struct ChatHistoryViewport {
    let position: ChatReadingPosition
    let visibleMessageIDs: [Int64]
    let atLatest: Bool
    let nearOlder: Bool
    let nearNewer: Bool
    let settled: Bool
}

/// Swipe-to-reply for one row: the commit threshold and the reply action.
struct ChatHistorySwipeReply {
    let threshold: CGFloat
    let reply: () -> Void
}

/// UITableView supplies stable row identity and measured geometry while the existing
/// SwiftUI message views continue to own appearance and interactions.
struct ChatHistoryList: UIViewRepresentable {
    let rows: [ChatHistoryRow]
    let reachedNewest: Bool
    var topObstruction: CGFloat = 0
    let appearanceRevision: Int
    let ready: Bool
    let scrollRequest: ChatHistoryScrollRequest?
    let content: (ChatHistoryRow) -> AnyView
    var swipeReply: (ChatHistoryRow) -> ChatHistorySwipeReply? = { _ in nil }
    let onViewport: (ChatHistoryViewport) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITableView {
        context.coordinator.makeTableView()
    }

    func updateUIView(_ table: UITableView, context: Context) {
        context.coordinator.update(self)
    }

    final class Coordinator: NSObject, UITableViewDelegate, UIGestureRecognizerDelegate {
        var parent: ChatHistoryList
        private weak var table: UITableView?
        private var dataSource: UITableViewDiffableDataSource<Int, String>!
        private var rowsByID: [String: ChatHistoryRow] = [:]
        private var rowIndicesByMessageID: [Int64: Int] = [:]
        private var consumedScrollID: UUID?
        private var followingLatest = false
        private var applying = false
        private var hasAppliedSnapshot = false
        private var queuedUpdate: ChatHistoryList?
        private var viewportScheduled = false
        private var stableAnchor: ChatReadingPosition?
        private var layoutAnchor: ChatReadingPosition?
        private var layoutFollowing = false
        private var adjusting = false
        private var previousSize = CGSize.zero
        private var resizingViewport = false
        private var resizeAnchor: ChatReadingPosition?
        private var resizeFollowing = false
        private var measuredHeights: [String: CGFloat] = [:]
        private var outgoingInsertions = Set<String>()
        /// Incoming rows appended while following the newest message; they fade in when
        /// the content is too short to slide.
        private var incomingInsertions = Set<String>()
        /// An appearance-only change (names, avatars, ranks, selection) that arrived
        /// while the reader was scrolling. Reconfiguring visible hosting cells re-measures
        /// them mid-fling, so it is applied once the scroll settles.
        private var deferredAppearance = false
        private var lastViewportReport: CFTimeInterval = 0
        private var lastViewportEdges: (older: Bool, newer: Bool)?
        private var swipe: SwipeState?
        private let swipeRecognizer = UIPanGestureRecognizer()

        private struct SwipeState {
            weak var cell: UITableViewCell?
            let action: ChatHistorySwipeReply
            var armed = false
        }
        #if DEBUG
        private let momentumProbeEnabled = ProcessInfo.processInfo.arguments.contains("-WegramPreviewScrollProbe")
        private var momentumProbeStart: CGFloat?
        private var momentumProbeTravel: CGFloat = 0
        private var momentumProbeDrags = 0
        private var momentumProbeJumps = 0
        private var trackingProbe: (position: ChatReadingPosition, translation: CGFloat)?
        #endif
        /// Navigation commits measured geometry first; only its old viewport animates out.
        private var navigationSnapshot: UIView?
        /// The row captured before a structural change, kept pinned to its
        /// previous on-screen position while the new snapshot applies. This is
        /// the UITableView counterpart of Telegram's `stationaryItemRange`.
        private var pendingAnchor: ChatReadingPosition?
        private var pendingPanTranslation: CGFloat?
        /// Visible message origins in content coordinates. Compare the first
        /// overlapping message at the reading edge, not the bottom of the screen:
        /// resizing media below that edge must not move the content above it.
        /// Keeping all visible origins also lets the reference advance with a
        /// scrolling finger without restoring an old screen offset.
        private var geometryReference: GeometryReference?

        private struct GeometryReference {
            let rowOrigins: [(messageID: Int64, minY: CGFloat)]
        }

        init(_ parent: ChatHistoryList) { self.parent = parent }

        func makeTableView() -> UITableView {
            let table = HistoryTableView(frame: .zero, style: .plain)
            table.backgroundColor = .clear
            table.accessibilityIdentifier = "chat.history"
            table.separatorStyle = .none
            table.contentInsetAdjustmentBehavior = .never
            table.keyboardDismissMode = .interactive
            table.estimatedRowHeight = 90
            table.rowHeight = UITableView.automaticDimension
            table.selfSizingInvalidation = .enabledIncludingConstraints
            table.contentInset = UIEdgeInsets(top: 10 + parent.topObstruction, left: 0, bottom: 3, right: 0)
            table.verticalScrollIndicatorInsets.top = parent.topObstruction
            table.register(UITableViewCell.self, forCellReuseIdentifier: "message")
            table.delegate = self
            self.attach(table)
            table.beforeLayout = { [weak self] in self?.beforeLayout() }
            table.afterLayout = { [weak self] in self?.afterLayout() }
            table.beforeResize = { [weak self] in self?.beforeResize() }
            // Swipe-to-reply lives on the table, as Telegram's ChatSwipeToReplyRecognizer
            // does on the list node. A SwiftUI drag inside each hosting cell claimed every
            // touch that started on a bubble, so vertical flicks there never scrolled.
            swipeRecognizer.addTarget(self, action: #selector(handleSwipe(_:)))
            swipeRecognizer.delegate = self
            table.addGestureRecognizer(swipeRecognizer)
            table.scrollPanShouldBegin = { [weak self] pan in
                // A clearly leftward swipe on a message belongs to swipe-to-reply.
                guard let self, let table = self.table else { return true }
                return !self.isReplySwipe(pan, in: table)
            }
            return table
        }

        func attach(_ table: UITableView) {
            self.table = table
            dataSource = UITableViewDiffableDataSource<Int, String>(tableView: table) { [weak self] table, indexPath, id in
                guard let self, let row = self.rowsByID[id] else { return nil }
                let cell = table.dequeueReusableCell(withIdentifier: "message", for: indexPath)
                cell.selectionStyle = .none
                cell.backgroundColor = .clear
                cell.contentView.layer.removeAnimation(forKey: "history.outgoing")
                cell.layer.removeAnimation(forKey: "history.navigation")
                if self.swipe?.cell !== cell {
                    cell.contentView.transform = .identity
                    cell.viewWithTag(SwipeReplyIcon.tag)?.removeFromSuperview()
                }
                cell.contentConfiguration = UIHostingConfiguration {
                    self.parent.content(row)
                        .padding(.horizontal, 12).padding(.vertical, WeChatBubbleMetrics.rowPadding)
                }.margins(.all, 0)
                return cell
            }
        }

        func update(_ value: ChatHistoryList) {
            guard let table else { return }
            #if DEBUG
            defer { updateMomentumProbe() }
            #endif
            if applying { queuedUpdate = value; return }
            if abs(table.contentInset.top - (10 + value.topObstruction)) > 0.5 {
                adjusting = true
                let offset = table.contentOffset.y
                table.contentInset.top = 10 + value.topObstruction
                table.verticalScrollIndicatorInsets.top = value.topObstruction
                if followingLatest { pinToLatest() }
                else { setOffset(offset) }
                geometryReference = captureGeometryReference()
                adjusting = false
                scheduleViewport()
            }
            // A deferred appearance change is applied by re-running the full path once
            // the scroll has settled.
            let flushAppearance = deferredAppearance && !table.isTracking && !table.isDecelerating
            let rowsUnchanged = !flushAppearance && hasAppliedSnapshot && parent.rows == value.rows
            if rowsUnchanged && parent.reachedNewest == value.reachedNewest &&
                parent.appearanceRevision == value.appearanceRevision && parent.ready == value.ready &&
                parent.scrollRequest == value.scrollRequest {
                parent = value
                return
            }
            // Loading flags and scroll requests do not change cell content.
            // Reconfiguring every visible hosting cell here remeasures the
            // viewport during a flick, even when no messages have arrived.
            if rowsUnchanged,
               (parent.appearanceRevision == value.appearanceRevision || table.isTracking || table.isDecelerating) {
                // An appearance-only change while the finger or deceleration owns the
                // offset waits until the scroll settles (see flushDeferredAppearance).
                if parent.appearanceRevision != value.appearanceRevision { deferredAppearance = true }
                parent = value
                _ = applyNavigation()
                scheduleViewport()
                return
            }
            // Capture the reader's position in the old geometry before the rows
            // change so prepended history can be compensated afterwards.
            // Use the viewport the reader sees now. Applying drift from an
            // earlier measurement here can move it before we even capture it.
            let oldRows = rowsByID
            // A row that changes identity (e.g. the former page boundary that
            // now continues the sender group) will be re-measured and resize.
            // Anchoring it would move every row below it, so anchor the first
            // visible row that keeps its content unchanged instead.
            let unstable = Set(value.rows.filter { row in
                guard let old = oldRows[row.id] else { return false }
                return old != row
            }.map(\.id))
            let anchor = captureAnchor(skipping: unstable)
            let follow = followingLatest && value.reachedNewest
            let scrolling = table.isTracking || table.isDecelerating
            // Visible rows whose model is unchanged only need a reconfigure for an
            // appearance change, and not while the reader is scrolling.
            let appearanceChanged = deferredAppearance || parent.appearanceRevision != value.appearanceRevision
            let reconfigureVisible = appearanceChanged && !scrolling
            deferredAppearance = appearanceChanged && scrolling
            let oldBottomRowID = parent.rows.last?.id
            let oldMaxOffset = table.contentSize.height + table.adjustedContentInset.bottom - table.bounds.height
            let wasPinned = hasAppliedSnapshot && follow && abs(distanceToBottom) < 1
            parent = value
            rowsByID = Dictionary(uniqueKeysWithValues: value.rows.map { ($0.id, $0) })
            rowIndicesByMessageID.removeAll(keepingCapacity: true)
            for (index, row) in value.rows.enumerated() {
                for message in row.messages { rowIndicesByMessageID[message.id] = index }
            }
            measuredHeights = measuredHeights.filter { rowsByID[$0.key] == oldRows[$0.key] }
            if hasAppliedSnapshot {
                outgoingInsertions.formUnion(value.rows.filter {
                    oldRows[$0.id] == nil && $0.messages.contains { $0.outgoing && $0.isSending }
                }.map(\.id))
                outgoingInsertions.formIntersection(rowsByID.keys)
                if follow, let oldBottomRowID, let oldIndex = value.rows.firstIndex(where: { $0.id == oldBottomRowID }) {
                    incomingInsertions.formUnion(value.rows[(oldIndex + 1)...].filter {
                        oldRows[$0.id] == nil && !outgoingInsertions.contains($0.id)
                    }.map(\.id))
                }
                incomingInsertions.formIntersection(rowsByID.keys)
            }
            // The stationary anchor only makes sense when the reader keeps
            // their position: while following the newest message the bottom
            // edge is pinned instead, and a pending navigation owns the offset.
            pendingAnchor = follow || hasPendingNavigation ? nil : anchor
            pendingPanTranslation = pendingAnchor != nil && table.isTracking
                ? table.panGestureRecognizer.translation(in: table).y : nil
            #if DEBUG
            ScrollTrace.log("apply rows=\(oldRows.count)->\(value.rows.count) follow=\(follow) anchor=\(anchor.map { "\($0.messageID >> 20)@\(Int($0.offset))" } ?? "-") appearance=\(appearanceChanged) y=\(Int(table.contentOffset.y)) h=\(Int(table.contentSize.height)) track=\(table.isTracking) decel=\(table.isDecelerating)")
            #endif
            applying = true
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(value.rows.map(\.id))
            let existing = Set(dataSource.snapshot().itemIdentifiers)
            // Reconfigure visible rows too: sender names, avatars and selection can
            // change independently of the message model.
            let visible = Set((table.indexPathsForVisibleRows ?? []).compactMap { dataSource.itemIdentifier(for: $0) })
            snapshot.reconfigureItems(value.rows.filter {
                existing.contains($0.id) && (oldRows[$0.id] != $0 || (reconfigureVisible && visible.contains($0.id)))
            }.map(\.id))
            // Rows prepended while the top edge is rubber-banding: UIKit's bounce would
            // spring back toward the old top after the anchor moves it into the new
            // content, which reads as the list jumping. Stop the bounce first.
            if !follow, pendingAnchor != nil, table.isDecelerating,
               table.contentOffset.y < -table.adjustedContentInset.top {
                table.setContentOffset(CGPoint(x: 0, y: -table.adjustedContentInset.top), animated: false)
            }
            let completion: () -> Void = { [weak self] in
                guard let self else { return }
                table.layoutIfNeeded()
                if !self.applyNavigation() {
                    if follow && self.followingLatest {
                        self.pinToLatest()
                        let shift = (table.contentSize.height + table.adjustedContentInset.bottom - table.bounds.height) - oldMaxOffset
                        if wasPinned, self.navigationSnapshot == nil, !self.incomingInsertions.isEmpty {
                            self.slideVisibleCells(by: shift)
                        }
                    } else {
                        self.restorePendingAnchor()
                        // Hosting cells above the anchor can still finish
                        // measuring after the snapshot has been restored.
                        // Follow that correction before re-baselining the
                        // geometry, otherwise the reader keeps the shifted
                        // position.
                        self.applyGeometryDrift()
                    }
                }
                self.pendingAnchor = nil
                self.applying = false
                self.hasAppliedSnapshot = true
                self.previousSize = table.bounds.size
                self.resizingViewport = false
                self.resizeAnchor = nil
                self.stableAnchor = self.captureAnchor()
                self.geometryReference = self.captureGeometryReference()
                self.scheduleViewport()
                if let queued = self.queuedUpdate {
                    self.queuedUpdate = nil
                    self.update(queued)
                } else {
                    self.flushDeferredAppearance()
                }
            }
            if pendingAnchor != nil, table.isTracking {
                // Batch insertion adjusts UITableView's offset without rebasing
                // its active pan. The next touch then restores the old offset.
                // Reload this snapshot and let our message anchor supply the
                // offset delta through UIScrollView, preserving the pan velocity.
                dataSource.applySnapshotUsingReloadData(snapshot, completion: completion)
            } else {
                dataSource.apply(snapshot, animatingDifferences: false, completion: completion)
            }
            // The apply completion may run after the next frame has been
            // committed. Correct the offset in the same run-loop turn as the
            // snapshot so prepended history never shifts what is on screen,
            // even while the scroll view is tracking or decelerating.
            if pendingAnchor != nil {
                table.layoutIfNeeded()
                restorePendingAnchor()
            }
        }

        private func applyNavigation() -> Bool {
            guard parent.ready, let request = parent.scrollRequest,
                  request.id != consumedScrollID, let table else { return false }
            let targetIndex: Int?
            if let id = request.messageID {
                guard let index = rowIndicesByMessageID[id] else { return false }
                targetIndex = request.alignUnreadBoundary && index > 0 && parent.rows[index - 1].id == "unread"
                    ? index - 1 : index
            } else {
                targetIndex = parent.rows.indices.last
            }
            cancelNavigationAnimation()
            // Explicit navigation owns this entire geometry pass, as Telegram's scrollTo does.
            // Clear old policies BEFORE UIKit can synchronously send scroll/layout callbacks.
            consumedScrollID = request.id
            let wasAdjusting = adjusting
            adjusting = true
            followingLatest = request.messageID == nil && parent.reachedNewest
            layoutFollowing = false
            resizeFollowing = false
            pendingAnchor = nil
            pendingPanTranslation = nil
            layoutAnchor = nil
            resizeAnchor = nil
            stableAnchor = nil
            geometryReference = nil
            table.setContentOffset(table.contentOffset, animated: false)
            let sourceAnchor = captureAnchor()
            let sourceIndex = visiblePaths.first?.row ?? 0
            let direction: CGFloat = (targetIndex ?? 0) >= sourceIndex ? 1 : -1
            let snapshot = request.animated && hasAppliedSnapshot && !UIAccessibility.isReduceMotionEnabled
                ? table.snapshotView(afterScreenUpdates: false) : nil
            if let id = request.messageID {
                let path = IndexPath(row: targetIndex!, section: 0)
                table.scrollToRow(at: path, at: request.offset == nil ? .middle : .top, animated: false)
                table.layoutIfNeeded()
                if let offset = request.offset, targetIndex == rowIndicesByMessageID[id] {
                    // Persisted reading offsets are relative to the unobscured viewport,
                    // not the extra table area that now scrolls behind the title bar.
                    restore(ChatReadingPosition(messageID: id, offset: offset + Double(parent.topObstruction)))
                }
                if request.highlight, let cell = table.cellForRow(at: path) {
                    cell.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.14)
                    UIView.animate(withDuration: 0.8, delay: 0.2, options: [.allowUserInteraction]) { cell.backgroundColor = .clear }
                    UIAccessibility.post(notification: .layoutChanged, argument: cell)
                }
            } else {
                // Measure the genuine last row directly, instead of animating through
                // an estimated contentSize that changes along the way.
                if let targetIndex {
                    table.scrollToRow(at: IndexPath(row: targetIndex, section: 0), at: .bottom, animated: false)
                }
                pinToLatest()
            }
            stableAnchor = captureAnchor()
            geometryReference = captureGeometryReference()
            previousSize = table.bounds.size
            resizingViewport = false
            adjusting = wasAdjusting
            let moved = sourceAnchor?.messageID != stableAnchor?.messageID ||
                abs((sourceAnchor?.offset ?? 0) - (stableAnchor?.offset ?? 0)) > 1
            if moved, let snapshot, let container = table.superview {
                snapshot.frame = table.frame
                snapshot.isUserInteractionEnabled = false
                container.insertSubview(snapshot, aboveSubview: table)
                navigationSnapshot = snapshot
                let travel = direction * min(160, table.bounds.height * 0.25)
                for cell in table.visibleCells {
                    let animation = CABasicAnimation(keyPath: "transform.translation.y")
                    animation.fromValue = travel; animation.toValue = 0
                    animation.duration = 0.25
                    animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    animation.isAdditive = true
                    cell.layer.add(animation, forKey: "history.navigation")
                }
                UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    snapshot.alpha = 0
                    snapshot.transform = CGAffineTransform(translationX: 0, y: -travel)
                } completion: { [weak self] _ in
                    snapshot.removeFromSuperview()
                    guard let self, self.navigationSnapshot === snapshot else { return }
                    self.navigationSnapshot = nil
                    self.scheduleViewport()
                }
            }
            return true
        }

        private func cancelNavigationAnimation() {
            navigationSnapshot?.layer.removeAllAnimations()
            navigationSnapshot?.removeFromSuperview()
            navigationSnapshot = nil
            for cell in table?.visibleCells ?? [] { cell.layer.removeAnimation(forKey: "history.navigation") }
        }

        private var visiblePaths: [IndexPath] {
            guard let table else { return [] }
            let top = table.contentOffset.y + table.adjustedContentInset.top
            let bottom = table.contentOffset.y + table.bounds.height - table.adjustedContentInset.bottom
            return (table.indexPathsForVisibleRows ?? []).filter {
                let rect = table.rectForRow(at: $0)
                return rect.maxY > top + 0.5 && rect.minY < bottom - 0.5
            }.sorted()
        }

        private func captureAnchor(skipping unstable: Set<String> = []) -> ChatReadingPosition? {
            guard let table else { return nil }
            var fallback: ChatReadingPosition?
            for path in visiblePaths {
                guard let id = dataSource.itemIdentifier(for: path),
                      let message = rowsByID[id]?.messages.first else { continue }
                let position = ChatReadingPosition(messageID: message.id,
                                                   offset: Double(table.rectForRow(at: path).minY - table.contentOffset.y))
                guard unstable.contains(id) else { return position }
                if fallback == nil { fallback = position }
            }
            return fallback
        }

        /// Pins the row captured before a structural change back to the screen
        /// position it had before the change. UIKit's batch updates move the
        /// offset on their own — sometimes by the whole content-size delta —
        /// so the correction targets the captured screen position instead of
        /// trusting whatever offset the update produced.
        private func restorePendingAnchor() {
            guard !adjusting, let anchor = pendingAnchor, let table,
                  minY(forMessage: anchor.messageID) != nil else { return }
            pendingAnchor = nil
            let translation = pendingPanTranslation
            pendingPanTranslation = nil
            let travel = table.isTracking ? translation.map {
                table.panGestureRecognizer.translation(in: table).y - $0
            } ?? 0 : 0
            adjusting = true
            defer { adjusting = false }
            #if DEBUG
            ScrollTrace.log("restorePending rows=\(currentRowCount)/\(parent.rows.count) anchor=\(anchor.messageID >> 20) y=\(Int(table.contentOffset.y)) target=\(minY(forMessage: anchor.messageID).map { Int($0 - CGFloat(anchor.offset)) } ?? -99999)")
            #endif
            // Moving the offset makes estimated rows at the top of the new
            // viewport visible; UIKit measures them and their real heights can
            // move the anchor again by tens of points. Settle the correction
            // before handing control back, exactly like `pinToLatest` does for
            // the bottom edge. This stays inside one run-loop turn, so it can
            // never rewind a moving finger.
            for _ in 0..<6 {
                guard let newMinY = minY(forMessage: anchor.messageID) else { break }
                let target = newMinY - CGFloat(anchor.offset) - travel
                if abs(target - table.contentOffset.y) <= 0.5 { break }
                setOffset(target)
                table.layoutIfNeeded()
                // Enumerating the visible rows is what forces the measurement.
                _ = captureGeometryReference()
            }
            // Apply the structural correction once. Reapplying this captured
            // position in later layout/completion callbacks rewinds a moving
            // finger or a decelerating scroll view to an old frame.
            geometryReference = captureGeometryReference()
        }

        private var currentRowCount: Int {
            guard let table, table.numberOfSections > 0 else { return 0 }
            return table.numberOfRows(inSection: 0)
        }

        private func minY(forMessage id: Int64) -> CGFloat? {
            guard let table,
                  // Only trust the geometry once the table actually shows the
                  // rows described by `parent`; between `apply` and the batch
                  // update the table still holds the previous snapshot.
                  currentRowCount == parent.rows.count,
                  let index = rowIndicesByMessageID[id],
                  dataSource.itemIdentifier(for: IndexPath(row: index, section: 0)) == parent.rows[index].id else { return nil }
            return table.rectForRow(at: IndexPath(row: index, section: 0)).minY
        }

        /// Date/unread headings can occupy either edge of the viewport; skip
        /// them rather than dropping geometry tracking for the whole frame.
        private func captureGeometryReference() -> GeometryReference? {
            guard let table else { return nil }
            let origins: [(messageID: Int64, minY: CGFloat)] = visiblePaths.compactMap { path in
                guard let id = dataSource.itemIdentifier(for: path),
                      let message = rowsByID[id]?.messages.first else { return nil }
                return (message.id, table.rectForRow(at: path).minY)
            }
            return origins.isEmpty ? nil : GeometryReference(rowOrigins: origins)
        }

        /// Re-reads the geometry reference after forcing any pending row
        /// measurements, and returns how far the reference row moved in
        /// content coordinates since the previous reading. Non-zero means
        /// rows above it were measured and every row below — including the
        /// viewport — moved by that amount.
        ///
        /// The enumeration inside `captureGeometryReference` is what makes
        /// `UITableView` measure the rows that just entered the viewport, so
        /// the comparison has to happen *after* it: checking the old geometry
        /// first would let the measurement slip into the next baseline
        /// unannounced, and the reader would lose that scroll distance.
        private func settleGeometryReference() -> CGFloat? {
            let previous = geometryReference
            let captured = captureGeometryReference()
            // Choose the current reading edge from the overlap. While scrolling
            // down, the old first row can leave the screen and change height;
            // its successor's saved origin includes that correction. While
            // scrolling up, the former first row follows newly measured rows.
            let reference = captured?.rowOrigins.first { current in
                previous?.rowOrigins.contains { $0.messageID == current.messageID } == true
            } ?? previous?.rowOrigins.first
            guard let reference,
                  let old = previous?.rowOrigins.first(where: { $0.messageID == reference.messageID }),
                  let minY = minY(forMessage: reference.messageID) else {
                geometryReference = captured ?? previous
                return nil
            }
            let drift = minY - old.minY
            guard abs(drift) > 0.5 else {
                geometryReference = captured ?? previous
                return nil
            }
            // The caller moves the offset by `drift`, so the new baseline has
            // to describe the corrected geometry.
            geometryReference = captured ?? GeometryReference(rowOrigins: [(reference.messageID, minY)])
            return drift
        }

        /// Follows a row-height correction without cancelling the scroll that
        /// is in flight: the offset moves by the same amount the rows did.
        private func applyGeometryDrift() {
            guard let table, let drift = settleGeometryReference() else { return }
            // Parked at the bottom, UIKit clamps the offset itself as soon as
            // rows above shrink the content, which keeps the bottom edge
            // pinned already. Following that drift again would lift the
            // reader off the newest message.
            if drift < 0 && abs(distanceToBottom) < 0.5 { return }
            #if DEBUG
            ScrollTrace.log("drift \(Int(drift))")
            #endif
            setOffset(Double(table.contentOffset.y + drift))
        }

        private var hasPendingNavigation: Bool {
            guard parent.ready, let request = parent.scrollRequest else { return false }
            return request.id != consumedScrollID
        }

        private func restore(_ anchor: ChatReadingPosition) {
            guard let table,
                  let index = rowIndicesByMessageID[anchor.messageID] else { return }
            let y = table.rectForRow(at: IndexPath(row: index, section: 0)).minY - anchor.offset
            setOffset(y)
        }

        private func setOffset(_ y: Double) {
            guard let table else { return }
            let minimum = -table.adjustedContentInset.top
            let maximum = max(minimum, table.contentSize.height - table.bounds.height + table.adjustedContentInset.bottom)
            let target = table.isTracking || table.isDecelerating ? y : min(maximum, max(minimum, y))
            guard abs(target - table.contentOffset.y) > 0.5 else { return }
            #if DEBUG
            ScrollTrace.log("setOffset \(Int(table.contentOffset.y))->\(Int(target)) track=\(table.isTracking) decel=\(table.isDecelerating) applying=\(applying)")
            #endif
            let wasAdjusting = adjusting
            adjusting = true
            // Geometry compensation is not a new scroll command. The animated:
            // API stops UIKit's current deceleration, even with animated=false.
            // A direct offset adjustment preserves its velocity (as in ListView).
            table.contentOffset = CGPoint(x: 0, y: target)
            adjusting = wasAdjusting
        }

        /// Pins the bottom edge while freshly appended rows are measured.
        /// Estimated heights change `contentSize` during layout, so settle the
        /// geometry before trusting the computed bottom offset.
        private func pinToLatest() {
            guard let table else { return }
            let wasAdjusting = adjusting
            adjusting = true
            defer { adjusting = wasAdjusting }
            for _ in 0..<3 {
                let y = max(-table.adjustedContentInset.top,
                            table.contentSize.height - table.bounds.height + table.adjustedContentInset.bottom)
                guard abs(table.contentOffset.y - y) > 0.5 else { break }
                table.contentOffset = CGPoint(x: 0, y: y)
                table.layoutIfNeeded()
                // Enumerating the visible rows forces any pending measurement,
                // so the stability check below sees the final content size.
                geometryReference = captureGeometryReference()
            }
        }

        private func beforeResize() {
            guard !resizingViewport else { return }
            cancelNavigationAnimation()
            resizingViewport = true
            resizeAnchor = stableAnchor
            resizeFollowing = followingLatest
        }

        func beforeLayout() {
            guard !applying, !adjusting, let table, !table.isTracking, !table.isDecelerating else { return }
            layoutAnchor = resizingViewport ? resizeAnchor : stableAnchor
            layoutFollowing = (resizingViewport ? resizeFollowing : followingLatest) && parent.reachedNewest
        }

        func afterLayout() {
            guard !adjusting, let table else { return }
            if applying {
                // The layout pass that carries the new rows must not move the
                // anchor that was captured before the snapshot was applied.
                // Once that one-shot correction is done, later measurement of
                // rows above the viewport still has to be followed.
                if pendingAnchor != nil { restorePendingAnchor() }
                else if !followingLatest { applyGeometryDrift() }
                return
            }
            let resized = resizingViewport || previousSize != table.bounds.size
            if previousSize.width != table.bounds.width { measuredHeights.removeAll() }
            previousSize = table.bounds.size
            if !table.isTracking && !table.isDecelerating {
                if (layoutFollowing || followingLatest) && parent.reachedNewest {
                    // A layout pass may have measured rows while the list was
                    // parked at the bottom; re-pin until the geometry settles.
                    pinToLatest()
                } else if resized, let anchor = layoutAnchor {
                    restore(anchor)
                } else {
                    // Ordinary row layout is not a viewport resize. Restoring
                    // a stale screen anchor here undoes a just-started scroll.
                    applyGeometryDrift()
                }
            } else {
                // While the finger or the deceleration owns the offset, only
                // follow the row-height correction itself.
                applyGeometryDrift()
            }
            layoutAnchor = nil
            resizingViewport = false
            resizeAnchor = nil
            stableAnchor = captureAnchor()
            if resized { scheduleViewport() }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            #if DEBUG
            ScrollTrace.log("beginDrag y=\(Int(scrollView.contentOffset.y)) applying=\(applying) adjusting=\(adjusting) resizing=\(resizingViewport)")
            if momentumProbeEnabled { momentumProbeDrags += 1; updateMomentumProbe() }
            if momentumProbeEnabled, let position = captureAnchor() {
                trackingProbe = (position, scrollView.panGestureRecognizer.translation(in: scrollView).y)
            }
            #endif
            followingLatest = false
            cancelNavigationAnimation()
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            #if DEBUG
            if momentumProbeEnabled {
                momentumProbeStart = decelerate ? scrollView.contentOffset.y : nil
                momentumProbeTravel = 0
                updateMomentumProbe()
            }
            #endif
            if !decelerate { scheduleViewport(); flushDeferredAppearance() }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !applying, !adjusting, let table else { return }
            // A keyboard/safe-area resize can send didScroll before layout.
            // Preserve the previous follow/anchor policy until its new bounds
            // have been laid out, instead of interpreting it as user scrolling.
            guard !resizingViewport, previousSize == table.bounds.size else { return }
            #if DEBUG
            ScrollTrace.log("scroll y=\(Int(table.contentOffset.y)) h=\(Int(table.contentSize.height)) track=\(table.isTracking) decel=\(table.isDecelerating)")
            if table.isDecelerating, let start = momentumProbeStart {
                momentumProbeTravel = max(momentumProbeTravel, abs(table.contentOffset.y - start))
                updateMomentumProbe()
            }
            #endif
            // `UITableView` measures rows that scroll into view during
            // `setContentOffset`, without a layout pass. Follow that
            // correction so the scroll distance the reader produced is kept.
            // `applyGeometryDrift` re-captures the reference after forcing
            // those measurements, so no separate capture is needed here.
            applyGeometryDrift()
            #if DEBUG
            if momentumProbeEnabled, table.isTracking {
                let translation = table.panGestureRecognizer.translation(in: table).y
                if let previous = trackingProbe, let minY = minY(forMessage: previous.position.messageID) {
                    let actual = minY - table.contentOffset.y - CGFloat(previous.position.offset)
                    let expected = translation - previous.translation
                    if abs(actual - expected) > 100 {
                        momentumProbeJumps += 1
                        ScrollTrace.log("trackingJump actual=\(Int(actual)) expected=\(Int(expected))")
                    }
                }
                trackingProbe = captureAnchor().map { ($0, translation) }
                updateMomentumProbe()
            }
            #endif
            stableAnchor = captureAnchor()
            let userScrolling = table.isTracking || table.isDecelerating
            followingLatest = parent.reachedNewest && (distanceToBottom < 24 ||
                                                       (followingLatest && !userScrolling))
            // When a late measurement shrinks the content while the list sits
            // at the bottom, `UITableView` animates its own offset adjustment
            // and can park the newest message off-screen. The reader is
            // following the latest message and nothing else owns the offset,
            // so pin the bottom edge back down.
            if followingLatest, !table.isTracking, !table.isDecelerating,
               distanceToBottom > 0.5 {
                pinToLatest()
            }
            scheduleViewport()
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { scheduleViewport(); flushDeferredAppearance() }
        #if DEBUG
        private func updateMomentumProbe() {
            guard momentumProbeEnabled else { return }
            table?.accessibilityValue = "inertia:\(Int(momentumProbeTravel));rows:\(parent.rows.count);drags:\(momentumProbeDrags);jumps:\(momentumProbeJumps)"
        }
        #endif
        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            if followingLatest && parent.reachedNewest { pinToLatest() }
            scheduleViewport()
        }

        func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
            guard let id = dataSource.itemIdentifier(for: indexPath) else { return 90 }
            if let measured = measuredHeights[id] { return measured }
            return rowsByID[id].map(estimate(for:)) ?? 90
        }

        func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
            guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
            measuredHeights[id] = cell.bounds.height
            if incomingInsertions.remove(id) != nil, !outgoingInsertions.contains(id),
               tableView.contentSize.height <= tableView.bounds.height {
                // Short conversations have nothing to slide; fade the new row in.
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.2
                cell.contentView.layer.add(fade, forKey: "history.outgoing")
                return
            }
            guard outgoingInsertions.remove(id) != nil else { return }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0; fade.toValue = 1
            let group = CAAnimationGroup()
            group.duration = UIAccessibility.isReduceMotionEnabled ? 0.15 : 0.25
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            group.animations = [fade]
            if !UIAccessibility.isReduceMotionEnabled {
                let rise = CABasicAnimation(keyPath: "transform.translation.y")
                rise.fromValue = min(60, max(24, cell.bounds.height / 2)); rise.toValue = 0
                group.animations?.append(rise)
            }
            // Animate presentation only; measured row heights and the reader's
            // scroll anchor remain stable throughout the send transition.
            cell.contentView.layer.add(group, forKey: "history.outgoing")
        }

        private var distanceToBottom: CGFloat {
            guard let table else { return .infinity }
            return table.contentSize.height + table.adjustedContentInset.bottom - table.contentOffset.y - table.bounds.height
        }

        private func scheduleViewport() {
            guard !viewportScheduled else { return }
            viewportScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.viewportScheduled = false
                guard !self.applying, !self.adjusting, self.navigationSnapshot == nil, self.parent.ready,
                      self.consumedScrollID == self.parent.scrollRequest?.id,
                      let table = self.table, table.window != nil,
                      let anchor = self.captureAnchor() else { return }
                let scrolling = table.isTracking || table.isDecelerating
                let paths = self.visiblePaths
                // Telegram preloads well before the edge. Two screens of slack in points
                // (plus the old row margin for short pages) means a page normally lands
                // before a fast fling reaches the end of the loaded history.
                let slack = table.bounds.height * 2
                let topInset = table.adjustedContentInset.top
                let nearOlder = table.contentOffset.y + topInset < slack || (paths.first?.row ?? .max) < 5
                let nearNewer = self.distanceToBottom < slack || (paths.last?.row ?? 0) >= self.parent.rows.count - 5
                // While scrolling only edge proximity matters; reading position, read
                // receipts and the latest button are reported at most ~10 times a second
                // and always once more when the scroll settles.
                let now = CACurrentMediaTime()
                let edgesChanged = self.lastViewportEdges?.older != nearOlder || self.lastViewportEdges?.newer != nearNewer
                if scrolling, !edgesChanged, now - self.lastViewportReport < 0.1 { return }
                self.lastViewportEdges = (nearOlder, nearNewer)
                self.lastViewportReport = now
                let ids = paths.flatMap { path in
                    self.dataSource.itemIdentifier(for: path).flatMap { self.rowsByID[$0]?.messages.map(\.id) } ?? []
                }
                let latest = self.parent.reachedNewest && self.distanceToBottom < 24
                if scrolling {
                    self.followingLatest = latest
                } else if latest {
                    self.followingLatest = true
                }
                #if DEBUG
                ScrollTrace.log("viewport first=\(paths.first?.row ?? -1) last=\(paths.last?.row ?? -1) of \(self.parent.rows.count) older=\(nearOlder) settled=\(!scrolling)")
                #endif
                let readingPosition = ChatReadingPosition(messageID: anchor.messageID,
                    offset: anchor.offset - Double(self.parent.topObstruction))
                self.parent.onViewport(ChatHistoryViewport(position: readingPosition, visibleMessageIDs: ids, atLatest: latest,
                                                           nearOlder: nearOlder, nearNewer: nearNewer, settled: !scrolling))
            }
        }

        /// Applies an appearance change that was held back while the reader scrolled.
        private func flushDeferredAppearance() {
            guard deferredAppearance, !applying, let table, !table.isTracking, !table.isDecelerating else { return }
            update(parent)
        }

        /// Rough per-kind heights, so rows entering from a prepended page start close to
        /// their measured size and the drift correction stays small.
        private func estimate(for row: ChatHistoryRow) -> CGFloat {
            if row.heading != nil { return 33 }
            guard let message = row.messages.first else { return 90 }
            if row.album != nil, !row.expandedAlbum { return 260 }
            let name: CGFloat = message.outgoing || row.continuesSender ? 0 : 16
            switch message.kind {
            case .text:
                let lines = max(1, message.text.split(separator: "\n", omittingEmptySubsequences: false)
                    .reduce(0) { $0 + max(1, Int(ceil(Double($1.count) / 17))) })
                return 15 + name + 24 + CGFloat(min(lines, 40)) * 22
            case .service: return 36
            case .photo, .video, .animation, .paidMedia: return 260 + name
            case .sticker, .videoNote: return 175
            case .voice, .call, .dice: return 70 + name
            default: return 110 + name
            }
        }

        /// Moves the on-screen cells by `shift` and springs them back, so content pushed up
        /// by newly appended rows slides rather than jumps. Layer-only: geometry, scroll
        /// offset and measured heights are already final.
        private func slideVisibleCells(by shift: CGFloat) {
            guard let table, shift > 1, shift < table.bounds.height, !UIAccessibility.isReduceMotionEnabled else { return }
            for cell in table.visibleCells {
                let spring = CASpringAnimation(keyPath: "transform.translation.y")
                spring.fromValue = shift; spring.toValue = 0
                spring.mass = 1; spring.stiffness = 340; spring.damping = 34
                spring.duration = min(0.5, spring.settlingDuration)
                spring.isAdditive = true
                cell.layer.add(spring, forKey: "history.incoming")
            }
            incomingInsertions.removeAll()
        }

        // MARK: Swipe to reply

        private func row(at point: CGPoint, in table: UITableView) -> (UITableViewCell, ChatHistoryRow)? {
            guard let path = table.indexPathForRow(at: point), let cell = table.cellForRow(at: path),
                  let id = dataSource.itemIdentifier(for: path), let row = rowsByID[id] else { return nil }
            return (cell, row)
        }

        /// ChatSwipeToReplyRecognizer's arbitration: left, mostly horizontal, on a row that
        /// supports replies. Everything else stays with the scroll view.
        fileprivate func isReplySwipe(_ pan: UIPanGestureRecognizer, in table: UITableView) -> Bool {
            let velocity = pan.velocity(in: table)
            guard velocity.x < 0, abs(velocity.x) > abs(velocity.y) * 1.5 else { return false }
            guard let (_, row) = row(at: pan.location(in: table), in: table) else { return false }
            return parent.swipeReply(row) != nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === swipeRecognizer, let table, !table.isDecelerating,
                  isReplySwipe(swipeRecognizer, in: table),
                  let (cell, row) = row(at: swipeRecognizer.location(in: table), in: table),
                  let action = parent.swipeReply(row) else { return false }
            swipe = SwipeState(cell: cell, action: action)
            return true
        }

        @objc private func handleSwipe(_ pan: UIPanGestureRecognizer) {
            guard let table, var state = swipe, let cell = state.cell else { return }
            let translation = pan.translation(in: table).x
            let offset = SwipeToReplyMetrics.offset(translation: translation, threshold: state.action.threshold)
            let progress = min(1, max(0, -offset / state.action.threshold))
            switch pan.state {
            case .began, .changed:
                cell.contentView.transform = CGAffineTransform(translationX: offset, y: 0)
                let icon = SwipeReplyIcon.installed(in: cell)
                icon.update(progress: progress, armed: progress >= 1)
                if progress >= 1, !state.armed {
                    state.armed = true
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                } else if progress < 1 {
                    state.armed = false
                }
                swipe = state
            case .ended, .cancelled, .failed:
                let committed = pan.state == .ended
                    && SwipeToReplyMetrics.isCommitted(translation: translation, threshold: state.action.threshold)
                swipe = nil
                UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                               options: [.allowUserInteraction, .beginFromCurrentState]) {
                    cell.contentView.transform = .identity
                    cell.viewWithTag(SwipeReplyIcon.tag)?.alpha = 0
                } completion: { _ in
                    if cell.contentView.transform == .identity { cell.viewWithTag(SwipeReplyIcon.tag)?.removeFromSuperview() }
                }
                if committed { state.action.reply() }
            default: break
            }
        }
    }
}

/// Telegram's reply arrow: a white disc with a progress ring, revealed at the trailing
/// edge of the row as the content slides left.
private final class SwipeReplyIcon: UIView {
    static let tag = 0x5357_5250
    private let ring = CAShapeLayer()
    private let arrow = UIImageView(image: UIImage(systemName: "arrowshape.turn.up.left.fill",
                                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)))
    private var armed = false

    static func installed(in cell: UITableViewCell) -> SwipeReplyIcon {
        if let icon = cell.viewWithTag(tag) as? SwipeReplyIcon { icon.alpha = 1; return icon }
        let icon = SwipeReplyIcon(frame: CGRect(x: 0, y: 0, width: 34, height: 34))
        icon.tag = tag
        icon.center = CGPoint(x: cell.bounds.width - 29, y: cell.bounds.midY)
        icon.autoresizingMask = [.flexibleLeftMargin, .flexibleTopMargin, .flexibleBottomMargin]
        cell.insertSubview(icon, belowSubview: cell.contentView)
        return icon
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .white
        layer.cornerRadius = frame.width / 2
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.12; layer.shadowRadius = 4; layer.shadowOffset = CGSize(width: 0, height: 1)
        ring.path = UIBezierPath(arcCenter: CGPoint(x: frame.width / 2, y: frame.height / 2), radius: frame.width / 2 - 1,
                                 startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = UIColor(WeColors.green).cgColor
        ring.lineWidth = 2; ring.lineCap = .round; ring.strokeEnd = 0
        layer.addSublayer(ring)
        arrow.tintColor = UIColor(WeColors.green)
        arrow.center = CGPoint(x: frame.width / 2, y: frame.height / 2)
        addSubview(arrow)
    }

    required init?(coder: NSCoder) { nil }

    func update(progress: CGFloat, armed: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.strokeEnd = progress
        CATransaction.commit()
        alpha = min(1, progress * 1.2)
        let scale = 0.65 + 0.35 * progress
        guard armed != self.armed else {
            if !armed { transform = CGAffineTransform(scaleX: scale, y: scale) }
            return
        }
        self.armed = armed
        UIView.animate(withDuration: 0.2, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            let target = armed ? 1.08 : scale
            self.transform = CGAffineTransform(scaleX: target, y: target)
        }
    }
}

private final class HistoryTableView: UITableView {
    /// Lets the coordinator hand a leftward swipe on a message to swipe-to-reply.
    var scrollPanShouldBegin: ((UIPanGestureRecognizer) -> Bool)?
    var beforeLayout: (() -> Void)?
    var afterLayout: (() -> Void)?
    var beforeResize: (() -> Void)?
    override var frame: CGRect {
        willSet { if frame.size != newValue.size { beforeResize?() } }
    }
    override var bounds: CGRect {
        willSet { if bounds.size != newValue.size { beforeResize?() } }
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer, let shouldBegin = scrollPanShouldBegin,
           !shouldBegin(panGestureRecognizer) { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func layoutSubviews() {
        beforeLayout?()
        super.layoutSubviews()
        afterLayout?()
    }
}
