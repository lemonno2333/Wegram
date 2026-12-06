import SwiftUI
import UIKit

// Gesture timing and continuation follow Telegram-iOS ContextGesture.swift and
// ContextControllerImpl.swift. The renderer uses UIKit because this app has no ASDisplayNode tree.
struct MessageContextAction {
    let title: String
    let icon: String
    var destructive = false
    var permission: String? = nil
    let perform: () -> Void
}

private struct MessagePreviewSelectionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var messagePreviewSelection: Bool {
        get { self[MessagePreviewSelectionKey.self] }
        set { self[MessagePreviewSelectionKey.self] = newValue }
    }
}

struct MessageTextSelection: ViewModifier {
    @Environment(\.messagePreviewSelection) private var enabled
    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.textSelection(.enabled) }
        else { content.textSelection(.disabled) }
    }
}

// Telegram artwork downloaded by TDLib. These six defaults also have bundled copies
// so opening the picker never substitutes an iOS emoji while the network catches up.
enum BundledReactionAnimation {
    static func path(for reaction: MessageReaction, kind: String) -> String? {
        guard case let .emoji(emoji) = reaction else { return nil }
        let names = ["👍": "like", "❤": "heart", "❤️": "heart", "🔥": "fire", "🥰": "hearts", "😁": "grin", "🤔": "think"]
        guard let name = names[emoji] else { return nil }
        return Bundle.main.path(forResource: "\(name)_\(kind)", ofType: "tgs")
    }
}

enum ReactionArtworkRole: Equatable { case menu, activation, around }

struct MessageReactionImage: View {
    @Bindable var store: TelegramStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let reaction: MessageReaction
    let size: CGFloat
    var animated = false
    var previewing = false
    var inGrid = false
    var playing = true
    var role: ReactionArtworkRole = .menu
    var onCompletion: (() -> Void)? = nil
    @State private var completedAppearPath: String?

    private var isCustom: Bool {
        if case .customEmoji = reaction { return true }
        return false
    }

    private func path(for sticker: StickerItem?) -> String? {
        sticker.flatMap { store.inputMediaPaths[$0.id] ?? $0.path }
    }

    private func asset(_ sticker: StickerItem?, bundled kind: String? = nil) -> (path: String, format: StickerFormat)? {
        if let path = path(for: sticker) { return (path, sticker?.format ?? .unknown) }
        if let kind, let path = BundledReactionAnimation.path(for: reaction, kind: kind) { return (path, .tgs) }
        return nil
    }

    var body: some View {
        let placeholder = store.reactionAssets[reaction]
        let still = asset(placeholder)
        let select = asset(store.reactionSelectAssets[reaction], bundled: "select")
            ?? asset(store.reactionPreviewAssets[reaction]) ?? (isCustom ? still : nil)
        let appear = asset(store.reactionAppearAssets[reaction], bundled: "appear")
        let entering = !previewing && !inGrid && appear != nil && completedAppearPath != appear?.path
        let shouldAnimate = animated && playing && !reduceMotion
        let animation: (path: String, format: StickerFormat)? = {
            switch role {
            case .activation: return asset(store.reactionActivateAssets[reaction]) ?? select
            case .around: return asset(store.reactionAroundAssets[reaction])
            case .menu:
                if previewing { return asset(store.reactionPreviewAssets[reaction], bundled: "select") ?? select }
                if entering { return appear }
                return select ?? appear
            }
        }()
        let media = shouldAnimate ? animation : (still ?? select ?? appear)
        let thumbnail = placeholder.flatMap { item in
            item.thumbnailFileID.flatMap { store.inputMediaPaths[$0] } ?? item.thumbnailPath
                ?? (item.format == .webp ? path(for: item) : nil)
        }
        let repeats = role == .menu && !entering
        Group {
            if let media {
                StickerMedia(path: media.path, thumbnailPath: thumbnail, format: media.format,
                             fallback: placeholder?.emoji ?? reaction.fallback, displaySize: size,
                             playback: !shouldAnimate ? .still : (repeats ? .loop : .once),
                             loopDelay: repeats ? 0.6 : 0, frameRateLimit: 60,
                             onCompletion: {
                                 if role == .menu && entering { completedAppearPath = media.path }
                                 onCompletion?()
                             })
            } else if animated {
                // Loading artwork is not a static Unicode replacement for an animated reaction.
                ProgressView().controlSize(.mini)
            } else {
                Text(reaction.fallback).font(.system(size: size * 0.7))
            }
        }
        .frame(width: size, height: size)
        .task(id: reaction) { store.loadReactionAssets([reaction]) }
    }
}

final class ReactionDestinationView: UIView {
    var reaction: MessageReaction?
}

struct ReactionDestinationAnchor: UIViewRepresentable {
    let reaction: MessageReaction
    func makeUIView(context: Context) -> ReactionDestinationView {
        let view = ReactionDestinationView()
        view.isUserInteractionEnabled = false
        view.reaction = reaction
        return view
    }
    func updateUIView(_ uiView: ReactionDestinationView, context: Context) { uiView.reaction = reaction }
}

struct MessageContextSource<Content: View>: UIViewRepresentable {
    let store: TelegramStore
    let message: MessageItem
    let actions: [MessageContextAction]
    var canReact: Bool = true
    let onOpen: () -> Void
    let content: () -> Content

    func makeUIView(context: Context) -> MessageContextSourceView {
        let view = MessageContextSourceView(content: AnyView(content()))
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: MessageContextSourceView, context: Context) {
        view.store = store
        view.message = message
        view.actions = actions
        view.canReact = canReact
        view.onOpen = onOpen
        view.setContent(AnyView(content()))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MessageContextSourceView, context: Context) -> CGSize? {
        uiView.contentSize(width: proposal.width ?? UIScreen.main.bounds.width)
    }

    static func dismantleUIView(_ uiView: MessageContextSourceView, coordinator: ()) {
        uiView.contextController?.dismiss(animated: false)
    }
}

final class MessageContextSourceView: UIView {
    fileprivate let host: UIHostingController<AnyView>
    fileprivate var root: AnyView
    fileprivate var contextController: MessageContextController?
    weak var store: TelegramStore?
    var message: MessageItem?
    var actions: [MessageContextAction] = []
    var canReact = true
    var onOpen: () -> Void = {}
    private var measuredSize = CGSize.zero
    private let contextGesture = MessageContextGesture()

    init(content: AnyView) {
        root = content
        host = UIHostingController(rootView: content)
        super.init(frame: .zero)
        backgroundColor = .clear
        host.view.backgroundColor = .clear
        host.sizingOptions = .intrinsicContentSize
        addSubview(host.view)
        host.view.addGestureRecognizer(contextGesture)
        contextGesture.shouldBegin = { [weak self] in self?.contextController == nil }
        contextGesture.progress = { [weak self] progress in
            guard let self, self.contextController == nil else { return }
            self.host.view.transform = CGAffineTransform(scaleX: 1 - 0.025 * progress, y: 1 - 0.025 * progress)
        }
        contextGesture.activated = { [weak self] gesture, point in self?.open(gesture: gesture, point: point) }
        host.view.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "消息操作", actionHandler: { [weak self] _ in
            self?.open(gesture: nil, point: nil)
            return true
        })]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setContent(_ content: AnyView) {
        root = content
        // Keep the extracted host stable while TDLib updates its row underneath it.
        guard contextController == nil else { return }
        host.rootView = content
        invalidateIntrinsicContentSize()
    }

    func contentSize(width: CGFloat) -> CGSize {
        guard contextController == nil else { return measuredSize }
        let fitted = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        measuredSize = CGSize(width: min(width, fitted.width), height: fitted.height)
        return measuredSize
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard contextController == nil else { return }
        host.view.frame = bounds
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { contextController?.dismiss(animated: false) }
    }

    private func open(gesture: MessageContextGesture?, point: CGPoint?) {
        guard contextController == nil, let window, let store, let message,
              !window.subviews.contains(where: { $0 is MessageContextOverlayView }) else { return }
        host.view.transform = .identity
        measuredSize = bounds.size
        let controller = MessageContextController(source: self, store: store, message: message,
                                                  actions: actions, canReact: canReact)
        contextController = controller
        controller.open(in: window, gesture: gesture, initialPoint: point)
        onOpen()
    }

    fileprivate func enablePreviewSelection() {
        host.rootView = AnyView(root.environment(\.messagePreviewSelection, true))
    }

    fileprivate func restore() {
        host.rootView = root
        host.view.transform = .identity
        addSubview(host.view)
        host.view.frame = bounds
        contextController = nil
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }
}

