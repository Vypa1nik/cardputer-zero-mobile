import ZeroKit
import SwiftUI

/// Refresh every ten seconds while the Zero tab is active.
struct StatusSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var info: SystemInfo?
    @State private var error: ZeroError?
    @State private var attempt = 0

    private struct Key: Equatable { let active: Bool, attempt: Int }

    var body: some View {
        Section("status.title") {
            if let error { ErrorBox(error: error) { attempt += 1 } }
            if let info { rows(info).opacity(error == nil ? 1 : 0.5) }
            if info == nil, error == nil { ProgressView("common.loading").frame(maxWidth: .infinity) }
        }
        .task(id: Key(active: model.tab == .zero && phase == .active, attempt: attempt)) {
            guard model.isCurrent, model.tab == .zero, phase == .active else { return }
            while !Task.isCancelled {
                do {
                    info = try await model.client.system()
                    error = nil
                } catch {
                    if Task.isCancelled { return }
                    self.error = ZeroError(error)
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    @ViewBuilder private func rows(_ s: SystemInfo) -> some View {
        if let percent = s.batteryPercent {
            let icon = s.charging ? "battery.100.bolt" : "battery.\((percent + 12) / 25 * 25)"
            row("status.battery", icon, battery(percent, s))
        }
        let temperature = s.tempC.formatted(.number.precision(.fractionLength(0)))
        row("status.temperature", "thermometer.medium", String.localizedStringWithFormat(String(localized: "status.celsius"), temperature))
        row("status.memory", "memorychip", String.localizedStringWithFormat(String(localized: "status.megabytes"), String(s.memAvailMB), String(s.memTotalMB)))
        row("status.disk", "internaldrive", String.localizedStringWithFormat(String(localized: "status.storage"), size(s.diskFree), size(s.diskTotal)))
        row("status.uptime", "clock", time(s.uptimeSec))
    }

    private func battery(_ percent: Int, _ info: SystemInfo) -> String {
        let level = (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)))
        if let seconds = info.batterySeconds {
            return String.localizedStringWithFormat(String(localized: "status.remaining"), level, time(seconds))
        }
        return info.charging ? String.localizedStringWithFormat(String(localized: "status.charging"), level) : level
    }

    private func row(_ name: LocalizedStringKey, _ icon: String, _ value: String) -> some View {
        LabeledContent { Text(value).monospacedDigit() } label: { Label(name, systemImage: icon) }
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func time(_ seconds: Int) -> String {
        let days = seconds / 86400, hours = seconds / 3600 % 24, minutes = seconds / 60 % 60
        if days > 0 { return String.localizedStringWithFormat(String(localized: "status.days"), String(days), String(hours)) }
        if hours > 0 { return String.localizedStringWithFormat(String(localized: "status.hours"), String(hours), String(minutes)) }
        return String.localizedStringWithFormat(String(localized: "status.minutes"), String(minutes))
    }
}
