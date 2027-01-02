import AVFoundation
import Foundation
import Observation
import Speech

enum QuickNoteSpeechAvailabilityStatus: Equatable, Sendable {
    case ready
    case unavailable
    case onDeviceModelRequired

    static func evaluate(isAvailable: Bool, supportsOnDeviceRecognition: Bool) -> Self {
        guard isAvailable else { return .unavailable }
        guard supportsOnDeviceRecognition else { return .onDeviceModelRequired }
        return .ready
    }
}

struct QuickNoteSpeechTranscriptAccumulator: Equatable, Sendable {
    private(set) var latestTranscript = ""
    private(set) var hasDelivered = false

    mutating func reset() {
        latestTranscript = ""
        hasDelivered = false
    }

    mutating func record(text: String?, isFinal: Bool) -> String? {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            latestTranscript = trimmed
        }
        guard isFinal, !hasDelivered, !latestTranscript.isEmpty else {
            return nil
        }
        hasDelivered = true
        return latestTranscript
    }

    mutating func flushPendingOnFinish() -> String? {
        guard !hasDelivered, !latestTranscript.isEmpty else {
            return nil
        }
        hasDelivered = true
        return latestTranscript
    }
}

enum QuickNoteDictationLocaleOption: String, CaseIterable, Identifiable {
    case auto
    case zhCN = "zh-CN"
    case zhTW = "zh-TW"
    case zhHK = "zh-HK"
    case enUS = "en-US"

    var id: String { rawValue }

    static var preferred: QuickNoteDictationLocaleOption {
        let raw = UserPreferencesStore.shared.string(
            UserPreferenceKeys.quickNoteDictationLocale,
            default: Self.auto.rawValue
        )
        return StringEnumFallback.value(raw, default: .auto)
    }

    var locale: Locale {
        switch self {
        case .auto: return AppLanguage.current.preferredLocale
        case .zhCN, .zhTW, .zhHK, .enUS: return Locale(identifier: rawValue)
        }
    }

    var displayName: String {
        switch self {
        case .auto: return AppLocalization.string("quick_note_dictation_locale_auto")
        case .zhCN: return AppLocalization.string("quick_note_dictation_locale_zh_cn")
        case .zhTW: return AppLocalization.string("quick_note_dictation_locale_zh_tw")
        case .zhHK: return AppLocalization.string("quick_note_dictation_locale_zh_hk")
        case .enUS: return AppLocalization.string("quick_note_dictation_locale_en_us")
        }
    }
}

@MainActor
@Observable
final class QuickNoteSpeechDictationController {
    private(set) var isDictating = false
    private(set) var needsSettingsGuidance = false
    var errorMessage: String?

    @ObservationIgnored
    private var audioEngine = AVAudioEngine()
    @ObservationIgnored
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored
    private var recognitionTask: SFSpeechRecognitionTask?
    @ObservationIgnored
    private var speechRecognizer: SFSpeechRecognizer?
    @ObservationIgnored
    private var startTask: Task<Void, Never>?
    @ObservationIgnored
    private var finalizeFallbackTask: Task<Void, Never>?
    @ObservationIgnored
    private var interruptionObservers: [NSObjectProtocol] = []
    private let recorderID = UUID()
    @ObservationIgnored
    private var hasInstalledTap = false
    private var isStarting = false
    private(set) var isFinishing = false
    var isBusy: Bool { isStarting || isFinishing || isDictating }
    @ObservationIgnored private var ownsSession = false
    @ObservationIgnored private var previousAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    @ObservationIgnored
    private var sessionToken: UInt64 = 0
    @ObservationIgnored
    private var activeTranscriptHandler: (@MainActor (String) -> Void)?
    @ObservationIgnored
    private var transcriptAccumulator = QuickNoteSpeechTranscriptAccumulator()

    isolated deinit {
        startTask?.cancel()
        finalizeFallbackTask?.cancel()
        stopAudioCapture()
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        cleanupAudioSessionAndObservers()
    }

    func finishImmediately() {
        deliverPendingTranscriptIfNeeded()
        stopDictation()
    }

