import SwiftUI
import AVKit
import AVFoundation
import ImageIO
import UIKit
import Photos

enum ImageLoader {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        c.totalCostLimit = 72 * 1024 * 1024
        return c
    }()
    private static let videoThumbCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 64
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()

    static func cachedThumbnail(url: URL) -> UIImage? {
        for px in [960, 640, 480, 320, 300] {
            let key = "\(url.path)|\(px)" as NSString
            if let img = cache.object(forKey: key) {
                return img
            }
        }
        return videoThumbCache.object(forKey: url.path as NSString)
    }

    static func cacheVideoThumbnail(_ image: UIImage, for url: URL) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        videoThumbCache.setObject(image, forKey: url.path as NSString, cost: cost)
    }

    static func downsample(url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let key = "\(url.path)|\(Int(maxPixelSize))" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let source: CGImageSource?
        if VaultManager.isEncryptedFile(url) {
            guard let data = try? VaultManager.shared.decryptFileToData(url) else { return nil }
            source = CGImageSourceCreateWithData(data as CFData, nil)
        } else {
            let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
            source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary)
        }
        guard let validSource = source else { return nil }
        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(validSource, 0, downsampleOptions as CFDictionary) else {
            return nil
        }
        let image = UIImage(cgImage: cgImage)
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key, cost: cost)
        return image
    }

    static func loadFullImage(url: URL) -> UIImage? {
        let source: CGImageSource?
        let rawData: Data?
        if VaultManager.isEncryptedFile(url) {
            guard let data = try? VaultManager.shared.decryptFileToData(url) else { return nil }
            rawData = data
            source = CGImageSourceCreateWithData(data as CFData, nil)
        } else {
            rawData = nil
            let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
            source = CGImageSourceCreateWithURL(url as CFURL, opts as CFDictionary)
        }

        if let validSource = source {
            let decodeOpts: [CFString: Any] = [
                kCGImageSourceShouldCache: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let cgImage = CGImageSourceCreateImageAtIndex(validSource, 0, decodeOpts as CFDictionary) {
                var orientation: UIImage.Orientation = .up
                if let props = CGImageSourceCopyPropertiesAtIndex(validSource, 0, nil) as? [CFString: Any],
                   let exifVal = props[kCGImagePropertyOrientation] as? UInt32,
                   let cgOrient = CGImagePropertyOrientation(rawValue: exifVal) {
                    orientation = uiOrientation(from: cgOrient)
                }
                return UIImage(cgImage: cgImage, scale: 1.0, orientation: orientation)
            }
        }

        if let data = rawData {
            return UIImage(data: data)
        }
        if let direct = UIImage(contentsOfFile: url.path) {
            return direct
        }
        if let data = try? Data(contentsOf: url) {
            return UIImage(data: data)
        }
        return nil
    }

    private static func uiOrientation(from cgOrientation: CGImagePropertyOrientation) -> UIImage.Orientation {
        switch cgOrientation {
        case .up: return .up
        case .upMirrored: return .upMirrored
        case .down: return .down
        case .downMirrored: return .downMirrored
        case .left: return .left
        case .leftMirrored: return .leftMirrored
        case .right: return .right
        case .rightMirrored: return .rightMirrored
        }
    }
}


enum MediaSaver {
    static func requestAddPermission(completion: @escaping (Bool) -> Void) {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .authorized || status == .limited {
            completion(true)
            return
        }
        if status == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
                DispatchQueue.main.async {
                    completion(newStatus == .authorized || newStatus == .limited)
                }
            }
            return
        }
        completion(false)
    }

    static func save(url: URL, isVideo: Bool, completion: @escaping (Bool, String) -> Void) {
        saveBatch(items: [(url: url, isVideo: isVideo)]) { okCount, failCount in
            if okCount > 0 {
                completion(true, "已保存到图库")
            } else {
                completion(false, failCount > 0 ? "保存失败，请检查相册权限" : "未找到可保存的媒体文件")
            }
        }
    }

    static func saveBatch(items: [(url: URL, isVideo: Bool)], completion: @escaping (Int, Int) -> Void) {
        guard !items.isEmpty else {
            completion(0, 0)
            return
        }
        requestAddPermission { granted in
            guard granted else {
                completion(0, items.count)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                var okCount = 0
                var failCount = 0
                let group = DispatchGroup()

                for item in items {
                    group.enter()
                    if item.isVideo {
                        let readableURL: URL?
                        if VaultManager.isEncryptedFile(item.url) {
                            readableURL = try? VaultManager.shared.decryptFileToTempURL(item.url, preferredExtension: "mp4")
                        } else {
                            readableURL = item.url
                        }
                        guard let videoURL = readableURL else {
                            failCount += 1
                            group.leave()
                            continue
                        }
                        PHPhotoLibrary.shared().performChanges({
                            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: videoURL)
                        }) { success, _ in
                            if success { okCount += 1 } else { failCount += 1 }
                            group.leave()
                        }
                    } else {
                        guard let img = ImageLoader.loadFullImage(url: item.url) else {
                            failCount += 1
                            group.leave()
                            continue
                        }
                        PHPhotoLibrary.shared().performChanges({
                            PHAssetChangeRequest.creationRequestForAsset(from: img)
                        }) { success, _ in
                            if success { okCount += 1 } else { failCount += 1 }
                            group.leave()
                        }
                    }
                }

                group.notify(queue: .main) {
                    completion(okCount, failCount)
                }
            }
        }
    }
}

final class ThumbnailMemoryCache {
    static let shared: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 180
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()
}

struct AsyncThumbnailImage: View {
    let url: URL
    let maxPixelSize: CGFloat
    @State private var image: UIImage?

