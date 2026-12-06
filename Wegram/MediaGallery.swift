import UIKit
import SwiftUI
import AVFoundation
import Combine
import Photos

// UIKit port of Telegram-iOS GalleryUI (GalleryController, GalleryControllerNode, GalleryPagerNode,
// ZoomableContentGalleryItemNode, ChatItemGalleryFooterContentNode, GalleryTitleView,
// ChatVideoGalleryItemScrubberView). GalleryUI itself depends on Postbox/TelegramCore/AccountContext,
// so its layout constants and behaviour are reproduced here on top of TDLib. Icons are Telegram's own.

/// Global frames of visible media bubbles, used for the open/close zoom transition.
@MainActor
enum GalleryTransitionRegistry {
    static var frames: [Int64: CGRect] = [:]
    static var images: [Int64: UIImage] = [:]
}

struct GalleryActions {
    var forward: (MessageItem) -> Void
    var delete: (MessageItem) -> Void
    var showInChat: (MessageItem) -> Void
}

@MainActor
final class MediaGalleryController: UIViewController, UIScrollViewDelegate {
    private let store: TelegramStore
    private let chatID: Int64
    private let filter: String
    private let actions: GalleryActions
    private var items: [MessageItem]
    private var centralIndex: Int
    private var totalCount: Int?
    /// Absolute 1-based position (oldest first) of a known message, from getChatMessagePosition.
    private var knownPosition: (messageID: Int64, index: Int)?
    private var loadingOlder = false, loadingNewer = false
    private var reachedOldest = false, reachedNewest = false

    private let backgroundView = UIView()
    private let dismissScroll = UIScrollView()
    private let pager = UIScrollView()
    private var pages: [Int: GalleryPageView] = [:]
    private let pageGap: CGFloat = 20
    private let leftFade = GalleryEdgeFade(leading: true)
    private let rightFade = GalleryEdgeFade(leading: false)

    private let topShade = GalleryGradientView(top: true)
    private let bottomShade = GalleryGradientView(top: false)
    private let backButton = GalleryGlassButton(symbol: "chevron.left")
    private let moreButton = GalleryGlassButton(asset: "TGGalleryMore")
    private let titleView = GalleryTitleCapsule()
    private let counterView = GalleryCounterCapsule()
    private let footer = GalleryFooterView()
    private let thumbnails = GalleryThumbnailStrip()

    private var controlsHidden = false
    private var isDismissing = false
    private var applyingPages = false
    /// Set while viewDidLayoutSubviews runs, so chrome updates don't schedule another layout pass.
    private var isLayingOut = false
    private var counterTimer: Timer?
    private var progressObservation: StoreObservation?
    private var permissions: [Int64: (forward: Bool, save: Bool, delete: Bool)] = [:]

    static func present(store: TelegramStore, message: MessageItem, loaded: [MessageItem], actions: GalleryActions) {
        guard let presenter = UIApplication.shared.topViewController else { return }
        let filter = TelegramStore.galleryFilter(for: message)
        let sameKind = loaded.filter { $0.chatID == message.chatID && (message.kind == .animation ? $0.kind == .animation : ($0.kind == .photo || $0.kind == .video)) }
        let controller = MediaGalleryController(store: store, message: message, initial: sameKind, filter: filter, actions: actions)
        controller.modalPresentationStyle = .overFullScreen
        controller.modalPresentationCapturesStatusBarAppearance = true
        presenter.present(controller, animated: false)
    }

    private init(store: TelegramStore, message: MessageItem, initial: [MessageItem], filter: String, actions: GalleryActions) {
        self.store = store
        self.chatID = message.chatID
        self.filter = filter
        self.actions = actions
        var list = initial
        if !list.contains(where: { $0.id == message.id }) { list.append(message) }
        list.sort { $0.id < $1.id }
        self.items = list
        self.centralIndex = list.firstIndex { $0.id == message.id } ?? 0
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var prefersStatusBarHidden: Bool { controlsHidden }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .all }
    private var current: MessageItem? { items.indices.contains(centralIndex) ? items[centralIndex] : nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        backgroundView.backgroundColor = .black
        view.addSubview(backgroundView)

        dismissScroll.delegate = self
        dismissScroll.showsVerticalScrollIndicator = false
        dismissScroll.alwaysBounceVertical = false
        dismissScroll.contentInsetAdjustmentBehavior = .never
        dismissScroll.delaysContentTouches = false
        dismissScroll.isDirectionalLockEnabled = true
        dismissScroll.scrollsToTop = false
        view.addSubview(dismissScroll)

        pager.delegate = self
        pager.isPagingEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.contentInsetAdjustmentBehavior = .never
        pager.isDirectionalLockEnabled = true
        pager.delaysContentTouches = false
        pager.scrollsToTop = false
        dismissScroll.addSubview(pager)
        [leftFade, rightFade].forEach { $0.alpha = 0; $0.isUserInteractionEnabled = false; view.addSubview($0) }

        [topShade, bottomShade].forEach { $0.isUserInteractionEnabled = false; view.addSubview($0) }
        view.addSubview(titleView)
        view.addSubview(counterView)
        view.addSubview(backButton)
        view.addSubview(moreButton)
        view.addSubview(thumbnails)
        view.addSubview(footer)
        backButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        backButton.accessibilityLabel = "返回"
        moreButton.accessibilityLabel = "更多"
        moreButton.showsMenuAsPrimaryAction = true
        titleView.onTap = { [weak self] in
            guard let self, let message = self.current else { return }
            self.dismissGallery(animated: true) { self.actions.showInChat(message) }
        }
        footer.onForward = { [weak self] in
            guard let self, let message = self.current else { return }
            self.dismissGallery(animated: true) { self.actions.forward(message) }
        }
        footer.onOpenLink = { [weak self] url in
            guard let self else { return }
            if let tag = MessageHashtag(url: url) {
                let search = ChatHistorySearchView(store: self.store, chatID: self.chatID, chat: self.store.chat(by: self.chatID),
                                                  onSelectMessage: { [weak self] id in
                    guard let self, let message = self.store.searchResults[self.chatID]?.first(where: { $0.id == id }) else { return }
                    self.dismiss(animated: true) {
                        self.dismissGallery(animated: true) { self.actions.showInChat(message) }
                    }
                }, onOpenGallery: { [weak self] message, loaded in
                    guard let self else { return }
                    Self.present(store: self.store, message: message, loaded: loaded, actions: self.actions)
                }, query: tag.query)
                self.present(UIHostingController(rootView: NavigationStack { search }), animated: true)
            } else {
                self.dismissGallery(animated: true) { self.store.openLink(url) }
            }
        }
        footer.onDelete = { [weak self] in self?.confirmDelete() }
        footer.onPlayPause = { [weak self] in self?.currentPage?.togglePlayback() }
        footer.onSeek = { [weak self] delta in self?.currentPage?.seek(by: delta) }
        footer.onScrub = { [weak self] fraction, ended in self?.currentPage?.scrub(to: fraction, ended: ended) }
        thumbnails.onSelect = { [weak self] index in self?.scroll(to: index, animated: true) }

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        tap.require(toFail: doubleTap)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        [tap, doubleTap, press].forEach { pager.addGestureRecognizer($0) }

        progressObservation = StoreObservation(track: { [weak store] in _ = store?.fileProgress }) { [weak self] in
            self?.pages.values.forEach { $0.refreshFiles() }
        }
        accessibilityViewIsModal = true
        loadPosition()
        loadMore(older: true)
        loadMore(older: false)
    }

    private var didAppear = false
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didAppear else { return }
        didAppear = true
        animateIn()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        isLayingOut = true
        defer { isLayingOut = false }
        let size = view.bounds.size
        let safe = view.safeAreaInsets
        backgroundView.frame = view.bounds
        let wasZero = dismissScroll.contentSize == .zero
        dismissScroll.frame = view.bounds
        dismissScroll.contentSize = CGSize(width: size.width, height: size.height * 3)
        if (wasZero || !dismissScroll.isDragging) && !isDismissing && dismissScroll.contentOffset.y != size.height {
            dismissScroll.contentOffset = CGPoint(x: 0, y: size.height)
        }
        pager.frame = CGRect(x: -pageGap / 2, y: size.height, width: size.width + pageGap, height: size.height)
        if pager.contentSize.width != pageWidth * CGFloat(items.count) || pages.isEmpty { layoutPages(keepIndex: true) }

