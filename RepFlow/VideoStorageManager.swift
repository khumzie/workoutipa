import Foundation
import AVFoundation
import Combine

enum VideoStorageError: LocalizedError {
    case supportDirectoryUnavailable, copyFailed
    var errorDescription: String? {
        switch self { case .supportDirectoryUnavailable: return "App support storage is unavailable."; case .copyFailed: return "The video could not be copied into RepFlow storage." }
    }
}

enum VideoStorageManager {
    static func directory() throws -> URL {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { throw VideoStorageError.supportDirectoryUnavailable }
        let folder = base.appendingPathComponent("RepFlow/Videos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues(); values.isExcludedFromBackup = false
        var mutable = folder; try? mutable.setResourceValues(values)
        return folder
    }

    @discardableResult static func importVideo(from source: URL) throws -> String {
        let scoped = source.startAccessingSecurityScopedResource(); defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let folder = try directory()
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
        let name = "\(UUID().uuidString).\(ext)"
        let destination = folder.appendingPathComponent(name)
        do { try FileManager.default.copyItem(at: source, to: destination) }
        catch { throw VideoStorageError.copyFailed }
        guard FileManager.default.fileExists(atPath: destination.path) else { throw VideoStorageError.copyFailed }
        return name
    }

    static func importBackupFile(filename: String, data: Data) throws {
        let folder = try directory()
        let safeName = URL(fileURLWithPath: filename).lastPathComponent
        guard safeName == filename, !safeName.isEmpty else { throw VideoStorageError.copyFailed }
        try data.write(to: folder.appendingPathComponent(safeName), options: .atomic)
    }

    static func backupFiles() throws -> [(String, Data)] {
        let folder = try directory()
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).map { ($0.lastPathComponent, try Data(contentsOf: $0)) }
    }

    static func url(for filename: String?) -> URL? {
        guard let filename, let directory = try? directory() else { return nil }
        let url = directory.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func delete(_ filename: String?) { guard let url = url(for: filename) else { return }; try? FileManager.default.removeItem(at: url) }
    static func size(of filename: String?) -> Int64 { guard let url = url(for: filename), let n = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return 0 }; return Int64(n) }
    static func totalSize() -> Int64 {
        guard let folder = try? directory(), let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    static func formatted(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

@MainActor final class LoopingVideoPlayer: ObservableObject {
    @Published private(set) var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    func load(_ filename: String?) {
        player?.pause(); looper = nil; player = nil
        guard let url = VideoStorageManager.url(for: filename) else { return }
        let item = AVPlayerItem(url: url); let queue = AVQueuePlayer()
        queue.isMuted = true; looper = AVPlayerLooper(player: queue, templateItem: item); player = queue; queue.play()
    }
    func play() { player?.play() }
    func pause() { player?.pause() }
}
