import SwiftUI

struct WatermarkCameraToolView: View {
    @Environment(DataStore.self) private var store
    var initialProjectId: UUID?
    var autoOpenCameraOnAppear = false
    @State private var clearToken: UUID?
    @State private var settings: WatermarkCameraSettingsStore?

    init(initialProjectId: UUID? = nil, autoOpenCameraOnAppear: Bool = false) {
        self.initialProjectId = initialProjectId
        self.autoOpenCameraOnAppear = autoOpenCameraOnAppear
    }

    var body: some View {
        Group {
            if let settings, store.canEditBusinessData {
                let captures = WatermarkCameraCaptureStore.session(for: store)
                WatermarkCameraWorkspace(
                    settings: settings,
                    captures: captures,
                    initialProjectId: clearToken == nil ? initialProjectId : nil,
                    autoOpenCameraOnAppear: clearToken == nil && autoOpenCameraOnAppear
                )
                .id(ObjectIdentifier(captures))
            } else {
                // The initial migration can publish preference changes. Keep it out of body.
                ProgressView().task {
                    if settings == nil { settings = WatermarkCameraSettingsStore() }
                }
            }
        }
        .id(clearToken)
        .onReceive(NotificationCenter.default.publisher(for: WatermarkCameraSettingsStore.didClearNotification)) { _ in
            clearToken = UUID()
            settings = nil
        }
    }
}

extension WatermarkCameraWorkspace {
    func presentInfo(_ message: String) {
        presentToast(message, style: .success)
    }

    func presentBlockingError(_ message: String, settingsURL: URL? = nil) {
        alertTitle = AppLocalization.string("wm_camera_alert_cannot_continue_title")
        alertMessage = message
        alertSettingsURL = settingsURL
        showAlert = true
    }

    func presentToast(_ message: String, style: WatermarkToastStyle) {
        let toast = WatermarkToast(message: message, style: style)
        withAnimation {
            self.toast = toast
        }
        Task { @MainActor in
            guard await DebouncedTask.wait(for: .seconds(2)) else { return }
            guard self.toast?.id == toast.id else { return }
            withAnimation {
                self.toast = nil
            }
        }
    }

    var watermarkSettingsSummary: String {
        var parts = [settings.template.displayName]
        let section = settings.workSection.trimmingCharacters(in: .whitespacesAndNewlines)
        let loc = settings.locationText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !section.isEmpty {
            parts.append(section)
        } else if !loc.isEmpty {
            parts.append(loc)
        }
        let photographer = settings.photographer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !photographer.isEmpty {
            parts.append(photographer)
        }
        return parts.joined(separator: " · ")
    }

    var watermarkSettingsSummarySection: some View {
        Section {
            Button {
                showWatermarkSettings = true
            } label: {
                HStack(spacing: AppSpacing.normal) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.appPrimaryAction)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(AppLocalization.string("wm.settings.summaryTitle"))
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                        Text(watermarkSettingsSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: AppSpacing.tight)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("watermark-settings-open")
        }
    }

    var watermarkSettingsSheet: some View {
        NavigationStack {
            Form {
                WatermarkTemplateSection(templateRaw: binding(for: \.templateRaw))
                WatermarkInfoSection(
                    tag: binding(for: \.tag),
                    photographer: binding(for: \.photographer),
                    locationText: Binding(
                        get: { settings.locationText },
                        set: {
                            locationManager.cancelRequest()
                            settings.setManualLocation($0)
                        }
                    ),
                    locationStatusText: { date in locationStatus(at: date) },
                    isRequesting: locationManager.isRequesting,
                    requestLocation: locationManager.requestLocation
                )
                WatermarkEngineeringSection(
                    template: settings.template,
                    workSection: binding(for: \.workSection),
                    floor: binding(for: \.floor),
                    process: binding(for: \.process),
                    issueNumber: binding(for: \.issueNumber),
                    completedQuantity: binding(for: \.completedQuantity),
                    receiptNote: binding(for: \.receiptNote)
                )
                WatermarkStyleSection(style: binding(for: \.style))
                WatermarkCameraSettingsSection(
                    exportQuality: binding(for: \.exportQuality),
                    showGrid: binding(for: \.showGrid),
                    flashEnabled: binding(for: \.flashEnabled),
                    burstCount: binding(for: \.burstCount),
                    boundedBurstCount: settings.boundedBurstCount
                )
                WatermarkAutoSaveSection(
                    autoSaveToAlbum: binding(for: \.autoSaveToAlbum),
                    autoOpenLogDraft: binding(for: \.autoOpenLogDraft)
                )
            }
            .navigationTitle(AppLocalization.string("wm.settings.summaryTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("完成")) { showWatermarkSettings = false }
                }
            }
        }
    }

    func locationStatus(at now: Date) -> String {
        if locationManager.isRequesting { return locationManager.statusText }
        if let error = locationManager.requestError { return error + " " + settings.locationStatusText(at: now) }
        if !locationManager.statusText.isEmpty, locationManager.snapshot == nil { return locationManager.statusText }
        return settings.locationStatusText(at: now)
    }
}
