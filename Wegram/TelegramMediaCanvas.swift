import SwiftUI
import AVKit

/// One in-flight preview render. Cancelled queued tasks never load or render an image.
actor PhotoPreviewRenderer {
    private var sourceURL: URL?
    private var source: UIImage?
    private var lastRenderTime: CFTimeInterval = 0

    func render(url: URL, edits: MediaPhotoEdits, uncropped: Bool) async throws -> UIImage {
        try Task.checkCancellation()
        let delay = 1.0 / 30 - (CACurrentMediaTime() - lastRenderTime)
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        try Task.checkCancellation()
        if sourceURL != url || source == nil {
            source = try TelegramMediaRendering.image(at: url)
            sourceURL = url
        }
        try Task.checkCancellation()
        lastRenderTime = CACurrentMediaTime()
        let image = uncropped ? TelegramMediaRendering.uncropped(source!, edits: edits)
            : TelegramMediaRendering.base(source!, edits: edits)
        try Task.checkCancellation()
        return image
    }
}

struct TelegramPhotoCanvas: View {
    let url: URL
    @Binding var edits: MediaPhotoEdits
    let drawing: Bool
    let movingText: Bool
    var movingSticker: Bool = false
    let cropping: Bool
    let color: Int
    let brush: MediaPhotoEdits.Brush
    let strokeWidth: CGFloat
    var previewBrushSize = false
    var concealsSpoiler = false
    @State private var renderer = PhotoPreviewRenderer()
    @State private var base: UIImage?
    @State private var full: UIImage?
    @State private var failure: String?
    private var renderKey: String {
        let properties = "\(url.path):\(edits.quarterTurns):\(edits.mirrored):\(edits.brightness):\(edits.saturation)"
        if cropping { return "full:" + properties }
        let rect = edits.cropRect.map { "\($0.minX),\($0.minY),\($0.width),\($0.height)" } ?? "-"
        return "crop:\(properties):\(edits.crop.rawValue):\(edits.cropCenter.x),\(edits.cropCenter.y):\(edits.cropZoom):\(rect)"
    }
    var body: some View {
        GeometryReader { geometry in
            let image = cropping ? full : base
            if let image {
                if cropping {
                    TelegramCropCanvas(image: image, edits: $edits)
                        .id("\(edits.quarterTurns):\(edits.mirrored)")
                } else {
                    let scale = min(geometry.size.width / image.size.width, geometry.size.height / image.size.height)
                    let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
                    ZStack {
                        Image(uiImage: image).resizable()
                        TelegramAnnotationCanvas(edits: $edits, drawing: drawing, movingText: movingText, movingSticker: movingSticker, color: color, brush: brush, strokeWidth: strokeWidth, previewBrushSize: previewBrushSize, media: image)
                    }
                    .frame(width: size.width, height: size.height).clipped()
                    .mediaSpoiler(concealsSpoiler, showsHint: true)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }
            } else if let failure { Text(failure).font(.subheadline).padding().frame(width: geometry.size.width, height: geometry.size.height) }
            else { ProgressView().tint(.white).frame(width: geometry.size.width, height: geometry.size.height) }
        }
        .task(id: renderKey) {
            let snapshot = edits
            do {
                let processed = try await renderer.render(url: url, edits: snapshot, uncropped: cropping)
                try Task.checkCancellation()
                if cropping {
                    full = processed
                } else {
                    base = processed
                }
                failure = nil
            } catch { if !Task.isCancelled { failure = "无法预览图片" } }
        }
    }
}

/// The viewport is separate from the persisted crop: fitting it must never
/// resample the image or change the area that will be exported.
enum MediaCropViewport {
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)

    static func imageFrame(imageSize: CGSize, canvasSize: CGSize, viewport: CGRect) -> CGRect {
        guard imageSize.width.isFinite, imageSize.height.isFinite,
              imageSize.width > 0, imageSize.height > 0,
              canvasSize.width.isFinite, canvasSize.height.isFinite,
              canvasSize.width > 0, canvasSize.height > 0 else { return .zero }
        let rect = MediaPhotoEdits.clampedCropRect(viewport)
        // Leave room for the 44pt handles on every edge, as before auto-fitting.
        let available = CGSize(width: max(1, canvasSize.width - 52), height: max(1, canvasSize.height - 52))
        let scale = min(available.width / (imageSize.width * rect.width),
                        available.height / (imageSize.height * rect.height))
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: canvasSize.width / 2 - rect.midX * size.width,
                      y: canvasSize.height / 2 - rect.midY * size.height,
                      width: size.width, height: size.height)
    }
}

private struct TelegramCropCanvas: View {
    let image: UIImage
    @Binding var edits: MediaPhotoEdits
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var viewport = MediaCropViewport.full
    @State private var confirmationID: UUID?
    @State private var fitting = false

