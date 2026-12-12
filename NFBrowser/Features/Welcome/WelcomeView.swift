import AppKit
import SwiftUI

struct WelcomeView: View {
    @ObservedObject var gate: WelcomeGate
    let tabManager: TabManager
    let historyManager: HistoryManager
    let window: NSWindow?
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var keyMonitor: Any?

    var body: some View {
        ZStack {
            theme.solidWindowBackgroundColor.ignoresSafeArea()
            Group {
                if gate.step == .hello {
                    WelcomeHello { Task { await performPrimary() } }
                } else {
                    WelcomeStepPage(
                        gate: gate,
                        tabManager: tabManager,
                        historyManager: historyManager,
                        window: window,
                        primary: { Task { await performPrimary() } }
                    )
                }
            }
            .id(gate.step)
            .transition(stepTransition)
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : InterfaceMotion.standard, value: gate.step)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Welcome")
        .onAppear {
            window?.makeFirstResponder(nil)
            installKeys()
            prepareSitesIfNeeded()
        }
        .onChange(of: window?.windowNumber) { _, _ in
            installKeys()
        }
        .onChange(of: gate.step) { _, _ in
            prepareSitesIfNeeded()
        }
        .onDisappear(perform: removeKeys)
    }

    private var stepTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let distance: CGFloat = gate.forward ? 24 : -24
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: distance)),
            removal: .opacity.combined(with: .offset(x: -distance))
        )
    }

    private func performPrimary() async {
        guard gate.claimPrimary() else { return }
        await WelcomeActions.primary(
            gate: gate,
            tabManager: tabManager,
            history: historyManager,
            window: window
        )
    }

    private func prepareSitesIfNeeded() {
        guard gate.step == .sites else { return }
        WelcomePins.prepare(gate: gate, tabManager: tabManager)
    }

    private func installKeys() {
        removeKeys()
        let host = window
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let host, event.window === host, !event.isARepeat else { return event }
            let blocked = event.modifierFlags.intersection([.command, .option, .control])
            guard blocked.isEmpty, !(host.firstResponder is NSText) else { return event }
            switch event.keyCode {
            case 36, 76:
                Task { @MainActor in await self.performPrimary() }
                return nil
            case 53:
                Task { @MainActor in self.gate.back() }
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeys() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }
}

@MainActor
enum WelcomeActions {
    static func primary(
        gate: WelcomeGate,
        tabManager: TabManager,
        history: HistoryManager,
        window: NSWindow?
    ) async {
        switch gate.step {
        case .hello:
            gate.go(.bring)
        case .bring:
            await WelcomeImport.advance(gate: gate, tabManager: tabManager, history: history, window: window)
        case .sites:
            WelcomePins.apply(gate: gate, tabManager: tabManager, history: history)
            gate.go(.ads)
        case .ads:
            WelcomeAds.apply(block: gate.blockAds, tabManager: tabManager)
            gate.go(.ready)
        case .ready:
            if gate.makeDefault {
                WelcomeAds.makeDefaultBrowser()
            }
            gate.finish()
        }
    }
}

enum WelcomeAds {
    @MainActor
    static func apply(block: Bool, tabManager: TabManager) {
        guard let containerID = tabManager.activeContainer?.id else { return }
        var settings = SettingsStore.shared.privacySettings(for: containerID)
        settings.adBlock.enabled = block
        SettingsStore.shared.setPrivacySettings(settings, for: containerID)
        SettingsStore.shared.notifySpacePrivacySettingsChanged(for: containerID)
        Task {
            await AdBlockService.shared.refreshSpace(containerId: containerID, reason: .settingsChanged)
        }
    }

    static func makeDefaultBrowser() {
        let app = Bundle.main.bundleURL
        for scheme in ["http", "https"] {
            NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme) { _ in }
        }
    }
}

private struct WelcomeHello: View {
    let start: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 22) {
            Text("Welcome to")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.secondary)
            Text("NF Browser")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(theme.foreground)
            Button("Get Started", action: start)
                .buttonStyle(.borderedProminent)
                .tint(theme.accent)
                .controlSize(.large)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct WelcomeStepPage: View {
    @ObservedObject var gate: WelcomeGate
    let tabManager: TabManager
    let historyManager: HistoryManager
    let window: NSWindow?
    let primary: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            progress
            Text(gate.step.title)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(theme.foreground)
                .padding(.top, 18)
            Text(gate.step.message)
                .font(.title3.weight(.regular))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            stepContent
                .padding(.top, 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            buttons
        }
        .padding(32)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(WelcomeStep.progress, id: \.self) { item in
                Circle()
                    .fill(item == gate.step ? theme.accent : theme.foreground.opacity(0.18))
                    .frame(width: 7, height: 7)
            }
        }
    }

    @ViewBuilder private var stepContent: some View {
        switch gate.step {
        case .hello:
            EmptyView()
        case .bring:
            WelcomeBringView(
                gate: gate,
                tabManager: tabManager,
                historyManager: historyManager,
                window: window
            )
        case .sites:
            WelcomeSitesView(gate: gate)
        case .ads:
            WelcomeAnswers(
                first: WelcomeAnswerModel(
                    title: "Block Ads",
                    detail: "Stops most ads and trackers in this space.",
                    recommended: true,
                    selected: gate.blockAds,
                    choose: { gate.blockAds = true }
                ),
                second: WelcomeAnswerModel(
                    title: "Show Ads",
                    detail: "Pages stay as the sites send them.",
                    recommended: false,
                    selected: !gate.blockAds,
                    choose: { gate.blockAds = false }
                )
            )
        case .ready:
            WelcomeAnswers(
                first: WelcomeAnswerModel(
                    title: "Set as Default",
                    detail: "Links from Mail, Messages and other apps open here.",
                    recommended: true,
                    selected: gate.makeDefault,
                    choose: { gate.makeDefault = true }
                ),
                second: WelcomeAnswerModel(
                    title: "Not Now",
                    detail: "Leave the current default browser as it is.",
                    recommended: false,
                    selected: !gate.makeDefault,
                    choose: { gate.makeDefault = false }
                )
            )
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button("Back") { gate.back() }
                .disabled(gate.isImporting)
            Spacer()
            if gate.step.showsSkip {
                Button("Skip") { gate.skip() }
                    .disabled(gate.isImporting)
            }
            Button(gate.primaryTitle, action: primary)
                .disabled(!gate.primaryEnabled)
                .buttonStyle(.borderedProminent)
                .tint(theme.accent)
        }
        .controlSize(.large)
    }
}

private struct WelcomeAnswerModel {
    let title: String
    let detail: String
    let recommended: Bool
    let selected: Bool
    let choose: () -> Void
}

private struct WelcomeAnswers: View {
    let first: WelcomeAnswerModel
    let second: WelcomeAnswerModel

    var body: some View {
        VStack(spacing: 8) {
            WelcomeAnswerButton(model: first)
            WelcomeAnswerButton(model: second)
        }
    }
}

private struct WelcomeAnswerButton: View {
    let model: WelcomeAnswerModel
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: model.choose) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: model.selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(model.selected ? theme.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(model.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(theme.foreground)
                        if model.recommended {
                            Text("Recommended")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(theme.accent)
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                        }
                    }
                    Text(model.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(model.selected ? theme.accent.opacity(0.14) : theme.sidebarField)
            .overlay(stroke)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.selected ? .isSelected : [])
    }

    private var stroke: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(model.selected ? theme.accent : theme.sidebarCardEdge, lineWidth: model.selected ? 1.5 : 1)
    }
}
