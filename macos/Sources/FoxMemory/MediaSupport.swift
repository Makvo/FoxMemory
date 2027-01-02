import SwiftUI
import AppKit
import AVFoundation
import AVKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Native macOS Image Loader (supports plain + FMX1 .enc)

enum ImageLoader {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 400
        return c
    }()

    private static let videoThumbCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 200
        return c
    }()

    static func cachedThumbnail(url: URL, maxPixelSize: CGFloat = 320) -> NSImage? {
        let key = "\(url.path)|\(Int(maxPixelSize))" as NSString
        return cache.object(forKey: key)
    }

    static func cachedVideoThumbnail(url: URL) -> NSImage? {
        videoThumbCache.object(forKey: url.path as NSString)
    }

    static func cacheVideoThumbnail(_ image: NSImage, for url: URL) {
        videoThumbCache.setObject(image, forKey: url.path as NSString)
    }

    static func loadData(url: URL) -> Data? {
        if VaultManager.isEncryptedFile(url) {
            return try? VaultManager.shared.decryptFileToData(url)
        }
        return try? Data(contentsOf: url)
    }

    static func downsample(url: URL, maxPixelSize: CGFloat) -> NSImage? {
        let key = "\(url.path)|\(Int(maxPixelSize))" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }

        let sourceOpt: CGImageSource?
        if VaultManager.isEncryptedFile(url) {
            guard let data = try? VaultManager.shared.decryptFileToData(url) else { return nil }
            sourceOpt = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        } else {
            sourceOpt = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        }

        guard let source = sourceOpt else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return loadFullImage(url: url)
        }
        let img = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        cache.setObject(img, forKey: key)
        return img
    }

    static func loadFullImage(url: URL) -> NSImage? {
        if VaultManager.isEncryptedFile(url) {
            guard let data = try? VaultManager.shared.decryptFileToData(url) else { return nil }
            return NSImage(data: data)
        }
        return NSImage(contentsOf: url)
    }

    static func resolvePlayableURL(for url: URL, preferredExt: String) -> URL? {
        if VaultManager.isEncryptedFile(url) {
            return try? VaultManager.shared.decryptFileToTempURL(url, preferredExtension: preferredExt)
        }
        return url
    }
}

// MARK: - Media Saving & Clipboard

enum MediaSaver {
    @MainActor
    static func saveFile(url: URL, suggestedName: String? = nil, completion: ((Bool, String) -> Void)? = nil) {
        let panel = NSSavePanel()
        let isEnc = VaultManager.isEncryptedFile(url)
        let baseName: String
        if let suggestedName, !suggestedName.isEmpty {
            baseName = suggestedName
        } else if isEnc {
            baseName = url.deletingPathExtension().lastPathComponent
        } else {
            baseName = url.lastPathComponent
        }
        panel.nameFieldStringValue = baseName
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let dest = panel.url else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    if isEnc {
                        let data = try VaultManager.shared.decryptFileToData(url)
                        try data.write(to: dest, options: .atomic)
                    } else {
                        if FileManager.default.fileExists(atPath: dest.path) {
                            try FileManager.default.removeItem(at: dest)
                        }
                        try FileManager.default.copyItem(at: url, to: dest)
                    }
                    DispatchQueue.main.async {
                        completion?(true, "已保存到 \(dest.lastPathComponent)")
                    }
                } catch {
                    DispatchQueue.main.async {
                        completion?(false, "保存失败：\(error.localizedDescription)")
                    }
                }
            }
        }
    }

    static func copyImageToPasteboard(url: URL) -> Bool {
        guard let image = ImageLoader.loadFullImage(url: url) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        return pb.writeObjects([image])
    }

    static func revealInFinder(url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

// MARK: - Async Thumbnail & Animated GIF Views

struct AsyncThumbnailImage: View {
    let url: URL
    var maxPixelSize: CGFloat = 320
    var contentMode: ContentMode = .fill

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color.primary.opacity(0.06)
            }
        }
        .task(id: url.path) {
            if let cached = ImageLoader.cachedThumbnail(url: url, maxPixelSize: maxPixelSize) {
                self.image = cached
                return
            }
            let targetURL = url
            let px = maxPixelSize
            let loaded = await Task.detached(priority: .userInitiated) {
                ImageLoader.downsample(url: targetURL, maxPixelSize: px)
            }.value
            if let loaded {
                self.image = loaded
            }
        }
    }
}