    var body: some View {
        GeometryReader { geometry in
            TelegramCropContent(image: image, edits: $edits, canvasSize: geometry.size, viewport: viewport,
                                interactionBegan: { confirmationID = nil },
                                interactionEnded: { confirmationID = UUID() })
                .allowsHitTesting(!fitting)
                .onChange(of: geometry.size) { _, _ in confirmationID = nil }
        }
        .clipped()
        .task(id: confirmationID) {
            guard confirmationID != nil else { return }
            // TGPhotoCropView starts a cancellable 1s confirm countdown after
            // tracking ends, then fits the selected area and photo together.
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard !Task.isCancelled else { return }
            let selected = edits.resolvedCropRect(for: image.size)
            guard selected != viewport else { return }
            // Official crop handles also stop tracking during the short fit:
            // a drag must not mix an animated frame with its destination scale.
            fitting = !reduceMotion
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                viewport = selected
            } completion: {
                fitting = false
            }
        }
        .onChange(of: edits.crop) { _, _ in resetViewport() }
        .onChange(of: edits.cropRect) { _, rect in if rect == nil { resetViewport() } }
    }

    private func resetViewport() {
        confirmationID = nil
        fitting = false
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { viewport = MediaCropViewport.full }
    }
}

/// Interpolate one shared viewport so the photo, mask, grid and handles stay
/// registered throughout fitting; the handle touch targets remain 44pt.
private struct TelegramCropContent: View, Animatable {
    let image: UIImage
    @Binding var edits: MediaPhotoEdits
    let canvasSize: CGSize
    var viewport: CGRect
    let interactionBegan: () -> Void
    let interactionEnded: () -> Void

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(viewport.minX, viewport.minY), AnimatablePair(viewport.width, viewport.height)) }
        set { viewport = CGRect(x: newValue.first.first, y: newValue.first.second,
                                width: newValue.second.first, height: newValue.second.second) }
    }

    var body: some View {
        let frame = MediaCropViewport.imageFrame(imageSize: image.size, canvasSize: canvasSize, viewport: viewport)
        ZStack {
            Image(uiImage: image).resizable()
            TelegramCropOverlay(edits: $edits, imageSize: image.size, displaySize: frame.size,
                                interactionBegan: interactionBegan, interactionEnded: interactionEnded)
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
    }
}

private struct TelegramCropOverlay: View {
    @Binding var edits: MediaPhotoEdits
    let imageSize: CGSize
    let displaySize: CGSize
    let interactionBegan: () -> Void
    let interactionEnded: () -> Void
    @State private var moveStart: CGRect?
    @State private var resizeStart: CGRect?
    @State private var pinchStart: CGRect?
    @State private var pinching = false

    private enum Handle: CaseIterable, Hashable {
        case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight

        var isCorner: Bool {
            switch self {
            case .topLeft, .topRight, .bottomLeft, .bottomRight: return true
            default: return false
            }
        }
        var isLeading: Bool {
            switch self {
            case .topLeft, .left, .bottomLeft: return true
            default: return false
            }
        }
        var isTop: Bool {
            switch self {
            case .topLeft, .top, .topRight: return true
            default: return false
            }
        }
        var label: String {
            switch self {
            case .topLeft: return "裁剪框左上角"
            case .top: return "裁剪框上边"
            case .topRight: return "裁剪框右上角"
            case .left: return "裁剪框左边"
            case .right: return "裁剪框右边"
            case .bottomLeft: return "裁剪框左下角"
            case .bottom: return "裁剪框下边"
            case .bottomRight: return "裁剪框右下角"
            }
        }
    }

    private var bounds: CGRect { CGRect(origin: .zero, size: displaySize) }
    private var cropFrame: CGRect {
        let rect = edits.resolvedCropRect(for: imageSize)
        return CGRect(x: rect.minX * displaySize.width, y: rect.minY * displaySize.height,
                      width: max(1, rect.width * displaySize.width), height: max(1, rect.height * displaySize.height))
    }
    private var accessibilityValue: String {
        let rect = edits.resolvedCropRect(for: imageSize)
        return "宽度 \(Int((rect.width * 100).rounded()))%，高度 \(Int((rect.height * 100).rounded()))%"
    }

