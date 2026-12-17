import Core
import AVFoundation
import CryptoKit
import Foundation

/// Сэмплы приложения: в памяти (SampleData по ключу) и на диске — Application Support/Samples/<ключ>.caf
/// (float32, 48 кГц; проекты ссылаются на ключ — S9). Ключ — по содержимому файла (SHA-256), сэмпл хранится один раз.
/// Декодирование — вне основного потока; регистрация и снимки — в основном.
public final class SampleStore {
    public private(set) var samples: [String: SampleData] = [:]
    public let dir: URL

    public init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        dir = base.appendingPathComponent("Samples", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// Загруженный файл: ключ, имя, данные, высота (только для индикации).
    public struct Loaded {
        public let key: String
        public let name: String
        public let data: SampleData
        public let root: Int?
    }

    public func data(_ key: String) -> SampleData? {
        return samples[key]
    }

    /// Зарегистрировать (основной поток).
    public func add(_ key: String, _ data: SampleData) {
        samples[key] = data
    }

    /// Сэмпл из файла «Файлов» — аудио или видео (8.11): аудио читается AVAudioFile; видео — звуковая дорожка
    /// (AVAssetExportSession, M4A во временный файл), дальше как аудио: 48 кГц float32, своя копия .caf, нота.
    /// Ключ — по байтам исходного файла (файл отображается в память, не читается целиком). Без звука — nil.
    public static func decodeMedia(_ url: URL, dir: URL) async -> Loaded? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let bytes = try? Data(contentsOf: url, options: .alwaysMapped), !bytes.isEmpty else { return nil }
        let key = SampleStore.key(bytes)
        let name = url.lastPathComponent
        let dest = dir.appendingPathComponent("\(key).caf")
        if let file = try? AVAudioFile(forReading: dest), let data = read(file) {
            return Loaded(key: key, name: name, data: data, root: PitchDetect.root(data))
        }
        if let file = try? AVAudioFile(forReading: url), let data = read(file) {
            write(data, to: dest)
            return Loaded(key: key, name: name, data: data, root: PitchDetect.root(data))
        }
        guard let data = await videoSound(url, key: key) else { return nil }
        write(data, to: dest)
        return Loaded(key: key, name: name, data: data, root: PitchDetect.root(data))
    }