// A recognizer owns the first long press. It keeps forwarding that same touch
// after extraction; a new text-selection interaction is enabled only after release.
final class MessageContextGesture: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var shouldBegin: (() -> Bool)?
    var progress: ((CGFloat) -> Void)?
    var activated: ((MessageContextGesture, CGPoint) -> Void)?
    var updated: ((CGPoint) -> Void)?
    var ended: ((CGPoint?) -> Void)?
    private var displayLink: CADisplayLink?
    private var startTime: CFTimeInterval = 0
    private var initialPoint = CGPoint.zero
    private var currentPoint = CGPoint.zero

    init() {
        super.init(target: nil, action: nil)
        delegate = self
        cancelsTouchesInView = true
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.count == 1, let touch = touches.first, shouldBegin?() != false else { state = .failed; return }
        initialPoint = touch.location(in: nil)
        currentPoint = initialPoint
        guard initialPoint.x >= 8 else { state = .failed; return }
        startTime = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func tick() {
        guard state == .possible else { stop(); return }
        let elapsed = CACurrentMediaTime() - startTime
        let value = CGFloat(max(0, min(1, (elapsed - 0.12) / 0.2)))
        progress?(value)
        guard value == 1 else { return }
        stop()
        state = .began
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        activated?(self, currentPoint)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        currentPoint = touch.location(in: nil)
        if state == .possible {
            if hypot(currentPoint.x - initialPoint.x, currentPoint.y - initialPoint.y) > 10 {
                stop(); progress?(0); state = .failed
            }
        } else if state == .began || state == .changed {
            state = .changed
            updated?(currentPoint)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let active = state == .began || state == .changed
        stop()
        progress?(0)
        if active { ended?(touches.first?.location(in: nil)) }
        state = active ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        stop(); progress?(0); ended?(nil); state = .cancelled
    }

    override func reset() {
        super.reset()
        stop(); progress?(0)
        updated = nil; ended = nil
    }

    private func stop() { displayLink?.invalidate(); displayLink = nil }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        !(otherGestureRecognizer is UIPanGestureRecognizer)
    }
}

private final class MessageContextOverlayView: UIView {
    var layout: (() -> Void)?
    var escape: (() -> Void)?
    override func layoutSubviews() { super.layoutSubviews(); layout?() }
    override func accessibilityPerformEscape() -> Bool { escape?(); return true }
}

private struct ReactionArtworkContent: View {
    var image: MessageReactionImage
    var phase: ScenePhase = .inactive

    var body: some View { image.environment(\.scenePhase, phase) }
}

final class ReactionArtworkView: UIView {
    private let host: UIHostingController<ReactionArtworkContent>
    var playing = true {
        didSet {
            guard playing != oldValue else { return }
            host.rootView.image.playing = playing
        }
    }
    init(store: TelegramStore, reaction: MessageReaction, size: CGFloat = 32, inGrid: Bool = false,
         role: ReactionArtworkRole = .menu, onCompletion: (() -> Void)? = nil) {
        host = UIHostingController(rootView: ReactionArtworkContent(image:
            MessageReactionImage(store: store, reaction: reaction, size: size, animated: true, inGrid: inGrid,
                                 role: role, onCompletion: onCompletion)))
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        host.view.backgroundColor = .clear
        addSubview(host.view)
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resignedActive),
                                               name: UIApplication.willResignActiveNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setPreviewing(_ previewing: Bool) { host.rootView.image.previewing = previewing }
    override func layoutSubviews() { super.layoutSubviews(); host.view.frame = bounds }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        // This host lives directly in the UIKit overlay, outside the SwiftUI scene.
        // Its default scenePhase stays inactive, freezing TGS on a transparent frame 0.
        host.rootView.phase = window != nil && UIApplication.shared.applicationState == .active ? .active : .inactive
    }
    @objc private func becameActive() { host.rootView.phase = window == nil ? .inactive : .active }
    @objc private func resignedActive() { host.rootView.phase = .inactive }
    deinit { NotificationCenter.default.removeObserver(self) }
}

// Explicit content layout avoids UIButton.Configuration's OS-dependent menu styling.
struct MessageParticipantAvatar: View {
    @Bindable var store: TelegramStore
    let sender: MessageReactionSender
    var size: CGFloat = 28
    var border = false

    var body: some View {
        CachedLocalImage(path: store.reactionSenderAvatar(sender), maxPixel: size * 3) {
            ZStack {
                WeUIStyle.brand
                Text(String(store.reactionSenderName(sender).prefix(1)))
                    .font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(border ? 1 : 0.45), lineWidth: 1.5))
    }
}

private struct MessageParticipantSummary: View {
    @Bindable var store: TelegramStore
    let senders: [MessageReactionSender]

    var body: some View {
        // Match StoryHeaderButton: a 28pt primary avatar and a 20pt lower-right avatar.
        ZStack(alignment: .topLeading) {
            if let first = senders.first { MessageParticipantAvatar(store: store, sender: first) }
            if senders.count > 1 {
                MessageParticipantAvatar(store: store, sender: senders[1], size: 20, border: true)
                    .offset(x: 16, y: 14)
            }
        }
        .frame(width: senders.count > 1 ? 36 : 28, height: 34, alignment: .topLeading)
    }
}

private struct MessageReaderTile: View {
    @Bindable var store: TelegramStore
    let viewer: MessageViewerItem