    var body: some View {
        let frame = cropFrame
        ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(bounds)
                path.addRect(frame)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)
            grid(frame).allowsHitTesting(false)
            Rectangle().path(in: frame).stroke(.white, lineWidth: 1).allowsHitTesting(false)
            cornerMarks(frame).allowsHitTesting(false)
            if edits.crop.ratio == nil { edgeMarks(frame).allowsHitTesting(false) }
            Color.clear
                .frame(width: max(1, frame.width), height: max(1, frame.height))
                .contentShape(Rectangle())
                .offset(x: frame.minX, y: frame.minY)
                .gesture(moveGesture)
                .simultaneousGesture(pinchGesture)
                .accessibilityElement()
                .accessibilityLabel("裁剪框")
                .accessibilityValue(accessibilityValue)
                .accessibilityIdentifier("mediaCropFrame")
            ForEach(Handle.allCases, id: \.self) { handle in
                if handle.isCorner || edits.crop.ratio == nil {
                    handleView(handle, frame: frame)
                }
            }
        }
        .frame(width: displaySize.width, height: displaySize.height, alignment: .topLeading)
    }

    private func grid(_ frame: CGRect) -> some View {
        Path { path in
            for fraction in [CGFloat(1) / 3, CGFloat(2) / 3] {
                path.move(to: CGPoint(x: frame.minX + frame.width * fraction, y: frame.minY))
                path.addLine(to: CGPoint(x: frame.minX + frame.width * fraction, y: frame.maxY))
                path.move(to: CGPoint(x: frame.minX, y: frame.minY + frame.height * fraction))
                path.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + frame.height * fraction))
            }
        }.stroke(.white.opacity(0.65), lineWidth: 0.5)
    }

    private func cornerMarks(_ frame: CGRect) -> some View {
        let arm = min(18, min(frame.width, frame.height) / 3)
        return Path { path in
            path.move(to: CGPoint(x: frame.minX, y: frame.minY + arm)); path.addLine(to: CGPoint(x: frame.minX, y: frame.minY)); path.addLine(to: CGPoint(x: frame.minX + arm, y: frame.minY))
            path.move(to: CGPoint(x: frame.maxX - arm, y: frame.minY)); path.addLine(to: CGPoint(x: frame.maxX, y: frame.minY)); path.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + arm))
            path.move(to: CGPoint(x: frame.minX, y: frame.maxY - arm)); path.addLine(to: CGPoint(x: frame.minX, y: frame.maxY)); path.addLine(to: CGPoint(x: frame.minX + arm, y: frame.maxY))
            path.move(to: CGPoint(x: frame.maxX, y: frame.maxY - arm)); path.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY)); path.addLine(to: CGPoint(x: frame.maxX - arm, y: frame.maxY))
        }
        .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .square))
        .shadow(color: .black.opacity(0.35), radius: 1)
    }

    private func edgeMarks(_ frame: CGRect) -> some View {
        ZStack {
            Capsule().fill(.white).frame(width: 20, height: 3).position(x: frame.midX, y: frame.minY)
            Capsule().fill(.white).frame(width: 20, height: 3).position(x: frame.midX, y: frame.maxY)
            Capsule().fill(.white).frame(width: 3, height: 20).position(x: frame.minX, y: frame.midY)
            Capsule().fill(.white).frame(width: 3, height: 20).position(x: frame.maxX, y: frame.midY)
        }
    }

    private func handleView(_ handle: Handle, frame: CGRect) -> some View {
        let size: CGSize
        if handle.isCorner {
            size = CGSize(width: 44, height: 44)
        } else if handle == .top || handle == .bottom {
            size = CGSize(width: max(44, frame.width - 88), height: 44)
        } else {
            size = CGSize(width: 44, height: max(44, frame.height - 88))
        }
        let point = handlePoint(handle, frame: frame)
        return Rectangle().fill(.white.opacity(0.001))
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .offset(x: point.x - size.width / 2, y: point.y - size.height / 2)
            .highPriorityGesture(resizeGesture(handle))
            .accessibilityElement()
            .accessibilityLabel(handle.label)
            .accessibilityHint("拖动调整裁剪框")
    }

    private func handlePoint(_ handle: Handle, frame: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: frame.minX, y: frame.minY)
        case .top: return CGPoint(x: frame.midX, y: frame.minY)
        case .topRight: return CGPoint(x: frame.maxX, y: frame.minY)
        case .left: return CGPoint(x: frame.minX, y: frame.midY)
        case .right: return CGPoint(x: frame.maxX, y: frame.midY)
        case .bottomLeft: return CGPoint(x: frame.minX, y: frame.maxY)
        case .bottom: return CGPoint(x: frame.midX, y: frame.maxY)
        case .bottomRight: return CGPoint(x: frame.maxX, y: frame.maxY)
        }
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard !pinching else { return }
                if moveStart == nil { interactionBegan(); moveStart = cropFrame }
                guard let start = moveStart else { return }
                let x = clamp(start.minX + value.translation.width, 0, displaySize.width - start.width)
                let y = clamp(start.minY + value.translation.height, 0, displaySize.height - start.height)
                commit(CGRect(origin: CGPoint(x: x, y: y), size: start.size))
            }
            .onEnded { _ in
                let moved = moveStart != nil
                moveStart = nil
                if moved && !pinching { interactionEnded() }
            }
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil {
                    interactionBegan()
                    pinchStart = cropFrame
                    pinching = true
                    moveStart = nil
                }
                guard let start = pinchStart else { return }
                commit(scaled(start, by: value.magnification))
            }
            .onEnded { _ in
                pinchStart = nil
                pinching = false
                interactionEnded()
            }
    }

    private func resizeGesture(_ handle: Handle) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if resizeStart == nil { interactionBegan(); resizeStart = cropFrame }
                guard let start = resizeStart else { return }
                commit(resized(start, handle: handle, translation: value.translation))
            }
            .onEnded { _ in
                resizeStart = nil
                interactionEnded()
            }
    }

    private func commit(_ rect: CGRect) {
        guard displaySize.width > 0, displaySize.height > 0 else { return }
        let normalized = CGRect(x: rect.minX / displaySize.width, y: rect.minY / displaySize.height,
                                width: rect.width / displaySize.width, height: rect.height / displaySize.height)
        let clamped = MediaPhotoEdits.clampedCropRect(normalized)
        if edits.cropRect != clamped { edits.cropRect = clamped }
    }

    private func resized(_ start: CGRect, handle: Handle, translation: CGSize) -> CGRect {
        if let ratio = edits.crop.ratio, handle.isCorner {
            return resizedLocked(start, handle: handle, translation: translation, ratio: ratio)
        }
        let minimum = min(48, min(displaySize.width, displaySize.height))
        var minX = start.minX, maxX = start.maxX, minY = start.minY, maxY = start.maxY
        switch handle {
        case .topLeft: minX += translation.width; minY += translation.height
        case .top: minY += translation.height
        case .topRight: maxX += translation.width; minY += translation.height
        case .left: minX += translation.width
        case .right: maxX += translation.width
        case .bottomLeft: minX += translation.width; maxY += translation.height
        case .bottom: maxY += translation.height
        case .bottomRight: maxX += translation.width; maxY += translation.height
        }
        minX = clamp(minX, 0, start.maxX - minimum)
        maxX = clamp(maxX, start.minX + minimum, displaySize.width)
        minY = clamp(minY, 0, start.maxY - minimum)
        maxY = clamp(maxY, start.minY + minimum, displaySize.height)
        return CGRect(x: minX, y: minY, width: max(minimum, maxX - minX), height: max(minimum, maxY - minY))
    }

    private func resizedLocked(_ start: CGRect, handle: Handle, translation: CGSize, ratio: CGFloat) -> CGRect {
        let anchor: CGPoint
        let moving: CGPoint
        switch handle {
        case .topLeft:
            anchor = CGPoint(x: start.maxX, y: start.maxY)
            moving = CGPoint(x: start.minX + translation.width, y: start.minY + translation.height)
        case .topRight:
            anchor = CGPoint(x: start.minX, y: start.maxY)
            moving = CGPoint(x: start.maxX + translation.width, y: start.minY + translation.height)
        case .bottomLeft:
            anchor = CGPoint(x: start.maxX, y: start.minY)
            moving = CGPoint(x: start.minX + translation.width, y: start.maxY + translation.height)
        case .bottomRight:
            anchor = CGPoint(x: start.minX, y: start.minY)
            moving = CGPoint(x: start.maxX + translation.width, y: start.maxY + translation.height)
        default:
            return start
        }
        let availableWidth = handle.isLeading ? anchor.x : displaySize.width - anchor.x
        let availableHeight = handle.isTop ? anchor.y : displaySize.height - anchor.y
        var width = abs(moving.x - anchor.x)
        let height = abs(moving.y - anchor.y)
        if abs(translation.height) > abs(translation.width) { width = height * ratio }
        width = min(max(width, max(48, 48 * ratio)), min(availableWidth, availableHeight * ratio))
        let result = CGSize(width: width, height: width / ratio)
        return CGRect(x: handle.isLeading ? anchor.x - result.width : anchor.x,
                      y: handle.isTop ? anchor.y - result.height : anchor.y,
                      width: result.width, height: result.height)
    }

    private func scaled(_ start: CGRect, by magnification: CGFloat) -> CGRect {
        let factor = magnification.isFinite ? max(0.05, magnification) : 1
        let center = CGPoint(x: start.midX, y: start.midY)
        let widthLimit = max(1, 2 * min(center.x, displaySize.width - center.x))
        let heightLimit = max(1, 2 * min(center.y, displaySize.height - center.y))
        var width = start.width * factor
        var height = start.height * factor
        if let ratio = edits.crop.ratio {
            width = min(max(width, max(44, 44 * ratio)), min(widthLimit, heightLimit * ratio))
            height = width / ratio
        } else {
            width = min(max(width, 44), widthLimit)
            height = min(max(height, 44), heightLimit)
        }
        return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }

    private func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        guard high >= low else { return low }
        return min(high, max(low, value))
    }
}