    /// Звуковая дорожка видео (8.11): AVAssetExportSession — M4A во временный файл, затем как аудио. Без звука — nil.
    static func videoSound(_ url: URL, key: String) async -> SampleData? {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
              let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return nil }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("video-\(key).m4a")
        try? FileManager.default.removeItem(at: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try await session.export(to: tmp, as: .m4a)
        } catch {
            return nil
        }
        guard let file = try? AVAudioFile(forReading: tmp) else { return nil }
        return read(file)
    }

    /// Аудио из архива (S11c) и IMPORT библиотеки: байты файла name — как файл из «Файлов» (ключ по байтам, копия
    /// .caf); видео — его звуковая дорожка (8.11, videoSound); без звука — nil.
    public static func decode(bytes: Data, name: String, dir: URL) async -> Loaded? {
        if bytes.isEmpty { return nil }
        let key = SampleStore.key(bytes)
        let dest = dir.appendingPathComponent("\(key).caf")
        if let file = try? AVAudioFile(forReading: dest), let data = read(file) {
            return Loaded(key: key, name: name, data: data, root: PitchDetect.root(data))
        }
        let ext: String = (name as NSString).pathExtension.isEmpty ? "wav" : (name as NSString).pathExtension
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("unzip-\(key).\(ext)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (try? bytes.write(to: tmp, options: .atomic)) != nil else { return nil }
        var sound: SampleData? = nil
        if let file = try? AVAudioFile(forReading: tmp) { sound = read(file) }
        if sound == nil { sound = await videoSound(tmp, key: key) }
        guard let data = sound else { return nil }
        write(data, to: dest)
        return Loaded(key: key, name: name, data: data, root: PitchDetect.root(data))
    }

    /// EXPORT (S11c): сэмпл — WAV 32-бит float 48 кГц (своя копия; исходный файл не хранится); нет — nil.
    public static func wav(key: String, dir: URL, cached: SampleData?) -> Data? {
        guard let d = cached ?? read(key: key, dir: dir) else { return nil }
        let l = Array(UnsafeBufferPointer(start: d.left, count: d.frames))
        let r: [Float]? = d.channels == 2 ? Array(UnsafeBufferPointer(start: d.right, count: d.frames)) : nil
        return WavFile.float32(left: l, right: r)
    }

    /// Сэмпл проекта с диска по ключу (S9b); нет файла — nil (дорожка без звука).
    public static func read(key: String, dir: URL) -> SampleData? {
        let url = dir.appendingPathComponent("\(key).caf")
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        return read(file)
    }

    /// Сэмпл из файла проекта .jambo (S11a): байты своей копии .caf — в
    /// Samples/<ключ>.caf. Уже лежит — не трогается. Ключ — только буквы и цифры (имя файла), иначе false.
    public static func importPacked(_ s: PackSample, dir: URL) -> Bool {
        if s.key.isEmpty || !s.key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) { return false }
        let dest = dir.appendingPathComponent("\(s.key).caf")
        if let file = try? AVAudioFile(forReading: dest), file.length > 0 { return true }
        // AVAudioFile читает только файл: байты — во временный файл с расширением исходного.
        let ext: String = (s.name as NSString).pathExtension.isEmpty ? "wav" : (s.name as NSString).pathExtension
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(s.key).\(ext)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (try? s.bytes.write(to: tmp, options: .atomic)) != nil,
              let file = try? AVAudioFile(forReading: tmp), let data = read(file) else { return false }
        write(data, to: dest)
        return true
    }

    /// Байты своей копии сэмпла (Samples/<ключ>.caf) для EXPORT; нет файла — nil.
    public static func packed(key: String, dir: URL) -> Data? {
        return try? Data(contentsOf: dir.appendingPathComponent("\(key).caf"))
    }

    /// Отредактированная копия (TRIM, NORMALIZE, MONO): ключ по её отсчётам, копия на диске.
    public static func store(_ data: SampleData, dir: URL) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(bytes: data.left, count: data.frames * 4))
        if data.channels == 2 { hasher.update(data: Data(bytes: data.right, count: data.frames * 4)) }
        let key = hex(hasher.finalize())
        write(data, to: dir.appendingPathComponent("\(key).caf"))
        return key
    }

    public static func key(_ bytes: Data) -> String {
        return hex(SHA256.hash(data: bytes))
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        let s: String = digest.map { String(format: "%02x", $0) }.joined()
        return String(s.prefix(24))
    }

    /// Файл → float32 48 кГц, не больше двух каналов.
    static func read(_ file: AVAudioFile) -> SampleData? {
        let src = file.processingFormat
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0, let input = AVAudioPCMBuffer(pcmFormat: src, frameCapacity: frames) else { return nil }
        do { try file.read(into: input) } catch { return nil }
        let buffer: AVAudioPCMBuffer
        if src.sampleRate == AudioCore.sampleRate && src.commonFormat == .pcmFormatFloat32 && !src.isInterleaved {
            buffer = input
        } else {
            guard let converted = convert(input) else { return nil }
            buffer = converted
        }
        guard let ch = buffer.floatChannelData else { return nil }
        let n = Int(buffer.frameLength)
        if n == 0 { return nil }
        let l = Array(UnsafeBufferPointer(start: ch[0], count: n))
        let r: [Float]? = buffer.format.channelCount >= 2 ? Array(UnsafeBufferPointer(start: ch[1], count: n)) : nil
        return SampleData(left: l, right: r)
    }

    private static func convert(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let src = input.format
        let channels: AVAudioChannelCount = min(2, max(1, src.channelCount))
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioCore.sampleRate,
                                      channels: channels, interleaved: false),
              let conv = AVAudioConverter(from: src, to: fmt) else { return nil }
        conv.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        let ratio: Double = AudioCore.sampleRate / src.sampleRate
        let cap = AVAudioFrameCount(Double(input.frameLength) * ratio) + 4096
        guard let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: cap) else { return nil }
        let fed = FeedFlag()
        var error: NSError?
        let status = conv.convert(to: out, error: &error) { _, state in
            if fed.done {
                state.pointee = .endOfStream
                return nil
            }
            fed.done = true
            state.pointee = .haveData
            return input
        }
        if status == .error { return nil }
        return out
    }

    /// Записать float32 48 кГц (CAF).
    static func write(_ data: SampleData, to url: URL) {
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioCore.sampleRate,
                                      channels: AVAudioChannelCount(data.channels), interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(data.frames)),
              let ch = buf.floatChannelData else { return }
        buf.frameLength = AVAudioFrameCount(data.frames)
        ch[0].update(from: data.left, count: data.frames)
        if data.channels == 2 { ch[1].update(from: data.right, count: data.frames) }
        guard let file = try? AVAudioFile(forWriting: url, settings: fmt.settings, commonFormat: .pcmFormatFloat32,
                                          interleaved: false) else { return }
        try? file.write(from: buf)
    }
}

/// Вход конвертера отдан (блок входа — @Sendable: флаг в классе, а не в захваченной переменной).
final class FeedFlag: @unchecked Sendable {
    var done = false
}