struct AnimatedGIFImageView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSImageView {
        let iv = NSImageView()
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.animates = true
        iv.canDrawSubviewsIntoLayer = true
        return iv
    }

    func updateNSView(_ nsView: NSImageView, context: Context) {
        let targetURL = url
        guard context.coordinator.loadedPath != targetURL.path else { return }
        context.coordinator.loadedPath = targetURL.path
        DispatchQueue.global(qos: .userInitiated).async {
            let img = ImageLoader.loadFullImage(url: targetURL)
            DispatchQueue.main.async {
                if context.coordinator.loadedPath == targetURL.path {
                    nsView.image = img
                    nsView.animates = true
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var loadedPath: String?
    }
}

struct VideoThumbnailView: View {
    let url: URL
    var size: CGSize = CGSize(width: 220, height: 150)

    @State private var thumbnail: NSImage?

    var body: some View {
        ZStack {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height)
                    .clipped()
            } else {
                Rectangle()
                    .fill(Color.black.opacity(0.22))
                    .frame(width: size.width, height: size.height)
            }
            Image(systemName: "play.circle.fill")
                .font(.system(size: 38))
                .foregroundStyle(.white, Color.black.opacity(0.45))
                .shadow(radius: 4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .task(id: url.path) {
            if let cached = ImageLoader.cachedVideoThumbnail(url: url) {
                self.thumbnail = cached
                return
            }
            let targetURL = url
            let generated = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                guard let playable = ImageLoader.resolvePlayableURL(for: targetURL, preferredExt: "mp4") else { return nil }
                let asset = AVURLAsset(url: playable)
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 640, height: 640)
                guard let cg = try? gen.copyCGImage(at: CMTime(seconds: 0.2, preferredTimescale: 600), actualTime: nil) else { return nil }
                let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                ImageLoader.cacheVideoThumbnail(img, for: targetURL)
                return img
            }.value
            if let generated {
                self.thumbnail = generated
            }
        }
    }
}

// MARK: - Voice Audio Playback (macOS AVAudioPlayer)

final class VoiceAudioManager: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = VoiceAudioManager()

    @Published var playingPath: String?
    @Published var isPlaying: Bool = false

    private var player: AVAudioPlayer?

    func toggle(url: URL) {
        if playingPath == url.path && isPlaying {
            stop()
            return
        }
        stop()

        let ext = url.pathExtension.lowercased() == "enc"
            ? url.deletingPathExtension().pathExtension.lowercased()
            : url.pathExtension.lowercased()
        let playable = ImageLoader.resolvePlayableURL(for: url, preferredExt: ext.isEmpty ? "mp3" : ext)
        guard let playable else { return }

        do {
            let p = try AVAudioPlayer(contentsOf: playable)
            p.delegate = self
            p.prepareToPlay()
            if p.play() {
                self.player = p
                self.playingPath = url.path
                self.isPlaying = true
            }
        } catch {
            self.playingPath = nil
            self.isPlaying = false
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playingPath = nil
        isPlaying = false
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.playingPath = nil
            self.isPlaying = false
            self.player = nil
        }
    }
}

// MARK: - macOS 26+ Liquid Glass UI Helpers

struct FoxGlassContainer<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

extension View {
    @ViewBuilder
    func foxGlassCapsule(interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: Capsule()
            )
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.10), lineWidth: 0.7))
        }
    }

    @ViewBuilder
    func foxGlassRounded(cornerRadius: CGFloat = 12, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            self.glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: shape
            )
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.7))
        }
    }

    @ViewBuilder
    func foxGlassCircle(interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: Circle()
            )
        } else {
            self
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 0.7))
        }
    }
}

// MARK: - Native macOS Draggable Media Preview Window