    private var cacheKey: NSString {
        "\(url.path)|\(Int(maxPixelSize))" as NSString
    }

    var body: some View {
        ZStack {
            Color.gray.opacity(0.16)
            if let image = image ?? ThumbnailMemoryCache.shared.object(forKey: cacheKey) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ProgressView().scaleEffect(0.75)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .onAppear {
            if let cached = ThumbnailMemoryCache.shared.object(forKey: cacheKey) {
                if image == nil { image = cached }
                return
            }
            guard image == nil else { return }
            let key = cacheKey
            let targetURL = url
            let maxPx = maxPixelSize
            DispatchQueue.global(qos: .userInitiated).async {
                if let loaded = ImageLoader.downsample(url: targetURL, maxPixelSize: maxPx) {
                    let cost = Int(loaded.size.width * loaded.size.height * 4)
                    ThumbnailMemoryCache.shared.setObject(loaded, forKey: key, cost: cost)
                    DispatchQueue.main.async {
                        self.image = loaded
                    }
                }
            }
        }
    }
}

struct AnimatedGIFImageView: UIViewRepresentable {
    let url: URL
    var contentMode: UIView.ContentMode = .scaleAspectFit

    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        return c
    }()

    func makeUIView(context: Context) -> UIImageView {
        let iv = UIImageView()
        iv.contentMode = contentMode
        iv.clipsToBounds = true
        iv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        iv.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        loadGIF(into: iv)
        return iv
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {
        if uiView.contentMode != contentMode {
            uiView.contentMode = contentMode
        }
        if context.coordinator.lastPath != url.path {
            context.coordinator.lastPath = url.path
            loadGIF(into: uiView)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        if let w = proposal.width, let h = proposal.height {
            return CGSize(width: w, height: h)
        }
        return nil
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(lastPath: url.path)
    }

    private func loadGIF(into imageView: UIImageView) {
        let targetURL = url
        let cacheKey = targetURL.path as NSString
        if let cached = Self.cache.object(forKey: cacheKey) {
            imageView.image = cached
            return
        }
        imageView.image = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let source: CGImageSource?
            if VaultManager.isEncryptedFile(targetURL) {
                guard let data = try? VaultManager.shared.decryptFileToData(targetURL) else { return }
                source = CGImageSourceCreateWithData(data as CFData, nil)
            } else {
                source = CGImageSourceCreateWithURL(targetURL as CFURL, nil)
            }
            guard let validSource = source else { return }
            let count = CGImageSourceGetCount(validSource)
            guard count > 0 else { return }

            var frames: [UIImage] = []
            var duration: Double = 0
            let maxFrames = min(count, 120)
            for i in 0..<maxFrames {
                if let cg = CGImageSourceCreateImageAtIndex(validSource, i, nil) {
                    frames.append(UIImage(cgImage: cg))
                    var frameDelay = 0.08
                    if let props = CGImageSourceCopyPropertiesAtIndex(validSource, i, nil) as? [CFString: Any],
                       let gifDict = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
                        if let unclamped = gifDict[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0.01 {
                            frameDelay = unclamped
                        } else if let clamped = gifDict[kCGImagePropertyGIFDelayTime] as? Double, clamped > 0.01 {
                            frameDelay = clamped
                        }
                    }
                    duration += frameDelay
                }
            }
            guard !frames.isEmpty else { return }
            let animated: UIImage
            if frames.count > 1 {
                animated = UIImage.animatedImage(with: frames, duration: max(0.2, duration)) ?? frames[0]
            } else {
                animated = frames[0]
            }
            Self.cache.setObject(animated, forKey: cacheKey)
            DispatchQueue.main.async {
                imageView.image = animated
            }
        }
    }

    final class Coordinator {
        var lastPath: String
        init(lastPath: String) { self.lastPath = lastPath }
    }
}

struct VideoThumbnailView: View {
    let url: URL
    var iconSize: CGFloat = 48
    @State private var thumbnail: UIImage?

    var body: some View {
        ZStack {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(Color.black.opacity(0.82))
            }

            Circle()
                .fill(Color.black.opacity(0.55))
                .frame(width: iconSize, height: iconSize)
                .overlay(
                    Image(systemName: "play.fill")
                        .font(.system(size: iconSize * 0.42))
                        .foregroundColor(.white)
                        .offset(x: 1.5)
                )
        }
        .onAppear {
            if thumbnail == nil, let cached = ImageLoader.cachedThumbnail(url: url) {
                thumbnail = cached
                return
            }
            guard thumbnail == nil else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let readableURL: URL
                if VaultManager.isEncryptedFile(url) {
                    guard let decrypted = try? VaultManager.shared.decryptFileToTempURL(url, preferredExtension: "mp4") else {
                        return
                    }
                    readableURL = decrypted
                } else {
                    readableURL = url
                }
                let asset = AVAsset(url: readableURL)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 480, height: 480)
                if let cgImage = try? generator.copyCGImage(at: .zero, actualTime: nil) {
                    let img = UIImage(cgImage: cgImage)
                    ImageLoader.cacheVideoThumbnail(img, for: url)
                    DispatchQueue.main.async {
                        self.thumbnail = img
                    }
                }
            }
        }
    }
}

// MARK: - Full-screen Swipeable Photo & Video Pager with Pull-down to Dismiss

struct MediaGalleryPagerView: View {
    let items: [MediaItem]
    let initialIndex: Int
    var onOpenOverview: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil
    var onPageChanged: ((MediaItem) -> Void)? = nil
    var onDragDismissProgress: ((CGFloat) -> Void)? = nil
    var showsBackdrop: Bool = true
    var chromeOpacity: Double = 1.0