private struct TelegramAnnotationCanvas: View {
    @Binding var edits: MediaPhotoEdits
    let drawing: Bool
    let movingText: Bool
    var movingSticker: Bool = false
    let color: Int
    let brush: MediaPhotoEdits.Brush
    let strokeWidth: CGFloat
    var previewBrushSize = false
    var media: UIImage? = nil
    @State private var stroke: MediaPhotoEdits.Stroke?
    @State private var textStart: CGPoint?
    @State private var textGestureStarted = false
    @State private var textScaleStart: CGFloat?
    @State private var textRotationStart: Double?
    private func accessibleText(_ layer: MediaPhotoEdits.TextLayer) -> some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityElement().accessibilityLabel("画面文字：\(layer.text)")
            .accessibilityValue("缩放 \(Int(layer.textScale * 100))%，旋转 \(Int((layer.textRotation * 180 / .pi).rounded())) 度")
            .accessibilityAddTraits(layer.id == edits.selectedText?.id ? .isSelected : [])
            .accessibilityAction(named: "选择此文字") { edits.selectedTextID = layer.id }
            .accessibilityAdjustableAction { direction in
                edits.selectedTextID = layer.id; moveText(x: 0, y: direction == .increment ? 0.05 : -0.05)
            }
            .accessibilityAction(named: "向左移动文字") { edits.selectedTextID = layer.id; moveText(x: -0.05, y: 0) }
            .accessibilityAction(named: "向右移动文字") { edits.selectedTextID = layer.id; moveText(x: 0.05, y: 0) }
            .accessibilityAction(named: "放大文字") { edits.selectedTextID = layer.id; edits.textScale = min(4, edits.textScale + 0.1) }
            .accessibilityAction(named: "缩小文字") { edits.selectedTextID = layer.id; edits.textScale = max(0.25, edits.textScale - 0.1) }
            .accessibilityAction(named: "顺时针旋转文字") { edits.selectedTextID = layer.id; edits.textRotation += .pi / 12 }
            .accessibilityAction(named: "逆时针旋转文字") { edits.selectedTextID = layer.id; edits.textRotation -= .pi / 12 }
    }
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                Canvas { context, canvas in
                    var preview = edits
                    if let stroke { preview.strokes.append(stroke) }
                    context.withCGContext { TelegramMediaRendering.drawAnnotations(in: $0, size: canvas, edits: preview, media: media) }
                    if let stroke, (stroke.erasing || stroke.brush == .blur), let point = stroke.points.last {
                        let diameter = stroke.clampedWidth * canvas.width
                        let rect = CGRect(x: point.x * canvas.width - diameter / 2, y: point.y * canvas.height - diameter / 2, width: diameter, height: diameter)
                        context.stroke(Path(ellipseIn: rect), with: .color(.white), lineWidth: 1)
                    }
                    if movingText, let layer = edits.selectedText, !layer.text.isEmpty {
                        let frame = TelegramMediaRendering.textFrame(layer, size: canvas)
                        if !frame.isNull {
                            let outline = Path(roundedRect: frame, cornerRadius: 3)
                                .applying(TelegramMediaRendering.textTransform(layer, size: canvas))
                            context.stroke(outline, with: .color(.white.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                    }
                }.allowsHitTesting(false)
                if previewBrushSize {
                    Circle().fill(.white).overlay { Circle().strokeBorder(Color.gray, lineWidth: 1) }
                        .frame(width: max(1, strokeWidth * size.width), height: max(1, strokeWidth * size.width))
                        .shadow(color: .black.opacity(0.5), radius: 10, y: 3)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                ForEach(edits.textLayers.filter { !$0.text.isEmpty }) { layer in
                    accessibleText(layer)
                }
                if movingSticker || !edits.stickerLayers.isEmpty {
                    stickerOverlay(size: size)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                if drawing {
                    let point = CGPoint(x: min(1, max(0, value.location.x / size.width)), y: min(1, max(0, value.location.y / size.height)))
                    if stroke == nil { stroke = MediaPhotoEdits.Stroke(points: [], color: color, width: strokeWidth, brush: brush) }
                    stroke?.points.append(point)
                } else if movingText {
                    if !textGestureStarted {
                        textGestureStarted = true
                        if let id = TelegramMediaRendering.textLayer(at: value.startLocation, size: size, edits: edits) {
                            edits.selectedTextID = id; textStart = edits.textPosition
                        }
                    }
                    guard let textStart else { return }
                    edits.textPosition = CGPoint(x: max(0, min(1, textStart.x + value.translation.width / size.width)),
                                                 y: max(0, min(1, textStart.y + value.translation.height / size.height)))
                }
            }.onEnded { _ in
                if let stroke { edits.appendStroke(stroke) }; stroke = nil; textStart = nil; textGestureStarted = false
            }, including: drawing || movingText ? .all : .none)
            .simultaneousGesture(TapGesture().onEnded {
                // 贴纸模式点空白取消选中，避免误改。
                if movingSticker { edits.selectedStickerID = nil }
            }, including: movingSticker ? .all : .none)
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                if textScaleStart == nil { textScaleStart = edits.textScale }
                edits.textScale = min(4, max(0.25, (textScaleStart ?? 1) * value.magnification))
            }.onEnded { _ in textScaleStart = nil }, including: movingText ? .all : .none)
            .simultaneousGesture(RotationGesture().onChanged { value in
                if textRotationStart == nil { textRotationStart = edits.textRotation }
                edits.textRotation = ((textRotationStart ?? 0) + value.radians).remainder(dividingBy: 2 * .pi)
            }.onEnded { _ in textRotationStart = nil }, including: movingText ? .all : .none)
        }
        .allowsHitTesting(drawing || movingText || movingSticker)
    }
    @State private var stickerDragStart: CGPoint?
    @State private var stickerScaleStart: CGFloat?
    @State private var stickerRotationStart: Double?

    /// 贴纸图层（SwiftUI 覆盖层）：与导出烘制共用 edits 数据；拖动／捏合／旋转手势
    /// 仅在贴纸工具模式启用，每层独立手势。
    @ViewBuilder
    private func stickerOverlay(size: CGSize) -> some View {
        ForEach(edits.stickerLayers) { layer in
            ZStack {
                if let data = layer.imageData, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if !layer.emoji.isEmpty {
                    Text(layer.emoji).font(.system(size: 120))
                } else {
                    RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.2))
                }
                if movingSticker, edits.selectedSticker?.id == layer.id {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .frame(width: max(1, layer.clampedScale * min(size.width, size.height)),
                   height: max(1, layer.clampedScale * min(size.width, size.height)))
            .rotationEffect(.radians(layer.rotation))
            .position(x: layer.position.x * size.width, y: layer.position.y * size.height)
            .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                guard movingSticker else { return }
                if edits.selectedSticker?.id != layer.id { edits.selectedStickerID = layer.id; stickerDragStart = layer.position }
                if stickerDragStart == nil { stickerDragStart = layer.position }
                edits.positionSticker(id: layer.id,
                                      to: CGPoint(x: min(1, max(0, stickerDragStart!.x + value.translation.width / size.width)),
                                                  y: min(1, max(0, stickerDragStart!.y + value.translation.height / size.height))))
            }.onEnded { _ in stickerDragStart = nil }, including: movingSticker ? .all : .none)
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                guard movingSticker, edits.selectedSticker?.id == layer.id else { return }
                if stickerScaleStart == nil { stickerScaleStart = layer.scale }
                edits.scaleSticker(id: layer.id, to: min(0.9, max(0.05, (stickerScaleStart ?? 0.28) * value.magnification)))
            }.onEnded { _ in stickerScaleStart = nil }, including: movingSticker ? .all : .none)
            .simultaneousGesture(RotationGesture().onChanged { value in
                guard movingSticker, edits.selectedSticker?.id == layer.id else { return }
                if stickerRotationStart == nil { stickerRotationStart = layer.rotation }
                edits.rotateSticker(id: layer.id, to: (stickerRotationStart ?? 0) + value.radians)
            }.onEnded { _ in stickerRotationStart = nil }, including: movingSticker ? .all : .none)
        }
    }

    private func moveText(x: CGFloat, y: CGFloat) {
        edits.textPosition.x = min(1, max(0, edits.textPosition.x + x))
        edits.textPosition.y = min(1, max(0, edits.textPosition.y + y))
    }
}