final class MediaPreviewState: ObservableObject {
    @Published var items: [MediaItem] = []
    @Published var currentIndex: Int = 0
}

@MainActor
final class MediaPreviewWindowController: NSObject, NSWindowDelegate {
    static let shared = MediaPreviewWindowController()

    let state = MediaPreviewState()
    private var window: NSWindow?
    private var hostingController: NSHostingController<AnyView>?

    func show(items: [MediaItem], initialIndex: Int) {
        guard !items.isEmpty else { return }
        let safeIdx = min(max(0, initialIndex), items.count - 1)
        state.items = items
        state.currentIndex = safeIdx

        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = MediaGalleryView(
            state: state,
            onResizeWindow: { [weak self] size in
                self?.resizeWindow(to: size, animated: true)
            },
            onClose: { [weak self] in
                self?.window?.close()
            }
        )
        let hc = NSHostingController(rootView: AnyView(rootView))
        self.hostingController = hc

        let initialSize = NSSize(width: 860, height: 620)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.contentViewController = hc
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.backgroundColor = NSColor.black.withAlphaComponent(0.95)
        win.minSize = NSSize(width: 420, height: 340)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        win.center()

        self.window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func updateItems(_ items: [MediaItem], currentIndex: Int) {
        guard !items.isEmpty else { return }
        let safeIdx = min(max(0, currentIndex), items.count - 1)
        state.items = items
        state.currentIndex = safeIdx
    }

    func resizeWindow(to targetSize: CGSize, animated: Bool) {
        guard let win = window else { return }
        let currentFrame = win.frame
        let screenVisible = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let clampedW = min(max(420, targetSize.width), screenVisible.width * 0.90)
        let clampedH = min(max(340, targetSize.height), screenVisible.height * 0.88)

        if abs(currentFrame.width - clampedW) < 4 && abs(currentFrame.height - clampedH) < 4 {
            return
        }

        // 以当前窗口中心为锚点平滑缩放尺寸
        var newOriginX = currentFrame.midX - clampedW / 2
        var newOriginY = currentFrame.midY - clampedH / 2

        newOriginX = max(screenVisible.minX + 12, min(newOriginX, screenVisible.maxX - clampedW - 12))
        newOriginY = max(screenVisible.minY + 12, min(newOriginY, screenVisible.maxY - clampedH - 12))

        let newFrame = NSRect(x: newOriginX, y: newOriginY, width: clampedW, height: clampedH)
        win.setFrame(newFrame, display: true, animate: animated)
    }

    func windowWillClose(_ notification: Notification) {
        hostingController = nil
        window = nil
    }
}

// MARK: - Native AppKit Zoomable & Pannable Image View

private final class ZoomableScrollView: NSScrollView {
    let imageView = NSImageView()
    var onScaleChange: ((CGFloat) -> Void)?
    private var isPanning = false
    private var lastDragPointInWindow: NSPoint = .zero
    private var baseFitSize: NSSize = .zero
    private var currentZoom: CGFloat = 1.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = false
        hasHorizontalScroller = false
        allowsMagnification = true
        minMagnification = 0.5
        maxMagnification = 6.0
        magnification = 1.0

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.animates = true
        imageView.wantsLayer = true
        documentView = imageView

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMagnificationChanged),
            name: NSScrollView.didEndLiveMagnifyNotification,
            object: self
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func setImage(_ image: NSImage?, isGIF: Bool) {
        imageView.image = image
        imageView.animates = isGIF
        currentZoom = 1.0
        setMagnification(1.0, centeredAt: NSPoint(x: bounds.midX, y: bounds.midY))
        updateDocumentLayout(center: true)
    }

    func applyZoom(_ scale: CGFloat, centeredAt point: NSPoint? = nil) {
        let clamped = min(max(0.5, scale), 6.0)
        currentZoom = clamped
        let anchor = point ?? NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        setMagnification(clamped, centeredAt: anchor)
        updateScrollerVisibility()
        onScaleChange?(clamped)
    }