    @Environment(\.dismiss) private var dismiss
    @State private var currentIndex: Int
    @State private var dragOffsetY: CGFloat = 0
    @State private var isCurrentImageZoomed: Bool = false
    @State private var showControls: Bool = true
    @State private var showSavedToast: Bool = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d HH:mm"
        return f
    }()

    init(
        items: [MediaItem],
        initialIndex: Int,
        onOpenOverview: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil,
        onPageChanged: ((MediaItem) -> Void)? = nil,
        onDragDismissProgress: ((CGFloat) -> Void)? = nil,
        showsBackdrop: Bool = true,
        chromeOpacity: Double = 1.0
    ) {
        self.items = items
        let clamped = max(0, min(initialIndex, max(0, items.count - 1)))
        self.initialIndex = clamped
        self.onOpenOverview = onOpenOverview
        self.onDismiss = onDismiss
        self.onPageChanged = onPageChanged
        self.onDragDismissProgress = onDragDismissProgress
        self.showsBackdrop = showsBackdrop
        self.chromeOpacity = chromeOpacity
        _currentIndex = State(initialValue: clamped)
    }

    private var currentItem: MediaItem? {
        guard items.indices.contains(currentIndex) else { return nil }
        return items[currentIndex]
    }

    private var dismissProgress: CGFloat {
        min(1.0, max(0.0, abs(dragOffsetY) / 260.0))
    }

    private func closeViewer() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    var body: some View {
        ZStack {
            if showsBackdrop {
                Color.black
                    .opacity(Double(1.0 - dismissProgress * 0.75))
                    .ignoresSafeArea()
            }

            if !items.isEmpty {
                TabView(selection: $currentIndex) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        Group {
                            if item.isVideo {
                                PagerVideoPage(
                                    url: item.url,
                                    isActive: currentIndex == index
                                )
                            } else {
                                PagerImagePage(
                                    url: item.url,
                                    isZoomed: Binding(
                                        get: { currentIndex == index ? isCurrentImageZoomed : false },
                                        set: { if currentIndex == index { isCurrentImageZoomed = $0 } }
                                    ),
                                    onSingleTap: {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            showControls.toggle()
                                        }
                                    }
                                )
                            }
                        }
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
                .offset(y: dragOffsetY)
                .scaleEffect(1.0 - dismissProgress * 0.14)
                .simultaneousGesture(pullToDismissGesture)
                .onChange(of: currentIndex) { _ in
                    isCurrentImageZoomed = false
                    if let currentItem {
                        onPageChanged?(currentItem)
                    }
                }
            }

            if showControls {
                VStack {
                    topBar
                    Spacer()
                    if let currentItem {
                        Text(Self.dateFormatter.string(from: currentItem.date))
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.white.opacity(0.85))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.45), in: Capsule())
                            .padding(.bottom, 20)
                    }
                }
                .opacity(Double(1.0 - dismissProgress * 1.4) * chromeOpacity)
                .transition(.opacity)
            }

            if showSavedToast {
                VStack {
                    Spacer()
                    Text("已保存到相册")
                        .font(.footnote.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.24), in: Capsule())
                        .padding(.bottom, 64)
                }
                .transition(.opacity)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                closeViewer()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(11)
                    .background(Color.white.opacity(0.18), in: Circle())
            }

            Spacer()

            Text("\(currentIndex + 1) / \(items.count)")
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundColor(.white.opacity(0.92))

            Spacer()

            HStack(spacing: 10) {
                if let onOpenOverview {
                    Button {
                        closeViewer()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                            onOpenOverview()
                        }
                    } label: {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(11)
                            .background(Color.white.opacity(0.18), in: Circle())
                    }
                }

                if let item = currentItem, !item.isVideo {
                    Button {
                        DispatchQueue.global(qos: .userInitiated).async {
                            if let img = ImageLoader.loadFullImage(url: item.url) {
                                DispatchQueue.main.async {
                                    UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                                    withAnimation { showSavedToast = true }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                        withAnimation { showSavedToast = false }
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(11)
                            .background(Color.white.opacity(0.18), in: Circle())
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var pullToDismissGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !isCurrentImageZoomed else { return }
                let dx = abs(value.translation.width)
                let dy = value.translation.height
                guard dy > 0 && dy > dx * 1.15 else { return }
                dragOffsetY = dy
                onDragDismissProgress?(dismissProgress)
            }
            .onEnded { value in
                guard !isCurrentImageZoomed else {
                    dragOffsetY = 0
                    onDragDismissProgress?(0)
                    return
                }
                let dy = value.translation.height
                let predicted = value.predictedEndTranslation.height
                if dy > 110 || predicted > 260 {
                    closeViewer()
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        dragOffsetY = 0
                        onDragDismissProgress?(0)
                    }
                }
            }
    }
}

private struct PagerImagePage: View {
    let url: URL
    @Binding var isZoomed: Bool
    let onSingleTap: () -> Void

    @State private var fullImage: UIImage?
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack {
            if let fullImage {
                Image(uiImage: fullImage)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                let newScale = max(1.0, min(lastScale * value, 5.0))
                                scale = newScale
                                isZoomed = newScale > 1.05
                            }
                            .onEnded { _ in
                                lastScale = scale
                                isZoomed = scale > 1.05
                                if scale <= 1.05 {
                                    withAnimation(.spring()) {
                                        scale = 1.0
                                        lastScale = 1.0
                                        offset = .zero
                                        lastOffset = .zero
                                    }
                                    isZoomed = false
                                }
                            }
                    )
                    .simultaneousGesture(
                        scale > 1.05
                        ? DragGesture()
                            .onChanged { value in
                                offset = CGSize(
                                    width: lastOffset.width + value.translation.width,
                                    height: lastOffset.height + value.translation.height
                                )
                            }
                            .onEnded { _ in
                                lastOffset = offset
                            }
                        : nil
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring()) {
                            if scale > 1.05 {
                                scale = 1.0
                                lastScale = 1.0
                                offset = .zero
                                lastOffset = .zero
                                isZoomed = false
                            } else {
                                scale = 2.5
                                lastScale = 2.5
                                isZoomed = true
                            }
                        }
                    }
                    .onTapGesture(count: 1) {
                        onSingleTap()
                    }
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            guard fullImage == nil else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let loaded = ImageLoader.loadFullImage(url: url)
                DispatchQueue.main.async {
                    self.fullImage = loaded
                }
            }
        }
    }
}