        leftFade.frame = CGRect(x: 0, y: 0, width: 70, height: size.height)
        rightFade.frame = CGRect(x: size.width - 70, y: 0, width: 70, height: size.height)

        let navHeight = safe.top + 44
        let hiddenShift: CGFloat = controlsHidden ? -navHeight : 0
        topShade.frame = CGRect(x: 0, y: hiddenShift, width: size.width, height: navHeight + 70)
        backButton.frame = CGRect(x: safe.left + 16, y: safe.top + 2 + hiddenShift, width: 44, height: 44)
        moreButton.frame = CGRect(x: size.width - safe.right - 16 - 44, y: safe.top + 2 + hiddenShift, width: 44, height: 44)
        let titleWidth = size.width - (safe.left + 44 + 16 + 8) * 2
        let titleSize = titleView.fittingSize(maxWidth: titleWidth)
        titleView.frame = CGRect(x: floor((size.width - titleSize.width) / 2), y: safe.top + 2 + hiddenShift,
                                 width: titleSize.width, height: titleSize.height)
        let counterSize = counterView.fittingSize()
        counterView.frame = CGRect(x: floor((size.width - counterSize.width) / 2), y: titleView.frame.maxY + 6,
                                   width: counterSize.width, height: counterSize.height)

        let landscape = size.width > size.height
        let thumbnailHeight: CGFloat = thumbnails.isActive && !landscape ? 30 + 22 : 0
        let footerHeight = footer.preferredHeight(width: size.width, bottomInset: safe.bottom, landscape: landscape,
                                                  contentInset: thumbnailHeight)
        let footerShift: CGFloat = controlsHidden ? (thumbnailHeight > 0 ? 106 : 54) : 0
        footer.frame = CGRect(x: 0, y: size.height - footerHeight + footerShift, width: size.width, height: footerHeight)
        footer.layoutContent(bottomInset: safe.bottom, leftInset: safe.left, rightInset: safe.right, contentInset: thumbnailHeight)
        bottomShade.frame = CGRect(x: 0, y: footer.frame.minY - 70, width: size.width, height: footerHeight + 70)
        let buttonBottom = safe.bottom + 8
        thumbnails.frame = CGRect(x: 0, y: size.height - 60 - 30 - buttonBottom + (controlsHidden ? 106 : 0),
                                  width: size.width, height: 30)
        thumbnails.alpha = thumbnails.isActive && !landscape && !controlsHidden ? 1 : 0
    }
}

// MARK: - Paging (GalleryPagerNode)

extension MediaGalleryController {
    private var pageWidth: CGFloat { pager.bounds.width }
    fileprivate var currentPage: GalleryPageView? { pages[centralIndex] }

    fileprivate func layoutPages(keepIndex: Bool) {
        guard pageWidth > 0 else { return }
        applyingPages = true
        pager.contentSize = CGSize(width: pageWidth * CGFloat(items.count), height: pager.bounds.height)
        if keepIndex { pager.contentOffset = CGPoint(x: pageWidth * CGFloat(centralIndex), y: 0) }
        applyingPages = false
        updateVisiblePages()
    }

    fileprivate func updateVisiblePages() {
        let wanted = Set((centralIndex - 1 ... centralIndex + 1).filter { items.indices.contains($0) })
        for (index, page) in pages where !wanted.contains(index) {
            page.deactivate()
            page.removeFromSuperview()
            pages.removeValue(forKey: index)
        }
        for index in wanted {
            let page = pages[index] ?? {
                let page = GalleryPageView(store: store, message: items[index])
                page.onPlaybackChanged = { [weak self, weak page] in
                    guard let self, let page, page === self.currentPage else { return }
                    self.updateFooter()
                }
                page.onZoomChanged = { [weak self, weak page] zoomed in
                    guard let self, page === self.currentPage else { return }
                    self.dismissScroll.isScrollEnabled = !zoomed
                }
                pages[index] = page
                pager.addSubview(page)
                return page
            }()
            page.frame = CGRect(x: CGFloat(index) * pageWidth + pageGap / 2, y: 0,
                                width: pageWidth - pageGap, height: pager.bounds.height)
            page.layoutIfNeeded()
            page.preload()
        }
        for (index, page) in pages { index == centralIndex ? page.activate() : page.deactivate() }
        dismissScroll.isScrollEnabled = !(currentPage?.isZoomed ?? false)
        updateChrome()
    }

    fileprivate func scroll(to index: Int, animated: Bool) {
        guard items.indices.contains(index) else { return }
        pager.setContentOffset(CGPoint(x: pageWidth * CGFloat(index), y: 0), animated: animated)
        if !animated { centralIndexChanged(to: index) }
    }

    private func centralIndexChanged(to index: Int) {
        guard index != centralIndex, items.indices.contains(index) else { return }
        centralIndex = index
        updateVisiblePages()
        showCounterBriefly()
        if index <= 3 { loadMore(older: true) }
        if index >= items.count - 4 { loadMore(older: false) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === pager {
            guard !applyingPages, pageWidth > 0 else { return }
            let position = pager.contentOffset.x / pageWidth
            centralIndexChanged(to: Int(position.rounded()))
            thumbnails.update(progress: position)
            if pager.isDragging { showCounterBriefly() }
        } else if scrollView === dismissScroll {
            dismissScrollChanged()
        }
    }

    // MARK: Loading (GalleryController message view around the anchor)

    fileprivate func loadMore(older: Bool) {
        // Direct-message galleries only page through this conversation's loaded media.
        // Unscoped search would expose other administered topics.
        guard !store.isDirectMessagesChat(chatID) else { return }
        if older ? (loadingOlder || reachedOldest) : (loadingNewer || reachedNewest) { return }
        guard let anchor = older ? items.first : items.last else { return }
        if older { loadingOlder = true } else { loadingNewer = true }
        store.loadGalleryPage(chatID: chatID, filter: filter, fromMessageID: anchor.id,
                              offset: older ? 0 : -40, limit: older ? 40 : 41) { [weak self] received in
            guard let self else { return }
            let known = Set(self.items.map(\.id))
            let fresh = received.filter { !known.contains($0.id) && (older ? $0.id < anchor.id : $0.id > anchor.id) }
            if older { self.loadingOlder = false; self.reachedOldest = fresh.isEmpty }
            else { self.loadingNewer = false; self.reachedNewest = fresh.isEmpty }
            guard !fresh.isEmpty else { return }
            let currentID = self.current?.id
            self.items = (self.items + fresh).sorted { $0.id < $1.id }
            let newIndex = self.items.firstIndex { $0.id == currentID } ?? self.centralIndex
            // Re-key live pages so prepending keeps the visible page in place.
            let shift = newIndex - self.centralIndex
            if shift != 0 {
                self.pages = Dictionary(uniqueKeysWithValues: self.pages.map { ($0.key + shift, $0.value) })
            }
            self.centralIndex = newIndex
            self.layoutPages(keepIndex: true)
            self.updateThumbnails()
            self.updateCounter()
        }
    }

    private func loadPosition() {
        guard !store.isDirectMessagesChat(chatID) else { return }
        guard let message = current else { return }
        store.loadGalleryPosition(chatID: chatID, filter: filter, messageID: message.id) { [weak self] index, total in
            guard let self else { return }
            self.totalCount = total
            self.knownPosition = (message.id, index)
            self.updateCounter()
        }
    }
}

// MARK: - Chrome (GalleryControllerNode.setControlsHidden / GalleryTitleView / footer)

extension MediaGalleryController {
    fileprivate func updateChrome() {
        guard let message = current else { return }
        titleView.set(author: store.authorName(of: message), date: Self.dateLabel(message.date))
        updateCounter()
        updateFooter()
        updateThumbnails()
        moreButton.menu = makeMenu(for: message)
        if !isLayingOut { view.setNeedsLayout() }
    }

    fileprivate func updateCounter() {
        guard let total = totalCount, let known = knownPosition,
              let knownIndex = items.firstIndex(where: { $0.id == known.messageID }) else {
            counterView.set(text: nil); return
        }
        let position = known.index + centralIndex - knownIndex
        counterView.set(text: position >= 1 && position <= total ? "\(position)/\(total)" : nil)
        if !isLayingOut { view.setNeedsLayout() }
    }