    func requestPermissions(
        speech: @MainActor () async -> Bool = {
            await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        },
        microphone: @MainActor () async -> Bool = { await SystemQuickNoteAudioSessionController().requestRecordPermission() }
    ) async -> Bool {
        guard !Task.isCancelled else { return false }
        errorMessage = nil
        let speechGranted = await speech()
        guard !Task.isCancelled else { return false }
        guard speechGranted else {
            needsSettingsGuidance = true
            errorMessage = AppLocalization.string("quick_note_dictation_permission_denied")
            return false
        }
        let micGranted = await microphone()
        guard !Task.isCancelled else { return false }
        guard micGranted else {
            needsSettingsGuidance = true
            errorMessage = AppLocalization.string("请在系统设置中允许麦克风权限。")
            return false
        }
        needsSettingsGuidance = false
        return true
    }

    func toggleDictation(onTranscript: @escaping @MainActor (String) -> Void) {
        guard !isFinishing else { return }
        if isDictating {
            finishDictation()
        } else if isStarting {
            stopDictation()
        } else {
            sessionToken &+= 1
            let token = sessionToken
            isStarting = true
            startTask?.cancel()
            startTask = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled, token == self.sessionToken else { return }
                await self.startDictation(token: token, onTranscript: onTranscript)
            }
        }
    }

    func finishDictation() {
        guard isDictating else { return }
        isFinishing = true
        finalizeFallbackTask?.cancel()
        stopAudioCapture()
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        cleanupAudioSessionAndObservers()
        isDictating = false
        isStarting = false

        let token = sessionToken
        if let task = recognitionTask {
            task.finish()
            finalizeFallbackTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
                guard let self, self.sessionToken == token else { return }
                self.deliverPendingTranscriptIfNeeded()
                self.cleanupRecognitionResources()
            }
        } else {
            deliverPendingTranscriptIfNeeded()
            cleanupRecognitionResources()
        }
    }

    func stopDictation() {
        sessionToken &+= 1
        startTask?.cancel()
        startTask = nil
        isFinishing = false
        finalizeFallbackTask?.cancel()
        finalizeFallbackTask = nil
        isStarting = false
        isDictating = false
        activeTranscriptHandler = nil
        transcriptAccumulator.reset()
        stopAudioCapture()
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        cleanupAudioSessionAndObservers()
    }
}

