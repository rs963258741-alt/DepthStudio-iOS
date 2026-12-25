import AVFoundation
import CoreImage
import QuartzCore
import UIKit

/// Draws an export HUD (the CALayer tree built by the depth or pool builder) at any video
/// time, as a Core Image overlay.
///
/// Every top-level HUD item is rendered into its own image, and only again when what it
/// shows changes (a new text value). Moving parts (the chart's playhead and markers, the
/// depth gauge's badge) are rendered once and then only moved; a moving part with text
/// (the badge's depth) is rendered again only when its text changes. Visibility, text and
/// positions come from the `HUDLayerTracks` recorded on the layers, so each frame shows
/// exactly the values of its video time.
final class HUDOverlayRenderer {
    let size: CGSize
    private let root: CALayer
    private let itemOpacity: CGFloat
    private var items: [Item] = []
    /// 1.9 (V2 item 02): frames at or after this video time get no HUD (「出水後隱藏所有數據」).
    let hiddenFrom: Double?

    /// 1.8 (item 05): images of values seen before (speed and temperature repeat, depths come
    /// back on the way up), so a value that returns is not drawn again. Keyed by everything
    /// the image depends on (the texts and on/off parts shown); bounded, oldest out first.
    final class ImageCache {
        static let limit = 16
        private var images: [String: CIImage] = [:]
        private var order: [String] = []

        subscript(key: String) -> CIImage? { images[key] }

        func store(_ image: CIImage?, for key: String) {
            guard let image else { return }
            if images[key] == nil { order.append(key) }
            images[key] = image
            while order.count > Self.limit { images[order.removeFirst()] = nil }
        }

        var count: Int { images.count }
    }

    /// Images drawn (not taken from a cache) since the renderer was made, for the perf test.
    private(set) var drawCount = 0
    /// Off only to measure the cache against the 1.7 behaviour in the same build.
    var cachesImages = true

    private final class Sprite {
        let layer: CALayer
        let tracks: HUDLayerTracks
        var texts: [(layer: CATextLayer, tracks: HUDLayerTracks)] = []
        var key: String?
        var image: CIImage?
        let cache = ImageCache()
        var reference = CGPoint.zero
        var hasReference = false
        init(layer: CALayer, tracks: HUDLayerTracks) { self.layer = layer; self.tracks = tracks }
    }

    private final class Item {
        let layer: CALayer
        let visibility: HUDLayerTracks?
        var texts: [(layer: CATextLayer, tracks: HUDLayerTracks)] = []
        var toggles: [(layer: CALayer, tracks: HUDLayerTracks)] = []
        var sprites: [Sprite] = []
        var key: String?
        var image: CIImage?
        let cache = ImageCache()
        init(layer: CALayer) {
            self.layer = layer
            visibility = HUDLayerTracks.existing(on: layer)
        }
    }

    /// `root` is the HUD layer (its bounds are the output frame); its opacity is applied
    /// to each item, like the preview's per-item opacity.
    init(root: CALayer) {
        self.root = root
        size = root.bounds.size
        itemOpacity = CGFloat(root.opacity)
        hiddenFrom = HUDLayerTracks.existing(on: root)?.hiddenFrom
        for layer in root.sublayers ?? [] {
            let item = Item(layer: layer)
            collect(layer, into: item, isRoot: true)
            items.append(item)
        }
        // The layers are usually built on a background thread. Draw every text layer and
        // commit, so they render on the compositor's thread too (uncommitted text layers
        // came out blank in the export while the values that were set later did show).
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        Self.drawText(in: root)
        CATransaction.commit()
        CATransaction.flush()
    }

    private static func drawText(in layer: CALayer) {
        if let text = layer as? CATextLayer {
            text.setNeedsDisplay()
            text.displayIfNeeded()
        }
        for sublayer in layer.sublayers ?? [] { drawText(in: sublayer) }
    }

    var isEmpty: Bool { items.isEmpty }

    /// Number of items shown at `time`.
    func visibleItemCount(at time: Double) -> Int {
        guard !DiveSurfacing.hides(at: time, from: hiddenFrom) else { return 0 }
        return items.filter { $0.visibility?.isVisible(at: time) ?? true }.count
    }

