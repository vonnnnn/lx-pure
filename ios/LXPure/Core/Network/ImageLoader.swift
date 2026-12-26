import Foundation
import ImageIO
import UIKit

/// Appends lightweight CDN resize parameters for NetEase/QQ covers so list thumbnails
/// stay fast and memory-efficient.
func optimizeCoverUrlForSize(_ url: String?, isThumbnail: Bool) -> String? {
    guard let url else { return nil }
    let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let lower = trimmed.lowercased()
    guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return trimmed }

    // HD covers: player/lock-screen/backdrop use each platform's largest
    // verified original, never a thumbnail stretched up (mosaic).
    // Verified 2026-12-26 against live CDNs (see sizes below).
    if lower.contains("music.126.net") {
        // NetEase originals cap at 3000px; param=3000y3000 returns the same
        // 3000px as no-param but smaller (5.0MB vs 6.1MB on the test album).
        let dim = isThumbnail ? "400y400" : "3000y3000"
        if let r = trimmed.range(of: "param=\\d+y\\d+", options: [.regularExpression, .caseInsensitive]) {
            return trimmed.replacingCharacters(in: r, with: "param=\(dim)")
        }
        let sep = trimmed.contains("?") ? "&" : "?"
        return "\(trimmed)\(sep)param=\(dim)"
    }
    if lower.contains("y.gtimg.cn/music/photo_new/") {
        // QQ: T001/T002 R<size>x<size> are discrete buckets. 1500 is the
        // largest that exists (verified on 3 albums: 200, true 1500px, or
        // 1477px when the source itself is smaller); 1400/1600/1800/2000/
        // 3000 all 404. Thumb stays 500.
        let target = isThumbnail ? "500x500" : "1500x1500"
        if let r = trimmed.range(of: "R\\d+x\\d+", options: [.regularExpression, .caseInsensitive]) {
            return trimmed.replacingCharacters(in: r, with: "R\(target)")
        }
    }
    if lower.contains("douyinpic.com"),
       let resizeRange = trimmed.range(of: "-resize:\\d+:\\d+\\.png", options: [.regularExpression, .caseInsensitive]) {
        // Douyin resize serves true 3000px; requesting .jpeg instead of
        // .png keeps the same pixels at ~1/10 the bytes (0.47-0.57MB vs
        // 3.5-6.6MB verified). No-resize original 400s, so resize is required.
        // Thumbnails keep the original .png form unchanged.
        let replacement = isThumbnail ? "-resize:400:400.png" : "-resize:3000:3000.jpeg"
        return trimmed.replacingCharacters(in: resizeRange, with: replacement)
    }
    return trimmed
}

