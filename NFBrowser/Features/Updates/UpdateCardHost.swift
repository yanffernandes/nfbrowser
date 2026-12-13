import SwiftUI

extension FocusedValues {
    @Entry var hostsUpdateCard: Bool?
}

struct UpdateCardHost: View {
    var browser = false
    var isPrivate = false
    @State private var window: NSWindow?
    @State private var isKey = false
    @State private var automatic = SettingsStore.shared.autoUpdateEnabled
    @ObservedObject private var updates = UpdateService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canSchedule: Bool {
        browser && isKey && !isPrivate && automatic
    }

    private var isVisible: Bool {
        isKey && updates.shouldShowCard(inPrivateWindow: isPrivate)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear.frame(width: 0, height: 0).allowsHitTesting(false)
            if isVisible {
                UpdateCard(
                    phase: updates.phase, release: updates.release, minimized: updates.isMinimized,
                    restartWarning: updates.restartWarning, action: handle
                )
                .padding(18)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isVisible)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: updates.isMinimized)
        .background(WindowReader(window: $window))
        .focusedSceneValue(\.hostsUpdateCard, true)
        .onChange(of: window, initial: true) { _, value in isKey = value?.isKeyWindow == true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            isKey = note.object as? NSWindow === window
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if note.object as? NSWindow === window {
                isKey = false
            }
        }
        .onReceive(SettingsStore.shared.$autoUpdateEnabled) { automatic = $0 }
        .task(id: canSchedule) {
            guard canSchedule else { return }
            do {
                try await Task.sleep(for: .seconds(8))
                while !Task.isCancelled {
                    updates.checkForUpdates(inBackground: true)
                    try await Task.sleep(for: .seconds(UpdateService.interval))
                }
            } catch { /* Window lost focus or automatic checks were disabled. */ }
        }
    }

    private func handle(_ action: UpdateCard.Action) {
        switch action {
        case .confirm: updates.performAction()
        case .dismiss: updates.dismiss()
        case .minimize: updates.minimize(true)
        case .expand: updates.minimize(false)
        case .retry: updates.checkForUpdates()
        }
    }
}

struct UpdateSettings: View {
    @ObservedObject private var updates = UpdateService.shared
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        HStack {
            Toggle("Automatically check for updates", isOn: $settings.autoUpdateEnabled)
            Spacer()
            Button(updates.phase.isBusy ? "Show Update" : "Check Now") {
                updates.checkForUpdates()
            }
        }
        Text("Checks GitHub twice a day in regular windows. You choose when to download and restart.")
            .font(.caption)
            .foregroundStyle(.secondary)
        if let date = updates.lastCheck {
            Text("Last checked \(date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