    /// GalleryTitleView.updateIsInteracting: the index capsule shows while paging, hides 2 s later.
    fileprivate func showCounterBriefly() {
        counterTimer?.invalidate()
        UIView.animate(withDuration: 0.2) { self.counterView.alpha = self.controlsHidden ? 0 : 1 }
        counterTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
            Task { @MainActor in UIView.animate(withDuration: 0.2) { self?.counterView.alpha = 0 } }
        }
    }

    fileprivate func updateFooter() {
        guard let message = current else { return }
        let page = currentPage
        footer.configure(caption: Self.caption(for: message), messageID: message.id,
                         canForward: permissions[message.id]?.forward ?? true,
                         canDelete: permissions[message.id]?.delete ?? false,
                         video: page?.playbackState)
        if !isLayingOut { view.setNeedsLayout() }
        guard permissions[message.id] == nil, message.id > 0 else { return }
        // ChatItemGalleryFooterContentNode shows forward/delete from the message's own permissions.
        store.loadMessageProperties(message.id, in: message.chatID) { [weak self] properties in
            guard let self else { return }
            self.permissions[message.id] = (!self.store.isDirectMessagesChat(message.chatID) && (properties["can_be_forwarded"] as? Bool ?? false),
                                            properties["can_be_saved"] as? Bool ?? message.canBeSaved,
                                            !self.store.isDirectMessagesChat(message.chatID) && (properties["can_be_deleted_only_for_self"] as? Bool == true ||
                                            properties["can_be_deleted_for_all_users"] as? Bool == true))
            if self.current?.id == message.id { self.updateFooter() }
        }
    }

    private func updateThumbnails() {
        guard let message = current, let album = message.mediaAlbumID else { thumbnails.set(items: [], indices: [], store: store); return }
        var indices: [Int] = []
        for (index, item) in items.enumerated() where item.mediaAlbumID == album { indices.append(index) }
        if indices.count > 1 {
            thumbnails.set(items: indices.map { items[$0] }, indices: indices, store: store)
            thumbnails.update(progress: CGFloat(centralIndex))
        } else {
            thumbnails.set(items: [], indices: [], store: store)
        }
    }

    fileprivate func setControlsHidden(_ hidden: Bool) {
        guard controlsHidden != hidden, !isDismissing else { return }
        controlsHidden = hidden
        footer.setCollapsed(hidden)
        UIView.animate(withDuration: 0.3) {
            let alpha: CGFloat = hidden ? 0 : 1
            [self.backButton, self.moreButton, self.titleView, self.topShade, self.bottomShade, self.footer].forEach { $0.alpha = alpha }
            if hidden { self.counterView.alpha = 0 }
            self.setNeedsStatusBarAppearanceUpdate()
        }
        UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) {
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }
    }

    private static func caption(for message: MessageItem) -> NSAttributedString? {
        guard !message.text.isEmpty else { return nil }
        return GalleryCaption.attributed(message.text, entities: message.entities)
    }

    /// humanReadableStringForTimestamp in Chinese.
    static func dateLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { formatter.dateFormat = "今天 HH:mm" }
        else if calendar.isDateInYesterday(date) { formatter.dateFormat = "昨天 HH:mm" }
        else if calendar.isDate(date, equalTo: .now, toGranularity: .year) { formatter.dateFormat = "M月d日 HH:mm" }
        else { formatter.dateFormat = "yyyy年M月d日 HH:mm" }
        return formatter.string(from: date)
    }

    // MARK: Gestures (ZoomableContentGalleryItemNode / GalleryPagerNode edge taps)

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: view)
        let edge = min(44, floor(view.bounds.width / 6))
        if items.count > 1, point.x < edge, centralIndex > 0 {
            flash(leftFade); scroll(to: centralIndex - 1, animated: true)
        } else if items.count > 1, point.x > view.bounds.width - edge, centralIndex < items.count - 1 {
            flash(rightFade); scroll(to: centralIndex + 1, animated: true)
        } else if currentPage?.handleTap() != true {
            setControlsHidden(!controlsHidden)
        }
    }

    private func flash(_ fade: UIView) {
        fade.alpha = 1
        UIView.animate(withDuration: 0.16, delay: 0.08) { fade.alpha = 0 }
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard let page = currentPage else { return }
        page.toggleZoom(at: recognizer.location(in: page))
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let message = current else { return }
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        if allowsForwarding(message) {
            sheet.addAction(UIAlertAction(title: "发送给朋友", style: .default) { [weak self] _ in
                guard let self else { return }
                self.dismissGallery(animated: true) { self.actions.forward(message) }
            })
        }
        if allowsSaving(message) {
            sheet.addAction(UIAlertAction(title: message.kind == .photo ? "保存图片" : "保存视频", style: .default) { [weak self] _ in
                self?.save(message)
            })
        }
        if allowsSaving(message) {
            sheet.addAction(UIAlertAction(title: "分享", style: .default) { [weak self] _ in self?.share(message) })
        }
        sheet.addAction(UIAlertAction(title: "定位到聊天位置", style: .default) { [weak self] _ in
            guard let self else { return }
            self.dismissGallery(animated: true) { self.actions.showInChat(message) }
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(origin: recognizer.location(in: view), size: .zero)
        present(sheet, animated: true)
    }

    private func makeMenu(for message: MessageItem) -> UIMenu {
        var items: [UIMenuElement] = [
            UIAction(title: "在聊天中查看", image: UIImage(named: "TGContextGoToMessage")) { [weak self] _ in
                guard let self else { return }
                self.dismissGallery(animated: true) { self.actions.showInChat(message) }
            },
        ]
        if allowsSaving(message) {
            items.append(UIAction(title: message.kind == .photo ? "保存图片" : "保存到相册",
                                  image: UIImage(named: "TGContextDownload")) { [weak self] _ in
                self?.save(message)
            })
            items.append(UIAction(title: "分享", image: UIImage(named: "TGContextShare")) { [weak self] _ in
                self?.share(message)
            })
        }
        if let page = currentPage, page.playbackState != nil {
            let rates: [(String, Float)] = [("0.5×", 0.5), ("1×", 1), ("1.5×", 1.5), ("2×", 2)]
            items.append(UIMenu(title: "播放速度", image: UIImage(systemName: "gauge.with.dots.needle.67percent"), children: rates.map { title, rate in
                UIAction(title: title, state: page.rate == rate ? .on : .off) { [weak self, weak page] _ in
                    page?.setRate(rate)
                    if let message = self?.current { self?.moreButton.menu = self?.makeMenu(for: message) }
                }
            }))
        }
        return UIMenu(children: items)
    }

    private func confirmDelete() {
        guard let message = current else { return }
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.dismissGallery(animated: true) { self.actions.delete(message) }
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        sheet.popoverPresentationController?.sourceView = footer
        present(sheet, animated: true)
    }

    private func allowsSaving(_ message: MessageItem) -> Bool {
        permissions[message.id]?.save ?? message.canBeSaved
    }

    private func allowsForwarding(_ message: MessageItem) -> Bool {
        permissions[message.id]?.forward ?? message.canBeSaved
    }

    private func path(for message: MessageItem) -> String? {
        store.localPath(for: message.fileID, fallback: message.filePath)
    }

    private func save(_ message: MessageItem) {
        guard let path = path(for: message) else { toast("请等待下载完成"); return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in self.toast("没有相册写入权限") }
                return
            }
            let url = URL(fileURLWithPath: path)
            PHPhotoLibrary.shared().performChanges({
                if message.kind == .photo {
                    if let image = UIImage(contentsOfFile: path) { PHAssetChangeRequest.creationRequestForAsset(from: image) }
                } else {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: Self.videoURL(url))
                }
            }) { success, _ in
                Task { @MainActor in self.toast(success ? "已保存到系统相册" : "保存失败") }
            }
        }
    }

    /// Photos needs a recognised extension; TDLib cache files may have none.
    nonisolated private static func videoURL(_ url: URL) -> URL {
        guard url.pathExtension.isEmpty else { return url }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try? FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private func share(_ message: MessageItem) {
        guard let path = path(for: message) else { toast("请等待下载完成"); return }
        let item: Any = message.kind == .photo ? (UIImage(contentsOfFile: path) as Any? ?? URL(fileURLWithPath: path))
            : Self.videoURL(URL(fileURLWithPath: path))
        let activity = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = moreButton
        present(activity, animated: true)
    }

    private func toast(_ text: String) {
        let label = PaddedLabel()
        label.text = text
        label.font = .systemFont(ofSize: 15)
        label.textColor = .white
        label.backgroundColor = UIColor(white: 0.12, alpha: 0.9)
        label.layer.cornerRadius = 8
        label.clipsToBounds = true
        label.sizeToFit()
        label.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        view.addSubview(label)
        UIAccessibility.post(notification: .announcement, argument: text)
        UIView.animate(withDuration: 0.25, delay: 1.4) { label.alpha = 0 } completion: { _ in label.removeFromSuperview() }
    }
}