    var body: some View {
        VStack(spacing: 2) {
            MessageParticipantAvatar(store: store, sender: .user(viewer.userID))
            Text(store.senderName(for: viewer.userID, fallback: "用户"))
                .font(.system(size: 11)).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(viewer.timeText)
                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.65))
                .lineLimit(1).minimumScaleFactor(0.65)
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MessageReactorTile: View {
    @Bindable var store: TelegramStore
    let item: MessageAddedReaction
    var body: some View {
        VStack(spacing: 2) {
            MessageParticipantAvatar(store: store, sender: item.sender)
            Text(store.reactionSenderName(item.sender))
                .font(.system(size: 11)).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.75)
            MessageReactionImage(store: store, reaction: item.reaction, size: 18, animated: false)
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private final class ContextActionButton: UIButton {
    private var artworkHost: UIHostingController<AnyView>?
    private var artworkFillsButton = false

    init(action: MessageContextAction) {
        super.init(frame: .zero)
        setTitle(action.title, for: .normal)
        setTitleColor(.white, for: .normal)
        let filledIcons = ["doc.on.doc": "doc.on.doc.fill", "arrowshape.turn.up.right": "arrowshape.turn.up.right.fill",
                           "trash": "trash.fill", "checkmark.circle": "checklist", "pin": "pin.fill"]
        if !action.icon.isEmpty {
            setImage(UIImage(systemName: filledIcons[action.icon] ?? action.icon,
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)), for: .normal)
        }
        tintColor = .white
        titleLabel?.font = .systemFont(ofSize: 14)
        titleLabel?.textAlignment = .center
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.75
        layer.cornerRadius = 6
        accessibilityLabel = action.title
        accessibilityIdentifier = "message.action.\(action.title)"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setArtwork(_ content: AnyView?, fillsButton: Bool = false) {
        artworkFillsButton = fillsButton
        if let content {
            if let artworkHost { artworkHost.rootView = content }
            else {
                let host = UIHostingController(rootView: content)
                host.view.backgroundColor = .clear
                host.view.isUserInteractionEnabled = false
                host.view.accessibilityElementsHidden = true
                addSubview(host.view); artworkHost = host
            }
        } else { artworkHost?.view.removeFromSuperview(); artworkHost = nil }
        setNeedsLayout()
    }
    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted ? UIColor.white.withAlphaComponent(0.12) : .clear
            transform = isHighlighted && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        imageView?.isHidden = artworkHost != nil
        titleLabel?.isHidden = artworkFillsButton
        artworkHost?.view.frame = artworkFillsButton ? bounds
            : CGRect(x: (bounds.width - 36) / 2, y: 4, width: 36, height: 34)
        imageView?.contentMode = .scaleAspectFit
        imageView?.frame = CGRect(x: (bounds.width - 24) / 2, y: 10, width: 24, height: 24)
        titleLabel?.frame = CGRect(x: 2, y: 41, width: max(0, bounds.width - 4), height: 21)
    }
}

private final class ContextReactionButton: UIButton {
    let option: MessageReactionOption
    let artwork: ReactionArtworkView
    var perform: ((Bool) -> Void)?
    private var longPress: UILongPressGestureRecognizer!
    private var largeTask: DispatchWorkItem?
    private var sentLarge = false
    var chosen = false {
        didSet { accessibilityValue = chosen ? "已选择" : nil; updateAppearance() }
    }
    var reactionHovered = false {
        didSet {
            guard reactionHovered != oldValue else { return }
            artwork.setPreviewing(reactionHovered)
            updateAppearance()
        }
    }

    init(store: TelegramStore, option: MessageReactionOption, chosen: Bool, inGrid: Bool) {
        self.option = option
        self.artwork = ReactionArtworkView(store: store, reaction: option.reaction, inGrid: inGrid)
        super.init(frame: .zero)
        self.chosen = chosen
        addSubview(artwork)
        accessibilityLabel = store.reactionAssets[option.reaction]?.emoji ?? option.reaction.fallback
        accessibilityIdentifier = "message.reactionOption.\(option.reaction.fallback)"
        accessibilityValue = chosen ? "已选择" : nil
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(tap)
        longPress = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        longPress.minimumPressDuration = 0.2
        addGestureRecognizer(longPress)
        tap.require(toFail: longPress)
        if option.needsPremium && !store.isPremium {
            let lock = UIImageView(image: UIImage(systemName: "lock.fill"))
            lock.tintColor = .secondaryLabel
            lock.frame = CGRect(x: 30, y: 30, width: 10, height: 10)
            addSubview(lock)
        }
        updateAppearance()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let size = max(1, min(bounds.width, bounds.height) - 12)
        artwork.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        artwork.center = CGPoint(x: bounds.midX, y: bounds.midY)
        layer.cornerRadius = bounds.width / 2
    }
    private func updateAppearance() {
        backgroundColor = chosen ? UIColor.systemBlue.withAlphaComponent(0.14) : .clear
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.18) {
            self.artwork.transform = self.reactionHovered ? CGAffineTransform(scaleX: 1.5, y: 1.5).translatedBy(x: 0, y: -7) : .identity
        }
    }
    @objc private func tapped() { perform?(false) }
    @objc private func held(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard !chosen else { return }
            sentLarge = false
            reactionHovered = true
            let task = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.sentLarge = true
                self.perform?(true)
            }
            largeTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: task)
        case .changed:
            if !bounds.insetBy(dx: -8, dy: -8).contains(recognizer.location(in: self)) {
                largeTask?.cancel(); reactionHovered = false
            }
        case .ended:
            largeTask?.cancel()
            if !sentLarge && reactionHovered { perform?(true) }
            reactionHovered = false
        case .cancelled, .failed:
            largeTask?.cancel(); reactionHovered = false
        default: break
        }
    }
    deinit { largeTask?.cancel() }
}

final class MessageContextController: NSObject, UIGestureRecognizerDelegate, UIScrollViewDelegate {
    private weak var source: MessageContextSourceView?
    private let store: TelegramStore
    private let message: MessageItem
    private var actions: [MessageContextAction]
    private let canReact: Bool
    private let overlay = MessageContextOverlayView()
    private let backdrop = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let preview = UIScrollView()
    private let reactionPanel = UIView()
    private let reactionMaterial = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let actionPanel = UIView()
    private let actionPointer = UIView()
    private let actionScroll = UIScrollView()
    private let actionPages = UIPageControl()
    private var actionSeparators: [UIView] = []
    private let actionRowHeight: CGFloat = 76
    private let actionsPerPage = 10
    private let gridScroll = UIScrollView()
    private let reactionGridColumns = 8
    private let reactionGridRowHeight: CGFloat = 46
    private let status = UILabel()
    private let expandButton = UIButton(type: .system)
    private let closeGridButton = UIButton(type: .system)
    private var menu: MessageReactionMenu?
    private var reactionButtons: [ContextReactionButton] = []
    private var actionButtons: [UIButton] = []
    private var actionHandlers: [() -> Void] = []
    private var permittedActions: [MessageContextAction] = []
    private var viewerProperties: [String: Any] = [:]
    private var canViewReaders = false
    private var readers: [MessageViewerItem]?
    private var readersError: String?
    private var readersLoading = false
    private enum ParticipantMode { case actions, readers, reactors }
    private var participantMode = ParticipantMode.actions
    private var showingReaders: Bool { participantMode == .readers }
    private var showingReactors: Bool { participantMode == .reactors }
    private var reactionMessage: MessageItem { store.message(message.id, in: message.chatID) ?? message }
    private var canViewReactors: Bool { store.canGetMessageAddedReactions(reactionMessage) }
    private var reactors: [MessageAddedReaction] = []
    private var reactorTotal: Int?
    private var reactorOffset = ""
    private var reactorsLoaded = false
    private var reactorsLoading = false
    private var reactorsError: String?
    private weak var reactorSummaryButton: ContextActionButton?
    private var reactorButtons: [(ContextActionButton, MessageAddedReaction)] = []
    private var changingActionMode = false
    private var readerUpdatePending = false
    private weak var readerSummaryButton: ContextActionButton?
    private var readerButtons: [(ContextActionButton, MessageViewerItem)] = []
    private let readerStatus = UILabel()
    private var readerAppearanceObservation: StoreObservation?
    private var gridHeaders: [UILabel] = []
    private var reactionSectionCounts: [Int] = []
    private var reactionTopLock: CGFloat?
    private var changingExpansion = false
    private var expanded = false
    private var ready = false
    private var closing = false
    private var applyingReaction = false
    private var initialPoint: CGPoint?
    private var didMove = false
    private weak var continuedGesture: MessageContextGesture?
    private weak var highlighted: UIButton?
    private var originalFrame = CGRect.zero
    private var messagesObservation: StoreObservation?
    private var pendingReaction: MessageReaction?
    private var pendingOrigin = CGRect.zero
    private var pendingLarge = false
    private var pendingAdded = false
    private var reactionAccepted = false
    private var reactionApplied = false
    private var finishTask: DispatchWorkItem?
    private var customSections: [(String, [MessageReactionOption])] = []
    private var loadedCustomSets = false
    private var selectionBubble: TextSelectionBubbleView?

    init(source: MessageContextSourceView, store: TelegramStore, message: MessageItem,
         actions: [MessageContextAction], canReact: Bool = true) {
        self.source = source; self.store = store; self.message = message
        self.actions = actions; self.canReact = canReact
        super.init()
    }