final class ImageMemoryCache: @unchecked Sendable {
    static let shared = ImageMemoryCache()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        // 40 MB: one full-size cover decoded at 2560px costs ~26 MB
        // (2560*2560*4); the old 24 MB cap would evict it immediately.
        c.totalCostLimit = 40 * 1024 * 1024
        c.countLimit = 180
        return c
    }()

    private let imageUrlCache: URLCache
    private let session: URLSession
    private let inFlightLock = NSLock()
    private var inFlightTasks: [String: (id: UUID, task: Task<UIImage?, Never>)] = [:]
    private var inFlightWaiters: [String: Int] = [:]

    private init() {
        let urlCache = URLCache(
            memoryCapacity: 8 * 1024 * 1024,
            diskCapacity: 64 * 1024 * 1024,
            diskPath: "LXPureImageCache"
        )
        self.imageUrlCache = urlCache
        let config = URLSessionConfiguration.default
        config.urlCache = urlCache
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 12
        self.session = URLSession(configuration: config)
    }

    func cachedImage(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func cachedImage(for urlString: String?, isThumbnail: Bool) -> UIImage? {
        guard let optimized = optimizeCoverUrlForSize(urlString, isThumbnail: isThumbnail) else {
            return nil
        }
        let cacheKey = isThumbnail ? "t:\(optimized)" : "f:\(optimized)"
        return cache.object(forKey: cacheKey as NSString)
    }

    /// Drops only in-memory decoded Bitmaps (called on RAM memory warnings without wiping disk cache).
    func clearMemory() {
        cache.removeAllObjects()
    }

    /// Drops both in-memory decoded Bitmaps and the 64 MB persistent disk cover cache (called by user "Clear Cache").
    func clearAll() {
        cache.removeAllObjects()
        imageUrlCache.removeAllCachedResponses()
    }

    func clear() {
        clearAll()
    }

    func diskCacheBytes() -> Int64 {
        Int64(imageUrlCache.currentDiskUsage)
    }

    func loadImage(from urlString: String?, isThumbnail: Bool) async -> UIImage? {
        guard let optimized = optimizeCoverUrlForSize(urlString, isThumbnail: isThumbnail) else {
            return nil
        }
        let cacheKey = isThumbnail ? "t:\(optimized)" : "f:\(optimized)"
        if let existing = cache.object(forKey: cacheKey as NSString) {
            return existing
        }

        // Full covers decode at up to 2560px (~26 MB RGBA): close to the
        // 3000px source and to full-screen lock-screen height, without the
        // ~36 MB a native 3000px decode would pin alongside the blurred
        // backdrop. 2048px (~17 MB) was rejected: immersive lock-screen
        // artwork fills the ~2800px-tall screen, where 2048 visibly upscales.
        let maxPixelSize = isThumbnail ? 480 : 2560
        if Task.isCancelled { return nil }

        // Coalesce concurrent requests with waiter-counted cancellation so rapid scrolling
        // cancels orphaned off-screen thumbnail downloads & decodes promptly.
        let (entryId, sharedTask): (UUID, Task<UIImage?, Never>) = {
            inFlightLock.lock()
            defer { inFlightLock.unlock() }
            if let running = inFlightTasks[cacheKey] {
                inFlightWaiters[cacheKey, default: 0] += 1
                return running
            }
            let newId = UUID()
            let created = Task.detached(priority: .utility) { [weak self] () -> UIImage? in
                guard let self else { return nil }
                defer {
                    self.inFlightLock.lock()
                    if self.inFlightTasks[cacheKey]?.id == newId {
                        self.inFlightTasks.removeValue(forKey: cacheKey)
                        self.inFlightWaiters.removeValue(forKey: cacheKey)
                    }
                    self.inFlightLock.unlock()
                }
                return await self.fetchAndDecode(optimized: optimized, cacheKey: cacheKey, maxPixelSize: maxPixelSize)
            }
            inFlightTasks[cacheKey] = (newId, created)
            inFlightWaiters[cacheKey] = 1
            return (newId, created)
        }()

        let releaseOnce = ImageWaiterReleaseFlag()
        let releaseWaiter: @Sendable () -> Void = { [weak self] in
            guard releaseOnce.claim(), let self else { return }
            let taskToCancel: Task<UIImage?, Never>? = {
                self.inFlightLock.lock()
                defer { self.inFlightLock.unlock() }
                guard self.inFlightTasks[cacheKey]?.id == entryId else { return nil }
                let remaining = max((self.inFlightWaiters[cacheKey] ?? 1) - 1, 0)
                if remaining == 0 {
                    self.inFlightWaiters.removeValue(forKey: cacheKey)
                    return self.inFlightTasks.removeValue(forKey: cacheKey)?.task
                } else {
                    self.inFlightWaiters[cacheKey] = remaining
                    return nil
                }
            }()
            taskToCancel?.cancel()
        }

        return await withTaskCancellationHandler {
            let result = await sharedTask.value
            releaseWaiter()
            return Task.isCancelled ? nil : result
        } onCancel: {
            releaseWaiter()
        }
    }

    private func fetchAndDecode(optimized: String, cacheKey: String, maxPixelSize: Int) async -> UIImage? {
        // Local file artwork support (with sandbox container-UUID rotation fallback for LocalArtwork)
        if optimized.hasPrefix("file://") || optimized.hasPrefix("/") {
            let fileUrl = Self.resolveLocalImageURL(optimized)
            if let data = try? Data(contentsOf: fileUrl),
               let img = Self.decodeDownsampledImage(from: data, maxPixelSize: maxPixelSize) {
                store(img, for: cacheKey)
                return img
            }
            return nil
        }

        guard let url = LxJsRuntime.parseLenientURL(optimized) else { return nil }
        var req = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 12)
        req.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await session.data(for: req),
              let httpResp = resp as? HTTPURLResponse,
              (200..<300).contains(httpResp.statusCode),
              let image = Self.decodeDownsampledImage(from: data, maxPixelSize: maxPixelSize) else {
            return nil
        }
        store(image, for: cacheKey)
        return image
    }

    private static func resolveLocalImageURL(_ raw: String) -> URL {
        let direct: URL
        if raw.hasPrefix("file://") {
            if let parsed = URL(string: raw) {
                direct = parsed
            } else {
                let stripped = String(raw.dropFirst("file://".count))
                direct = URL(fileURLWithPath: stripped.removingPercentEncoding ?? stripped)
            }
        } else {
            direct = URL(fileURLWithPath: raw)
        }
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        if direct.path.contains("/LocalArtwork/") {
            let reanchored = LocalMusicManager.sharedArtworkCacheDirectory
                .appendingPathComponent(direct.lastPathComponent)
            if FileManager.default.fileExists(atPath: reanchored.path) {
                return reanchored
            }
        }
        return direct
    }

    private static func decodeDownsampledImage(from data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return UIImage(data: data)
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }

    private func store(_ image: UIImage, for key: String) {
        let pixelW = image.cgImage?.width ?? Int(image.size.width * image.scale)
        let pixelH = image.cgImage?.height ?? Int(image.size.height * image.scale)
        let cost = max(pixelW * pixelH * 4, 1)
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }
}

private final class ImageWaiterReleaseFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if released { return false }
        released = true
        return true
    }
}