private extension QuickNoteSpeechDictationController {
    func startDictation(token: UInt64, onTranscript: @escaping @MainActor (String) -> Void) async {
        defer { if token == sessionToken { isStarting = false } }

        guard await requestPermissions(), let recognizer = resolveOnDeviceRecognizer() else {
            return
        }

        guard token == sessionToken, !Task.isCancelled else { return }
        let coordinator = QuickNoteAudioPlaybackCoordinator.shared
        guard !coordinator.hasActiveRecorder else {
            errorMessage = AppLocalization.string("audio_capture_busy")
            return
        }
        coordinator.stopAllPlayback()
        ownsSession = true
        coordinator.registerActiveRecorder(owner: self, id: recorderID) { [weak self] in
            self?.finishImmediately()
        }
        audioEngine = AVAudioEngine()
        speechRecognizer = recognizer

        guard configureAudioSession(), let request = prepareOnDeviceCapture() else {
            cleanupRecognitionResources()
            return
        }

        transcriptAccumulator.reset()
        activeTranscriptHandler = onTranscript
        isDictating = true
        installInterruptionObserver()

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failure = error?.localizedDescription
            let hasError = failure != nil
            Task { @MainActor [weak self] in
                guard let self, self.sessionToken == token else { return }
                if let delivered = self.transcriptAccumulator.record(text: text, isFinal: isFinal) {
                    self.activeTranscriptHandler?(delivered)
                }
                if isFinal || hasError {
                    if hasError {
                        if !self.isFinishing { self.errorMessage = failure }
                        self.deliverPendingTranscriptIfNeeded()
                    }
                    self.cleanupRecognitionResources()
                }
            }
        }
    }

    func resolveOnDeviceRecognizer() -> SFSpeechRecognizer? {
        let locale = QuickNoteDictationLocaleOption.preferred.locale
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            needsSettingsGuidance = false
            errorMessage = AppLocalization.string("quick_note_dictation_unavailable")
            return nil
        }

        switch QuickNoteSpeechAvailabilityStatus.evaluate(
            isAvailable: recognizer.isAvailable,
            supportsOnDeviceRecognition: recognizer.supportsOnDeviceRecognition
        ) {
        case .ready:
            needsSettingsGuidance = false
            return recognizer
        case .unavailable:
            needsSettingsGuidance = false
            errorMessage = AppLocalization.string("quick_note_dictation_unavailable")
            return nil
        case .onDeviceModelRequired:
            needsSettingsGuidance = true
            errorMessage = AppLocalization.string("quick_note_dictation_on_device_required")
            return nil
        }
    }

    func configureAudioSession() -> Bool {
        do {
            let session = AVAudioSession.sharedInstance()
            previousAudio = (session.category, session.mode, session.categoryOptions)
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true)
            return true
        } catch {
            errorMessage = String(format: AppLocalization.string("录音会话启动失败：%@"), error.localizedDescription)
            return false
        }
    }

    func prepareOnDeviceCapture() -> SFSpeechAudioBufferRecognitionRequest? {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            errorMessage = AppLocalization.string("当前设备没有可用麦克风。请检查模拟器或设备的音频输入。")
            stopDictation()
            return nil
        }
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            request.append(buffer)
        }
        hasInstalledTap = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
            return request
        } catch {
            errorMessage = String(format: AppLocalization.string("录音会话启动失败：%@"), error.localizedDescription)
            stopDictation()
            return nil
        }
    }

    func deliverPendingTranscriptIfNeeded() {
        if let pending = transcriptAccumulator.flushPendingOnFinish() {
            activeTranscriptHandler?(pending)
        }
    }

    func stopAudioCapture() {
        if hasInstalledTap {
            audioEngine.inputNode.removeTap(onBus: 0)
            hasInstalledTap = false
        }
        if audioEngine.isRunning {
            audioEngine.stop()
        }
    }

    func cleanupRecognitionResources() {
        sessionToken &+= 1
        isStarting = false
        isFinishing = false
        finalizeFallbackTask?.cancel()
        finalizeFallbackTask = nil
        isDictating = false
        stopAudioCapture()
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        activeTranscriptHandler = nil
        cleanupAudioSessionAndObservers()
    }

    func installInterruptionObserver() {
        removeInterruptionObserver()
        let token = sessionToken
        let notifications: [(Notification.Name, AnyObject)] = [
            (AVAudioSession.interruptionNotification, AVAudioSession.sharedInstance()),
            (AVAudioSession.routeChangeNotification, AVAudioSession.sharedInstance()),
            (.AVAudioEngineConfigurationChange, audioEngine)
        ]
        for (name, object) in notifications {
            let observer = NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] notification in
                if notification.name == AVAudioSession.interruptionNotification {
                    let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                    guard rawType == AVAudioSession.InterruptionType.began.rawValue else { return }
                } else if notification.name == AVAudioSession.routeChangeNotification {
                    let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                    guard reason != AVAudioSession.RouteChangeReason.categoryChange.rawValue else { return }
                }
                Task { @MainActor [weak self] in
                    guard let self, self.sessionToken == token else { return }
                    self.finishDictation()
                }
            }
            interruptionObservers.append(observer)
        }
    }

    func removeInterruptionObserver() {
        for observer in interruptionObservers { NotificationCenter.default.removeObserver(observer) }
        interruptionObservers.removeAll()
    }

    func cleanupAudioSessionAndObservers() {
        removeInterruptionObserver()
        speechRecognizer = nil
        guard ownsSession else { return }
        ownsSession = false
        Self.releaseRecordingSession(id: recorderID, previousAudio: previousAudio)
        previousAudio = nil
    }

    static func releaseRecordingSession(
        id: UUID,
        previousAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    ) {
        guard QuickNoteAudioPlaybackCoordinator.shared.clearActiveRecorder(id: id) else { return }
        let audio = AVAudioSession.sharedInstance()
        guard let previousAudio, audio.category == .record, audio.mode == .measurement else { return }
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        try? audio.setCategory(previousAudio.0, mode: previousAudio.1, options: previousAudio.2)
    }
}