    func updateDocumentLayout(center: Bool = false) {
        guard let img = imageView.image else { return }
        let viewW = max(1, bounds.width)
        let viewH = max(1, bounds.height)

        var natW = img.size.width
        var natH = img.size.height
        if let rep = img.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            natW = CGFloat(rep.pixelsWide)
            natH = CGFloat(rep.pixelsHigh)
        }
        guard natW > 1, natH > 1 else { return }

        let ratio = natW / natH
        let padW = max(1, viewW - 28)
        let padH = max(1, viewH - 28)
        let fitW: CGFloat
        let fitH: CGFloat
        if padW / padH > ratio {
            fitH = padH
            fitW = fitH * ratio
        } else {
            fitW = padW
            fitH = fitW / ratio
        }
        baseFitSize = NSSize(width: fitW, height: fitH)
        let canvasW = max(viewW, fitW)
        let canvasH = max(viewH, fitH)
        imageView.frame = NSRect(
            x: (canvasW - fitW) / 2,
            y: (canvasH - fitH) / 2,
            width: fitW,
            height: fitH
        )
        if center && currentZoom <= 1.01 {
            contentView.scroll(to: NSPoint(x: max(0, (canvasW - viewW) / 2), y: max(0, (canvasH - viewH) / 2)))
            reflectScrolledClipView(contentView)
        }
        updateScrollerVisibility()
    }

    private func updateScrollerVisibility() {
        let zoomed = magnification > 1.02
        hasVerticalScroller = zoomed
        hasHorizontalScroller = zoomed
        autohidesScrollers = true
    }

    override func layout() {
        super.layout()
        if magnification <= 1.01 {
            updateDocumentLayout(center: true)
        }
    }

    @objc private func handleMagnificationChanged() {
        currentZoom = magnification
        updateScrollerVisibility()
        onScaleChange?(magnification)
    }

    // 鼠标滚轮直接缩放（以光标为中心），兼容触控板双指捏合
    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas && event.modifierFlags.contains(.option) == false && magnification > 1.02 && event.phase != [] {
            // 触控板双指平移（放大后）
            super.scrollWheel(with: event)
            return
        }
        let delta = event.scrollingDeltaY
        guard abs(delta) > 0.001 else { return }

        let sensitivity: CGFloat = event.hasPreciseScrollingDeltas ? 0.012 : 0.08
        let factor = 1.0 + delta * sensitivity
        let target = min(max(0.5, magnification * factor), 6.0)
        let locInContent = contentView.convert(event.locationInWindow, from: nil)
        currentZoom = target
        setMagnification(target, centeredAt: locInContent)
        updateScrollerVisibility()
        onScaleChange?(target)
    }

    // 双击切换 1x 适应 / 2x 放大
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            let locInContent = contentView.convert(event.locationInWindow, from: nil)
            if magnification > 1.05 {
                applyZoom(1.0, centeredAt: locInContent)
            } else {
                applyZoom(2.0, centeredAt: locInContent)
            }
            return
        }

        // 未放大时，拖动图片直接移动整个预览窗口
        if magnification <= 1.02 {
            window?.performDrag(with: event)
            return
        }

        isPanning = true
        lastDragPointInWindow = event.locationInWindow
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isPanning else {
            super.mouseDragged(with: event)
            return
        }
        let cur = event.locationInWindow
        let dx = cur.x - lastDragPointInWindow.x
        let dy = cur.y - lastDragPointInWindow.y
        lastDragPointInWindow = cur

        var origin = contentView.bounds.origin
        origin.x -= dx / max(1.0, magnification)
        origin.y -= dy / max(1.0, magnification)

        let docFrame = imageView.frame
        let maxX = max(0, docFrame.maxX - contentView.bounds.width)
        let maxY = max(0, docFrame.maxY - contentView.bounds.height)
        origin.x = min(max(0, origin.x), maxX)
        origin.y = min(max(0, origin.y), maxY)

        contentView.scroll(to: origin)
        reflectScrolledClipView(contentView)
    }

    override func mouseUp(with event: NSEvent) {
        if isPanning {
            isPanning = false
            NSCursor.pop()
        }
        super.mouseUp(with: event)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if magnification > 1.02 {
            addCursorRect(bounds, cursor: .openHand)
        }
    }
}