    private func collect(_ layer: CALayer, into item: Item, isRoot: Bool) {
        if !isRoot, let tracks = HUDLayerTracks.existing(on: layer) {
            if tracks.hasPosition {
                let sprite = Sprite(layer: layer, tracks: tracks)
                Self.collectTexts(in: layer, into: sprite)
                item.sprites.append(sprite)
                return
            }
            if let text = layer as? CATextLayer, tracks.hasText { item.texts.append((text, tracks)) }
            if tracks.visibleRange != nil { item.toggles.append((layer, tracks)) }
        }
        for sublayer in layer.sublayers ?? [] { collect(sublayer, into: item, isRoot: false) }
    }

    private static func collectTexts(in layer: CALayer, into sprite: Sprite) {
        for sublayer in layer.sublayers ?? [] {
            if let text = sublayer as? CATextLayer, let tracks = HUDLayerTracks.existing(on: text), tracks.hasText {
                sprite.texts.append((text, tracks))
            }
            collectTexts(in: sublayer, into: sprite)
        }
    }

    /// The HUD at `time` over a transparent background, in Core Image coordinates (origin
    /// at the bottom left, within 0...width × 0...height).
    func overlay(at time: Double) -> CIImage {
        // 1.9: after the surfacing the frame keeps only the video (nothing is drawn).
        guard !DiveSurfacing.hides(at: time, from: hiddenFrom) else { return CIImage.empty() }
        return ExportTuning.skipsUnchangedHUD ? changedOverlay(at: time) : updatingOverlay(at: time)
    }

    // MARK: 1.8.2: touch the layers only for a part that is drawn

    /// Same images as `updatingOverlay`: each item's (and moving part's) key is worked out
    /// from its tracks alone; the layers are updated only for a part that has to be drawn
    /// (a new key that is not in the cache). The parts to draw are then rendered — at the
    /// same time on several cores when `ExportTuning.parallelHUD` is on (each part is its
    /// own layer subtree, so the images are the same as drawing them one after another).
    private func changedOverlay(at time: Double) -> CIImage {
        var transactionOpen = false
        let openTransaction = {
            guard !transactionOpen else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            transactionOpen = true
        }
        defer {
            if transactionOpen {
                CATransaction.commit()
                CATransaction.flush()
            }
        }

        // 1. Keys; texts and on/off parts of what has to be drawn (one thread: layer changes).
        var shown: [(item: Item, sprites: [Sprite])] = []
        var itemsToDraw: [Item] = []
        var spritesToDraw: [Sprite] = []
        for item in items {
            guard item.visibility?.isVisible(at: time) ?? true else { continue }
            if prepareStatic(item, at: time, open: openTransaction) { itemsToDraw.append(item) }
            var sprites: [Sprite] = []
            for sprite in item.sprites where sprite.tracks.isVisible(at: time) {
                guard sprite.layer.superlayer != nil else { continue }
                if prepareSprite(sprite, at: time, open: openTransaction) { spritesToDraw.append(sprite) }
                sprites.append(sprite)
            }
            shown.append((item, sprites))
        }

        // 2. Draw: the items without their moving parts, then the moving parts.
        if !itemsToDraw.isEmpty {
            for item in itemsToDraw { for sprite in item.sprites { sprite.layer.isHidden = true } }
            let images = renderAll(itemsToDraw.map(\.layer))
            for item in itemsToDraw { for sprite in item.sprites { sprite.layer.isHidden = false } }
            for (item, image) in zip(itemsToDraw, images) {
                item.image = image
                if let key = item.key { item.cache.store(image, for: key) }
                drawCount += 1
            }
        }
        if !spritesToDraw.isEmpty {
            let images = renderAll(spritesToDraw.map(\.layer))
            for (sprite, image) in zip(spritesToDraw, images) {
                sprite.image = image
                if let key = sprite.key { sprite.cache.store(image, for: key) }
                drawCount += 1
            }
        }

        // 3. Compose in the layers' order.
        var result = CIImage.empty()
        for (item, sprites) in shown {
            if let image = item.image { result = image.composited(over: result) }
            for sprite in sprites {
                if let image = placedSprite(sprite, at: time) { result = image.composited(over: result) }
            }
        }
        return result
    }