@MainActor final class TelegramMediaPlayer: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var playing = false
    @Published private(set) var position: Double = 0
    @Published private(set) var trimming = false
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var range = MediaVideoRange()
    private var seekRevision = 0
    private var seeking = false
    private var resumeAfterSeek = false
    func configure(url: URL, range: MediaVideoRange, muted: Bool) {
        let changedSource = (player.currentItem?.asset as? AVURLAsset)?.url != url
        if changedSource {
            teardown()
            let item = AVPlayerItem(url: url)
            player.replaceCurrentItem(with: item)
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
                MainActor.assumeIsolated {
                    guard let self, self.player.currentItem === item, !self.seeking, time.seconds.isFinite else { return }
                    self.position = self.range.clampedPosition(time.seconds)
                }
            }
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.player.currentItem === item, self.playing else { return }
                    self.seek(to: self.range.start, andPlay: true)
                }
            }
        }
        player.isMuted = muted
        guard changedSource || self.range != range else { return }
        setRange(range)
        seek(to: range.start, andPlay: false)
    }
    private func setRange(_ range: MediaVideoRange) {
        self.range = range
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: range.end, preferredTimescale: 60000)
    }
    func seek(to value: Double, andPlay: Bool) {
        guard player.currentItem != nil, range.duration > 0 else { return }
        pause()
        position = range.clampedPosition(value)
        if andPlay, position >= range.end { position = range.start }
        resumeAfterSeek = andPlay
        seeking = true
        seekRevision += 1
        let revision = seekRevision
        player.seek(to: CMTime(seconds: position, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.seekRevision == revision else { return }
                self.seeking = false
                if finished, self.resumeAfterSeek {
                    self.playing = true
                    self.player.play()
                }
            }
        }
    }
    func trim(to range: MediaVideoRange, previewingEnd: Bool, finished: Bool, andPlay: Bool) {
        trimming = !finished
        setRange(range)
        seek(to: !finished && previewingEnd ? range.end : range.start, andPlay: finished && andPlay)
    }
    func toggle() {
        if playing || resumeAfterSeek { pause() }
        else if position >= range.end - 0.05 || position < range.start { seek(to: range.start, andPlay: true) }
        else if seeking { seek(to: position, andPlay: true) }
        else {
            playing = true; player.play()
        }
    }
    func pause() { resumeAfterSeek = false; player.pause(); playing = false }
    func teardown() {
        pause(); seekRevision += 1; seeking = false; trimming = false
        if let timeObserver { player.removeTimeObserver(timeObserver); self.timeObserver = nil }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        player.replaceCurrentItem(with: nil)
        range = MediaVideoRange(); position = 0
    }
}

