import UIKit
import CoreImage
import ImageIO
import AVFoundation

struct TelegramMediaDraft: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let isVideo: Bool
    var photo = MediaPhotoEdits()
    var video = MediaVideoRange()
    var hasSpoiler = false
    var muted = false
    var caption = ""
}

struct MediaVideoRange: Equatable, Codable {
    var start: Double = 0
    var duration: Double = 0
    func clamped(to source: Double, maximum: Double = .infinity) -> Self {
        guard source.isFinite, source > 0 else { return Self() }
        let length = min(source, maximum, max(0.1, duration.isFinite ? duration : source))
        return Self(start: min(max(0, start.isFinite ? start : 0), source - length), duration: length)
    }
    var end: Double { start + duration }
    func clampedPosition(_ value: Double) -> Double { min(end, max(start, value.isFinite ? value : start)) }
    func shifted(by delta: Double, source: Double) -> Self {
        let range = clamped(to: source)
        return Self(start: min(max(0, range.start + (delta.isFinite ? delta : 0)), max(0, source - range.duration)), duration: range.duration)
    }
    func trimming(leading: Bool, to value: Double, source: Double, maximum: Double) -> Self {
        guard source.isFinite, source > 0 else { return Self() }
        let minimum = min(1, source)
        let maximum = max(minimum, min(source, maximum))
        let initial = clamped(to: source, maximum: maximum)
        if leading {
            let start = max(0, min(initial.end - minimum, value.isFinite ? value : initial.start))
            return Self(start: start, duration: min(maximum, initial.end - start))
        } else {
            let end = min(source, max(initial.start + minimum, value.isFinite ? value : initial.end))
            let start = max(initial.start, end - maximum)
            return Self(start: start, duration: end - start)
        }
    }
}