    /// True when the item has to be drawn (its texts and toggles are then set on its layers).
    private func prepareStatic(_ item: Item, at time: Double, open: () -> Void) -> Bool {
        var parts: [String] = []
        parts.reserveCapacity(item.texts.count + item.toggles.count)
        for entry in item.texts { parts.append(entry.tracks.text(at: time) ?? "") }
        for entry in item.toggles { parts.append(entry.tracks.isVisible(at: time) ? "1" : "0") }
        let key = parts.joined(separator: "\u{1F}")
        if key == item.key { return false }
        item.key = key
        if cachesImages, let cached = item.cache[key] {
            item.image = cached
            return false
        }
        open()
        for (index, entry) in item.texts.enumerated() {
            entry.tracks.show(parts[index], on: entry.layer)
            entry.layer.displayIfNeeded()
        }
        for (index, entry) in item.toggles.enumerated() {
            entry.layer.isHidden = parts[item.texts.count + index] != "1"
        }
        return true
    }

    /// True when the moving part has to be drawn (its texts are then set).
    private func prepareSprite(_ sprite: Sprite, at time: Double, open: () -> Void) -> Bool {
        guard let parent = sprite.layer.superlayer else { return false }
        if !sprite.hasReference {
            sprite.reference = root.convert(sprite.layer.position, from: parent)
            sprite.hasReference = true
        }
        let values = sprite.texts.map { $0.tracks.text(at: time) ?? "" }
        let key = values.joined(separator: "\u{1F}")
        guard sprite.image == nil || key != sprite.key else { return false }
        sprite.key = key
        if cachesImages, let cached = sprite.cache[key] {
            sprite.image = cached
            return false
        }
        open()
        for (index, entry) in sprite.texts.enumerated() {
            entry.tracks.show(values[index], on: entry.layer)
            entry.layer.displayIfNeeded()
        }
        return true
    }

    /// The moving part's image shifted to its position at `time`.
    private func placedSprite(_ sprite: Sprite, at time: Double) -> CIImage? {
        guard let image = sprite.image, let parent = sprite.layer.superlayer else { return nil }
        guard let position = sprite.tracks.position(at: time) else { return image }
        let now = root.convert(position, from: parent)
        return image.transformed(by: CGAffineTransform(translationX: now.x - sprite.reference.x,
                                                       y: -(now.y - sprite.reference.y)))
    }

    private final class Slot: @unchecked Sendable { var image: CIImage? }

    /// Renders each layer (separate subtrees of the HUD); in parallel when switched on.
    private func renderAll(_ layers: [CALayer]) -> [CIImage?] {
        guard ExportTuning.parallelHUD, layers.count > 1 else { return layers.map { render($0) } }
        let slots = layers.map { _ in Slot() }
        DispatchQueue.concurrentPerform(iterations: layers.count) { index in
            autoreleasepool { slots[index].image = render(layers[index]) }
        }
        return slots.map(\.image)
    }

    // MARK: 1.8.1: every text layer updated on every frame