struct TelegramVideoCanvas: View {
    let url: URL
    @Binding var edits: MediaPhotoEdits
    let drawing: Bool
    let movingText: Bool
    var movingSticker: Bool = false
    let color: Int
    let brush: MediaPhotoEdits.Brush
    let strokeWidth: CGFloat
    var previewBrushSize = false
    @State private var videoSize = CGSize(width: 1, height: 1)
    let range: MediaVideoRange
    let muted: Bool
    let paused: Bool
    @ObservedObject var playback: TelegramMediaPlayer
    var concealsSpoiler = false
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / videoSize.width, geometry.size.height / videoSize.height)
            let size = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
            ZStack {
                TelegramPlayerSurface(player: playback.player)
                TelegramAnnotationCanvas(edits: $edits, drawing: drawing, movingText: movingText, movingSticker: movingSticker, color: color, brush: brush, strokeWidth: strokeWidth, previewBrushSize: previewBrushSize)
                if !drawing && !movingText {
                    Button { if !paused { playback.toggle() } } label: {
                        Image(systemName: playback.playing ? "pause.fill" : "play.fill").font(.system(size: 28))
                            .frame(width: 64, height: 64).background(.black.opacity(playback.playing ? 0.15 : 0.45), in: Circle())
                    }.foregroundStyle(.white).disabled(paused).accessibilityLabel(playback.playing ? "暂停视频" : "播放视频")
                }
            }
            .frame(width: size.width, height: size.height).clipped()
            .mediaSpoiler(concealsSpoiler, showsHint: true)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .task(id: url) {
            guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
                  let natural = try? await track.load(.naturalSize),
                  let transform = try? await track.load(.preferredTransform) else { return }
            let rect = CGRect(origin: .zero, size: natural).applying(transform)
            if !Task.isCancelled, rect.width > 0, rect.height > 0 { videoSize = rect.size }
        }
        .onAppear { playback.configure(url: url, range: range, muted: muted) }
        .onChange(of: range) { _, _ in playback.configure(url: url, range: range, muted: muted) }
        .onChange(of: muted) { _, value in playback.player.isMuted = value }
        .onChange(of: paused) { _, value in if value { playback.pause() } }
        .onChange(of: scenePhase) { _, value in if value != .active { playback.pause() } }
        .onDisappear { playback.pause() }
    }
}