struct MediaPhotoEdits: Equatable, Codable {
    enum Crop: String, CaseIterable, Codable {
        case original = "原始", square = "1:1", portrait = "4:5", story = "9:16", landscape = "4:3"
        /// 显示名与存储值分开：旧草稿仍按 rawValue 解码，界面把 original 表达为可自由拖动的裁剪框。
        var title: String { self == .original ? "自由" : rawValue }
        var ratio: CGFloat? {
            switch self {
            case .original: return nil
            case .square: return 1
            case .portrait: return 4 / 5
            case .story: return 9 / 16
            case .landscape: return 4 / 3
            }
        }
    }
    enum TextStyle: String, CaseIterable, Codable {
        case regular = "普通", outline = "描边", filled = "实色底", semi = "半透明底"
    }
    enum TextFont: String, CaseIterable, Codable {
        case standard = "经典", serif = "衬线", rounded = "圆体", mono = "等宽"
        func font(size: CGFloat) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: .bold)
            let design: UIFontDescriptor.SystemDesign
            switch self {
            case .standard: return base
            case .serif: design = .serif
            case .rounded: design = .rounded
            case .mono: design = .monospaced
            }
            return UIFont(descriptor: base.fontDescriptor.withDesign(design) ?? base.fontDescriptor, size: size)
        }
    }
    enum TextAlignment: String, CaseIterable, Codable {
        case left = "左对齐", center = "居中", right = "右对齐"
        var alignment: NSTextAlignment {
            switch self { case .left: return .left; case .center: return .center; case .right: return .right }
        }
        var symbol: String {
            switch self { case .left: return "text.alignleft"; case .center: return "text.aligncenter"; case .right: return "text.alignright" }
        }
    }
    enum Brush: String, CaseIterable, Codable {
        case pen = "画笔", arrow = "箭头", marker = "荧光笔", neon = "霓虹笔", blur = "模糊", eraser = "橡皮擦"
        var usesColor: Bool { self != .blur && self != .eraser }
        static func available(isVideo: Bool) -> [Self] { allCases.filter { !isVideo || $0 != .blur } }
        var defaultWidth: CGFloat {
            switch self {
            case .pen, .arrow: return 0.009
            case .marker, .blur, .eraser: return 0.06
            case .neon: return 0.025
            }
        }
    }
    struct Stroke: Equatable, Codable {
        var points: [CGPoint]
        var color: Int
        // Width is relative to the image, so preview and export have identical proportions.
        var width: CGFloat = 0.009
        var brush: Brush = .pen
        var erasing: Bool { brush == .eraser }
        var clampedWidth: CGFloat { width.isFinite ? min(0.12, max(0.003, width)) : 0.009 }
    }
    static let colors: [UIColor] = [.white, .black, .systemRed, .systemYellow, .systemGreen, .systemBlue, .systemPurple]
    var crop: Crop = .original
    /// 自由裁剪框，归一化到旋转/镜像后的完整画面；nil 时沿用 cropCenter/cropZoom 的旧算法。
    var cropRect: CGRect?
    var cropCenter = CGPoint(x: 0.5, y: 0.5)
    var cropZoom: CGFloat = 1
    var quarterTurns = 0
    var mirrored = false

    static func clampedCropRect(_ rect: CGRect) -> CGRect {
        let minimum: CGFloat = 0.01
        guard rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite,
              rect.width > 0, rect.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let x = min(max(0, rect.minX), 1 - minimum)
        let y = min(max(0, rect.minY), 1 - minimum)
        return CGRect(x: x, y: y, width: min(max(minimum, rect.width), 1 - x),
                      height: min(max(minimum, rect.height), 1 - y))
    }

    func resolvedCropRect(for size: CGSize) -> CGRect {
        if let cropRect { return Self.clampedCropRect(cropRect) }
        guard size.width > 0, size.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        var rect = CGRect(origin: .zero, size: size)
        if let ratio = crop.ratio {
            if size.width / size.height > ratio { rect.size.width = size.height * ratio }
            else { rect.size.height = size.width / ratio }
        }
        let zoom = min(5, max(1, cropZoom))
        rect.size.width /= zoom; rect.size.height /= zoom
        rect.origin = CGPoint(
            x: min(size.width - rect.width, max(0, cropCenter.x * size.width - rect.width / 2)),
            y: min(size.height - rect.height, max(0, cropCenter.y * size.height - rect.height / 2)))
        return Self.clampedCropRect(CGRect(x: rect.minX / size.width, y: rect.minY / size.height,
                                           width: rect.width / size.width, height: rect.height / size.height))
    }

    mutating func selectCropPreset(_ preset: Crop) {
        crop = preset
        cropRect = nil
        cropCenter = CGPoint(x: 0.5, y: 0.5)
        cropZoom = 1
    }

    mutating func rotateLeft() {
        quarterTurns = ((quarterTurns + 3) % 4 + 4) % 4
        guard let rect = cropRect else { return }
        if crop == .original {
            cropRect = Self.clampedCropRect(CGRect(x: rect.minY, y: 1 - rect.maxX,
                                                   width: rect.height, height: rect.width))
        } else {
            // 锁定比例时让预设在新方向上重新取最大可用区域，避免旋转后比例倒置。
            cropRect = nil
        }
    }

    mutating func toggleMirror() {
        mirrored.toggle()
        guard let rect = cropRect else { return }
        cropRect = Self.clampedCropRect(CGRect(x: 1 - rect.maxX, y: rect.minY,
                                               width: rect.width, height: rect.height))
    }

    mutating func resetCrop() {
        crop = .original
        cropRect = nil
        cropCenter = CGPoint(x: 0.5, y: 0.5)
        cropZoom = 1
        quarterTurns = 0
        mirrored = false
    }
    var brightness = 0.0
    var saturation = 1.0
    var strokes: [Stroke] = []
    var undoneStrokes: [Stroke] = []
    mutating func appendStroke(_ stroke: Stroke) {
        guard !stroke.points.isEmpty,
              !stroke.erasing || strokes.contains(where: { !$0.erasing && !$0.points.isEmpty }) else { return }
        strokes.append(stroke); undoneStrokes.removeAll()
    }
    mutating func undoStroke() {
        if let stroke = strokes.popLast() { undoneStrokes.append(stroke) }
    }
    mutating func redoStroke() {
        if let stroke = undoneStrokes.popLast() { strokes.append(stroke) }
    }
    struct TextLayer: Identifiable, Equatable, Codable {
        var id = UUID()
        var text: String = ""
        var textPosition: CGPoint = CGPoint(x: 0.5, y: 0.5)
        var textColor: Int = 0
        var textStyle: TextStyle = .regular
        var textFont: TextFont = .standard
        var textAlignment: TextAlignment = .center
        var textScale: CGFloat = 1
        var textRotation: Double = 0
    }
    var textLayers: [TextLayer] = []
    var selectedTextID: UUID?
    /// 编辑器贴纸图层：fileID 供 story 服务端叠加（added_sticker_file_ids），
    /// imageData 是缩略图位图（照片导出本地烘制与预览共用），emoji 为回退渲染。
    struct StickerLayer: Identifiable, Equatable, Codable {
        var id = UUID()
        var fileID: Int64 = 0
        var emoji = ""
        var position = CGPoint(x: 0.5, y: 0.5)
        /// 宽度相对媒体宽度的比例（0.05–0.9）。
        var scale: CGFloat = 0.28
        var rotation: Double = 0
        var imageData: Data?
        var clampedScale: CGFloat { scale.isFinite ? min(0.9, max(0.05, scale)) : 0.28 }
    }
    var stickerLayers: [StickerLayer] = []
    var selectedStickerID: UUID?
    var selectedSticker: StickerLayer? { stickerLayers.first { $0.id == selectedStickerID } ?? stickerLayers.last }

    mutating func addSticker(fileID: Int64, emoji: String, imageData: Data?) {
        var layer = StickerLayer()
        layer.fileID = fileID; layer.emoji = emoji; layer.imageData = imageData
        // 阶梯偏移避免新贴纸完全遮住旧的。
        layer.position = CGPoint(x: 0.5, y: min(0.8, 0.5 + CGFloat(stickerLayers.count % 4) * 0.1))
        stickerLayers.append(layer); selectedStickerID = layer.id
    }

    mutating func positionSticker(id: UUID, to point: CGPoint) {
        guard let index = stickerLayers.firstIndex(where: { $0.id == id }) else { return }
        stickerLayers[index].position = point
    }

    mutating func scaleSticker(id: UUID, to scale: CGFloat) {
        guard let index = stickerLayers.firstIndex(where: { $0.id == id }) else { return }
        stickerLayers[index].scale = scale
    }

    mutating func rotateSticker(id: UUID, to rotation: Double) {
        guard let index = stickerLayers.firstIndex(where: { $0.id == id }) else { return }
        stickerLayers[index].rotation = rotation.remainder(dividingBy: 2 * .pi)
    }

    mutating func deleteSelectedSticker() {
        guard let id = selectedSticker?.id, let index = stickerLayers.firstIndex(where: { $0.id == id }) else { return }
        stickerLayers.remove(at: index)
        selectedStickerID = stickerLayers.isEmpty ? nil : stickerLayers[min(index, stickerLayers.count - 1)].id
    }
    var selectedText: TextLayer? { textLayers.first { $0.id == selectedTextID } ?? textLayers.last }
    private mutating func setText<Value>(_ key: WritableKeyPath<TextLayer, Value>, _ value: Value) {
        if let id = selectedText?.id, let index = textLayers.firstIndex(where: { $0.id == id }) {
            textLayers[index][keyPath: key] = value
        } else {
            var layer = TextLayer(); layer[keyPath: key] = value
            textLayers.append(layer); selectedTextID = layer.id
        }
    }
    var text: String {
        get { selectedText?.text ?? "" }
        set { setText(\.text, newValue) }
    }
    var textPosition: CGPoint {
        get { selectedText?.textPosition ?? CGPoint(x: 0.5, y: 0.5) }
        set { setText(\.textPosition, newValue) }
    }
    var textColor: Int {
        get { selectedText?.textColor ?? 0 }
        set { setText(\.textColor, newValue) }
    }
    var textStyle: TextStyle {
        get { selectedText?.textStyle ?? .regular }
        set { setText(\.textStyle, newValue) }
    }
    var textFont: TextFont {
        get { selectedText?.textFont ?? .standard }
        set { setText(\.textFont, newValue) }
    }
    var textAlignment: TextAlignment {
        get { selectedText?.textAlignment ?? .center }
        set { setText(\.textAlignment, newValue) }
    }
    var textScale: CGFloat {
        get { selectedText?.textScale ?? 1 }
        set { setText(\.textScale, newValue) }
    }
    var textRotation: Double {
        get { selectedText?.textRotation ?? 0 }
        set { setText(\.textRotation, newValue) }
    }
    var hasText: Bool { textLayers.contains { !$0.text.isEmpty } }
    mutating func addText() {
        if let empty = textLayers.first(where: { $0.text.isEmpty }) {
            selectedTextID = empty.id
            return
        }
        var layer = TextLayer()
        if let selectedText {
            layer.textColor = selectedText.textColor; layer.textFont = selectedText.textFont
            layer.textStyle = selectedText.textStyle; layer.textAlignment = selectedText.textAlignment
        }
        // Offset new text slightly so it can be selected without covering the previous entity.
        layer.textPosition.y = min(0.8, 0.5 + CGFloat(textLayers.count % 4) * 0.1)
        textLayers.append(layer); selectedTextID = layer.id
    }
    mutating func deleteSelectedText() {
        guard let id = selectedText?.id, let index = textLayers.firstIndex(where: { $0.id == id }) else { return }
        textLayers.remove(at: index)
        selectedTextID = textLayers.isEmpty ? nil : textLayers[min(index, textLayers.count - 1)].id
    }
    var hasChanges: Bool {
        var withoutText = self; withoutText.textLayers = []; withoutText.selectedTextID = nil; withoutText.undoneStrokes = []
        return withoutText != Self() || hasText
    }

}