private struct NativeZoomableImageView: NSViewRepresentable {
    let url: URL
    let isGIF: Bool
    @Binding var scale: CGFloat
    let onLoadSize: (CGSize) -> Void

    func makeNSView(context: Context) -> ZoomableScrollView {
        let sv = ZoomableScrollView()
        sv.onScaleChange = { newScale in
            DispatchQueue.main.async {
                context.coordinator.isUpdatingFromScroll = true
                scale = newScale
                DispatchQueue.main.async {
                    context.coordinator.isUpdatingFromScroll = false
                }
            }
        }
        return sv
    }

    func updateNSView(_ nsView: ZoomableScrollView, context: Context) {
        let targetURL = url
        if context.coordinator.loadedPath != targetURL.path {
            context.coordinator.loadedPath = targetURL.path
            nsView.setImage(nil, isGIF: isGIF)
            DispatchQueue.global(qos: .userInitiated).async {
                guard let img = ImageLoader.loadFullImage(url: targetURL) else { return }
                let size: CGSize
                if let rep = img.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
                    size = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
                } else if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    size = CGSize(width: cg.width, height: cg.height)
                } else {
                    size = img.size
                }
                DispatchQueue.main.async {
                    guard context.coordinator.loadedPath == targetURL.path else { return }
                    nsView.setImage(img, isGIF: isGIF)
                    onLoadSize(size)
                }
            }
        } else if !context.coordinator.isUpdatingFromScroll && abs(nsView.magnification - scale) > 0.02 {
            nsView.applyZoom(scale)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var loadedPath: String?
        var isUpdatingFromScroll = false
    }
}

// MARK: - Fullscreen / Standalone Native Media Gallery View

struct MediaGalleryView: View {
    @ObservedObject var state: MediaPreviewState
    var onResizeWindow: ((CGSize) -> Void)? = nil
    var onClose: (() -> Void)? = nil

    @State private var scale: CGFloat = 1.0
    @State private var toast: String?
    @State private var player: AVPlayer?
    @State private var currentMediaSize: CGSize?

    private var safeIndex: Int {
        guard !state.items.isEmpty else { return 0 }
        return min(max(0, state.currentIndex), state.items.count - 1)
    }