private struct PagerVideoPage: View {
    let url: URL
    let isActive: Bool
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if isActive {
                startPlayer()
            }
        }
        .onChange(of: isActive) { active in
            if active {
                startPlayer()
            } else {
                player?.pause()
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    private func startPlayer() {
        if let player {
            player.play()
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let readableURL: URL
            if VaultManager.isEncryptedFile(url) {
                guard let decrypted = try? VaultManager.shared.decryptFileToTempURL(url, preferredExtension: "mp4") else {
                    return
                }
                readableURL = decrypted
            } else {
                readableURL = url
            }
            DispatchQueue.main.async {
                let p = AVPlayer(url: readableURL)
                self.player = p
                if self.isActive {
                    p.play()
                }
            }
        }
    }
}

// MARK: - Media Overview Grid Sheet

struct SessionMediaGridView: View {
    let session: ChatSession
    let onSelect: ([MediaItem], MediaItem, MediaViewAnchorStore) -> Void
    var onLocateInChat: ((MediaItem) -> Void)? = nil

    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部"
        case photos = "图片"
        case videos = "视频"
        var id: String { rawValue }
    }

    @EnvironmentObject private var db: DatabaseManager
    @Environment(\.dismiss) private var dismiss
    @State private var filter: Filter = .all
    @State private var items: [MediaItem] = []
    @State private var isLoading: Bool = true
    @State private var diagnostic: String = ""
    @State private var isSelecting: Bool = false
    @State private var selectedIds: Set<String> = []
    @State private var isSaving: Bool = false
    @State private var toastText: String?
    @State private var gridAnchorStore = MediaViewAnchorStore()

    private var filteredItems: [MediaItem] {
        let newestFirst = items.reversed()
        switch filter {
        case .all: return Array(newestFirst)
        case .photos: return newestFirst.filter { !$0.isVideo }
        case .videos: return newestFirst.filter { $0.isVideo }
        }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                VStack(spacing: 0) {
                    Picker("筛选", selection: $filter) {
                        ForEach(Filter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                    if isLoading {
                        Spacer()
                        ProgressView("正在加载图片和视频...")
                        Spacer()
                    } else if filteredItems.isEmpty {
                        Spacer()
                        VStack(spacing: 10) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 40))
                                .foregroundColor(.secondary)
                            Text("暂无媒体文件")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            if !diagnostic.isEmpty {
                                Text(diagnostic)
                                    .font(.caption2)
                                    .foregroundColor(.secondary.opacity(0.85))
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 28)
                            }
                        }
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 2) {
                                ForEach(filteredItems) { item in
                                    let isSelected = selectedIds.contains(item.id)
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay(
                                            Group {
                                                if item.isVideo {
                                                    VideoThumbnailView(url: item.url, iconSize: 32)
                                                } else {
                                                    AsyncThumbnailImage(url: item.url, maxPixelSize: 300)
                                                }
                                            }
                                        )
                                        .clipped()
                                        .overlay(alignment: .topTrailing) {
                                            if isSelecting {
                                                ZStack(alignment: .topTrailing) {
                                                    Color.black.opacity(isSelected ? 0.25 : 0.05)
                                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                        .font(.system(size: 22))
                                                        .foregroundColor(isSelected ? .accentColor : .white)
                                                        .background(Circle().fill(isSelected ? Color.white : Color.black.opacity(0.28)).padding(2))
                                                        .padding(6)
                                                }
                                                .allowsHitTesting(false)
                                            }
                                        }
                                        .background(
                                            MediaThumbnailAnchor(
                                                key: mediaFrameKey(localId: item.localId, serverId: item.serverId),
                                                store: gridAnchorStore
                                            )
                                        )
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            if isSelecting {
                                                toggleSelection(item.id)
                                            } else {
                                                onSelect(items, item, gridAnchorStore)
                                            }
                                        }
                                    .contextMenu {
                                        if let onLocateInChat {
                                            Button {
                                                dismiss()
                                                onLocateInChat(item)
                                            } label: {
                                                Label("定位到聊天位置", systemImage: "location.magnifyingglass")
                                            }
                                        }
                                        Button {
                                            saveSingle(item)
                                        } label: {
                                            Label("保存到图库", systemImage: "square.and.arrow.down")
                                        }
                                        Button {
                                            isSelecting = true
                                            selectedIds.insert(item.id)
                                        } label: {
                                            Label("多选", systemImage: "checkmark.circle")
                                        }
                                    }
                                }
                            }
                            Text("共 \(filteredItems.count) 项")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.vertical, 16)
                        }
                    }

                    if isSelecting {
                        HStack(spacing: 12) {
                            Button {
                                if selectedIds.count == filteredItems.count {
                                    selectedIds.removeAll()
                                } else {
                                    selectedIds = Set(filteredItems.map(\.id))
                                }
                            } label: {
                                Text(selectedIds.count == filteredItems.count && !filteredItems.isEmpty ? "取消全选" : "全选")
                                    .font(.subheadline)
                            }
                            Spacer()
                            Button {
                                saveSelected()
                            } label: {
                                if isSaving {
                                    ProgressView().scaleEffect(0.85)
                                } else {
                                    Label("保存到图库 (\(selectedIds.count))", systemImage: "square.and.arrow.down")
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(selectedIds.isEmpty || isSaving)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial)
                    }
                }

                if let toastText {
                    VStack {
                        Spacer()
                        Text(toastText)
                            .font(.footnote.weight(.medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.78), in: Capsule())
                            .padding(.bottom, isSelecting ? 72 : 28)
                    }
                    .transition(.opacity)
                }
            }
            .navigationTitle("\(session.title) · 媒体")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSelecting ? "完成" : "多选") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isSelecting.toggle()
                            if !isSelecting {
                                selectedIds.removeAll()
                            }
                        }
                    }
                    .disabled(filteredItems.isEmpty)
                }
            }
            .onAppear {
                loadMedia()
            }
        }
    }

    private func toggleSelection(_ id: String) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    private func showToast(_ msg: String) {
        withAnimation { toastText = msg }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation {
                if toastText == msg { toastText = nil }
            }
        }
    }

    private func saveSingle(_ item: MediaItem) {
        MediaSaver.save(url: item.url, isVideo: item.isVideo) { _, msg in
            showToast(msg)
        }
    }

    private func saveSelected() {
        let targets = filteredItems.filter { selectedIds.contains($0.id) }.map { (url: $0.url, isVideo: $0.isVideo) }
        guard !targets.isEmpty else { return }
        isSaving = true
        MediaSaver.saveBatch(items: targets) { okCount, failCount in
            isSaving = false
            isSelecting = false
            selectedIds.removeAll()
            if failCount == 0 {
                showToast("已保存 \(okCount) 项到图库")
            } else {
                showToast("成功 \(okCount) 项，失败 \(failCount) 项")
            }
        }
    }

    private func loadMedia() {
        isLoading = true
        db.fetchAllMediaWithDiagnostics(for: session) { loaded, diag in
            self.items = loaded
            self.diagnostic = diag
            self.isLoading = false
        }
    }
}