// MARK: - Presentation and swipe-to-dismiss (GalleryControllerNode.scrollViewDidScroll / WillEndDragging)

extension MediaGalleryController {
    private var equilibrium: CGFloat { view.bounds.height }

    fileprivate func dismissScrollChanged() {
        guard !isDismissing else { return }
        let distance = dismissScroll.contentOffset.y - equilibrium
        let transition = 1 - min(1, max(0, abs(distance) / 50))
        let backgroundTransition = 1 - min(1, max(0, abs(distance) / 80))
        backgroundView.alpha = backgroundTransition
        if !controlsHidden {
            [backButton, moreButton, titleView, topShade].forEach { $0.alpha = transition }
        }
        footer.alpha = controlsHidden ? 0 : transition
        bottomShade.alpha = controlsHidden ? 0 : transition
        thumbnails.alpha = thumbnails.isActive && !controlsHidden ? transition : 0
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard scrollView === dismissScroll else { return }
        targetContentOffset.pointee = scrollView.contentOffset
        let distance = scrollView.contentOffset.y - equilibrium
        let minimalDismissDistance = scrollView.contentSize.height / 12
        if abs(velocity.y) > 1 || abs(distance) > minimalDismissDistance {
            dismissGallery(animated: true, direction: velocity.y < 0 || (velocity.y == 0 && distance < 0) ? -1 : 1)
        } else {
            scrollView.setContentOffset(CGPoint(x: 0, y: equilibrium), animated: true)
        }
    }

    @objc private func closeTapped() { dismissGallery(animated: true) }

    override func accessibilityPerformEscape() -> Bool {
        dismissGallery(animated: true)
        return true
    }

    fileprivate func animateIn() {
        guard let page = currentPage else { return }
        let target = page.contentFrame(in: view)
        let chrome: [UIView] = [backButton, moreButton, titleView, topShade, bottomShade, footer]
        chrome.forEach { $0.alpha = 0 }
        thumbnails.alpha = 0
        if let message = current, let source = GalleryTransitionRegistry.frames[message.id], !source.isEmpty,
           let image = page.displayedImage ?? GalleryTransitionRegistry.images[message.id], target.width > 0 {
            // ChatMessageInteractiveMediaNode → ChatImageGalleryItemNode.animateIn: the bubble image grows into place.
            let snapshot = UIImageView(image: image)
            snapshot.contentMode = .scaleAspectFill
            snapshot.clipsToBounds = true
            snapshot.layer.cornerRadius = 4
            snapshot.frame = source
            view.addSubview(snapshot)
            page.alpha = 0
            backgroundView.alpha = 0
            UIView.animate(withDuration: 0.15, delay: 0, options: .curveLinear) { self.backgroundView.alpha = 1 }
            UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0) {
                snapshot.frame = target
                snapshot.layer.cornerRadius = 0
            } completion: { _ in
                page.alpha = 1
                snapshot.removeFromSuperview()
            }
        } else {
            backgroundView.alpha = 0
            dismissScroll.alpha = 0
            UIView.animate(withDuration: 0.2) {
                self.backgroundView.alpha = 1
                self.dismissScroll.alpha = 1
            }
        }
        UIView.animate(withDuration: 0.15, delay: 0, options: .curveLinear) {
            chrome.forEach { $0.alpha = 1 }
            self.thumbnails.alpha = self.thumbnails.isActive ? 1 : 0
        }
        UIAccessibility.post(notification: .screenChanged, argument: titleView)
    }

    fileprivate func dismissGallery(animated: Bool, direction: CGFloat = 0, completion: (() -> Void)? = nil) {
        guard !isDismissing else { return }
        isDismissing = true
        counterTimer?.invalidate()
        pages.values.forEach { $0.deactivate() }
        dismissScroll.isScrollEnabled = false
        let finish = { [weak self] in
            self?.presentingViewController?.dismiss(animated: false, completion: completion)
        }
        guard animated else { finish(); return }
        UIView.animate(withDuration: 0.1) {
            [self.backButton, self.moreButton, self.titleView, self.counterView, self.topShade,
             self.bottomShade, self.footer, self.thumbnails].forEach { $0.alpha = 0 }
        }
        if let message = current, let page = currentPage, let source = GalleryTransitionRegistry.frames[message.id],
           !source.isEmpty, view.bounds.intersects(source), let image = page.displayedImage {
            // ChatImageGalleryItemNode.animateOut: shrink back into the bubble.
            let snapshot = UIImageView(image: image)
            snapshot.contentMode = .scaleAspectFill
            snapshot.clipsToBounds = true
            snapshot.frame = page.contentFrame(in: view)
            view.addSubview(snapshot)
            page.isHidden = true
            UIView.animate(withDuration: 0.2, delay: 0, options: .curveLinear) { self.backgroundView.alpha = 0 }
            UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) {
                snapshot.frame = source
                snapshot.layer.cornerRadius = 4
            } completion: { _ in finish() }
        } else {
            let offset = direction == 0 ? 0 : view.bounds.height * direction
            UIView.animate(withDuration: 0.25, delay: 0, options: .curveLinear) {
                self.backgroundView.alpha = 0
                if offset == 0 { self.dismissScroll.alpha = 0 }
                else { self.dismissScroll.contentOffset.y = self.equilibrium + offset }
            } completion: { _ in finish() }
        }
    }
}

extension UIApplication {
    var topViewController: UIViewController? {
        let scene = connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            ?? connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

final class PaddedLabel: UILabel {
    var insets = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: insets)) }
    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }
}

// MARK: - Page (ChatImageGalleryItemNode / UniversalVideoGalleryItemNode on ZoomableContentGalleryItemNode)

struct VideoPlaybackState: Equatable {
    var isPlaying: Bool
    var position: Double
    var duration: Double
    var isLooping: Bool
}

@MainActor
final class GalleryPageView: UIView, UIScrollViewDelegate {
    let message: MessageItem
    private unowned let store: TelegramStore
    private let zoomScroll = UIScrollView()
    private let content = UIView()
    private let imageView = UIImageView()
    private var playerLayer: AVPlayerLayer?
    private var player: AVPlayer?
    private var looper: AVPlayerLooper?
    private var playerLoadTask: Task<Void, Never>?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private let progressRing = GalleryProgressRing()
    private let playButton = UIButton(type: .custom)
    private var contentSize = CGSize.zero
    private var loadedImagePath: String?
    private var isActive = false
    private(set) var rate: Float = 1
    var onPlaybackChanged: (() -> Void)?
    var onZoomChanged: ((Bool) -> Void)?

    private var isVideo: Bool { message.kind == .video || message.kind == .animation }
    var isZoomed: Bool { zoomScroll.zoomScale > zoomScroll.minimumZoomScale + 0.01 }
    var displayedImage: UIImage? { imageView.image }
    private(set) var playbackState: VideoPlaybackState?

