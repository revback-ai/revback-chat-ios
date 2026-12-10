import AVFoundation
import Foundation

/// Параметры и чистые правила записи голосовой диктовки в поле ввода (§1.17).
enum VoiceConfig {
    /// MIME-тип записи диктовки iOS: AAC в контейнере `.m4a` (`"audio/mp4"`, белый список `speech.rs` `AUDIO_TYPES`).
    static let mimeType = "audio/mp4"
    /// Предел длительности записи диктовки: 120 с (`2:00`), на нём запись останавливается сама (§1.17, `VOICE_MAX_MS`).
    static let maxSeconds = 120
    /// Предел длины текста в поле ввода (`widget.js:4850` `maxlength="4000"`, §1.17).
    static let maxDraftLength = 4_000
    /// Ключ в `Info.plist` хоста: без него кнопка микрофона скрыта, чтобы нажатие не уронило приложение (§1.17).
    static let microphoneUsageKey = "NSMicrophoneUsageDescription"

    /// Формат таймера полосы записи голоса `м:сс` (`0:00`, `0:01`, …, `2:00` — `widget.js` `tickVoice`, §1.17).
    static func formatTimer(_ elapsedSeconds: Int) -> String {
        let clamped = min(max(elapsedSeconds, 0), maxSeconds)
        let minutes = clamped / 60
        let seconds = clamped % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// Проверяет наличие непустой строки `NSMicrophoneUsageDescription` в `bundle` (по умолчанию `Bundle.main`, §1.17).
    static func isMicrophoneUsageDeclared(in bundle: Bundle = .main) -> Bool {
        guard let raw = bundle.object(forInfoDictionaryKey: microphoneUsageKey) as? String else {
            return false
        }
        return !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Обрезает текст поля до `maxDraftLength` кодовых единиц UTF-16 (`maxlength="4000"` в `widget.js`),
    /// не разрезая составные символы и суррогатные пары.
    static func capDraft(_ text: String, maxUtf16: Int = maxDraftLength) -> String {
        guard text.utf16.count > maxUtf16 else { return text }
        var used = 0
        var cut = text.startIndex
        for ch in text {
            let width = ch.utf16.count
            if used + width > maxUtf16 { break }
            used += width
            cut = text.index(after: cut)
        }
        return String(text[..<cut])
    }

    /// Срезает только хвостовые пробелы и переводы строк (`widget.js` `kept.replace(/\s+$/, "")`, §1.17).
    static func trimTrailingWhitespace(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex {
            let prev = text.index(before: end)
            if text[prev].isWhitespace || text[prev].isNewline {
                end = prev
            } else {
                break
            }
        }
        return String(text[..<end])
    }
}

/// Состояние системного разрешения на микрофон (§1.17).
enum VoicePermissionStatus: Equatable {
    case granted
    case denied
    case undetermined
}

/// Поставщик системного разрешения на микрофон (подменяется в тестах без системного диалога).
protocol VoicePermissionProviding {
    func permissionStatus() -> VoicePermissionStatus
    /// Результат доставляется на главном потоке.
    func requestPermission(_ completion: @escaping (Bool) -> Void)
}

/// Реальный поставщик разрешения поверх `AVAudioSession` / `AVAudioApplication`.
struct SystemVoicePermissionProvider: VoicePermissionProviding {

    func permissionStatus() -> VoicePermissionStatus {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return .granted
            case .denied: return .denied
            case .undetermined: return .undetermined
            @unknown default: return .denied
            }
        } else {
            switch AVAudioSession.sharedInstance().recordPermission {
            case .granted: return .granted
            case .denied: return .denied
            case .undetermined: return .undetermined
            @unknown default: return .denied
            }
        }
    }

    func requestPermission(_ completion: @escaping (Bool) -> Void) {
        let deliver: (Bool) -> Void = { granted in
            if Thread.isMainThread {
                completion(granted)
            } else {
                DispatchQueue.main.async { completion(granted) }
            }
        }
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission(completionHandler: deliver)
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission(deliver)
        }
    }
}

/// Абстракция записи голоса для диктовки в поле ввода (§1.17, подменяется в тестах без реального микрофона).
protocol VoiceRecording: AnyObject {
    /// Запускает запись во временный `.m4a`. `false` — рекордер не запустился (микрофон освобождён, файл удалён).
    func start() -> Bool
    /// Останавливает запись, читает байты, немедленно удаляет временный файл и освобождает микрофон.
    func stop() async -> Data?
    /// Немедленно обрывает запись, освобождает микрофон и удаляет временный файл без чтения байтов.
    func cancel()
}

/// Реальная iOS-реализация `VoiceRecording` поверх `AVAudioSession` + `AVAudioRecorder` (§1.17):
/// - формат: AAC в `.m4a` (`kAudioFormatMPEG4AAC`, `44_100 Hz`, 1 канал, MIME `"audio/mp4"`);
/// - временный файл в `FileManager.default.temporaryDirectory`;
/// - гарантированное удаление временного файла при сбое старта, при отмене и сразу после чтения байтов в `stop()`.
final class AVVoiceRecorder: NSObject, VoiceRecording {

    private let lock = NSLock()
    private var recorder: AVAudioRecorder?
    private var outputURL: URL?

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    func start() -> Bool {
        withLock {
            releaseLocked()
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("revback-voice-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
            ]
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
                try session.setActive(true)
                let audioRecorder = try AVAudioRecorder(url: url, settings: settings)
                guard audioRecorder.prepareToRecord(), audioRecorder.record() else {
                    audioRecorder.stop()
                    try? session.setActive(false, options: .notifyOthersOnDeactivation)
                    try? FileManager.default.removeItem(at: url)
                    return false
                }
                recorder = audioRecorder
                outputURL = url
                return true
            } catch {
                NSLog("[RevbackChatUI] диктовка: AVAudioRecorder не запустился: %@", error.localizedDescription)
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                try? FileManager.default.removeItem(at: url)
                return false
            }
        }
    }

    func stop() async -> Data? {
        let captured: (AVAudioRecorder, URL)? = withLock {
            guard let active = recorder, let url = outputURL else { return nil }
            recorder = nil
            outputURL = nil
            return (active, url)
        }
        guard let (active, url) = captured else { return nil }
        return await Task.detached(priority: .userInitiated) {
            defer {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                try? FileManager.default.removeItem(at: url)
            }
            active.stop()
            return try? Data(contentsOf: url)
        }.value
    }

    func cancel() {
        withLock { releaseLocked() }
    }

    private func releaseLocked() {
        let active = recorder
        let url = outputURL
        recorder = nil
        outputURL = nil
        if let active {
            active.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