final class VoiceAudioManager: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingURL: URL?
    private var player: AVAudioPlayer?

    func toggle(url: URL) {
        if playingURL == url {
            stop()
            return
        }
        stop()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
                try AVAudioSession.sharedInstance().setActive(true)
                let p: AVAudioPlayer
                if VaultManager.isEncryptedFile(url) {
                    let data = try VaultManager.shared.decryptFileToData(url)
                    p = try AVAudioPlayer(data: data)
                } else {
                    p = try AVAudioPlayer(contentsOf: url)
                }
                p.delegate = self
                p.prepareToPlay()
                DispatchQueue.main.async {
                    p.play()
                    self.player = p
                    self.playingURL = url
                }
            } catch {
                DispatchQueue.main.async {
                    self.stop()
                }
            }
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playingURL = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.playingURL = nil
            self.player = nil
        }
    }
}


// MARK: - Zero-Overhead Thumbnail Anchor Store (UIKit Weak References, No PreferenceKey)

final class WeakViewBox {
    weak var view: UIView?
    init(_ view: UIView) { self.view = view }
}

final class MediaViewAnchorStore {
    private var boxes: [String: WeakViewBox] = [:]

    func register(_ view: UIView, for key: String) {
        boxes[key] = WeakViewBox(view)
    }

    func globalFrame(for key: String) -> CGRect? {
        guard let view = boxes[key]?.view, let window = view.window else { return nil }
        let frame = view.convert(view.bounds, to: window)
        guard frame.width > 4, frame.height > 4 else { return nil }
        // Only return frame if thumbnail intersects visible window
        return window.bounds.intersects(frame) ? frame : nil
    }
}

struct MediaThumbnailAnchor: UIViewRepresentable {
    let key: String
    let store: MediaViewAnchorStore

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        store.register(v, for: key)
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        store.register(uiView, for: key)
    }
}

// MARK: - Native UIKit Full-Screen Media Gallery (Photos-like Zoom, Low Memory, Zero Layout Shift)