    private func updatingOverlay(at time: Double) -> CIImage {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
            CATransaction.flush()
        }
        var result = CIImage.empty()
        for item in items {
            guard item.visibility?.isVisible(at: time) ?? true else { continue }
            if let image = staticImage(of: item, at: time) { result = image.composited(over: result) }
            for sprite in item.sprites {
                guard sprite.tracks.isVisible(at: time), let image = spriteImage(sprite, at: time) else { continue }
                result = image.composited(over: result)
            }
        }
        return result
    }

    /// The item without its moving parts; re-rendered only when its text or visibility changes.
    private func staticImage(of item: Item, at time: Double) -> CIImage? {
        var parts: [String] = []
        for entry in item.texts {
            let value = entry.tracks.text(at: time) ?? ""
            entry.tracks.show(value, on: entry.layer)
            entry.layer.displayIfNeeded()
            parts.append(value)
        }
        for entry in item.toggles {
            let visible = entry.tracks.isVisible(at: time)
            entry.layer.isHidden = !visible
            parts.append(visible ? "1" : "0")
        }
        let key = parts.joined(separator: "\u{1F}")
        if key == item.key { return item.image }
        item.key = key
        if cachesImages, let cached = item.cache[key] {
            item.image = cached
            return cached
        }
        for sprite in item.sprites { sprite.layer.isHidden = true }
        item.image = render(item.layer)
        for sprite in item.sprites { sprite.layer.isHidden = false }
        item.cache.store(item.image, for: key)
        drawCount += 1
        return item.image
    }

    private func spriteImage(_ sprite: Sprite, at time: Double) -> CIImage? {
        guard let parent = sprite.layer.superlayer else { return nil }
        if !sprite.hasReference {
            // The layer itself never moves; each frame's image is shifted from here.
            sprite.reference = root.convert(sprite.layer.position, from: parent)
            sprite.hasReference = true
        }
        var parts: [String] = []
        for entry in sprite.texts {
            let value = entry.tracks.text(at: time) ?? ""
            entry.tracks.show(value, on: entry.layer)
            entry.layer.displayIfNeeded()
            parts.append(value)
        }
        let key = parts.joined(separator: "\u{1F}")
        if sprite.image == nil || key != sprite.key {
            sprite.key = key
            if cachesImages, let cached = sprite.cache[key] {
                sprite.image = cached
            } else {
                sprite.image = render(sprite.layer)
                sprite.cache.store(sprite.image, for: key)
                drawCount += 1
            }
        }
        guard let image = sprite.image else { return nil }
        guard let position = sprite.tracks.position(at: time) else { return image }
        let now = root.convert(position, from: parent)
        // Core Image's y axis points up.
        return image.transformed(by: CGAffineTransform(translationX: now.x - sprite.reference.x,
                                                       y: -(now.y - sprite.reference.y)))
    }

    /// Renders `layer` (with its position, size and rotation in the HUD) into an image placed
    /// at the right spot of the output frame.
    private func render(_ layer: CALayer) -> CIImage? {
        let unit = HUDMetrics.unit(for: size)
        // Room for glows and shadows around what is drawn.
        let padding = unit * 0.08
        let frame = CGRect(origin: .zero, size: size)
        let drawn = Self.drawnBounds(of: layer)
        guard !drawn.isNull else { return nil }
        var rect = root.convert(drawn, from: layer).insetBy(dx: -padding, dy: -padding).integral
        rect = rect.intersection(frame.insetBy(dx: -size.width * 0.5, dy: -size.height * 0.5))
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
        let transform = Self.transform(from: layer, to: root)

        var picture: CIImage?
        if ExportTuning.surfaceBackedHUD {
            picture = Self.surfaceImage(width: Int(rect.width), height: Int(rect.height)) { cg in
                cg.translateBy(x: -rect.minX, y: -rect.minY)
                cg.concatenate(transform)
                layer.render(in: cg)
            }
        }
        if picture == nil {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            format.preferredRange = .standard
            let image = UIGraphicsImageRenderer(size: rect.size, format: format).image { context in
                let cg = context.cgContext
                cg.translateBy(x: -rect.minX, y: -rect.minY)
                cg.concatenate(transform)
                layer.render(in: cg)
            }
            guard let cgImage = image.cgImage else { return nil }
            picture = CIImage(cgImage: cgImage, options: [.colorSpace: NSNull()])
        }
        guard let bitmap = picture else { return nil }
        var output = bitmap
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: size.height - rect.maxY))
        if itemOpacity < 0.999 {
            output = output.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: itemOpacity)
            ])
        }
        return output
    }

    private static let surfaceAttributes: [String: Any] = [
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        kCVPixelBufferMetalCompatibilityKey as String: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
    ]
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// 1.8.2: draws into an IOSurface-backed BGRA pixel buffer (premultiplied, like the
    /// UIGraphicsImageRenderer bitmap) with UIKit's top-left origin. Core Image (GPU or CPU)
    /// reads the buffer in place, so an image drawn once is not uploaded again each frame.
    static func surfaceImage(width: Int, height: Int, draw: (CGContext) -> Void) -> CIImage? {
        guard width > 0, height > 0 else { return nil }
        var made: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                                  surfaceAttributes as CFDictionary, &made) == kCVReturnSuccess,
              let buffer = made else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let context = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                        | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        // UIKit's coordinates: origin at the top left, y down (as UIGraphicsImageRenderer).
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        draw(context)
        UIGraphicsPopContext()
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
    }

    /// The part of `layer` (in its own coordinates) that actually has something drawn:
    /// the text's width rather than its wide box, a shape's path, and the union over the
    /// visible sublayers. Rendering only this area keeps the per-change cost low at 4K.
    static func drawnBounds(of layer: CALayer) -> CGRect {
        if layer.isHidden { return .null }
        var rect = CGRect.null
        if let text = layer as? CATextLayer {
            rect = textBounds(of: text)
        } else if let shape = layer as? CAShapeLayer, let path = shape.path {
            rect = path.boundingBoxOfPath.insetBy(dx: -shape.lineWidth, dy: -shape.lineWidth)
        } else if layer.contents != nil || layer.backgroundColor != nil || layer.borderWidth > 0 {
            rect = layer.bounds
        }
        for sublayer in layer.sublayers ?? [] {
            let inner = drawnBounds(of: sublayer)
            if !inner.isNull { rect = rect.union(layer.convert(inner, from: sublayer)) }
        }
        return rect
    }

    private static func textBounds(of layer: CATextLayer) -> CGRect {
        let bounds = layer.bounds
        let width: CGFloat
        if let attributed = layer.string as? NSAttributedString {
            width = ceil(attributed.size().width)
        } else if let string = layer.string as? String, let font = layer.font.flatMap({ $0 as? UIFont }) {
            width = ceil((string as NSString).size(withAttributes: [.font: font]).width)
        } else {
            return bounds
        }
        let drawnWidth = min(bounds.width, width + 4)
        let x: CGFloat
        switch layer.alignmentMode {
        case .left, .natural: x = bounds.minX
        case .right: x = bounds.maxX - drawnWidth
        default: x = bounds.midX - drawnWidth / 2
        }
        return CGRect(x: x, y: bounds.minY, width: drawnWidth, height: bounds.height)
    }

    /// The affine transform from `layer`'s coordinates to `ancestor`'s.
    static func transform(from layer: CALayer, to ancestor: CALayer) -> CGAffineTransform {
        let origin = ancestor.convert(CGPoint.zero, from: layer)
        let xAxis = ancestor.convert(CGPoint(x: 1, y: 0), from: layer)
        let yAxis = ancestor.convert(CGPoint(x: 0, y: 1), from: layer)
        return CGAffineTransform(a: xAxis.x - origin.x, b: xAxis.y - origin.y,
                                 c: yAxis.x - origin.x, d: yAxis.y - origin.y,
                                 tx: origin.x, ty: origin.y)
    }

    // MARK: Stills (tests and checks)

    private static let stillContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    /// The HUD at `time` over `background` (or transparent), as a bitmap of the output size.
    /// Like the export, no colour conversion is made; `colorSpace` only tags the result.
    func still(at time: Double, background: CIImage? = nil,
               colorSpace: CGColorSpace? = CGColorSpace(name: CGColorSpace.sRGB)) -> CGImage? {
        let frame = CGRect(origin: .zero, size: size)
        var image = overlay(at: time)
        if let background { image = image.composited(over: background) }
        return Self.stillContext.createCGImage(image.cropped(to: frame), from: frame, format: .RGBA8, colorSpace: colorSpace)
    }
}