    init(store: TelegramStore, message: MessageItem) {
        self.store = store
        self.message = message
        super.init(frame: .zero)
        zoomScroll.delegate = self
        zoomScroll.showsVerticalScrollIndicator = false
        zoomScroll.showsHorizontalScrollIndicator = false
        zoomScroll.contentInsetAdjustmentBehavior = .never
        zoomScroll.clipsToBounds = false
        zoomScroll.decelerationRate = .fast
        zoomScroll.scrollsToTop = false
        zoomScroll.isScrollEnabled = false
        addSubview(zoomScroll)
        zoomScroll.addSubview(content)
        imageView.contentMode = .scaleAspectFit
        imageView.accessibilityIgnoresInvertColors = true
        content.addSubview(imageView)
        content.isAccessibilityElement = true
        content.accessibilityLabel = message.kind == .photo ? "图片" : "视频"
        progressRing.isHidden = true
        progressRing.onCancel = { [weak self] in
            guard let self, let id = self.message.fileID else { return }
            self.store.cancelDownload(id)
        }
        addSubview(progressRing)
        playButton.setImage(UIImage(named: "TGGalleryPlay")?.withRenderingMode(.alwaysTemplate), for: .normal)
        playButton.tintColor = .white
        playButton.backgroundColor = UIColor(white: 0, alpha: 0.4)
        playButton.layer.cornerRadius = 30
        playButton.isHidden = true
        playButton.accessibilityLabel = "播放"
        playButton.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        addSubview(playButton)
        contentSize = CGSize(width: message.width, height: message.height)
        refreshFiles()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        MainActor.assumeIsolated { teardownPlayer() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScroll.frame.size != bounds.size {
            zoomScroll.frame = bounds
            resetZoom()
        }
        progressRing.frame = CGRect(x: bounds.midX - 25, y: bounds.midY - 25, width: 50, height: 50)
        playButton.frame = CGRect(x: bounds.midX - 30, y: bounds.midY - 30, width: 60, height: 60)
    }

    // MARK: Files

    private var fullPath: String? { store.localPath(for: message.fileID, fallback: message.filePath) }
    private var previewPath: String? { store.localPath(for: message.thumbnailFileID, fallback: message.thumbnailPath) }

    func preload() {
        if let id = message.thumbnailFileID, previewPath == nil { store.downloadFile(id, priority: 8) }
        if message.kind == .photo, let id = message.fileID, fullPath == nil { store.downloadFile(id, priority: 4) }
    }

    func refreshFiles() {
        let imagePath = message.kind == .photo ? (fullPath ?? previewPath) : previewPath
        if let imagePath, imagePath != loadedImagePath {
            let upgrade = loadedImagePath != nil
            loadedImagePath = imagePath
            let bounds = UIScreen.main.bounds.size
            let scale = UIScreen.main.scale
            Task.detached(priority: .userInitiated) {
                let image = GalleryImageLoader.load(path: imagePath, maxPixel: max(bounds.width, bounds.height) * scale * 3)
                await MainActor.run { [weak self] in
                    guard let self, let image, self.loadedImagePath == imagePath else { return }
                    if upgrade { UIView.transition(with: self.imageView, duration: 0.15, options: .transitionCrossDissolve) { self.imageView.image = image } }
                    else { self.imageView.image = image }
                    if self.contentSize.width <= 0 { self.contentSize = image.size; self.resetZoom() }
                }
            }
        } else if imageView.image == nil, let data = message.miniThumbnail, let image = UIImage(data: data) {
            imageView.image = image
            if contentSize.width <= 0 { contentSize = image.size; resetZoom() }
        }
        let fileID = message.fileID ?? 0
        let progress = store.fileProgress[fileID]
        let downloading = (progress?.isActive ?? false) && fullPath == nil
        let needsFull = message.kind == .photo ? fullPath == nil : (isVideo && fullPath == nil)
        progressRing.isHidden = !(needsFull && downloading)
        progressRing.progress = progress?.fraction ?? 0
        if isVideo {
            if fullPath != nil, isActive, player == nil { startPlayer(autoplay: true) }
            let playing = message.kind == .animation ? player != nil : (playbackState?.isPlaying ?? false)
            playButton.isHidden = downloading || playing
        }
    }

    func activate() {
        guard !isActive else { return }
        isActive = true
        if message.fileID != nil, fullPath == nil { store.downloadMessageFile(message, priority: 32) }
        if isVideo, fullPath != nil, player == nil { startPlayer(autoplay: true) }
        else if let player, message.kind == .animation { player.play() }
        refreshFiles()
    }

    func deactivate() {
        guard isActive else { return }
        isActive = false
        if message.kind == .animation {
            playerLoadTask?.cancel()
            playerLoadTask = nil
            player?.pause()
        } else { teardownPlayer() }
        if zoomScroll.zoomScale != zoomScroll.minimumZoomScale { zoomScroll.setZoomScale(zoomScroll.minimumZoomScale, animated: false) }
    }

    // MARK: Video (UniversalVideoGalleryItemNode)

    private func startPlayer(autoplay: Bool) {
        guard let path = fullPath, playerLoadTask == nil else { return }
        let url = GalleryImageLoader.playableURL(path: path, mimeType: message.mimeType)
        let isAnimation = message.kind == .animation
        playerLoadTask = Task { [weak self] in
            do {
                let item = isAnimation ? try await SilentVideoPlayback.item(url: url) : AVPlayerItem(url: url)
                let queue = isAnimation ? await SilentVideoPlayback.player() : nil
                guard !Task.isCancelled, let self else { return }
                self.playerLoadTask = nil
                self.installPlayer(item: item, queue: queue, autoplay: autoplay)
            } catch {
                guard !Task.isCancelled else { return }
                self?.playerLoadTask = nil
            }
        }
    }

    private func installPlayer(item: AVPlayerItem, queue: AVQueuePlayer?, autoplay: Bool) {
        let layer = AVPlayerLayer()
        layer.videoGravity = .resizeAspect
        if let queue {
            looper = AVPlayerLooper(player: queue, templateItem: item)
            player = queue
        } else {
            player = AVPlayer(playerItem: item)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.player?.seek(to: .zero)
                    self?.publishPlayback()
                    self?.refreshFiles()
                }
            }
        }
        layer.player = player
        content.layer.addSublayer(layer)
        playerLayer = layer
        layer.frame = content.bounds
        timeObserver = player?.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishPlayback() }
        }
        if autoplay { player?.playImmediately(atRate: message.kind == .animation ? 1 : rate) }
        publishPlayback()
        refreshFiles()
    }

    private func teardownPlayer() {
        playerLoadTask?.cancel()
        playerLoadTask = nil
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player?.pause()
        looper = nil
        player = nil
        playerLayer?.removeFromSuperlayer()
        playerLayer = nil
        if message.kind == .video { playbackState = nil }
    }

    private func publishPlayback() {
        guard let player, message.kind == .video else { playbackState = nil; return }
        let duration = player.currentItem?.duration.seconds ?? Double(message.duration)
        let state = VideoPlaybackState(isPlaying: player.rate > 0, position: player.currentTime().seconds,
                                       duration: duration.isFinite && duration > 0 ? duration : Double(message.duration),
                                       isLooping: false)
        if state != playbackState {
            playbackState = state
            onPlaybackChanged?()
            playButton.isHidden = state.isPlaying
        }
    }

    @objc private func playTapped() {
        if player == nil {
            if fullPath != nil { startPlayer(autoplay: true) }
            else if message.fileID != nil { store.downloadMessageFile(message, priority: 32) }
        } else { togglePlayback() }
        refreshFiles()
    }

    func togglePlayback() {
        guard let player else { playTapped(); return }
        if player.rate > 0 { player.pause() } else { player.playImmediately(atRate: rate) }
        publishPlayback()
    }

    func seek(by delta: Double) {
        guard let player else { return }
        let target = max(0, player.currentTime().seconds + delta)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        publishPlayback()
    }

    func scrub(to fraction: Double, ended: Bool) {
        guard let player, let duration = playbackState?.duration, duration > 0 else { return }
        player.seek(to: CMTime(seconds: duration * fraction, preferredTimescale: 600),
                    toleranceBefore: ended ? .zero : .positiveInfinity, toleranceAfter: ended ? .zero : .positiveInfinity)
        publishPlayback()
    }

    func setRate(_ value: Float) {
        rate = value
        if let player, player.rate > 0 { player.rate = value }
    }

    /// Tapping a video that has not started plays it, like Telegram's central play button.
    func handleTap() -> Bool {
        if isVideo, message.kind == .video, player == nil { playTapped(); return true }
        return false
    }

    // MARK: Zoom (ZoomableContentGalleryItemNode)

    private func resetZoom() {
        let bounds = zoomScroll.bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        let size = contentSize.width > 0 && contentSize.height > 0 ? contentSize : bounds
        zoomScroll.minimumZoomScale = 1
        zoomScroll.maximumZoomScale = 1
        zoomScroll.zoomScale = 1
        let scaleWidth = bounds.width / size.width
        let scaleHeight = bounds.height / size.height
        let minScale = min(scaleWidth, scaleHeight)
        let fitted = CGSize(width: floor(size.width * minScale), height: floor(size.height * minScale))
        content.frame = CGRect(origin: .zero, size: fitted)
        imageView.frame = content.bounds
        playerLayer?.frame = content.bounds
        zoomScroll.contentSize = fitted
        var maxScale = max(scaleWidth, scaleHeight) / minScale
        maxScale = max(maxScale, 3)
        if abs(maxScale - 1) < 0.01 { maxScale = 1 }
        zoomScroll.maximumZoomScale = maxScale
        centerContent()
    }

    private func centerContent() {
        let bounds = zoomScroll.bounds.size
        var frame = content.frame
        frame.origin.x = bounds.width > frame.width ? (bounds.width - frame.width) / 2 : 0
        frame.origin.y = bounds.height >= frame.height ? (bounds.height - frame.height) / 2 : 0
        content.frame = frame
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContent()
        zoomScroll.isScrollEnabled = isZoomed
        onZoomChanged?(isZoomed)
    }

    func toggleZoom(at point: CGPoint) {
        if isZoomed {
            zoomScroll.setZoomScale(zoomScroll.minimumZoomScale, animated: true)
        } else {
            let location = convert(point, to: content)
            let scale = zoomScroll.maximumZoomScale
            let size = CGSize(width: zoomScroll.bounds.width / scale, height: zoomScroll.bounds.height / scale)
            zoomScroll.zoom(to: CGRect(x: location.x - size.width / 2, y: location.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
        }
    }

    func contentFrame(in view: UIView) -> CGRect { content.convert(content.bounds, to: view) }
}

/// Downsampled image decoding; TDLib caches have no extensions, so ImageIO sniffs the data.
enum GalleryImageLoader {
    static func load(path: String, maxPixel: CGFloat) -> UIImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return UIImage(contentsOfFile: path)
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(contentsOfFile: path)
        }
        return UIImage(cgImage: image)
    }

    /// AVFoundation picks the demuxer from the extension; link TDLib's extensionless files to one it accepts.
    static func playableURL(path: String, mimeType: String) -> URL {
        let url = URL(fileURLWithPath: path)
        guard url.pathExtension.isEmpty else { return url }
        let ext = mimeType.contains("quicktime") ? "mov" : (mimeType.contains("webm") ? "webm" : "mp4")
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("media-\(abs(path.hashValue)).\(ext)")
        if !FileManager.default.fileExists(atPath: link.path) {
            try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        }
        return link
    }
}

