//
//  MenuContentView.swift
//  SuperMinimalTools
//

import SwiftUI
import AppKit

/// Dropdown shown when clicking the status bar item: live readouts, the
/// actions of the features that are on, and Settings. Every on/off choice
/// lives in SettingsView.
struct MenuContentView: View {
    var stats: SystemStatsStore
    @Bindable var updater: AppUpdater
    var clipboard: ClipboardHistory
    @Bindable var vietnamese: VietnameseInput
    var keepAwake: KeepAwake
    var torrents: TorrentStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @AppStorage("diskCleanerEnabled") private var diskCleanerEnabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            readouts
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

            Divider()
            KeepAwakeRow(keepAwake: keepAwake)

            if torrents.isEnabled {
                Divider()
                TorrentMenuRow(store: torrents) {
                    open("torrents")
                }
            }

            if diskCleanerEnabled || clipboard.isEnabled || vietnamese.isEnabled {
                Divider()
                VStack(spacing: 0) {
                    if vietnamese.isEnabled {
                        vietnameseRow
                    }
                    if clipboard.isEnabled {
                        MenuRow("Clipboard History…", systemImage: "list.clipboard", shortcut: "⌃⌘V") {
                            dismiss()
                            // After the dropdown is gone, or closing it takes focus from the panel.
                            Task { clipboard.showPanel() }
                        }
                    }
                    if diskCleanerEnabled {
                        MenuRow("Disk Cleaner…", systemImage: "externaldrive") {
                            open("disk-cleaner")
                        }
                    }
                }
            }

            Divider()

            if let version = updater.pendingVersion {
                Button("Update to \(version)…") {
                    dismiss()
                    updater.checkForUpdates()
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: 0) {
                MenuRow("Settings…", systemImage: "gearshape", shortcut: "⌘,") {
                    open("settings")
                }
                .keyboardShortcut(",")
                MenuRow("Quit SuperMinimalTools", systemImage: "power", shortcut: "⌘Q") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        }
        .padding(6)
        .frame(width: 250)
    }

    private var readouts: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
            ReadoutRow(
                title: "CPU", systemImage: "thermometer.medium", tint: .secondary,
                value: stats.cpuTemperature.map { "\(Int($0.rounded())) °C" } ?? "unavailable"
            )
            ReadoutRow(
                title: "Download", systemImage: "arrow.down", tint: .blue,
                value: ByteFormatting.rate(stats.bandwidth?.downloadBytesPerSecond ?? 0)
            )
            ReadoutRow(
                title: "Upload", systemImage: "arrow.up", tint: .red,
                value: ByteFormatting.rate(stats.bandwidth?.uploadBytesPerSecond ?? 0)
            )
        }
    }

    @ViewBuilder
    private var vietnameseRow: some View {
        if vietnamese.isTrusted {
            HStack(spacing: 8) {
                Image(systemName: "character.cursor.ibeam")
                    .frame(width: 16)
                    .foregroundStyle(.secondary)
                Text("Vietnamese")
                Spacer()
                Text("⌃⇧")
                    .foregroundStyle(.secondary)
                Toggle("Vietnamese", isOn: $vietnamese.isVietnamese)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        } else {
            MenuRow("Allow Accessibility Access…", systemImage: "exclamationmark.triangle") {
                dismiss()
                vietnamese.openAccessibilitySettings()
            }
        }
        if let name = vietnamese.conflictingAppName {
            Text("Quit \(name), or letters get marked twice.")
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
        }
    }

    private func open(_ windowID: String) {
        openWindow(id: windowID)
        NSApp.activate()
        dismiss()
    }
}

/// "Keep Screen On" switch, with how long to keep it on while it's off and
/// a countdown while it's on.
private struct KeepAwakeRow: View {
    var keepAwake: KeepAwake
    @AppStorage("keepAwakeMinutes") private var minutesText = "30"
    @AppStorage("keepAwakeForever") private var forever = false

    private var minutes: Int? {
        Int(minutesText).flatMap { $0 > 0 ? $0 : nil }
    }

    private var isOn: Binding<Bool> {
        Binding(
            get: { keepAwake.isActive },
            set: { $0 ? start() : keepAwake.stop() }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: keepAwake.isActive ? "sun.max.fill" : "sun.max")
                    .frame(width: 16)
                    .foregroundStyle(keepAwake.isActive ? .orange : .secondary)
                Text("Keep Screen On")
                Spacer()
                if keepAwake.isActive {
                    status
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Toggle("Keep Screen On", isOn: isOn)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .disabled(!keepAwake.isActive && !forever && minutes == nil)
            }
            if !keepAwake.isActive {
                HStack(spacing: 6) {
                    TextField("30", text: $minutesText)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 48)
                        .disabled(forever)
                        .onChange(of: minutesText) { _, new in
                            let digits = String(new.filter(\.isNumber).prefix(4))
                            if digits != new { minutesText = digits }
                        }
                        .onSubmit(start)
                    Text("minutes")
                        .foregroundStyle(forever ? .tertiary : .secondary)
                    Spacer()
                    Toggle("Forever", isOn: $forever)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                }
                .font(.callout)
                .padding(.leading, 24)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var status: some View {
        if let endDate = keepAwake.endDate {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(KeepAwake.remainingText(until: endDate, now: context.date))
            }
        } else {
            Text("∞")
        }
    }

    private func start() {
        if forever {
            keepAwake.start(minutes: nil)
        } else if let minutes {
            keepAwake.start(minutes: minutes)
        }
    }
}

private struct ReadoutRow: View {
    var title: String
    var systemImage: String
    var tint: Color
    var value: String

    var body: some View {
        GridRow {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(width: 16)
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
                .monospacedDigit()
                .gridColumnAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// What the torrents are doing; clicking it opens their window.
private struct TorrentMenuRow: View {
    var store: TorrentStore
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "arrow.down.circle")
                    .frame(width: 16)
                    .foregroundStyle(isHovered ? .white : .secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Torrents")
                    Text(status)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(isHovered ? .white.opacity(0.8) : .secondary)
                    if store.state == .running, let progress = store.summary.progress {
                        ProgressView(value: progress)
                            .controlSize(.small)
                            .tint(isHovered ? .white : .blue)
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(isHovered ? .white : .primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(isHovered ? Color.accentColor : .clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var status: String {
        switch store.state {
        case .off: "Off"
        case .starting: "Starting"
        case .running: store.summary.text
        case .failed: "Stopped. Click for details."
        }
    }
}

/// A button that looks and highlights like a menu item.
private struct MenuRow: View {
    var title: String
    var systemImage: String
    var shortcut: String?
    var action: () -> Void
    @State private var isHovered = false

    init(_ title: String, systemImage: String, shortcut: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .frame(width: 16)
                    .foregroundStyle(isHovered ? .white : .secondary)
                Text(title)
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .foregroundStyle(isHovered ? .white.opacity(0.8) : .secondary)
                }
            }
            .foregroundStyle(isHovered ? .white : .primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(isHovered ? Color.accentColor : .clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