final class NativeMediaGalleryController: UIViewController,
    UIPageViewControllerDataSource,
    UIPageViewControllerDelegate,
    UIGestureRecognizerDelegate
{
    private let items: [MediaItem]
    private var currentIndex: Int
    private let sourceFrameProvider: (MediaItem) -> CGRect?
    private let sourceCornerRadius: CGFloat
    private let onOpenOverview: (() -> Void)?

    private let backdropView = UIView()
    private let pageVC: UIPageViewController
    private let topBar = UIView()
    private let closeButton = UIButton(type: .system)
    private let counterLabel = UILabel()
    private let gridButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let dateContainer = UIView()
    private let dateLabel = UILabel()
    private let toastLabel = UILabel()

    private var heroImageView: UIImageView?
    private var panGesture: UIPanGestureRecognizer!
    private var isControlsVisible = true
    private var isAnimatingTransition = false
    private var isDismissing = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d HH:mm"
        return f
    }()

    static func present(
        items: [MediaItem],
        initialIndex: Int,
        sourceFrameProvider: @escaping (MediaItem) -> CGRect?,
        sourceCornerRadius: CGFloat = 18,
        onOpenOverview: (() -> Void)? = nil
    ) {
        guard !items.isEmpty,
              let topVC = findTopViewController() else { return }
        let clamped = max(0, min(initialIndex, items.count - 1))
        let gallery = NativeMediaGalleryController(
            items: items,
            initialIndex: clamped,
            sourceFrameProvider: sourceFrameProvider,
            sourceCornerRadius: sourceCornerRadius,
            onOpenOverview: onOpenOverview
        )
        gallery.modalPresentationStyle = .overFullScreen
        gallery.modalPresentationCapturesStatusBarAppearance = false
        topVC.present(gallery, animated: false)
    }

    private static func findTopViewController() -> UIViewController? {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            return nil
        }
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    init(
        items: [MediaItem],
        initialIndex: Int,
        sourceFrameProvider: @escaping (MediaItem) -> CGRect?,
        sourceCornerRadius: CGFloat = 18,
        onOpenOverview: (() -> Void)?
    ) {
        self.items = items
        self.currentIndex = initialIndex
        self.sourceFrameProvider = sourceFrameProvider
        self.sourceCornerRadius = sourceCornerRadius
        self.onOpenOverview = onOpenOverview
        self.pageVC = UIPageViewController(
            transitionStyle: .scroll,
            navigationOrientation: .horizontal,
            options: [.interPageSpacing: 16]
        )
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        // Backdrop fills edge-to-edge
        backdropView.backgroundColor = .black
        backdropView.alpha = 0
        backdropView.frame = view.bounds
        backdropView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdropView)

        // PageVC fills edge-to-edge with zero safe-area shifting
        addChild(pageVC)
        pageVC.view.frame = view.bounds
        pageVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pageVC.view.backgroundColor = .clear
        pageVC.view.isHidden = true
        pageVC.dataSource = self
        pageVC.delegate = self
        view.addSubview(pageVC.view)
        pageVC.didMove(toParent: self)

        if let initialPage = makePage(at: currentIndex) {
            pageVC.setViewControllers([initialPage], direction: .forward, animated: false)
        }

        setupOverlayChrome()
        updateChromeInfo()

        panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePullToDismiss(_:)))
        panGesture.delegate = self
        panGesture.maximumNumberOfTouches = 1
        view.addGestureRecognizer(panGesture)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !isAnimatingTransition, pageVC.view.isHidden else { return }
        runOpenTransition()
    }

    private func setupOverlayChrome() {
        // Top bar pinned strictly to safeAreaLayoutGuide (never overlaps status bar / Dynamic Island)
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.alpha = 0
        view.addSubview(topBar)

        configureCircleButton(closeButton, systemName: "xmark", action: #selector(didTapClose))
        configureCircleButton(gridButton, systemName: "square.grid.2x2", action: #selector(didTapGrid))
        configureCircleButton(saveButton, systemName: "square.and.arrow.down", action: #selector(didTapSave))
        gridButton.isHidden = (onOpenOverview == nil)

        counterLabel.translatesAutoresizingMaskIntoConstraints = false
        counterLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        counterLabel.textColor = UIColor.white.withAlphaComponent(0.92)
        counterLabel.textAlignment = .center

        let rightStack = UIStackView(arrangedSubviews: [gridButton, saveButton])
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.axis = .horizontal
        rightStack.spacing = 10

        topBar.addSubview(closeButton)
        topBar.addSubview(counterLabel)
        topBar.addSubview(rightStack)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            topBar.heightAnchor.constraint(equalToConstant: 42),

            closeButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            closeButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 40),
            closeButton.heightAnchor.constraint(equalToConstant: 40),

            counterLabel.centerXAnchor.constraint(equalTo: topBar.centerXAnchor),
            counterLabel.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            rightStack.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            rightStack.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            gridButton.widthAnchor.constraint(equalToConstant: 40),
            gridButton.heightAnchor.constraint(equalToConstant: 40),
            saveButton.widthAnchor.constraint(equalToConstant: 40),
            saveButton.heightAnchor.constraint(equalToConstant: 40)
        ])

        // Bottom date pill pinned to safeAreaLayoutGuide
        dateContainer.translatesAutoresizingMaskIntoConstraints = false
        dateContainer.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        dateContainer.layer.cornerRadius = 14
        dateContainer.layer.masksToBounds = true
        dateContainer.alpha = 0
        view.addSubview(dateContainer)

        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        dateLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        dateLabel.textColor = UIColor.white.withAlphaComponent(0.88)
        dateContainer.addSubview(dateLabel)

        NSLayoutConstraint.activate([
            dateContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            dateContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14),
            dateLabel.topAnchor.constraint(equalTo: dateContainer.topAnchor, constant: 6),
            dateLabel.bottomAnchor.constraint(equalTo: dateContainer.bottomAnchor, constant: -6),
            dateLabel.leadingAnchor.constraint(equalTo: dateContainer.leadingAnchor, constant: 12),
            dateLabel.trailingAnchor.constraint(equalTo: dateContainer.trailingAnchor, constant: -12)
        ])

        // Toast label
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastLabel.backgroundColor = UIColor.white.withAlphaComponent(0.24)
        toastLabel.textColor = .white
        toastLabel.font = .systemFont(ofSize: 13, weight: .medium)
        toastLabel.textAlignment = .center
        toastLabel.layer.cornerRadius = 16
        toastLabel.layer.masksToBounds = true
        toastLabel.alpha = 0
        view.addSubview(toastLabel)

        NSLayoutConstraint.activate([
            toastLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastLabel.bottomAnchor.constraint(equalTo: dateContainer.topAnchor, constant: -16),
            toastLabel.heightAnchor.constraint(equalToConstant: 32),
            toastLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 120)
        ])
    }

    private func configureCircleButton(_ button: UIButton, systemName: String, action: Selector) {
        button.translatesAutoresizingMaskIntoConstraints = false
        let config = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        button.setImage(UIImage(systemName: systemName, withConfiguration: config), for: .normal)
        button.tintColor = .white
        button.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        button.layer.cornerRadius = 20
        button.layer.masksToBounds = true
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func updateChromeInfo() {
        guard items.indices.contains(currentIndex) else { return }
        let item = items[currentIndex]
        counterLabel.text = "\(currentIndex + 1) / \(items.count)"
        dateLabel.text = Self.dateFormatter.string(from: item.date)
        saveButton.isHidden = item.isVideo
    }

    private func toggleControls() {
        isControlsVisible.toggle()
        let target: CGFloat = isControlsVisible ? 1 : 0
        UIView.animate(withDuration: 0.2) {
            self.topBar.alpha = target
            self.dateContainer.alpha = target
        }
    }

    // MARK: - Open / Close Native Zoom Transitions

    private func runOpenTransition() {
        guard items.indices.contains(currentIndex) else {
            dismiss(animated: false)
            return
        }
        isAnimatingTransition = true
        let item = items[currentIndex]
        let startFrame = sourceFrameProvider(item)
        let heroImg = ImageLoader.cachedThumbnail(url: item.url)

        guard let img = heroImg, let src = startFrame else {
            pageVC.view.isHidden = false
            pageVC.view.alpha = 0
            pageVC.view.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
            UIView.animate(withDuration: 0.26, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0.5) {
                self.backdropView.alpha = 1
                self.pageVC.view.alpha = 1
                self.pageVC.view.transform = .identity
                self.topBar.alpha = 1
                self.dateContainer.alpha = 1
            } completion: { _ in
                self.isAnimatingTransition = false
            }
            return
        }

        let targetFrame = AVMakeRect(aspectRatio: img.size, insideRect: view.bounds)
        let iv = UIImageView(image: img)
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.layer.cornerRadius = sourceCornerRadius
        iv.frame = src
        view.insertSubview(iv, aboveSubview: backdropView)
        heroImageView = iv

        UIView.animate(
            withDuration: 0.30,
            delay: 0,
            usingSpringWithDamping: 0.88,
            initialSpringVelocity: 0.25,
            options: [.curveEaseOut, .beginFromCurrentState]
        ) {
            self.backdropView.alpha = 1
            iv.frame = targetFrame
            iv.layer.cornerRadius = 0
            self.topBar.alpha = 1
            self.dateContainer.alpha = 1
        } completion: { _ in
            self.pageVC.view.isHidden = false
            iv.removeFromSuperview()
            self.heroImageView = nil
            self.isAnimatingTransition = false
        }
    }

    private func runDismissTransition(fromCurrentDragTransform currentTransform: CGAffineTransform = .identity, completion: (() -> Void)? = nil) {
        guard !isDismissing else { return }
        isDismissing = true
        isAnimatingTransition = true

        let item = items[currentIndex]
        let destFrame = sourceFrameProvider(item)
        let currentPageVC = pageVC.viewControllers?.first
        let currentDisplayedImg = (currentPageVC as? NativeImagePageController)?.displayedImage
            ?? ImageLoader.cachedThumbnail(url: item.url)

        if let img = currentDisplayedImg, let dst = destFrame {
            let fullFitRect = AVMakeRect(aspectRatio: img.size, insideRect: view.bounds)
            let iv = UIImageView(image: img)
            iv.contentMode = .scaleAspectFill
            iv.clipsToBounds = true
            iv.frame = fullFitRect
            iv.transform = currentTransform
            view.insertSubview(iv, aboveSubview: backdropView)

            pageVC.view.isHidden = true
            topBar.alpha = 0
            dateContainer.alpha = 0

            UIView.animate(
                withDuration: 0.26,
                delay: 0,
                usingSpringWithDamping: 0.92,
                initialSpringVelocity: 0.2,
                options: [.curveEaseOut, .beginFromCurrentState]
            ) {
                self.backdropView.alpha = 0
                iv.transform = .identity
                iv.frame = dst
                iv.layer.cornerRadius = self.sourceCornerRadius
            } completion: { _ in
                iv.removeFromSuperview()
                self.dismiss(animated: false, completion: completion)
            }
        } else {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
                self.backdropView.alpha = 0
                self.pageVC.view.alpha = 0
                self.pageVC.view.transform = currentTransform.scaledBy(x: 0.88, y: 0.88)
                self.topBar.alpha = 0
                self.dateContainer.alpha = 0
            } completion: { _ in
                self.dismiss(animated: false, completion: completion)
            }
        }
    }

    // MARK: - Actions

    @objc private func didTapClose() {
        runDismissTransition()
    }

    @objc private func didTapGrid() {
        let cb = onOpenOverview
        runDismissTransition {
            cb?()
        }
    }

    @objc private func didTapSave() {
        guard items.indices.contains(currentIndex) else { return }
        let item = items[currentIndex]
        guard !item.isVideo else { return }
        MediaSaver.save(url: item.url, isVideo: false) { [weak self] _, msg in
            self?.showToast(msg)
        }
    }

    private func showToast(_ text: String) {
        toastLabel.text = "  \(text)  "
        UIView.animate(withDuration: 0.2) { self.toastLabel.alpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            UIView.animate(withDuration: 0.25) { self?.toastLabel.alpha = 0 }
        }
    }

    // MARK: - Pull-down to Dismiss Gesture

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGesture, !isAnimatingTransition else { return false }
        if let imgPage = pageVC.viewControllers?.first as? NativeImagePageController, imgPage.isZoomedIn {
            return false
        }
        let vel = panGesture.velocity(in: view)
        return vel.y > 0 && vel.y > abs(vel.x) * 1.15
    }

    @objc private func handlePullToDismiss(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: view)
        let velocity = gesture.velocity(in: view)

        switch gesture.state {
        case .changed:
            let progress = min(1.0, max(0.0, translation.y / 280.0))
            let scale = max(0.58, 1.0 - progress * 0.36)
            pageVC.view.transform = CGAffineTransform(translationX: translation.x * 0.65, y: max(0, translation.y))
                .scaledBy(x: scale, y: scale)
            backdropView.alpha = max(0.12, 1.0 - progress * 0.85)
            topBar.alpha = isControlsVisible ? max(0, 1.0 - progress * 2.2) : 0
            dateContainer.alpha = isControlsVisible ? max(0, 1.0 - progress * 2.2) : 0

        case .ended, .cancelled:
            if translation.y > 95 || velocity.y > 600 {
                runDismissTransition(fromCurrentDragTransform: pageVC.view.transform)
            } else {
                UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.3) {
                    self.pageVC.view.transform = .identity
                    self.backdropView.alpha = 1
                    if self.isControlsVisible {
                        self.topBar.alpha = 1
                        self.dateContainer.alpha = 1
                    }
                }
            }

        default:
            break
        }
    }

    // MARK: - UIPageViewController DataSource & Delegate

    private func makePage(at index: Int) -> UIViewController? {
        guard items.indices.contains(index) else { return nil }
        let item = items[index]
        if item.isVideo {
            return NativeVideoPageController(index: index, url: item.url)
        } else {
            return NativeImagePageController(index: index, url: item.url) { [weak self] in
                self?.toggleControls()
            }
        }
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
        let idx = (viewController as? NativeGalleryPageIndex)?.pageIndex ?? 0
        return makePage(at: idx - 1)
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
        let idx = (viewController as? NativeGalleryPageIndex)?.pageIndex ?? 0
        return makePage(at: idx + 1)
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        guard completed, let vc = pageViewController.viewControllers?.first as? NativeGalleryPageIndex else { return }
        currentIndex = vc.pageIndex
        updateChromeInfo()
    }
}