// MARK: - Chrome views (Telegram glass controls)

enum GalleryGlass {
    /// GlassBackgroundView(isDark: true, tint: .panel); falls back to a dark material before iOS 26.
    static func background(cornerRadius: CGFloat) -> UIVisualEffectView {
        let view: UIVisualEffectView
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect(style: .regular)
            effect.isInteractive = true
            view = UIVisualEffectView(effect: effect)
        } else {
            view = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
            view.backgroundColor = UIColor(white: 0.1, alpha: 0.25)
        }
        view.overrideUserInterfaceStyle = .dark
        view.layer.cornerRadius = cornerRadius
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        return view
    }
}

final class GalleryGlassButton: UIButton {
    private let glass = GalleryGlass.background(cornerRadius: 22)

    init(symbol: String? = nil, asset: String? = nil) {
        super.init(frame: .zero)
        insertSubview(glass, at: 0)
        let image = asset.flatMap { UIImage(named: $0) } ??
            symbol.flatMap { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)) }
        setImage(image?.withRenderingMode(.alwaysTemplate), for: .normal)
        tintColor = .white
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        glass.layer.cornerRadius = bounds.height / 2
        if let imageView { bringSubviewToFront(imageView) }
    }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }
}

/// GalleryTitleView: author (semibold 17) over date (regular 12, 50% white) in a glass capsule.
final class GalleryTitleCapsule: UIControl {
    private let glass = GalleryGlass.background(cornerRadius: 22)
    private let authorLabel = UILabel()
    private let dateLabel = UILabel()
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(glass)
        authorLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        authorLabel.textColor = .white
        authorLabel.textAlignment = .center
        dateLabel.font = .systemFont(ofSize: 12)
        dateLabel.textColor = UIColor(white: 1, alpha: 0.5)
        dateLabel.textAlignment = .center
        addSubview(authorLabel)
        addSubview(dateLabel)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = "在聊天中查看"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(author: String, date: String) {
        authorLabel.text = author
        dateLabel.text = date
        accessibilityLabel = "\(author)，\(date)"
    }

    func fittingSize(maxWidth: CGFloat) -> CGSize {
        let inner = max(1, maxWidth - 16 - 44)
        let width = max(authorLabel.sizeThatFits(CGSize(width: inner, height: 30)).width,
                        dateLabel.sizeThatFits(CGSize(width: inner, height: 20)).width)
        return CGSize(width: min(maxWidth, max(150, min(inner, width)) + 28), height: 44)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        glass.layer.cornerRadius = bounds.height / 2
        let author = authorLabel.sizeThatFits(CGSize(width: bounds.width - 28, height: 30)).height
        let date = dateLabel.sizeThatFits(CGSize(width: bounds.width - 28, height: 20)).height
        let top = floor((bounds.height - author - date - 2) / 2)
        authorLabel.frame = CGRect(x: 14, y: top, width: bounds.width - 28, height: author)
        dateLabel.frame = CGRect(x: 14, y: top + author + 2, width: bounds.width - 28, height: date)
    }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.7 : 1 } }
    @objc private func tapped() { onTap?() }
}

/// The "N/M" capsule under the title (semibold 12, height 24).
final class GalleryCounterCapsule: UIView {
    private let glass = GalleryGlass.background(cornerRadius: 12)
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(glass)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .white
        label.textAlignment = .center
        addSubview(label)
        alpha = 0
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(text: String?) {
        label.text = text
        isHidden = text == nil
        accessibilityLabel = text
    }

    func fittingSize() -> CGSize {
        CGSize(width: label.sizeThatFits(CGSize(width: 200, height: 24)).width + 24, height: 24)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        label.frame = bounds
    }
}

final class GalleryGradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    init(top: Bool) {
        super.init(frame: .zero)
        let gradient = layer as! CAGradientLayer
        gradient.colors = [UIColor(white: 0, alpha: 0.325).cgColor, UIColor(white: 0, alpha: 0).cgColor]
        gradient.startPoint = CGPoint(x: 0.5, y: top ? 0 : 1)
        gradient.endPoint = CGPoint(x: 0.5, y: top ? 1 : 0)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// GalleryPagerNode left/right fade shown when tapping a screen edge to page.
final class GalleryEdgeFade: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    init(leading: Bool) {
        super.init(frame: .zero)
        let gradient = layer as! CAGradientLayer
        gradient.colors = [UIColor(white: 0, alpha: 0.35).cgColor, UIColor(white: 0, alpha: 0).cgColor]
        gradient.startPoint = CGPoint(x: leading ? 0 : 1, y: 0.5)
        gradient.endPoint = CGPoint(x: leading ? 1 : 0, y: 0.5)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// RadialStatusNode-style download ring; tap cancels.
final class GalleryProgressRing: UIControl {
    private let track = CAShapeLayer()
    private let fill = CAShapeLayer()
    private let cross = CAShapeLayer()
    var onCancel: (() -> Void)?
    var progress: Double = 0 { didSet { fill.strokeEnd = max(0.03, progress) } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0, alpha: 0.5)
        track.fillColor = UIColor.clear.cgColor
        fill.fillColor = UIColor.clear.cgColor
        fill.strokeColor = UIColor.white.cgColor
        fill.lineWidth = 2
        fill.lineCap = .round
        cross.strokeColor = UIColor.white.cgColor
        cross.lineWidth = 2
        cross.lineCap = .round
        [track, fill, cross].forEach { layer.addSublayer($0) }
        addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityLabel = "正在下载，轻点取消"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.width / 2
        let ring = UIBezierPath(arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2 - 4,
                                startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true)
        fill.path = ring.cgPath
        let path = UIBezierPath()
        let inset = bounds.width * 0.36
        path.move(to: CGPoint(x: inset, y: inset)); path.addLine(to: CGPoint(x: bounds.width - inset, y: bounds.height - inset))
        path.move(to: CGPoint(x: bounds.width - inset, y: inset)); path.addLine(to: CGPoint(x: inset, y: bounds.height - inset))
        cross.path = path.cgPath
    }

