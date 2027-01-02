import SwiftUI
import AVFoundation

enum QuickNoteAudioPlayerStyle {
    case full
    case inline
}

@MainActor
final class QuickNoteAudioPlaybackCoordinator {
    static let shared = QuickNoteAudioPlaybackCoordinator()

    private var activePlayerID: UUID?
    private var stopActiveHandler: (@MainActor () -> Void)?
    private weak var recorderOwner: AnyObject?
    private var recorderID: UUID?
    private var stopActiveRecorderHandler: (@MainActor () -> Void)?
    private var isSessionActive = false
    private(set) var playbackError: String?

    init() {}

    var hasActiveRecorder: Bool { recorderOwner != nil }

    func registerActiveRecorder(owner: AnyObject, id: UUID, onStop: @escaping @MainActor () -> Void) {
        recorderOwner = owner
        recorderID = id
        stopActiveRecorderHandler = onStop
    }

    @discardableResult
    func clearActiveRecorder(id: UUID) -> Bool {
        guard recorderID == id else { return false }
        recorderOwner = nil
        recorderID = nil
        stopActiveRecorderHandler = nil
        return true
    }

    static func lostOutput(_ notification: Notification) -> Bool {
        let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        return reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
    }

    func stopAllPlayback() {
        guard let activePlayerID else { return }
        let previousStop = stopActiveHandler
        self.activePlayerID = nil
        self.stopActiveHandler = nil
        previousStop?()
        if isSessionActive {
            isSessionActive = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        _ = activePlayerID
    }

    @discardableResult
    func beginPlayback(id: UUID, onStop: @escaping @MainActor () -> Void) -> Bool {
        playbackError = nil
        if hasActiveRecorder { stopActiveRecorderHandler?() }
        guard !hasActiveRecorder else {
            playbackError = AppLocalization.string("audio_capture_busy")
            return false
        }
        if activePlayerID == id, isSessionActive { return true }
        recorderID = nil
        stopActiveRecorderHandler = nil
        if let activePlayerID, activePlayerID != id {
            let previousStop = stopActiveHandler
            self.activePlayerID = nil
            self.stopActiveHandler = nil
            previousStop?()
        }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            isSessionActive = true
        } catch {
            playbackError = error.localizedDescription
            isSessionActive = false
            return false
        }
        activePlayerID = id
        stopActiveHandler = onStop
        return isSessionActive
    }

    func endPlayback(id: UUID) {
        guard activePlayerID == id else { return }
        activePlayerID = nil
        stopActiveHandler = nil
        guard isSessionActive else { return }
        isSessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

struct QuickNoteAudioPlayer: View {
    let url: URL
    var style: QuickNoteAudioPlayerStyle = .full
    @State private var playerID = UUID()
    @State private var player: AVAudioPlayer?
    @State private var isPlaying = false
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var loadErrorMessage: String?
    @State private var timer: Timer?

    var body: some View {
        Group {
            switch style {
            case .full:
                fullPlayer
            case .inline:
                inlinePlayer
            }
        }
        .onAppear(perform: preparePlayer)
        .onChange(of: url) { _, _ in
            stopPlayback()
            preparePlayer()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notification in
            guard isPlaying, QuickNoteAudioPlaybackCoordinator.lostOutput(notification) else { return }
            pauseFromCoordinator()
            QuickNoteAudioPlaybackCoordinator.shared.endPlayback(id: playerID)
        }
        .onDisappear(perform: stopPlayback)
    }

    private var fullPlayer: some View {
        VStack(spacing: 16) {
            Image(systemName: "waveform.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(.appWarning)
            Slider(value: Binding(
                get: { currentTime },
                set: { seek(to: $0) }
            ), in: 0...max(duration, 1))
            HStack {
                Text(formatTime(currentTime))
                Spacer()
                Text(formatTime(duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            Button { togglePlay() } label: {
                Label(
                    isPlaying
                    ? AppLocalization.string("quick_note_attachment_pause_playback_button")
                    : AppLocalization.string("quick_note_attachment_play_audio_button"),
                    systemImage: isPlaying ? "pause.fill" : "play.fill"
                )
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.appProminent())
            if let loadErrorMessage {
                Text(loadErrorMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var inlinePlayer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Button {
                    AppHaptics.impact(.light)
                    togglePlay()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.appOnWarning)
                        .frame(width: 32, height: 32)
                        .background(Color.appWarning, in: Circle())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, -6)
                .padding(.vertical, -6)
                .accessibilityLabel(
                    isPlaying
                    ? AppLocalization.string("quick_note_attachment_pause_playback_button")
                    : AppLocalization.string("quick_note_attachment_play_audio_button")
                )

                Slider(value: Binding(
                    get: { currentTime },
                    set: { seek(to: $0) }
                ), in: 0...max(duration, 1))
                .tint(.appWarning)

                Text("\(formatTime(currentTime))/\(formatTime(duration))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 82, alignment: .trailing)
            }
            if let loadErrorMessage {
                Text(loadErrorMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func preparePlayer() {
        guard player == nil else { return }
        do {
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            player = audioPlayer
            loadErrorMessage = nil
            duration = Self.safeTime(audioPlayer.duration)
            currentTime = min(Self.safeTime(audioPlayer.currentTime), duration)
        } catch {
            player = nil
            loadErrorMessage = AppLocalization.string("无法加载该语音附件。")
        }
    }

    private func togglePlay() {
        preparePlayer()
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            stopTimer()
            QuickNoteAudioPlaybackCoordinator.shared.endPlayback(id: playerID)
            return
        }
        let activated = QuickNoteAudioPlaybackCoordinator.shared.beginPlayback(id: playerID) {
            pauseFromCoordinator()
        }
        guard activated, player.prepareToPlay(), player.play() else {
            loadErrorMessage = QuickNoteAudioPlaybackCoordinator.shared.playbackError ?? AppLocalization.string("无法加载该语音附件。")
            isPlaying = false
            QuickNoteAudioPlaybackCoordinator.shared.endPlayback(id: playerID)
            return
        }
        loadErrorMessage = nil
        isPlaying = true
        startTimer()
    }

    private func pauseFromCoordinator() {
        player?.pause()
        isPlaying = false
        stopTimer()
    }

    private func seek(to value: Double) {
        let safeValue = min(Self.safeTime(value), duration)
        player?.currentTime = safeValue
        currentTime = safeValue
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            Task { @MainActor in
                guard timer != nil, let player else { return }
                currentTime = min(Self.safeTime(player.currentTime), duration)
                if !player.isPlaying || player.currentTime >= player.duration {
                    isPlaying = false
                    currentTime = min(Self.safeTime(player.currentTime), duration)
                    stopTimer()
                    QuickNoteAudioPlaybackCoordinator.shared.endPlayback(id: playerID)
                    if player.currentTime >= player.duration {
                        player.currentTime = 0
                        currentTime = 0
                    }
                }
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func stopPlayback() {
        player?.stop()
        player = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        loadErrorMessage = nil
        stopTimer()
        QuickNoteAudioPlaybackCoordinator.shared.endPlayback(id: playerID)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0,
              let value = Int(exactly: seconds.rounded(.towardZero)) else { return "00:00" }
        return String(format: "%02lld:%02lld", Int64(value / 60), Int64(value % 60))
    }

    static func safeTime(_ seconds: Double) -> Double {
        guard seconds.isFinite, seconds >= 0,
              Int(exactly: seconds.rounded(.towardZero)) != nil else { return 0 }
        return seconds
    }
}