private protocol NativeGalleryPageIndex: AnyObject {
    var pageIndex: Int { get }
}

private final class NativeImagePageController: UIViewController, UIScrollViewDelegate, NativeGalleryPageIndex {
    let pageIndex: Int
    private let url: URL
    private let onSingleTap: () -> Void

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var loadedImage: UIImage?

    var displayedImage: UIImage? { imageView.image ?? loadedImage }
    var isZoomedIn: Bool { scrollView.zoomScale > 1.05 }

    init(index: Int, url: URL, onSingleTap: @escaping () -> Void) {
        self.pageIndex = index
        self.url = url
        self.onSingleTap = onSingleTap
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 4.5
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = self
        view.addSubview(scrollView)

        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        scrollView.addSubview(imageView)

        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)

        // Show cached thumbnail immediately for zero-flicker open
        if let thumb = ImageLoader.cachedThumbnail(url: url) {
            applyImage(thumb)
        } else {
            spinner.startAnimating()
        }

        // Always decode full original image off the main thread and replace placeholder thumbnail
        let targetURL = url
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let img = ImageLoader.loadFullImage(url: targetURL)
            DispatchQueue.main.async {
                guard let self else { return }
                self.spinner.stopAnimating()
                if let img {
                    self.loadedImage = img
                    self.applyImage(img)
                    self.imageView.setNeedsDisplay()
                }
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if scrollView.zoomScale <= 1.01, let img = imageView.image {
            imageView.frame = AVMakeRect(aspectRatio: img.size, insideRect: view.bounds)
            scrollView.contentSize = view.bounds.size
        }
    }