private struct TelegramPlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> Surface { let view = Surface(); view.playerLayer.videoGravity = .resizeAspect; view.playerLayer.player = player; return view }
    func updateUIView(_ view: Surface, context: Context) { view.playerLayer.player = player }
}

struct TelegramVideoTimeline: View {
    let url: URL
    let sourceDuration: Double
    let maximum: Double
    @Binding var range: MediaVideoRange
    @ObservedObject var playback: TelegramMediaPlayer
    var resumeAfterInteraction = true
    @State private var frames: [UIImage] = []
    @State private var dragStart: MediaVideoRange?
    @State private var dragTarget: DragTarget?
    @GestureState private var interacting = false
    private enum DragTarget { case start, end, selection, cursor }
    private var trimColor: Color { playback.trimming ? Color(red: 1, green: 0.827, blue: 0) : .white }
    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text("\(time(range.start)) – \(time(range.end))").monospacedDigit()
                Spacer()
                Text(String(format: "%.1f 秒", range.duration)).monospacedDigit()
            }.font(.caption).foregroundStyle(.white.opacity(0.8))
            GeometryReader { geometry in
                let width = max(1, geometry.size.width - 24)
                let left = CGFloat(range.start / max(sourceDuration, 0.1)) * width
                let right = CGFloat(range.end / max(sourceDuration, 0.1)) * width
                let cursor = CGFloat(range.clampedPosition(playback.position) / max(sourceDuration, 0.1)) * width
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        ForEach(0..<10, id: \.self) { index in
                            Group { if index < frames.count { Image(uiImage: frames[index]).resizable().scaledToFill() } else { Color(white: 0.22) } }
                                .frame(width: width / 10, height: 42).clipped()
                        }
                    }.frame(width: width, height: 42).clipShape(RoundedRectangle(cornerRadius: 5)).offset(x: 12)
                    Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, left), height: 42).offset(x: 12)
                    Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, width - right), height: 42).offset(x: 12 + right)
                    RoundedRectangle(cornerRadius: 5).strokeBorder(trimColor, lineWidth: 3).frame(width: max(10, right - left), height: 46).offset(x: 12 + left)
                        .accessibilityElement().accessibilityLabel("所选视频片段")
                        .accessibilityValue(String(format: "从 %.1f 秒到 %.1f 秒", range.start, range.end))
                        .accessibilityAdjustableAction { direction in
                            range = range.shifted(by: direction == .increment ? 1 : -1, source: sourceDuration)
                            playback.trim(to: range, previewingEnd: false, finished: true, andPlay: false)
                        }
                    if !playback.trimming {
                        Capsule().fill(.white).frame(width: 2, height: 42)
                            .shadow(color: .black.opacity(0.55), radius: 2)
                            .offset(x: 11 + cursor)
                            .allowsHitTesting(false)
                    }
                    Color.clear.frame(width: 44, height: 48).offset(x: cursor - 10)
                        .accessibilityElement().accessibilityLabel("视频播放位置")
                        .accessibilityValue(String(format: "%.1f 秒，共 %.1f 秒", playback.position, sourceDuration))
                        .accessibilityAdjustableAction { direction in
                            playback.seek(to: playback.position + (direction == .increment ? 1 : -1), andPlay: false)
                        }
                    handle(leading: true).offset(x: left - 16)
                    handle(leading: false).offset(x: right - 4)
                    // Route overlapping 44-point targets by proximity instead of stacking competing gestures.
                    Color.clear.frame(width: width + 24, height: 48).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .updating($interacting) { _, state, _ in state = true }
                            .onChanged { value in
                                if dragStart == nil {
                                    dragStart = range
                                    let x = value.startLocation.x - 12
                                    let targets: [(DragTarget, CGFloat)] = [(.cursor, cursor), (.start, left - 6), (.end, right + 6)]
                                    let nearest = targets.min { abs($0.1 - x) < abs($1.1 - x) }
                                    if let nearest, abs(nearest.1 - x) <= 22 { dragTarget = nearest.0 }
                                    else if x >= left && x <= right { dragTarget = .selection }
                                }
                                guard let initial = dragStart, let dragTarget else { return }
                                let delta = Double(value.translation.width / width) * sourceDuration
                                switch dragTarget {
                                case .cursor:
                                    playback.seek(to: sourceDuration * Double((value.location.x - 12) / width), andPlay: false)
                                case .selection:
                                    range = initial.shifted(by: delta, source: sourceDuration)
                                    playback.trim(to: range, previewingEnd: false, finished: false, andPlay: false)
                                case .start, .end:
                                    let leading = dragTarget == .start
                                    range = initial.trimming(leading: leading, to: (leading ? initial.start : initial.end) + delta, source: sourceDuration, maximum: maximum)
                                    playback.trim(to: range, previewingEnd: !leading, finished: false, andPlay: false)
                                }
                            }.onEnded { _ in
                                finishInteraction(andPlay: resumeAfterInteraction)
                            })
                        .accessibilityHidden(true)
                }.frame(height: 48)
            }.frame(height: 48)
        }
        .onChange(of: interacting) { _, active in
            if !active, dragStart != nil { finishInteraction(andPlay: false) }
        }
        .task(id: url) {
            frames = await Task.detached(priority: .utility) {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url)); generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 100, height: 100)
                var result: [UIImage] = []
                for index in 0..<10 {
                    if Task.isCancelled { break }
                    if let cg = try? generator.copyCGImage(at: CMTime(seconds: sourceDuration * Double(index) / 10, preferredTimescale: 600), actualTime: nil) { result.append(UIImage(cgImage: cg)) }
                }
                return result
            }.value
        }
    }
    private func finishInteraction(andPlay: Bool) {
        switch dragTarget {
        case .cursor: playback.seek(to: playback.position, andPlay: andPlay)
        case .start, .end, .selection: playback.trim(to: range, previewingEnd: false, finished: true, andPlay: andPlay)
        case nil: break
        }
        dragStart = nil; dragTarget = nil
    }
    private func handle(leading: Bool) -> some View {
        Capsule().fill(trimColor).frame(width: 12, height: 46)
            .overlay { Capsule().fill(.black.opacity(0.7)).frame(width: 2, height: 18) }
            .frame(width: 44, height: 48).contentShape(Rectangle())
            .accessibilityElement().accessibilityLabel(leading ? "片段开始" : "片段结束")
            .accessibilityValue(String(format: "%.1f 秒", leading ? range.start : range.end))
            .accessibilityAdjustableAction { direction in
                range = range.trimming(leading: leading, to: (leading ? range.start : range.end) + (direction == .increment ? 1 : -1), source: sourceDuration, maximum: maximum)
                // Accessibility adjustments preview the changed edge without starting playback.
                playback.trim(to: range, previewingEnd: !leading, finished: true, andPlay: false)
                playback.seek(to: leading ? range.start : range.end, andPlay: false)
            }
    }
    private func time(_ value: Double) -> String { String(format: "%d:%02d", Int(max(0, value)) / 60, Int(max(0, value)) % 60) }
}