// MARK: - Video composition

/// The one instruction of an export: the source track, its placement in the output frame
/// (rotation + centre-crop fill) and the HUD to draw on top.
final class HUDCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid

    let sourceTrackID: CMPersistentTrackID
    let renderSize: CGSize
    /// Source pixels (top-left origin) → output pixels (top-left origin).
    let transform: CGAffineTransform
    let overlay: HUDOverlayRenderer?
    /// 1.8.2: the export's timings (HUD and drawing time per frame), when measured.
    var timings: ExportTimings?

    init(timeRange: CMTimeRange, sourceTrackID: CMPersistentTrackID, renderSize: CGSize,
         transform: CGAffineTransform, overlay: HUDOverlayRenderer?) {
        self.timeRange = timeRange
        self.sourceTrackID = sourceTrackID
        self.requiredSourceTrackIDs = [NSNumber(value: sourceTrackID)]
        self.renderSize = renderSize
        self.transform = transform
        self.overlay = overlay
        super.init()
    }

    /// One output frame: the source frame placed in the output, black where it does not
    /// reach (or for a time without a source frame), and the HUD of this time on top.
    func frame(from source: CVPixelBuffer?, at time: Double) -> CIImage {
        let canvas = CGRect(origin: .zero, size: renderSize)
        var image = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
        if let source {
            let sourceHeight = CGFloat(CVPixelBufferGetHeight(source))
            // Core Image has its origin at the bottom left; the transform works top-left.
            let flipIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: sourceHeight)
            let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: renderSize.height)
            let video = CIImage(cvPixelBuffer: source, options: [.colorSpace: NSNull()])
                .transformed(by: flipIn.concatenating(transform).concatenating(flipOut))
            image = video.composited(over: image)
        }
        if let overlay { image = overlay.overlay(at: time).composited(over: image) }
        return image.cropped(to: canvas)
    }
}