    private func applyImage(_ img: UIImage) {
        imageView.image = img
        imageView.layer.contentsScale = UIScreen.main.scale
        if scrollView.zoomScale <= 1.01 {
            imageView.frame = AVMakeRect(aspectRatio: img.size, insideRect: view.bounds)
            scrollView.contentSize = view.bounds.size
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let offsetX = max(0, (scrollView.bounds.width - scrollView.contentSize.width) * 0.5)
        let offsetY = max(0, (scrollView.bounds.height - scrollView.contentSize.height) * 0.5)
        imageView.center = CGPoint(
            x: scrollView.contentSize.width * 0.5 + offsetX,
            y: scrollView.contentSize.height * 0.5 + offsetY
        )
    }

    @objc private func handleSingleTap() {
        onSingleTap()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if scrollView.zoomScale > 1.05 {
            scrollView.setZoomScale(1.0, animated: true)
        } else {
            let point = gesture.location(in: imageView)
            let targetScale: CGFloat = 2.5
            let w = scrollView.bounds.width / targetScale
            let h = scrollView.bounds.height / targetScale
            let rect = CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h)
            scrollView.zoom(to: rect, animated: true)
        }
    }
}

private final class NativeVideoPageController: UIViewController, NativeGalleryPageIndex {
    let pageIndex: Int
    private let url: URL
    private let playerVC = AVPlayerViewController()
    private var player: AVPlayer?
    private let spinner = UIActivityIndicatorView(style: .medium)

    init(index: Int, url: URL) {
        self.pageIndex = index
        self.url = url
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        player?.pause()
        player = nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        addChild(playerVC)
        playerVC.view.frame = view.bounds
        playerVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerVC.view.backgroundColor = .clear
        playerVC.showsPlaybackControls = true
        view.addSubview(playerVC.view)
        playerVC.didMove(toParent: self)

        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        spinner.startAnimating()

        let targetURL = url
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let readableURL: URL
            if VaultManager.isEncryptedFile(targetURL) {
                guard let decrypted = try? VaultManager.shared.decryptFileToTempURL(targetURL, preferredExtension: "mp4") else {
                    DispatchQueue.main.async { self?.spinner.stopAnimating() }
                    return
                }
                readableURL = decrypted
            } else {
                readableURL = targetURL
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.spinner.stopAnimating()
                let p = AVPlayer(url: readableURL)
                self.player = p
                self.playerVC.player = p
                p.play()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        player?.pause()
    }
}