    private var currentItem: MediaItem? {
        guard state.items.indices.contains(safeIndex) else { return nil }
        return state.items[safeIndex]
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    /// 根据当前图片/视频的真实宽高比自适应计算窗口尺寸，并限制在屏幕可视区域内
    private func computeAdaptiveWindowSize(for natural: CGSize?, isVideo: Bool) -> CGSize {
        let screenVisible = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let maxW = max(560, min(screenVisible.width * 0.85, 1360))
        let maxH = max(420, min(screenVisible.height * 0.82, 920))
        let minW: CGFloat = 420
        let minH: CGFloat = 340
        let chromeHeight: CGFloat = isVideo ? 56 : 96
        let stagePad: CGFloat = 28

        guard let natural, natural.width > 1, natural.height > 1 else {
            return CGSize(width: min(860, maxW), height: min(620, maxH))
        }

        let availW = maxW - stagePad
        let availH = maxH - chromeHeight - stagePad
        let ratio = natural.width / natural.height

        var drawW = natural.width
        var drawH = natural.height

        if drawW > availW || drawH > availH {
            if availW / availH > ratio {
                drawH = availH
                drawW = drawH * ratio
            } else {
                drawW = availW
                drawH = drawW / ratio
            }
        } else if drawW < 360 && drawH < 300 {
            let boost = min(2.0, min(availW / drawW, availH / drawH))
            drawW *= boost
            drawH *= boost
        }

        let finalW = min(maxW, max(minW, drawW + stagePad))
        let finalH = min(maxH, max(minH, drawH + chromeHeight + stagePad))
        return CGSize(width: finalW, height: finalH)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.95)
                .ignoresSafeArea()

            // Stage
            if let item = currentItem {
                if item.isVideo {
                    if let player {
                        VideoPlayer(player: player)
                            .padding(.top, 46)
                            .id(item.id)
                    } else {
                        ProgressView("正在准备视频...")
                            .foregroundColor(.white)
                    }
                } else {
                    NativeZoomableImageView(
                        url: item.url,
                        isGIF: isGIF(item.url),
                        scale: $scale,
                        onLoadSize: { size in
                            updateMediaSize(size, for: item)
                        }
                    )
                    .padding(.top, 44)
                    .padding(.bottom, 48)
                    .id(item.id)
                }
            }

            // Floating Liquid Glass Top & Bottom Controls
            VStack {
                FoxGlassContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Spacer(minLength: 62) // 给原生红黄绿窗口按钮留出位置

                        if let item = currentItem {
                            HStack(spacing: 8) {
                                Text("\(safeIndex + 1) / \(state.items.count)")
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                Text(Self.dateFormatter.string(from: item.date))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .foxGlassCapsule()
                        }

                        Spacer()

                        HStack(spacing: 8) {
                            if let item = currentItem {
                                if !item.isVideo {
                                    Button {
                                        if MediaSaver.copyImageToPasteboard(url: item.url) {
                                            showToast("已复制图片到剪贴板")
                                        }
                                    } label: {
                                        Label("复制", systemImage: "doc.on.doc")
                                    }
                                    .buttonStyle(.borderless)
                                }
                                Button {
                                    MediaSaver.saveFile(url: item.url) { _, msg in showToast(msg) }
                                } label: {
                                    Label("另存为", systemImage: "square.and.arrow.down")
                                }
                                .buttonStyle(.borderless)
                                if !VaultManager.isEncryptedFile(item.url) {
                                    Button {
                                        MediaSaver.revealInFinder(url: item.url)
                                    } label: {
                                        Label("访达", systemImage: "folder")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .foxGlassCapsule(interactive: true)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)

                Spacer()

                if let toast {
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .foxGlassCapsule()
                        .padding(.bottom, 8)
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }

                // Bottom Liquid Glass zoom bar for images
                if let item = currentItem, !item.isVideo {
                    HStack(spacing: 12) {
                        Button { scale = max(0.5, scale - 0.25) } label: {
                            Image(systemName: "minus.magnifyingglass")
                        }
                        Text("\(Int(round(scale * 100)))%")
                            .font(.caption.monospacedDigit())
                            .frame(width: 46)
                        Button { scale = min(6.0, scale + 0.25) } label: {
                            Image(systemName: "plus.magnifyingglass")
                        }
                        Button("适应") { scale = 1.0 }
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .foxGlassCapsule(interactive: true)
                    .padding(.bottom, 10)
                    .help("支持鼠标滚轮缩放、双击放大/还原；放大后拖动图片，未放大时拖动可移动窗口")
                }
            }

            // Prev / Next overlay buttons
            HStack {
                Button {
                    step(-1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white.opacity(safeIndex > 0 ? 0.92 : 0.30))
                        .frame(width: 38, height: 38)
                        .foxGlassCircle(interactive: true)
                }
                .buttonStyle(.plain)
                .disabled(safeIndex <= 0)
                .keyboardShortcut(.leftArrow, modifiers: [])

                Spacer()

                Button {
                    step(1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white.opacity(safeIndex < state.items.count - 1 ? 0.92 : 0.30))
                        .frame(width: 38, height: 38)
                        .foxGlassCircle(interactive: true)
                }
                .buttonStyle(.plain)
                .disabled(safeIndex >= state.items.count - 1)
                .keyboardShortcut(.rightArrow, modifiers: [])
            }
            .padding(.horizontal, 14)
        }
        .frame(minWidth: 420, minHeight: 340)
        .onAppear { prepareCurrentItem() }
        .onChange(of: state.currentIndex) { _ in
            scale = 1.0
            prepareCurrentItem()
        }
        .onChange(of: state.items.count) { _ in
            if state.currentIndex >= state.items.count {
                state.currentIndex = max(0, state.items.count - 1)
            }
            prepareCurrentItem()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
        .background(
            Button("") {
                player?.pause()
                onClose?()
            }
            .keyboardShortcut(.cancelAction)
            .opacity(0)
            .frame(width: 0, height: 0)
        )
    }

    private func updateMediaSize(_ size: CGSize, for item: MediaItem) {
        guard size.width > 1, size.height > 1 else { return }
        guard currentItem?.id == item.id else { return }
        currentMediaSize = size
        let target = computeAdaptiveWindowSize(for: size, isVideo: item.isVideo)
        onResizeWindow?(target)
    }

    private func step(_ delta: Int) {
        let next = safeIndex + delta
        guard state.items.indices.contains(next) else { return }
        state.currentIndex = next
    }

    private func isGIF(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return name.hasSuffix(".gif") || name.hasSuffix(".gif.enc")
    }

    private func prepareCurrentItem() {
        player?.pause()
        player = nil
        currentMediaSize = nil
        guard let item = currentItem else { return }
        let targetURL = item.url

        if item.isVideo {
            DispatchQueue.global(qos: .userInitiated).async {
                let playable = ImageLoader.resolvePlayableURL(for: targetURL, preferredExt: "mp4")
                var naturalSize: CGSize?
                if let playable {
                    let asset = AVURLAsset(url: playable)
                    if let track = asset.tracks(withMediaType: .video).first {
                        let transformed = track.naturalSize.applying(track.preferredTransform)
                        naturalSize = CGSize(width: abs(transformed.width), height: abs(transformed.height))
                    }
                }
                DispatchQueue.main.async {
                    if let playable, self.currentItem?.id == item.id {
                        if let naturalSize {
                            self.currentMediaSize = naturalSize
                            let target = self.computeAdaptiveWindowSize(for: naturalSize, isVideo: true)
                            self.onResizeWindow?(target)
                        }
                        let p = AVPlayer(url: playable)
                        self.player = p
                        p.play()
                    }
                }
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            toast = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if self.toast == text {
                withAnimation(.easeInOut(duration: 0.2)) {
                    self.toast = nil
                }
            }
        }
    }
}

// MARK: - Session Media Grid Sheet

struct SessionMediaGridView: View {
    let session: ChatSession
    @EnvironmentObject private var db: DatabaseManager
    @Environment(\.dismiss) private var dismiss

    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部"
        case images = "图片"
        case videos = "视频"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var allItems: [MediaItem] = []
    @State private var isLoading = true

    private var filteredItems: [MediaItem] {
        switch filter {
        case .all: return allItems
        case .images: return allItems.filter { !$0.isVideo }
        case .videos: return allItems.filter { $0.isVideo }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("\(session.title) · 媒体库")
                    .font(.headline)
                Picker("", selection: $filter) {
                    ForEach(Filter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
                Spacer()
                Text("\(filteredItems.count) 项")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            if isLoading {
                Spacer()
                ProgressView("正在索引媒体文件...")
                Spacer()
            } else if filteredItems.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 38))
                        .foregroundColor(.secondary)
                    Text("没有找到媒体文件")
                        .foregroundColor(.secondary)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 8)], spacing: 8) {
                        ForEach(Array(filteredItems.enumerated()), id: \.element.id) { idx, item in
                            Button {
                                MediaPreviewWindowController.shared.show(items: filteredItems, initialIndex: idx)
                            } label: {
                                ZStack(alignment: .bottomTrailing) {
                                    if item.isVideo {
                                        VideoThumbnailView(url: item.url, size: CGSize(width: 136, height: 136))
                                    } else {
                                        AsyncThumbnailImage(url: item.url, maxPixelSize: 280)
                                            .frame(width: 136, height: 136)
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    if item.isVideo {
                                        Image(systemName: "video.fill")
                                            .font(.caption2)
                                            .foregroundColor(.white)
                                            .padding(4)
                                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                                            .padding(6)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                }
            }
        }
        .frame(minWidth: 740, minHeight: 520)
        .onAppear {
            db.fetchAllMedia(for: session) { items in
                self.allItems = items
                self.isLoading = false
            }
        }
    }
}