    @objc private func cancelTapped() { onCancel?() }
}

enum GalleryCaption {
    /// galleryCaptionStringWithAppliedEntities: white 17 pt text, links in 0x5ac8fa.
    static func attributed(_ text: String, entities: [MessageEntity]) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 17), .foregroundColor: UIColor.white
        ])
        let link = UIColor(red: 0x5a / 255, green: 0xc8 / 255, blue: 0xfa / 255, alpha: 1)
        for range in MessageHashtag.ranges(in: text, entities: entities) {
            let tag = (text as NSString).substring(with: range)
            if let url = MessageHashtag(query: tag).url {
                result.addAttributes([.link: url, .foregroundColor: link], range: range)
            }
        }
        for entity in entities {
            guard let range = entity.range(in: text) else { continue }
            switch entity.type {
            case "textEntityTypeBold": result.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 17), range: range)
            case "textEntityTypeItalic": result.addAttribute(.font, value: UIFont.italicSystemFont(ofSize: 17), range: range)
            case "textEntityTypeCode", "textEntityTypePre", "textEntityTypePreCode":
                result.addAttribute(.font, value: UIFont(name: "Menlo-Regular", size: 17) ?? UIFont.monospacedSystemFont(ofSize: 17, weight: .regular), range: range)
            case "textEntityTypeUrl", "textEntityTypeTextUrl", "textEntityTypeMention", "textEntityTypeEmailAddress",
                 "textEntityTypePhoneNumber", "textEntityTypeBotCommand":
                result.addAttribute(.foregroundColor, value: link, range: range)
                let visible = (text as NSString).substring(with: range)
                let target = entity.type == "textEntityTypeTextUrl" ? entity.value
                    : entity.type == "textEntityTypeMention" ? "https://t.me/" + visible.replacingOccurrences(of: "@", with: "")
                    : entity.type == "textEntityTypeEmailAddress" ? "mailto:" + visible
                    : entity.type == "textEntityTypePhoneNumber" ? "tel:" + visible : visible
                if let url = URL(string: target), entity.type != "textEntityTypeBotCommand" {
                    result.addAttribute(.link, value: url, range: range)
                }
            case "textEntityTypeSpoiler": result.addAttribute(.wegramSpoiler, value: true, range: range)
            case "textEntityTypeUnderline": result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case "textEntityTypeStrikethrough": result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            default: break
            }
        }
        return result
    }
}