enum TelegramMediaRendering {
    static func image(at url: URL) throws -> UIImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2560
              ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        return UIImage(cgImage: image)
    }

    static func transformed(_ image: UIImage, edits: MediaPhotoEdits) -> UIImage {
        let turns = ((edits.quarterTurns % 4) + 4) % 4
        let size = turns % 2 == 0 ? image.size : CGSize(width: image.size.height, height: image.size.width)
        guard turns != 0 || edits.mirrored else { return image }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.scaleBy(x: edits.mirrored ? -1 : 1, y: 1)
            ctx.rotate(by: CGFloat(turns) * .pi / 2)
            image.draw(in: CGRect(x: -image.size.width / 2, y: -image.size.height / 2, width: image.size.width, height: image.size.height))
        }
    }

    static func base(_ image: UIImage, edits: MediaPhotoEdits) -> UIImage {
        let rotated = transformed(image, edits: edits)
        let size = rotated.size
        let normalized = edits.resolvedCropRect(for: size)
        let bounds = CGRect(origin: .zero, size: size)
        let rect = CGRect(x: normalized.minX * size.width, y: normalized.minY * size.height,
                          width: normalized.width * size.width, height: normalized.height * size.height)
            .integral.intersection(bounds)
        guard rect.width >= 1, rect.height >= 1,
              let cg = rotated.cgImage?.cropping(to: rect) else { return rotated }
        return filtered(cg, edits: edits) ?? UIImage(cgImage: cg)
    }

    /// 裁剪模式下展示完整画面（含旋转、镜像和色彩调节），不裁掉框外内容。
    static func uncropped(_ image: UIImage, edits: MediaPhotoEdits) -> UIImage {
        let rotated = transformed(image, edits: edits)
        guard let cg = rotated.cgImage else { return rotated }
        return filtered(cg, edits: edits) ?? rotated
    }

    private static func filtered(_ image: CGImage, edits: MediaPhotoEdits) -> UIImage? {
        let input = CIImage(cgImage: image)
        let output = input.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: edits.brightness, kCIInputSaturationKey: edits.saturation])
        guard let rendered = context.createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: rendered)
    }
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func render(_ image: UIImage, edits: MediaPhotoEdits) -> UIImage {
        let base = base(image, edits: edits)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: base.size, format: format).image { context in
            base.draw(at: .zero)
            drawAnnotations(in: context.cgContext, size: base.size, edits: edits, media: base)
        }
    }

    static func drawAnnotations(in ctx: CGContext, size: CGSize, edits: MediaPhotoEdits, media: UIImage? = nil) {
        if let media, edits.strokes.contains(where: { $0.brush == .blur }) {
            // Use a bitmap for the isolated drawing layer: its snapshot supplies the
            // photo plus preceding drawing to blur, while text remains above it.
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            let drawing = UIGraphicsImageRenderer(size: size, format: format).image { output in
                let context = output.cgContext
                context.setLineCap(.round); context.setLineJoin(.round)
                var blurred: UIImage?
                for stroke in edits.strokes where !stroke.points.isEmpty {
                    if stroke.brush == .blur {
                        if blurred == nil { blurred = blurSource(media, drawing: context.makeImage(), size: size) }
                        if let blurred { drawBlur(stroke, image: blurred, in: context, size: size) }
                    } else {
                        blurred = nil
                        drawStroke(stroke, in: context, size: size)
                    }
                }
            }
            UIGraphicsPushContext(ctx)
            drawing.draw(in: CGRect(origin: .zero, size: size))
            UIGraphicsPopContext()
            drawText(in: ctx, size: size, edits: edits)
            drawStickers(in: ctx, size: size, edits: edits)
            return
        }
        ctx.saveGState()
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        // Isolate drawing before clearing pixels: erasing must reveal the media below.
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        for stroke in edits.strokes where !stroke.points.isEmpty {
            drawStroke(stroke, in: ctx, size: size)
        }
        ctx.setBlendMode(.normal)
        ctx.endTransparencyLayer()
        drawText(in: ctx, size: size, edits: edits)
        drawStickers(in: ctx, size: size, edits: edits)
        ctx.restoreGState()
    }

    /// 贴纸烘制：以 position 为中心、宽为 scale×size 宽，带旋转让预览与导出一致。
    static func drawStickers(in ctx: CGContext, size: CGSize, edits: MediaPhotoEdits) {
        for layer in edits.stickerLayers {
            let side = layer.clampedScale * min(size.width, size.height)
            let center = CGPoint(x: layer.position.x * size.width, y: layer.position.y * size.height)
            ctx.saveGState()
            ctx.translateBy(x: center.x, y: center.y)
            ctx.rotate(by: CGFloat(layer.rotation))
            if let data = layer.imageData, let image = UIImage(data: data)?.cgImage {
                let rect = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
                ctx.translateBy(x: 0, y: rect.height)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(image, in: rect)
            } else if !layer.emoji.isEmpty {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: side * 0.8), .foregroundColor: UIColor.white]
                let line = NSAttributedString(string: layer.emoji, attributes: attributes)
                let bounds = line.boundingRect(with: CGSize(width: side * 2, height: side * 2),
                                               options: [.usesLineFragmentOrigin], context: nil)
                line.draw(at: CGPoint(x: -bounds.width / 2, y: -bounds.height / 2))
            }
            ctx.restoreGState()
        }
    }

    private static func blurSource(_ media: UIImage, drawing: CGImage?, size: CGSize) -> UIImage? {
        // Official DrawingUI prepares a 256-pixel source containing media and drawing,
        // excluding text entities. Clamp the image before blurring to avoid dark edges.
        let scale = 256 / max(size.width, size.height)
        let thumbnailSize = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let thumbnail = UIGraphicsImageRenderer(size: thumbnailSize, format: format).image { output in
            UIColor.black.setFill(); output.fill(CGRect(origin: .zero, size: thumbnailSize))
            media.draw(in: CGRect(origin: .zero, size: thumbnailSize))
            if let drawing { UIImage(cgImage: drawing).draw(in: CGRect(origin: .zero, size: thumbnailSize)) }
        }
        guard let cg = thumbnail.cgImage else { return nil }
        let width = cg.width, height = cg.height, bytesPerRow = cg.width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        return pixels.withUnsafeMutableBytes { bytes in
            guard let bitmap = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            blurPixels(bytes.bindMemory(to: UInt8.self), width: width, height: height, bytesPerRow: bytesPerRow)
            return bitmap.makeImage().map { UIImage(cgImage: $0) }
        }
    }

    // Matches two telegramFastBlurMore calls: radius-7 triangular weights,
    // clamped edges and integer truncation after each axis. Alpha/padding stay intact.
    static func blurPixels(_ pixels: UnsafeMutableBufferPointer<UInt8>, width: Int, height: Int, bytesPerRow: Int) {
        guard width > 15, height > 15 else { return }
        var scratch = [UInt8](repeating: 0, count: pixels.count)
        for _ in 0..<2 {
            for vertical in [false, true] {
                let length = vertical ? height : width
                let lines = vertical ? width : height
                let step = vertical ? bytesPerRow : 4
                let lineStep = vertical ? 4 : bytesPerRow
                for line in 0..<lines {
                    for channel in 0..<3 {
                        let start = line * lineStep + channel
                        let first = Int(pixels[start])
                        var sum = first * 36
                        var delta = -7 * first
                        for offset in 1...7 {
                            let value = Int(pixels[start + offset * step])
                            sum += value * (8 - offset); delta += value
                        }
                        for position in 0..<length {
                            scratch[start + position * step] = UInt8(sum >> 6)
                            delta += Int(pixels[start + max(0, position - 8) * step])
                                - 2 * Int(pixels[start + position * step])
                                + Int(pixels[start + min(length - 1, position + 8) * step])
                            sum += delta
                        }
                    }
                }
                // Only the three color channels are written, just like FastBlur.m.
                for y in 0..<height {
                    for x in 0..<width {
                        let offset = y * bytesPerRow + x * 4
                        for channel in 0..<3 { pixels[offset + channel] = scratch[offset + channel] }
                    }
                }
            }
        }
    }

    private static func drawBlur(_ stroke: MediaPhotoEdits.Stroke, image: UIImage, in ctx: CGContext, size: CGSize) {
        guard let first = stroke.points.first else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setBlendMode(.normal)
        ctx.setLineWidth(size.width * stroke.clampedWidth)
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
        ctx.addLine(to: CGPoint(x: first.x * size.width + 0.01, y: first.y * size.height + 0.01))
        for point in stroke.points.dropFirst() { ctx.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height)) }
        ctx.replacePathWithStrokedPath(); ctx.clip()
        UIGraphicsPushContext(ctx)
        image.draw(in: CGRect(origin: .zero, size: size))
        UIGraphicsPopContext()
    }

    private static let markerStamps: [CGImage?] = MediaPhotoEdits.colors.map {
        guard let texture = UIImage(named: "TGDrawingMarker") else { return nil }
        let color = $0
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: texture.size, format: format).image { context in
            texture.draw(at: .zero)
            context.cgContext.setBlendMode(.sourceIn)
            color.setFill(); context.fill(CGRect(origin: .zero, size: texture.size))
        }.cgImage
    }

    private static func drawStroke(_ stroke: MediaPhotoEdits.Stroke, in ctx: CGContext, size: CGSize) {
        guard stroke.brush != .blur else { return }
        let points = stroke.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        guard let first = points.first else { return }
        let width = size.width * stroke.clampedWidth
        let colorIndex = max(0, min(MediaPhotoEdits.colors.count - 1, stroke.color))
        let color = MediaPhotoEdits.colors[colorIndex]
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setBlendMode(stroke.erasing ? .clear : .normal)
        ctx.setLineWidth(width)
        ctx.setStrokeColor(color.cgColor)
        let path = CGMutablePath()
        path.move(to: first)
        path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y + 0.01))
        for point in points.dropFirst() { path.addLine(to: point) }
        if stroke.brush == .marker, let stamp = markerStamps[colorIndex] {
            // Match the official marker texture and fixed nib angle; normalized spacing
            // keeps density stable when the same stroke is rendered at export resolution.
            let step = max(0.01, size.width * 0.005)
            ctx.setAlpha(min(1, step / width * 5.5))
            func drawStamp(at point: CGPoint) {
                ctx.saveGState()
                ctx.translateBy(x: point.x, y: point.y)
                ctx.rotate(by: 0.55)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(stamp, in: CGRect(x: -width / 2, y: -width / 2, width: width, height: width))
                ctx.restoreGState()
            }
            drawStamp(at: first)
            var previous = first
            var remaining = step
            for point in points.dropFirst() {
                let dx = point.x - previous.x, dy = point.y - previous.y
                let length = hypot(dx, dy)
                var distance = remaining
                while distance <= length {
                    drawStamp(at: CGPoint(x: previous.x + dx * distance / length, y: previous.y + dy * distance / length))
                    distance += step
                }
                remaining = distance - length
                previous = point
            }
            return
        }
        if stroke.brush == .neon {
            let black = colorIndex == 1
            let core = black ? UIColor.black : .white
            let glow = black ? UIColor(red: 0.267, green: 0.031, blue: 0.506, alpha: 1) : color
            ctx.setShadow(offset: .zero, blur: min(size.width, size.height) * 0.038, color: glow.withAlphaComponent(0.87).cgColor)
            ctx.setStrokeColor(glow.cgColor)
            ctx.addPath(path); ctx.strokePath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setLineWidth(width * 0.65)
            ctx.setStrokeColor(core.cgColor)
            ctx.addPath(path); ctx.strokePath()
            return
        }
        ctx.addPath(path); ctx.strokePath()
        if stroke.brush == .arrow, let tip = points.last {
            let length = max(size.width * 0.02, width * 3)
            // Walk back from the end so repeated touch samples do not erase the direction.
            if let previous = points.dropLast().reversed().first(where: { hypot($0.x - tip.x, $0.y - tip.y) >= length * 0.5 }) {
                let direction = atan2(previous.y - tip.y, previous.x - tip.x)
                ctx.setLineWidth(max(size.width * 0.0036, width * 0.75))
                for angle in [direction - 0.45, direction + 0.45] {
                    ctx.move(to: tip)
                    ctx.addLine(to: CGPoint(x: tip.x + cos(angle) * length, y: tip.y + sin(angle) * length))
                }
                ctx.strokePath()
            }
        }
    }

    static func annotationImage(size: CGSize, edits: MediaPhotoEdits, media: UIImage? = nil) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image {
            drawAnnotations(in: $0.cgContext, size: size, edits: edits, media: media)
        }
    }

    /// Used by the canvas and exported image so text layout and transforms agree.
    static func drawText(in context: CGContext, size: CGSize, edits: MediaPhotoEdits) {
        for layer in edits.textLayers where !layer.text.isEmpty {
            drawText(in: context, size: size, layer: layer)
        }
    }

    private static func textLayout(_ layer: MediaPhotoEdits.TextLayer, size: CGSize) ->
        (storage: NSTextStorage, layout: NSLayoutManager, glyphs: NSRange, canvas: CGSize, background: UIColor?) {
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = layer.textAlignment.alignment
        let color = MediaPhotoEdits.colors[max(0, min(MediaPhotoEdits.colors.count - 1, layer.textColor))]
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let lightness = (max(red, green, blue) + min(red, green, blue)) / 2
        var attributes: [NSAttributedString.Key: Any] = [
            .font: layer.textFont.font(size: size.width * 0.075),
            .foregroundColor: color, .paragraphStyle: paragraph
        ]
        var background: UIColor?
        switch layer.textStyle {
        case .regular:
            let shadow = NSShadow(); shadow.shadowColor = UIColor.black.withAlphaComponent(0.4)
            shadow.shadowOffset = CGSize(width: 0, height: size.width * 0.004)
            shadow.shadowBlurRadius = size.width * 0.006
            attributes[.shadow] = shadow
        case .outline:
            attributes[.foregroundColor] = lightness > 0.99 ? UIColor.black : UIColor.white
            attributes[.strokeColor] = color; attributes[.strokeWidth] = -4
        case .filled:
            attributes[.foregroundColor] = lightness > 0.99 ? UIColor.black : UIColor.white
            background = color
        case .semi:
            background = (lightness > 0.7 ? UIColor.black : UIColor.white).withAlphaComponent(0.75)
        }
        let width = size.width * 0.9
        let storage = NSTextStorage(string: layer.text, attributes: attributes)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container); storage.addLayoutManager(layout)
        let glyphs = layout.glyphRange(for: container)
        return (storage, layout, glyphs, CGSize(width: width, height: ceil(layout.usedRect(for: container).height)), background)
    }

    /// Local, untransformed bounds shared by hit testing and the on-screen selection frame.
    static func textFrame(_ layer: MediaPhotoEdits.TextLayer, size: CGSize) -> CGRect {
        guard !layer.text.isEmpty else { return .null }
        let text = textLayout(layer, size: size)
        var bounds = CGRect.null
        text.layout.enumerateLineFragments(forGlyphRange: text.glyphs) { _, used, _, _, _ in
            if used.width > 0 { bounds = bounds.union(used) }
        }
        return bounds.offsetBy(dx: -text.canvas.width / 2, dy: -text.canvas.height / 2)
            .insetBy(dx: -size.width * 0.012, dy: -size.width * 0.006)
    }

    static func textTransform(_ layer: MediaPhotoEdits.TextLayer, size: CGSize) -> CGAffineTransform {
        let scale = min(4, max(0.25, layer.textScale))
        return CGAffineTransform(translationX: layer.textPosition.x * size.width, y: layer.textPosition.y * size.height)
            .rotated(by: layer.textRotation).scaledBy(x: scale, y: scale)
    }

    static func textLayer(at point: CGPoint, size: CGSize, edits: MediaPhotoEdits) -> UUID? {
        for layer in edits.textLayers.reversed() where !layer.text.isEmpty {
            let local = point.applying(textTransform(layer, size: size).inverted())
            let padding = 8 / min(4, max(0.25, layer.textScale))
            if textFrame(layer, size: size).insetBy(dx: -padding, dy: -padding).contains(local) { return layer.id }
        }
        return nil
    }

    private static func drawText(in context: CGContext, size: CGSize, layer: MediaPhotoEdits.TextLayer) {
        let text = textLayout(layer, size: size)
        context.saveGState()
        context.concatenate(textTransform(layer, size: size))
        context.translateBy(x: -text.canvas.width / 2, y: -text.canvas.height / 2)
        UIGraphicsPushContext(context)
        if let background = text.background {
            background.setFill()
            let padding = size.width * 0.012
            text.layout.enumerateLineFragments(forGlyphRange: text.glyphs) { _, used, _, _, _ in
                guard used.width > 0 else { return }
                UIBezierPath(roundedRect: used.insetBy(dx: -padding, dy: -padding * 0.3),
                    cornerRadius: padding * 0.6).fill()
            }
        }
        text.layout.drawGlyphs(forGlyphRange: text.glyphs, at: .zero)
        UIGraphicsPopContext()
        context.restoreGState()
    }

    static func exportPhoto(_ draft: TelegramMediaDraft, directory: URL) throws -> URL {
        let image = render(try image(at: draft.url), edits: draft.photo)
        guard let data = image.jpegData(compressionQuality: 0.92) else { throw CocoaError(.fileWriteUnknown) }
        let url = directory.appendingPathComponent(UUID().uuidString + ".jpg")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func exportVideo(_ draft: TelegramMediaDraft, directory: URL) async throws -> URL {
        let asset = AVURLAsset(url: draft.url)
        let sourceDuration = try await asset.load(.duration).seconds
        let range = draft.video.clamped(to: sourceDuration)
        guard range.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let composition = AVMutableComposition()
        let timeRange = CMTimeRange(start: CMTime(seconds: range.start, preferredTimescale: 60000), duration: CMTime(seconds: range.duration, preferredTimescale: 60000))
        guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first,
              let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileReadCorruptFile) }
        try video.insertTimeRange(timeRange, of: sourceVideo, at: .zero)
        video.preferredTransform = try await sourceVideo.load(.preferredTransform)
        if !draft.muted, let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first,
           let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try audio.insertTimeRange(timeRange, of: sourceAudio, at: .zero)
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { throw CocoaError(.fileWriteUnknown) }
        if draft.photo.hasText || !draft.photo.strokes.isEmpty {
            let naturalSize = try await sourceVideo.load(.naturalSize)
            let transform = try await sourceVideo.load(.preferredTransform)
            let bounds = CGRect(origin: .zero, size: naturalSize).applying(transform)
            let size = CGSize(width: max(2, ceil(bounds.width / 2) * 2), height: max(2, ceil(bounds.height / 2) * 2))
            guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0,
                  let image = annotationImage(size: size, edits: draft.photo).cgImage else { throw CocoaError(.fileReadCorruptFile) }
            let overlay = CIImage(cgImage: image)
            let videoComposition = AVMutableVideoComposition(asset: composition) { request in
                let frame = request.sourceImage
                let placed = overlay.transformed(by: CGAffineTransform(translationX: frame.extent.minX, y: frame.extent.minY))
                request.finish(with: placed.composited(over: frame).cropped(to: frame.extent), context: context)
            }
            session.videoComposition = videoComposition
        }
        let output = directory.appendingPathComponent(UUID().uuidString + ".mp4")
        session.outputURL = output; session.outputFileType = .mp4; session.shouldOptimizeForNetworkUse = true
        await session.export()
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            throw session.error ?? CocoaError(.fileWriteUnknown)
        }
        if Task.isCancelled { try? FileManager.default.removeItem(at: output); throw CancellationError() }
        return output
    }
}