/// Custom video compositor for exports: places each source frame and draws the HUD of its
/// time with Core Image. Frames are prepared in order on one queue (the HUD renderer is not
/// shared between threads); since 1.8.2 the drawing of a frame finishes on a second queue
/// while the next frame is prepared, and the CPU renderer draws while the app may not use
/// the GPU (in the background).
final class HUDVideoCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.bananaflow.depthstudio.hud-compositor", qos: .userInitiated)
    private let finishQueue = DispatchQueue(label: "com.bananaflow.depthstudio.hud-compositor.finish", qos: .userInitiated)
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                              .cacheIntermediates: false])
    /// Core Image's CPU renderer, for frames drawn while the GPU may not be used.
    private let cpuContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                                      .cacheIntermediates: false, .useSoftwareRenderer: true])
    private let lock = NSLock()
    private var generation = 0
    /// The last source frame, for composition times without one (the video track starting
    /// after or ending before the audio, or a gap in a variable frame rate file).
    private var lastSource: CVPixelBuffer?

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
         kCVPixelBufferMetalCompatibilityKey as String: true]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
         kCVPixelBufferMetalCompatibilityKey as String: true]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        (request.videoCompositionInstruction as? HUDCompositionInstruction)?.timings?.frameStarted()
        lock.lock()
        let requestGeneration = generation
        lock.unlock()
        queue.async { [self] in
            autoreleasepool {
                lock.lock()
                let cancelled = requestGeneration != generation
                lock.unlock()
                if cancelled {
                    request.finishCancelledRequest()
                    return
                }
                render(request)
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        lock.lock()
        generation += 1
        lock.unlock()
    }

    private func render(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? HUDCompositionInstruction else {
            request.finish(with: HUDCompositorError.unexpectedInstruction)
            return
        }
        // A time without a source frame keeps the last frame (black before the first one)
        // instead of failing the whole export.
        let source = request.sourceFrame(byTrackID: instruction.sourceTrackID) ?? lastSource
        if let source { lastSource = source }
        guard let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: HUDCompositorError.noOutputBuffer)
            return
        }
        let clockStart = DispatchTime.now().uptimeNanoseconds
        let image = instruction.frame(from: source, at: request.compositionTime.seconds)
        let hudSeconds = Double(DispatchTime.now().uptimeNanoseconds - clockStart) / 1e9
        let canvas = CGRect(origin: .zero, size: instruction.renderSize)
        let useGPU = ExportRenderPolicy.shared.usesGPU
        let timings = instruction.timings

        guard ExportTuning.pipelinesFrames else {
            // Draw and wait here, as in 1.8.1; since 1.8.2 a drawing the GPU refused (the
            // app leaving the screen during the frame) is drawn again by the CPU instead of
            // leaving a wrong frame.
            let drawStart = DispatchTime.now().uptimeNanoseconds
            var usedCPU = !useGPU
            do {
                let destination = CIRenderDestination(pixelBuffer: output)
                destination.colorSpace = nil
                _ = try (useGPU ? context : cpuContext).startTask(toRender: image, from: canvas, to: destination, at: .zero)
                    .waitUntilCompleted()
            } catch {
                guard useGPU, drawOnCPU(image, into: output, canvas: canvas, timings: timings) else {
                    request.finish(with: HUDCompositorError.drawingFailed(error.localizedDescription))
                    return
                }
                usedCPU = true
            }
            timings?.addFrame(hud: hudSeconds, draw: Double(DispatchTime.now().uptimeNanoseconds - drawStart) / 1e9,
                              cpu: usedCPU)
            request.finish(withComposedVideoFrame: output)
            return
        }

        let drawStart = DispatchTime.now().uptimeNanoseconds
        let destination = CIRenderDestination(pixelBuffer: output)
        destination.colorSpace = nil
        let task: CIRenderTask
        do {
            task = try (useGPU ? context : cpuContext).startTask(toRender: image, from: canvas, to: destination, at: .zero)
        } catch {
            if useGPU, drawOnCPU(image, into: output, canvas: canvas, timings: timings) {
                timings?.addFrame(hud: hudSeconds, draw: Double(DispatchTime.now().uptimeNanoseconds - drawStart) / 1e9,
                                  cpu: true)
                request.finish(withComposedVideoFrame: output)
            } else {
                request.finish(with: HUDCompositorError.drawingFailed(error.localizedDescription))
            }
            return
        }
        // Wait for this frame on the second queue; the next frame is prepared meanwhile.
        // Frames finish in order (one serial queue) and each request is answered once.
        finishQueue.async { [self] in autoreleasepool {
            var usedCPU = !useGPU
            var failure: Error?
            do {
                _ = try task.waitUntilCompleted()
            } catch {
                // The GPU refused the work (e.g. the app went to the background in the middle
                // of the frame): the CPU renderer draws the same frame again.
                if useGPU, drawOnCPU(image, into: output, canvas: canvas, timings: timings) {
                    usedCPU = true
                } else {
                    failure = error
                }
            }
            timings?.addFrame(hud: hudSeconds, draw: Double(DispatchTime.now().uptimeNanoseconds - drawStart) / 1e9,
                              cpu: usedCPU)
            if let failure {
                request.finish(with: HUDCompositorError.drawingFailed(failure.localizedDescription))
            } else {
                request.finish(withComposedVideoFrame: output)
            }
        } }
    }

    /// Draws `image` with the CPU renderer after the GPU failed; true when it worked.
    private func drawOnCPU(_ image: CIImage, into output: CVPixelBuffer, canvas: CGRect, timings: ExportTimings?) -> Bool {
        timings?.addGPUFailure()
        let destination = CIRenderDestination(pixelBuffer: output)
        destination.colorSpace = nil
        do {
            let task = try cpuContext.startTask(toRender: image, from: canvas, to: destination, at: .zero)
            _ = try task.waitUntilCompleted()
            return true
        } catch {
            return false
        }
    }
}

enum HUDCompositorError: LocalizedError {
    case unexpectedInstruction
    case missingSourceFrame
    case noOutputBuffer
    case drawingFailed(String)

    var errorDescription: String? {
        switch self {
        case .unexpectedInstruction: return "影片合成設定錯誤。"
        case .missingSourceFrame: return "無法讀取來源影片的影格。"
        case .noOutputBuffer: return "無法建立輸出影格。"
        case .drawingFailed(let message): return "無法繪製輸出影格（\(message)）。"
        }
    }
}