    func open(in window: UIWindow, gesture: MessageContextGesture?, initialPoint: CGPoint?) {
        guard let source else { return }
        originalFrame = source.host.view.convert(source.host.view.bounds, to: window)
        self.initialPoint = initialPoint
        continuedGesture = gesture
        overlay.frame = window.bounds
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.accessibilityViewIsModal = true
        overlay.escape = { [weak self] in self?.dismiss() }
        overlay.layout = { [weak self] in self?.layout() }
        backdrop.frame = overlay.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.addSubview(backdrop)
        let tap = UITapGestureRecognizer(target: self, action: #selector(backgroundTapped(_:)))
        backdrop.addGestureRecognizer(tap)
        reactionMaterial.layer.cornerRadius = 27
        reactionMaterial.clipsToBounds = true
        reactionMaterial.isUserInteractionEnabled = false
        reactionPanel.addSubview(reactionMaterial)
        reactionPanel.accessibilityIdentifier = "message.reactionPicker"
        reactionPanel.isHidden = true
        actionPanel.backgroundColor = UIColor(white: 0.29, alpha: 1)
        actionPanel.accessibilityIdentifier = "message.actions"
        actionPanel.layer.cornerRadius = 8
        actionPanel.clipsToBounds = true
        actionPointer.backgroundColor = actionPanel.backgroundColor
        actionPointer.bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        actionPointer.transform = CGAffineTransform(rotationAngle: .pi / 4)
        actionPointer.layer.cornerRadius = 1
        actionPointer.isUserInteractionEnabled = false
        actionScroll.alwaysBounceVertical = false
        actionScroll.isPagingEnabled = true
        actionScroll.isDirectionalLockEnabled = true
        actionScroll.delegate = self
        actionScroll.accessibilityIdentifier = "message.actionPages"
        actionScroll.showsHorizontalScrollIndicator = false
        actionScroll.showsVerticalScrollIndicator = false
        actionPanel.addSubview(actionScroll)
        actionPages.hidesForSinglePage = true
        actionPages.pageIndicatorTintColor = UIColor.white.withAlphaComponent(0.3)
        actionPages.currentPageIndicatorTintColor = .white
        actionPages.accessibilityIdentifier = "message.actionPageIndicator"
        actionPages.addTarget(self, action: #selector(actionPageChanged), for: .valueChanged)
        actionPanel.addSubview(actionPages)
        readerStatus.font = .systemFont(ofSize: 13)
        readerStatus.textColor = UIColor.white.withAlphaComponent(0.65)
        readerStatus.textAlignment = .center
        readerStatus.numberOfLines = 2
        readerStatus.isUserInteractionEnabled = false
        readerStatus.isHidden = true
        readerStatus.accessibilityIdentifier = "message.readersStatus"
        actionPanel.addSubview(readerStatus)
        reactionPanel.addSubview(gridScroll)
        gridScroll.isHidden = true
        gridScroll.delegate = self
        gridScroll.accessibilityIdentifier = "message.expandedReactions"
        gridScroll.contentInsetAdjustmentBehavior = .never
        preview.contentInsetAdjustmentBehavior = .never
        actionScroll.contentInsetAdjustmentBehavior = .never
        overlay.addSubview(preview)
        overlay.addSubview(actionPointer)
        overlay.addSubview(actionPanel)
        overlay.addSubview(reactionPanel)
        preview.showsVerticalScrollIndicator = false
        preview.addSubview(source.host.view) // Extract the actual view; the source retains its measured space.
        source.host.view.frame = CGRect(origin: .zero, size: originalFrame.size)
        preview.contentSize = originalFrame.size
        let selection = UILongPressGestureRecognizer(target: self, action: #selector(selectingText(_:)))
        selection.minimumPressDuration = 0.35
        selection.cancelsTouchesInView = false
        selection.delegate = self
        preview.addGestureRecognizer(selection)
        expandButton.setImage(UIImage(systemName: "chevron.down"), for: .normal)
        expandButton.backgroundColor = UIColor.tertiarySystemFill
        expandButton.layer.cornerRadius = 18
        expandButton.accessibilityLabel = "更多表情回应"
        expandButton.addTarget(self, action: #selector(expand), for: .touchUpInside)
        reactionPanel.addSubview(expandButton)
        closeGridButton.setImage(UIImage(systemName: "chevron.up"), for: .normal)
        closeGridButton.accessibilityLabel = "收起表情回应"
        closeGridButton.addTarget(self, action: #selector(collapse), for: .touchUpInside)
        reactionPanel.addSubview(closeGridButton)
        closeGridButton.isHidden = true
        status.font = .systemFont(ofSize: 14)
        status.textColor = .secondaryLabel
        status.numberOfLines = 0
        status.isHidden = true
        reactionPanel.addSubview(status)
        buildActions([]) // Permissions must arrive before destructive/forwarding actions appear.
        window.addSubview(overlay)
        layout()
        let targetFrame = preview.frame
        preview.frame = originalFrame
        backdrop.alpha = 0; actionPanel.alpha = 0; actionPointer.alpha = 0; reactionPanel.alpha = 0
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.3,
                       delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.preview.frame = targetFrame
            self.backdrop.alpha = 1; self.actionPanel.alpha = 1; self.actionPointer.alpha = 1; self.reactionPanel.alpha = 1
        } completion: { [weak self] _ in
            guard let self, !self.closing else { return }
            self.ready = true
            if gesture == nil { self.source?.enablePreviewSelection() }
            UIAccessibility.post(notification: .screenChanged, argument: self.actionButtons.first)
        }
        gesture?.updated = { [weak self] point in self?.continueGesture(point) }
        gesture?.ended = { [weak self] point in
            guard let self else { return }
            if self.didMove, point != nil { self.performHighlighted() }
            self.clearHighlight()
            self.source?.enablePreviewSelection()
        }
        store.loadMessageProperties(message.id, in: message.chatID) { [weak self] properties in
            guard let self, !self.closing else { return }
            self.viewerProperties = properties
            self.canViewReaders = self.store.canGetMessageViewers(self.message, properties: properties)
            self.buildActions(self.actions.filter { action in
                guard let permission = action.permission else { return true }
                // "a|b" passes when any listed TDLib messageProperties flag is true.
                return permission.split(separator: "|").contains { properties[String($0)] as? Bool == true }
            })
            self.layout()
            if self.canViewReaders { self.loadReaders() }
        }
        readerAppearanceObservation = StoreObservation(track: { [store] in
            _ = store.userNames; _ = store.userAvatarPaths; _ = store.chats
        }) { [weak self] in
            guard let self, !self.closing else { return }
            self.updateReaderPresentation()
        }
        refreshReactions()
        messagesObservation = StoreObservation(track: { [store, chatID = message.chatID, messageID = message.id] in
            _ = store.message(messageID, in: chatID)
        }) { [weak self] in
            guard let self, !self.closing else { return }
            let revoked = !self.canViewReactors && self.showingReactors
            if revoked {
                self.participantMode = .actions; self.reactors = []
                self.reactorsLoaded = false; self.reactorOffset = ""; self.reactorTotal = nil
                self.expandButton.isEnabled = true
            }
            if revoked || (self.participantMode == .actions && self.canViewReactors != (self.reactorSummaryButton != nil)) {
                if self.changingActionMode { self.readerUpdatePending = true }
                else { self.rebuildActionButtons(preservingPage: true); self.layout() }
            } else { self.updateReaderPresentation() }
            guard let reaction = self.pendingReaction,
                  let updated = self.store.message(self.message.id, in: self.message.chatID) else { return }
            let chosen = updated.reactions.first { $0.reaction == reaction }?.chosen == true
            if chosen == self.pendingAdded {
                self.reactionApplied = true
                self.finishReactionIfReady()
            }
        }
    }

    private func refreshReactions() {
        guard canReact else { return }
        store.loadReactionMenu(message.id, in: message.chatID) { [weak self] menu in
            guard let self, !self.closing else { return }
            self.menu = menu
            self.buildReactions()
            self.layout()
        }
    }

    private func buildActions(_ actions: [MessageContextAction]) {
        permittedActions = actions
        rebuildActionButtons()
    }

    private func appendAction(_ action: MessageContextAction, handler: @escaping () -> Void) -> ContextActionButton {
        let button = ContextActionButton(action: action)
        button.addAction(UIAction { _ in handler() }, for: .touchUpInside)
        actionScroll.addSubview(button)
        actionButtons.append(button); actionHandlers.append(handler)
        return button
    }

    private func rebuildActionButtons(preservingPage: Bool = false) {
        let previousPage = preservingPage ? actionPages.currentPage : 0
        clearHighlight()
        actionButtons.forEach { $0.removeFromSuperview() }
        actionSeparators.forEach { $0.removeFromSuperview() }; actionSeparators = []
        actionButtons = []; actionHandlers = []; readerButtons = []; readerSummaryButton = nil
        reactorButtons = []; reactorSummaryButton = nil
        if showingReaders {
            let viewers = readers ?? []
            let pageCount = max(1, (viewers.count + 8) / 9)
            for page in 0..<pageCount {
                let back = appendAction(MessageContextAction(title: "返回", icon: "arrow.uturn.backward", perform: {})) { [weak self] in
                    self?.setParticipantMode(.actions)
                }
                back.accessibilityIdentifier = "message.readersBack.\(page)"
                // Reserve the first slot on every page for returning to message actions.
                for viewer in viewers.dropFirst(page * 9).prefix(9) {
                    let button = appendAction(MessageContextAction(title: "", icon: "", perform: {}), handler: {})
                    button.setArtwork(AnyView(MessageReaderTile(store: store, viewer: viewer)), fillsButton: true)
                    button.isUserInteractionEnabled = false
                    button.accessibilityTraits = .staticText
                    button.accessibilityIdentifier = "message.reader.\(viewer.userID)"
                    readerButtons.append((button, viewer))
                }
            }
            if readersError != nil {
                let retry = appendAction(MessageContextAction(title: "重试", icon: "arrow.clockwise", perform: {})) { [weak self] in self?.loadReaders() }
                retry.accessibilityIdentifier = "message.readersRetry"
            }
        } else if showingReactors {
            // Nine entries and a return button on every page, just like read receipts.
            let extras = (reactorsError != nil || (!reactorOffset.isEmpty && !reactorsLoading)) ? 1 : 0
            let pageCount = max(1, (reactors.count + extras + 8) / 9)
            for page in 0..<pageCount {
                let back = appendAction(MessageContextAction(title: "返回", icon: "arrow.uturn.backward", perform: {})) { [weak self] in
                    self?.setParticipantMode(.actions)
                }
                back.accessibilityIdentifier = "message.reactorsBack.\(page)"
                for item in reactors.dropFirst(page * 9).prefix(9) {
                    let button = appendAction(MessageContextAction(title: "", icon: "", perform: {}), handler: {})
                    button.setArtwork(AnyView(MessageReactorTile(store: store, item: item)), fillsButton: true)
                    button.isUserInteractionEnabled = false; button.accessibilityTraits = .staticText
                    button.accessibilityIdentifier = "message.reactor.\(item.id)"
                    reactorButtons.append((button, item))
                }
                if page == pageCount - 1, extras > 0 {
                    let retry = reactorsError != nil
                    let button = appendAction(MessageContextAction(title: retry ? "重试" : "加载更多", icon: retry ? "arrow.clockwise" : "ellipsis", perform: {})) { [weak self] in
                        self?.loadReactors()
                    }
                    button.accessibilityIdentifier = retry ? "message.reactorsRetry" : "message.reactorsMore"
                }
            }
        } else {
            if canViewReactors {
                let button = appendAction(MessageContextAction(title: "查看回应", icon: "face.smiling", perform: {})) { [weak self] in
                    self?.setParticipantMode(.reactors)
                    if self?.reactorsLoaded == false { self?.loadReactors() }
                }
                button.accessibilityIdentifier = "message.reactorsSummary"
                reactorSummaryButton = button
            }
            if canViewReaders {
                let button = appendAction(MessageContextAction(title: "已读成员", icon: "eye", perform: {})) { [weak self] in
                    self?.setParticipantMode(.readers)
                }
                button.accessibilityIdentifier = "message.readersSummary"
                readerSummaryButton = button
            }
            let primary = ["复制", "转发", "删除", "多选", "引用"]
            let ordered = primary.compactMap { title in permittedActions.first { $0.title == title } }
                + permittedActions.filter { !primary.contains($0.title) }
            for action in ordered {
                _ = appendAction(action) { [weak self] in self?.dismiss(completion: action.perform) }
            }
        }
        actionPanel.isHidden = actionButtons.isEmpty || expanded
        actionPointer.isHidden = actionPanel.isHidden
        actionPages.numberOfPages = (actionButtons.count + actionsPerPage - 1) / actionsPerPage
        actionPages.currentPage = min(previousPage, max(0, actionPages.numberOfPages - 1))
        actionScroll.setContentOffset(CGPoint(x: CGFloat(actionPages.currentPage) * actionScroll.bounds.width, y: 0), animated: false)
        updateReaderPresentation()
    }

    private func updateReaderPresentation() {
        if let button = readerSummaryButton {
            button.setTitle(readers.map { "\($0.count)人已读" } ?? "已读成员", for: .normal)
            button.accessibilityLabel = readers.map { "\($0.count)人已读" } ?? "已读成员"
            button.accessibilityValue = readers.map { viewers in
                viewers.isEmpty ? "暂无已读成员" : viewers.prefix(2).map {
                    store.senderName(for: $0.userID, fallback: "用户")
                }.joined(separator: "、")
            } ?? (readersLoading ? "正在加载" : readersError)
            button.setArtwork(readers.flatMap { $0.isEmpty ? nil : AnyView(MessageParticipantSummary(store: store, senders: $0.prefix(2).map { .user($0.userID) })) })
        }
        for (button, viewer) in readerButtons {
            button.accessibilityLabel = store.senderName(for: viewer.userID, fallback: "用户") + "，已读时间：" + viewer.timeText
        }
        if let button = reactorSummaryButton {
            let total = reactorTotal ?? reactionMessage.reactions.reduce(0) { $0 + $1.count }
            button.setTitle("\(total)个回应", for: .normal)
            button.accessibilityLabel = "查看回应，\(total)个回应"
            var seen = Set<MessageReactionSender>()
            let senders = (reactorsLoaded ? reactors.map(\.sender) : reactionMessage.reactions.flatMap(\.recentSenders))
                .filter { seen.insert($0).inserted }.prefix(2)
            button.setArtwork(senders.isEmpty ? nil : AnyView(MessageParticipantSummary(store: store, senders: Array(senders))))
            button.accessibilityValue = senders.map { store.reactionSenderName($0) }.joined(separator: "、")
        }
        for (button, item) in reactorButtons {
            button.accessibilityLabel = store.reactionSenderName(item.sender) + "，回应：" + item.reaction.fallback
        }
        readerStatus.accessibilityIdentifier = showingReactors ? "message.reactorsStatus" : "message.readersStatus"
        if showingReactors {
            readerStatus.text = reactorsLoading ? "正在获取回应成员…" : (reactorsError ?? "暂无回应")
            // Once there are entries, the pagination button carries loading/error feedback.
            // A full-width status would obscure the second row of participant tiles.
            readerStatus.isHidden = !reactors.isEmpty
            for button in actionButtons where ["message.reactorsMore", "message.reactorsRetry"].contains(button.accessibilityIdentifier ?? "") {
                button.isEnabled = !reactorsLoading
                let title = reactorsLoading ? "加载中" : (reactorsError != nil ? "重试" : "加载更多")
                button.setTitle(title, for: .normal); button.accessibilityLabel = title
                button.accessibilityValue = reactorsLoading ? "正在获取回应成员" : reactorsError
            }
        } else {
            readerStatus.text = readersLoading ? "正在获取已读成员…" : (readersError ?? "暂时无人已读")
            readerStatus.isHidden = !showingReaders || (!readersLoading && readersError == nil && !(readers ?? []).isEmpty)
        }
    }

    private func loadReaders() {
        guard canViewReaders, !closing, !readersLoading else { return }
        readersLoading = true; readersError = nil
        updateReaderPresentation()
        store.loadMessageViewers(message, properties: viewerProperties) { [weak self] viewers, error in
            guard let self, !self.closing else { return }
            self.readersLoading = false
            self.readers = viewers; self.readersError = error
            guard !self.changingActionMode else { self.readerUpdatePending = true; return }
            if self.showingReaders { self.rebuildActionButtons(); self.layout() }
            else { self.updateReaderPresentation() }
        }
    }

    private func loadReactors() {
        guard canViewReactors, !closing, !reactorsLoading else { return }
        reactorsLoading = true; reactorsError = nil
        updateReaderPresentation()
        let offset = reactorOffset
        store.loadMessageAddedReactions(reactionMessage, offset: offset) { [weak self] page, error in
            guard let self, !self.closing else { return }
            self.reactorsLoading = false; self.reactorsError = error
            if let page, self.canViewReactors {
                var seen = Set(self.reactors.map(\.id))
                self.reactors.append(contentsOf: page.reactions.filter { seen.insert($0.id).inserted })
                self.reactorTotal = page.totalCount; self.reactorsLoaded = true
                // Stop on a repeated cursor rather than offering an endless load loop.
                self.reactorOffset = page.nextOffset == offset ? "" : page.nextOffset
            }
            guard !self.changingActionMode else { self.readerUpdatePending = true; return }
            if self.showingReactors { self.rebuildActionButtons(preservingPage: true); self.layout() }
            else { self.updateReaderPresentation() }
        }
    }

    private func setParticipantMode(_ value: ParticipantMode) {
        guard !closing, !applyingReaction, !changingExpansion, !changingActionMode,
              value != participantMode else { return }
        changingActionMode = true
        clearHighlight()
        actionScroll.isUserInteractionEnabled = false
        actionPages.isUserInteractionEnabled = false
        readerStatus.isHidden = true
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0.08 : 0.1,
                       delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.actionScroll.alpha = 0; self.actionPages.alpha = 0
        } completion: { [weak self] _ in
            guard let self, !self.closing else { return }
            self.participantMode = value == .reactors && !self.canViewReactors ? .actions : value
            self.rebuildActionButtons(); self.layout()
            self.readerUpdatePending = false
            self.expandButton.isEnabled = self.participantMode == .actions
            // Keep the whole grid in the same place; only its content changes opacity.
            self.readerStatus.alpha = 0
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0.1 : 0.18,
                           delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                self.actionScroll.alpha = 1; self.actionPages.alpha = 1; self.readerStatus.alpha = 1
            } completion: { [weak self] _ in
                guard let self, !self.closing else { return }
                self.changingActionMode = false
                if self.readerUpdatePending {
                    self.readerUpdatePending = false
                    self.rebuildActionButtons(); self.layout()
                }
                self.actionScroll.isUserInteractionEnabled = true
                self.actionPages.isUserInteractionEnabled = true
                self.updateReaderPresentation()
                UIAccessibility.post(notification: .screenChanged, argument: self.actionButtons.first)
            }
        }
    }

    private func buildReactions() {
        clearHighlight()
        reactionButtons.forEach { $0.removeFromSuperview() }; reactionButtons = []
        gridHeaders.forEach { $0.removeFromSuperview() }; gridHeaders = []
        reactionSectionCounts = []
        guard let menu else { reactionPanel.isHidden = true; return }
        reactionPanel.isHidden = menu.top.isEmpty && menu.all.isEmpty && !menu.allowsCustomEmoji
        expandButton.isHidden = expanded || (menu.all.count <= min(6, menu.top.count) && !menu.allowsCustomEmoji)
        closeGridButton.isHidden = !expanded
        gridScroll.isHidden = !expanded
        status.isHidden = true
        let selected = (store.message(message.id, in: message.chatID) ?? message).reactions.filter(\.chosen).map(\.reaction)
        let chosen = Set(selected)
        func withSelected(_ options: [MessageReactionOption]) -> [MessageReactionOption] {
            var result = options
            var seen = Set(options.map(\.reaction))
            for reaction in selected where seen.insert(reaction).inserted {
                result.append(MessageReactionOption(reaction: reaction, needsPremium: false))
            }
            return result
        }
        func append(_ options: [MessageReactionOption], to parent: UIView) {
            reactionSectionCounts.append(options.count)
            for option in options {
                let button = ContextReactionButton(store: store, option: option, chosen: chosen.contains(option.reaction), inGrid: expanded)
                button.perform = { [weak self, weak button] large in
                    guard let self, let button else { return }
                    self.selectReaction(button, large: large)
                }
                parent.addSubview(button); reactionButtons.append(button)
            }
        }
        if expanded {
            append(withSelected(menu.all), to: gridScroll)
            for section in customSections {
                let label = UILabel(); label.text = section.0
                label.font = .systemFont(ofSize: 13, weight: .medium); label.textColor = .secondaryLabel
                gridScroll.addSubview(label); gridHeaders.append(label)
                append(section.1, to: gridScroll)
            }
        } else {
            let source = menu.top.isEmpty ? menu.all : menu.top
            append(Array(withSelected(source).prefix(6)), to: reactionPanel)
        }
        store.loadReactionAssets(reactionButtons.map { $0.option.reaction })
        layoutReactionItems()
    }

    @objc private func expand() {
        guard !applyingReaction else { return }
        setExpanded(true)
        if menu?.allowsCustomEmoji == true && !loadedCustomSets {
            loadedCustomSets = true
            store.loadReactionEmojiSets { [weak self] sets in
                guard let self, !self.closing else { return }
                self.customSections = sets.map { ($0.title, []) }
                for (index, set) in sets.enumerated() {
                    self.store.loadReactionEmojiSet(set.id) { [weak self] options in
                        guard let self, !self.closing, self.customSections.indices.contains(index) else { return }
                        self.customSections[index].1 = options
                        if self.expanded { self.buildReactions(); self.layout() }
                    }
                }
            }
        }
    }

    @objc private func collapse() { setExpanded(false) }

    private func setExpanded(_ value: Bool) {
        guard !closing, !applyingReaction, !changingExpansion, !changingActionMode, participantMode == .actions, expanded != value else { return }
        overlay.layoutIfNeeded()
        // ContextControllerExtractedPresentationNode locks the reaction panel's top
        // on expansion, then offsets the extracted message by its new content height.
        if value { reactionTopLock = reactionPanel.frame.minY }
        expanded = value
        changingExpansion = true
        clearHighlight()
        buildReactions()
        gridScroll.setContentOffset(.zero, animated: false)
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.4,
                       delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.layout()
        } completion: { [weak self] _ in
            guard let self else { return }
            self.changingExpansion = false
            self.updateReactionVisibility()
        }
        if !value { reactionTopLock = nil }
    }

    private func layout() {
        guard !closing, source != nil else { return }
        let safe = overlay.safeAreaInsets
        let left = safe.left + 12
        let right = overlay.bounds.width - safe.right - 12
        let top = safe.top + 10
        let bottom = overlay.bounds.height - safe.bottom - 10
        let availableHeight = max(1, bottom - top)
        let width = min(expanded ? 360 : 320, max(1, right - left))
        let preferredX = message.outgoing ? originalFrame.maxX - width : originalFrame.minX
        let x = max(left, min(preferredX, right - width))
        let bubbleWidth = min(originalFrame.width, right - left)
        let bubbleX = max(left, min(originalFrame.minX, right - bubbleWidth))
        let gap: CGFloat = 8
        if expanded {
            // Three full rows plus half of the fourth make the remaining reactions discoverable.
            let height = min(46 + reactionGridRowHeight * 3.5, max(54, availableHeight - 44 - gap))
            let bubbleHeight = min(originalFrame.height, max(44, availableHeight - height - gap))
            let preferredTop = reactionTopLock ?? preview.frame.minY - 54 - gap
            let panelTop = max(top, min(preferredTop, bottom - height - bubbleHeight - gap))
            reactionPanel.frame = CGRect(x: x, y: panelTop, width: width, height: height)
            preview.frame = CGRect(x: bubbleX, y: reactionPanel.frame.maxY + gap,
                                   width: bubbleWidth, height: bubbleHeight)
            actionPanel.isHidden = true
            actionPointer.isHidden = true
        } else {
            let barHeight: CGFloat = reactionPanel.isHidden ? 0 : 54
            let actionContentHeight: CGFloat = actionButtons.isEmpty ? 0 : actionRowHeight * 2 + 28 + (canViewReaders || canViewReactors || actionPages.numberOfPages > 1 ? 20 : 0)
            let barSpace = barHeight > 0 ? barHeight + gap : 0
            let actionHeight = min(actionContentHeight, max(112, availableHeight - barSpace - 56))
            let aboveHeight = barSpace + (actionHeight > 0 ? actionHeight + 12 : 0)
            let bubbleHeight = min(originalFrame.height, max(1, availableHeight - aboveHeight))
            let bubbleY = max(top + aboveHeight, min(originalFrame.minY, bottom - bubbleHeight))
            preview.frame = CGRect(x: bubbleX, y: bubbleY, width: bubbleWidth, height: bubbleHeight)
            actionPanel.frame = CGRect(x: x, y: bubbleY - 12 - actionHeight, width: width, height: actionHeight)
            actionPanel.isHidden = actionButtons.isEmpty
            actionPointer.isHidden = actionPanel.isHidden
            actionPointer.center = CGPoint(x: max(x + 18, min(preview.frame.midX, x + width - 18)),
                                           y: actionPanel.frame.maxY - 1)
            let reactionBottom = actionPanel.isHidden ? bubbleY - gap : actionPanel.frame.minY - gap
            reactionPanel.frame = CGRect(x: x, y: reactionBottom - barHeight, width: width, height: max(1, barHeight))
        }
        reactionMaterial.frame = reactionPanel.bounds
        reactionMaterial.layer.cornerRadius = expanded ? 20 : 27
        let pageCount = actionPages.numberOfPages
        // Reserve the same height in both modes so switching readers never moves the bubble.
        let indicatorHeight: CGFloat = canViewReaders || canViewReactors || pageCount > 1 ? 20 : 0
        let pageWidth = actionPanel.bounds.width
        actionScroll.frame = CGRect(x: 0, y: 0, width: pageWidth, height: max(0, actionPanel.bounds.height - indicatorHeight))
        actionPages.frame = CGRect(x: 0, y: actionScroll.frame.maxY, width: pageWidth, height: indicatorHeight)
        let cellWidth = max(1, (pageWidth - 16) / 5)
        let rowHeight = min(actionRowHeight, max(44, (actionScroll.bounds.height - 28) / 2))
        actionScroll.contentSize = CGSize(width: pageWidth * CGFloat(pageCount), height: actionScroll.bounds.height)
        for (index, button) in actionButtons.enumerated() {
            let page = index / actionsPerPage
            let item = index % actionsPerPage
            let column = overlay.effectiveUserInterfaceLayoutDirection == .rightToLeft ? 4 - item % 5 : item % 5
            button.frame = CGRect(x: CGFloat(page) * pageWidth + 8 + CGFloat(column) * cellWidth,
                                  y: 8 + CGFloat(item / 5) * (rowHeight + 12), width: cellWidth, height: rowHeight)
            button.accessibilityElementsHidden = page != actionPages.currentPage
        }
        while actionSeparators.count < pageCount {
            let separator = UIView()
            separator.backgroundColor = UIColor.white.withAlphaComponent(0.1)
            separator.isUserInteractionEnabled = false
            actionScroll.addSubview(separator); actionSeparators.append(separator)
        }
        for (index, separator) in actionSeparators.enumerated() {
            separator.isHidden = index >= pageCount
            separator.frame = CGRect(x: CGFloat(index) * pageWidth + 12, y: 8 + rowHeight + 6,
                                     width: max(0, pageWidth - 24), height: 1 / (overlay.window?.screen.scale ?? 2))
        }
        if !actionScroll.isDragging && !actionScroll.isDecelerating {
            actionScroll.contentOffset = CGPoint(x: CGFloat(actionPages.currentPage) * pageWidth, y: 0)
        }
        readerStatus.frame = CGRect(x: 16, y: actionRowHeight + 16, width: max(0, pageWidth - 32), height: 48)
        layoutReactionItems()
    }

    private func layoutReactionItems() {
        let width = reactionPanel.bounds.width
        guard width > 0 else { return }
        expandButton.frame = CGRect(x: width - 45, y: 9, width: 36, height: 36)
        closeGridButton.frame = CGRect(x: width - 44, y: 2, width: 40, height: 36)
        if expanded {
            gridScroll.frame = CGRect(x: 8, y: 38, width: max(1, width - 16), height: max(0, reactionPanel.bounds.height - 46))
            let columns = reactionGridColumns
            let cell = gridScroll.bounds.width / CGFloat(columns)
            var offset: CGFloat = 0
            var index = 0
            // Count actual appended items, including chosen reactions that TDLib did
            // not return in the current available list, so later sections stay aligned.
            for (section, count) in reactionSectionCounts.enumerated() {
                if section > 0, section - 1 < gridHeaders.count {
                    gridHeaders[section - 1].frame = CGRect(x: 6, y: offset, width: gridScroll.bounds.width - 12, height: 28)
                    offset += 28
                }
                for item in 0..<count where reactionButtons.indices.contains(index) {
                    reactionButtons[index].frame = CGRect(x: CGFloat(item % columns) * cell,
                                                         y: offset + CGFloat(item / columns) * reactionGridRowHeight,
                                                         width: cell, height: reactionGridRowHeight - 2)
                    index += 1
                }
                offset += CGFloat((count + columns - 1) / columns) * reactionGridRowHeight
            }
            gridScroll.contentSize = CGSize(width: gridScroll.bounds.width, height: offset)
        } else {
            let slots = reactionButtons.count + (expandButton.isHidden ? 0 : 1)
            let cell = min(46, (width - 12) / CGFloat(max(1, slots)))
            for (index, button) in reactionButtons.enumerated() {
                button.frame = CGRect(x: 6 + CGFloat(index) * cell, y: 5, width: cell, height: 44)
            }
        }
        status.frame = reactionPanel.bounds.insetBy(dx: 14, dy: 6)
        if !changingExpansion { updateReactionVisibility() }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === gridScroll { updateReactionVisibility() }
        if scrollView === actionScroll, scrollView.bounds.width > 0 {
            let page = max(0, min(actionPages.numberOfPages - 1, Int((scrollView.contentOffset.x / scrollView.bounds.width).rounded())))
            actionPages.currentPage = page
            for (index, button) in actionButtons.enumerated() {
                button.accessibilityElementsHidden = index / actionsPerPage != page
            }
        }
    }

    @objc private func actionPageChanged() {
        actionScroll.setContentOffset(CGPoint(x: CGFloat(actionPages.currentPage) * actionScroll.bounds.width, y: 0),
                                      animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func updateReactionVisibility() {
        for button in reactionButtons {
            button.artwork.playing = !reactionPanel.isHidden && (!expanded || button.frame.intersects(gridScroll.bounds))
        }
    }

    private func continueGesture(_ windowPoint: CGPoint) {
        guard ready, !closing, !applyingReaction, !changingExpansion, !changingActionMode else { return }
        let point = overlay.convert(windowPoint, from: nil)
        if !didMove {
            guard let initialPoint, abs(windowPoint.y - initialPoint.y) > 4 else { return }
            didMove = true
        }
        let hit = hitButton(at: point)
        guard hit !== highlighted else { return }
        clearHighlight()
        highlighted = hit
        if let reaction = hit as? ContextReactionButton { reaction.reactionHovered = true }
        else { hit?.isHighlighted = true }
        if hit != nil { UISelectionFeedbackGenerator().selectionChanged() }
    }

    private func hitButton(at point: CGPoint) -> UIButton? {
        if !reactionPanel.isHidden, reactionPanel.bounds.contains(reactionPanel.convert(point, from: overlay)) {
            let insideItems = !expanded || gridScroll.bounds.contains(gridScroll.convert(point, from: overlay))
            if insideItems {
                for button in reactionButtons where button.bounds.contains(button.convert(point, from: overlay)) { return button }
            }
            if !expandButton.isHidden, expandButton.bounds.contains(expandButton.convert(point, from: overlay)) { return expandButton }
            if !closeGridButton.isHidden, closeGridButton.bounds.contains(closeGridButton.convert(point, from: overlay)) { return closeGridButton }
        }
        if !actionPanel.isHidden, actionScroll.bounds.contains(actionScroll.convert(point, from: overlay)) {
            for button in actionButtons where button.isUserInteractionEnabled && button.bounds.contains(button.convert(point, from: overlay)) { return button }
        }
        return nil
    }

    private func clearHighlight() {
        (highlighted as? ContextReactionButton)?.reactionHovered = false
        if !(highlighted is ContextReactionButton) { highlighted?.isHighlighted = false }
        highlighted = nil
    }

    private func performHighlighted() {
        guard !changingActionMode else { return }
        if let reaction = highlighted as? ContextReactionButton { selectReaction(reaction, large: false) }
        else if highlighted === expandButton { expand() }
        else if highlighted === closeGridButton { collapse() }
        else if let highlighted, let index = actionButtons.firstIndex(of: highlighted) {
            actionHandlers[index]()
        }
    }

    private func selectReaction(_ button: ContextReactionButton, large: Bool) {
        guard !closing, !applyingReaction, !changingExpansion else { return }
        let chosen = (store.message(message.id, in: message.chatID) ?? message).reactions.first {
            $0.reaction == button.option.reaction
        }?.chosen == true
        if !chosen && (menu?.unavailable == true || (button.option.needsPremium && !store.isPremium)) {
            status.text = menu?.unavailable == true ? "当前无法为这条消息添加回应" : "此表情回应需要 Telegram Premium"
            status.isHidden = false
            reactionButtons.forEach { $0.isHidden = true }; expandButton.isHidden = true
            UIAccessibility.post(notification: .announcement, argument: status.text)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.buildReactions() }
            return
        }
        applyingReaction = true
        pendingReaction = button.option.reaction
        pendingOrigin = button.artwork.convert(button.artwork.bounds, to: overlay)
        pendingLarge = large; pendingAdded = !chosen
        reactionAccepted = false; reactionApplied = false
        store.toggleReaction(button.option.reaction, on: message.id, in: message.chatID, isLarge: large) { [weak self] success in
            guard let self, !self.closing else { return }
            guard success else {
                self.applyingReaction = false; self.pendingReaction = nil
                self.refreshReactions()
                return
            }
            self.reactionAccepted = true
            // The update normally arrives before the acknowledgement; handle either order.
            let selected = self.store.message(self.message.id, in: self.message.chatID)?.reactions.first {
                $0.reaction == self.pendingReaction
            }?.chosen == true
            if selected == self.pendingAdded { self.reactionApplied = true }
            self.finishReactionIfReady()
            let task = DispatchWorkItem { [weak self] in self?.dismiss() }
            self.finishTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: task)
        }
    }

    private func finishReactionIfReady() {
        guard reactionAccepted, reactionApplied, !closing else { return }
        finishTask?.cancel()
        dismiss(flyingReaction: pendingAdded ? pendingReaction : nil)
    }

    @objc private func selectingText(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, ready, !didMove, !applyingReaction else { return }
        reactionPanel.isHidden = true; actionPanel.isHidden = true; actionPointer.isHidden = true
        enterTextSelection(at: gesture.location(in: preview))
    }

    /// Long-pressing the extracted bubble swaps in a real selectable text view.
    /// SwiftUI Text selection does not start inside this UIKit-hosted preview, so
    /// the selection caret is provided by UITextView instead.
    private func enterTextSelection(at point: CGPoint) {
        guard selectionBubble == nil, let source, message.kind == .text, !message.text.isEmpty else { return }
        let attributed = RichMessageText.makeAttributedString(text: message.text, entities: message.entities,
                                                            fontSize: WeChatBubbleMetrics.textSize,
                                                            tracking: WeChatBubbleMetrics.textTracking)
        let bubble = TextSelectionBubbleView(text: attributed, outgoing: message.outgoing,
                                             bubbleColor: message.outgoing ? WeUIStyle.bubbleOutgoing : WeUIStyle.bubbleIncoming)
        bubble.frame = source.host.view.frame
        source.host.view.removeFromSuperview()
        preview.addSubview(bubble)
        selectionBubble = bubble
        bubble.select(at: point, in: preview)
    }

    private func exitTextSelection() {
        guard let bubble = selectionBubble else { return }
        selectionBubble = nil
        bubble.removeFromSuperview()
        if let source { preview.addSubview(source.host.view) }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

    @objc private func backgroundTapped(_ gesture: UITapGestureRecognizer) { dismiss() }

    func dismiss(animated: Bool = true, flyingReaction: MessageReaction? = nil, completion: (() -> Void)? = nil) {
        guard !closing else { return }
        closing = true
        finishTask?.cancel()
        continuedGesture?.updated = nil; continuedGesture?.ended = nil
        messagesObservation?.cancel(); messagesObservation = nil
        readerAppearanceObservation?.cancel(); readerAppearanceObservation = nil
        clearHighlight()
        exitTextSelection()
        guard let source else { overlay.removeFromSuperview(); completion?(); return }
        let destination = source.convert(source.bounds, to: overlay)
        let finish = { [self, weak source] in
            source?.restore()
            if let flyingReaction, let source {
                // Let the restored hosting view lay out the authoritative reaction chip.
                DispatchQueue.main.async { [self, weak source] in
                    guard let source else { self.overlay.removeFromSuperview(); return }
                    source.host.view.layoutIfNeeded()
                    self.fly(flyingReaction, to: source) { self.overlay.removeFromSuperview() }
                }
            } else { overlay.removeFromSuperview() }
            UIAccessibility.post(notification: .screenChanged, argument: source?.host.view)
            completion?()
        }
        UIView.animate(withDuration: animated && !UIAccessibility.isReduceMotionEnabled ? 0.2 : 0,
                       animations: {
            self.backdrop.alpha = 0; self.actionPanel.alpha = 0; self.actionPointer.alpha = 0; self.reactionPanel.alpha = 0
            self.preview.frame = destination
        }, completion: { _ in finish() })
    }

    private func fly(_ reaction: MessageReaction, to source: MessageContextSourceView, completion: @escaping () -> Void) {
        func find(_ view: UIView) -> UIView? {
            if let target = view as? ReactionDestinationView, target.reaction == reaction { return target }
            for child in view.subviews { if let target = find(child) { return target } }
            return nil
        }
        guard !UIAccessibility.isReduceMotionEnabled, let target = find(source.host.view) else { completion(); return }
        let size: CGFloat = pendingLarge ? 64 : 32
        let artwork = ReactionArtworkView(store: store, reaction: reaction, size: size, role: .activation)
        artwork.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        artwork.center = CGPoint(x: pendingOrigin.midX, y: pendingOrigin.midY)
        artwork.transform = CGAffineTransform(scaleX: pendingOrigin.width / size, y: pendingOrigin.height / size)
        overlay.addSubview(artwork)
        overlay.isUserInteractionEnabled = false
        let destination = target.convert(target.bounds, to: overlay)
        UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0,
                       options: [.curveEaseInOut]) {
            artwork.center = CGPoint(x: destination.midX, y: destination.midY)
            artwork.transform = CGAffineTransform(scaleX: 20 / size, y: 20 / size)
        } completion: { _ in
            artwork.removeFromSuperview()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            guard let around = self.store.reactionAroundAssets[reaction],
                  (self.store.inputMediaPaths[around.id] ?? around.path) != nil else { completion(); return }
            var finished = false
            weak var effectView: ReactionArtworkView?
            let finish = {
                guard !finished else { return }
                finished = true
                effectView?.removeFromSuperview()
                completion()
            }
            let effectSize: CGFloat = self.pendingLarge ? 160 : 96
            let effect = ReactionArtworkView(store: self.store, reaction: reaction, size: effectSize,
                                              role: .around, onCompletion: finish)
            effectView = effect
            effect.frame = CGRect(x: destination.midX - effectSize / 2, y: destination.midY - effectSize / 2,
                                  width: effectSize, height: effectSize)
            self.overlay.addSubview(effect)
            // Failed decoding or backgrounding must never leave an invisible overlay behind.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak effect] in
                if effect?.window != nil { finish() }
            }
        }
    }
}