/// ChatItemGalleryFooterContentNode: caption, scrubber, glass button panel (forward | playback | delete).
final class GalleryFooterView: UIView, UITextViewDelegate {
    private let captionView = SpoilerTextView()
    private let forwardButton = GalleryGlassButton(asset: "TGGalleryForward")
    private let deleteButton = GalleryGlassButton(asset: "TGGalleryDelete")
    private let playButton = GalleryGlassButton(asset: "TGGalleryPlay")
    private let backwardButton = GallerySeekButton(forward: false)
    private let forwardSeekButton = GallerySeekButton(forward: true)
    private let scrubber = GalleryScrubberView()
    private var video: VideoPlaybackState?
    private var hasCaption = false
    private var collapsed = false
    var onOpenLink: ((URL) -> Void)? {
        get { captionView.onOpenLink }
        set { captionView.onOpenLink = newValue }
    }
    var onForward: (() -> Void)?
    var onDelete: (() -> Void)?
    var onPlayPause: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    var onScrub: ((Double, Bool) -> Void)? {
        get { scrubber.onScrub }
        set { scrubber.onScrub = newValue }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        captionView.backgroundColor = .clear
        captionView.overrideUserInterfaceStyle = .dark
        captionView.isEditable = false
        captionView.isScrollEnabled = false
        captionView.textContainerInset = .zero
        captionView.textContainer.lineFragmentPadding = 0
        captionView.linkTextAttributes = [.foregroundColor: UIColor(red: 0x5a / 255, green: 0xc8 / 255, blue: 0xfa / 255, alpha: 1)]
        captionView.showsVerticalScrollIndicator = false
        addSubview(captionView)
        [forwardButton, deleteButton, playButton, backwardButton, forwardSeekButton, scrubber].forEach(addSubview)
        forwardButton.accessibilityLabel = "转发"
        deleteButton.accessibilityLabel = "删除"
        backwardButton.accessibilityLabel = "后退 15 秒"
        forwardSeekButton.accessibilityLabel = "前进 15 秒"
        forwardButton.addTarget(self, action: #selector(forwardTapped), for: .touchUpInside)
        deleteButton.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
        playButton.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        backwardButton.addTarget(self, action: #selector(backwardTapped), for: .touchUpInside)
        forwardSeekButton.addTarget(self, action: #selector(forwardSeekTapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(caption: NSAttributedString?, messageID: Int64? = nil, canForward: Bool, canDelete: Bool, video: VideoPlaybackState?) {
        hasCaption = caption != nil
        captionView.setContent(caption ?? NSAttributedString(), id: messageID)
        captionView.isHidden = caption == nil
        forwardButton.isHidden = !canForward
        deleteButton.isHidden = !canDelete
        self.video = video
        let isVideo = video != nil
        [playButton, backwardButton, forwardSeekButton, scrubber].forEach { $0.isHidden = !isVideo }
        if let video {
            playButton.setImage(UIImage(named: video.isPlaying ? "TGGalleryPause" : "TGGalleryPlay")?.withRenderingMode(.alwaysTemplate), for: .normal)
            playButton.accessibilityLabel = video.isPlaying ? "暂停" : "播放"
            scrubber.update(position: video.position, duration: video.duration)
        }
        setNeedsLayout()
    }

    func setCollapsed(_ value: Bool) {
        collapsed = value
        scrubber.setCollapsed(value)
    }

    private func captionHeight(width: CGFloat) -> CGFloat {
        guard hasCaption else { return 0 }
        return ceil(captionView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    func preferredHeight(width: CGFloat, bottomInset: CGFloat, landscape: Bool, contentInset: CGFloat) -> CGFloat {
        var height = 54 + bottomInset + contentInset
        if hasCaption && !landscape {
            let text = captionHeight(width: width - 32)
            height += min(text > 100 ? 80 : text, 100) + 8 + 22
        }
        if video != nil { height += 10 + 34 + (hasCaption && !landscape ? 0 : 8) }
        return height
    }

    func layoutContent(bottomInset: CGFloat, leftInset: CGFloat, rightInset: CGFloat, contentInset: CGFloat) {
        let width = bounds.width
        var panel = UIEdgeInsets(top: 0, left: 8, bottom: bottomInset + 8, right: 8)
        if bottomInset <= 32 { panel.left += 18; panel.right += 18 }
        let buttonY = bounds.height - panel.bottom - 44
        forwardButton.frame = CGRect(x: panel.left + leftInset, y: buttonY, width: 44, height: 44)
        deleteButton.frame = CGRect(x: width - panel.right - rightInset - 44, y: buttonY, width: 44, height: 44)
        playButton.frame = CGRect(x: floor((width - 44) / 2), y: buttonY, width: 44, height: 44)
        backwardButton.frame = CGRect(x: floor((width - 44) / 2) - 66, y: buttonY, width: 44, height: 44)
        forwardSeekButton.frame = CGRect(x: floor((width - 44) / 2) + 66, y: buttonY, width: 44, height: 44)
        var bottom = buttonY - contentInset
        if video != nil {
            let scrubberFrame = CGRect(x: panel.left, y: bottom - 10 - 44, width: width - panel.left - panel.right, height: 44)
            scrubber.frame = scrubberFrame
            bottom = scrubberFrame.minY
        }
        let landscape = window.map { $0.bounds.width > $0.bounds.height } ?? false
        if hasCaption && !landscape {
            let side = 16 + leftInset
            let text = captionHeight(width: width - side * 2)
            let visible = text > 100 ? 80 : text
            captionView.isScrollEnabled = text > 100
            captionView.frame = CGRect(x: side, y: bottom - 14 - visible, width: width - side * 2, height: visible)
            captionView.isHidden = false
        } else {
            captionView.isHidden = true
        }
    }

    @objc private func forwardTapped() { onForward?() }
    @objc private func deleteTapped() { onDelete?() }
    @objc private func playTapped() { onPlayPause?() }
    @objc private func backwardTapped() { onSeek?(-15) }
    @objc private func forwardSeekTapped() { onSeek?(15) }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === self ? nil : view
    }
}

/// PlaybackButtonNode: the circular arrow with "15", rotating while pressed.
final class GallerySeekButton: UIButton {
    private let arrow = UIImageView()
    private let number = UILabel()
    private let forward: Bool

    init(forward: Bool) {
        self.forward = forward
        super.init(frame: .zero)
        arrow.image = UIImage(named: forward ? "TGGallerySeekForward" : "TGGalleryBackward")?.withRenderingMode(.alwaysTemplate)
        arrow.tintColor = .white
        arrow.contentMode = .center
        number.text = "15"
        number.textColor = .white
        number.textAlignment = .center
        number.font = UIFont.systemFont(ofSize: 11, weight: .semibold).rounded
        addSubview(arrow)
        addSubview(number)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        arrow.frame = bounds
        number.frame = bounds.offsetBy(dx: 0, dy: 1 / UIScreen.main.scale)
    }

    override var isHighlighted: Bool {
        didSet {
            let angle = (CGFloat.pi / 4 + 0.226) * (forward ? 1 : -1)
            UIView.animate(withDuration: isHighlighted ? 0.18 : 0.2) {
                self.arrow.alpha = self.isHighlighted ? 0.4 : 1
                self.number.alpha = self.isHighlighted ? 0.4 : 1
                self.arrow.transform = self.isHighlighted ? CGAffineTransform(rotationAngle: angle) : .identity
            }
        }
    }
}

private extension UIFont {
    var rounded: UIFont {
        guard let descriptor = fontDescriptor.withDesign(.rounded) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

/// ChatVideoGalleryItemScrubberView: monospaced 13 pt times on a glass capsule, 8 pt rounded track.
final class GalleryScrubberView: UIView {
    private let glass = GalleryGlass.background(cornerRadius: 22)
    private let leftLabel = UILabel()
    private let rightLabel = UILabel()
    private let track = UIView()
    private let fill = UIView()
    private var position: Double = 0
    private var duration: Double = 0
    private var scrubbing = false
    private var collapsed = false
    var onScrub: ((Double, Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(glass)
        let font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        [leftLabel, rightLabel].forEach { $0.font = font; $0.textColor = .white; addSubview($0) }
        rightLabel.textAlignment = .right
        track.backgroundColor = UIColor(white: 1, alpha: 0.42)
        track.layer.cornerRadius = 4
        fill.backgroundColor = .white
        fill.layer.cornerRadius = 4
        addSubview(track)
        track.addSubview(fill)
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = "播放进度"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(position: Double, duration: Double) {
        guard !scrubbing else { return }
        self.position = position
        self.duration = duration
        leftLabel.text = Self.format(position)
        rightLabel.text = "-" + Self.format(max(0, duration - position))
        accessibilityValue = "\(Self.format(position))，共 \(Self.format(duration))"
        setNeedsLayout()
    }

    func setCollapsed(_ value: Bool) {
        collapsed = value
        UIView.animate(withDuration: 0.3) {
            self.glass.alpha = value ? 0 : 1
            self.leftLabel.alpha = value ? 0 : 1
            self.rightLabel.alpha = value ? 0 : 1
            self.layoutIfNeeded()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        glass.layer.cornerRadius = bounds.height / 2
        leftLabel.frame = CGRect(x: 16, y: 12, width: 60, height: 20)
        rightLabel.frame = CGRect(x: bounds.width - 76, y: 12, width: 60, height: 20)
        let inset: CGFloat = collapsed ? 0 : 58
        let lineHeight: CGFloat = collapsed ? 3 : 8
        track.frame = CGRect(x: inset, y: collapsed ? bounds.height - lineHeight : 15 + (14 - lineHeight) / 2,
                             width: bounds.width - inset * 2, height: lineHeight)
        track.layer.cornerRadius = lineHeight / 2
        fill.layer.cornerRadius = lineHeight / 2
        let fraction = duration > 0 ? min(1, max(0, position / duration)) : 0
        fill.frame = CGRect(x: 0, y: 0, width: track.bounds.width * fraction, height: lineHeight)
    }

    private func fraction(at point: CGPoint) -> Double {
        Double(min(1, max(0, (point.x - track.frame.minX) / max(1, track.bounds.width))))
    }

    @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
        let value = fraction(at: recognizer.location(in: self))
        switch recognizer.state {
        case .began, .changed:
            scrubbing = true
            position = value * duration
            leftLabel.text = Self.format(position)
            rightLabel.text = "-" + Self.format(max(0, duration - position))
            setNeedsLayout()
            onScrub?(value, false)
        default:
            scrubbing = false
            onScrub?(value, true)
        }
    }

    @objc private func tap(_ recognizer: UITapGestureRecognizer) { onScrub?(fraction(at: recognizer.location(in: self)), true) }

    override func accessibilityIncrement() { if duration > 0 { onScrub?(min(1, (position + 15) / duration), true) } }
    override func accessibilityDecrement() { if duration > 0 { onScrub?(max(0, (position - 15) / duration), true) } }

    static func format(_ seconds: Double) -> String {
        let total = Int(seconds.isFinite ? max(0, seconds) : 0)
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// GalleryThumbnailContainerNode: album thumbnails, the current one widened.
final class GalleryThumbnailStrip: UIView {
    private var views: [UIImageView] = []
    private var indices: [Int] = []
    private var progress: CGFloat = 0
    var onSelect: ((Int) -> Void)?
    var isActive: Bool { views.count > 1 }

    func set(items: [MessageItem], indices: [Int], store: TelegramStore) {
        guard indices != self.indices || views.count != items.count else { return }
        views.forEach { $0.removeFromSuperview() }
        self.indices = indices
        views = items.map { item in
            let view = UIImageView()
            view.contentMode = .scaleAspectFill
            view.clipsToBounds = true
            view.layer.cornerRadius = 2
            view.isUserInteractionEnabled = true
            let path = store.localPath(for: item.thumbnailFileID, fallback: item.thumbnailPath)
                ?? store.localPath(for: item.fileID, fallback: item.filePath)
            if let path { view.image = GalleryImageLoader.load(path: path, maxPixel: 120) }
            else if let data = item.miniThumbnail { view.image = UIImage(data: data) }
            addSubview(view)
            view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
            return view
        }
        setNeedsLayout()
    }

    func update(progress: CGFloat) {
        self.progress = progress
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let first = indices.first else { return }
        let local = progress - CGFloat(first)
        let itemWidth: CGFloat = 20, expanded: CGFloat = 40, spacing: CGFloat = 2
        var frames: [CGRect] = []
        var x: CGFloat = 0
        for index in views.indices {
            let closeness = max(0, 1 - abs(CGFloat(index) - local))
            let width = itemWidth + (expanded - itemWidth) * closeness
            frames.append(CGRect(x: x, y: 0, width: width, height: bounds.height))
            x += width + spacing
        }
        // Keep the interpolated current position centred.
        let lower = max(0, min(views.count - 1, Int(floor(local))))
        let upper = min(views.count - 1, lower + 1)
        let t = local - CGFloat(lower)
        let center = frames[lower].midX * (1 - t) + frames[upper].midX * t
        for (view, frame) in zip(views, frames) { view.frame = frame.offsetBy(dx: bounds.midX - center, dy: 0) }
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        guard let view = recognizer.view as? UIImageView, let position = views.firstIndex(of: view) else { return }
        onSelect?(indices[position])
    }
}