/// UIKit replica of the text bubble used while selecting message text inside the
/// context menu preview. SwiftUI Text selection does not start inside the
/// extracted hosting view, so the caret is hosted by a real UITextView.
private final class TextSelectionBubbleView: UIView, UITextViewDelegate {
    private let textView = SpoilerTextView()
    private let shapeLayer = CAShapeLayer()
    private let outgoing: Bool
    private let bubbleColor: UIColor

    init(text: NSAttributedString, outgoing: Bool, bubbleColor: UIColor) {
        self.outgoing = outgoing
        self.bubbleColor = bubbleColor
        super.init(frame: .zero)
        shapeLayer.fillColor = bubbleColor.resolvedColor(with: traitCollection).cgColor
        layer.addSublayer(shapeLayer)
        textView.setContent(text)
        textView.onOpenLink = { _ in }
        textView.isEditable = false
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.dataDetectorTypes = []
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = self
        textView.accessibilityIdentifier = "message.selectionText"
        addSubview(textView)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TextSelectionBubbleView, _: UITraitCollection) in
            view.shapeLayer.fillColor = view.bubbleColor.resolvedColor(with: view.traitCollection).cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        shapeLayer.frame = bounds
        shapeLayer.path = BubbleShape(outgoing: outgoing, captionAbove: false).path(in: bounds).cgPath
        textView.frame = bounds
    }

    /// Selects the word under the pressed point. The finger still owns the touch,
    /// so the caret and handles appear immediately and remain for adjustment.
    func select(at previewPoint: CGPoint, in preview: UIScrollView) {
        guard !textView.hasHiddenSpoilers else { return }
        layoutIfNeeded()
        _ = textView.becomeFirstResponder()
        let point = textView.convert(previewPoint, from: preview)
        guard let position = textView.closestPosition(to: point) else { return }
        let direction = UITextDirection(rawValue: UITextStorageDirection.forward.rawValue)
        textView.selectedTextRange = textView.tokenizer
            .rangeEnclosingPosition(position, with: .word, inDirection: direction)
            ?? textView.textRange(from: position, to: position)
    }

    // Links stay styled but inert while selecting.
    func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange,
                  interaction: UITextItemInteraction) -> Bool { false }
    func textView(_ textView: UITextView, shouldInteractWith textAttachment: NSTextAttachment,
                  in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool { false }
}
