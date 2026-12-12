import AppKit
import SwiftTerm
import SwiftUI

struct BrowserAgentTerminalPanel: View {
    @EnvironmentObject private var manager: BrowserAgentTerminalManager
    @Environment(\.theme) private var theme

    @State private var isShowingAddCustomCLI = false
    @State private var newCLITitle = ""
    @State private var newCLICommand = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.mutedForeground)

                Picker("Agent", selection: Binding(
                    get: { manager.selectedCLI },
                    set: { manager.selectCLI($0) }
                )) {
                    ForEach(manager.availableCLIs) { cli in
                        Text(cli.title).tag(cli)
                    }
                }
                .labelsHidden()
                .frame(minWidth: 90, maxWidth: 160)

                Button {
                    newCLITitle = ""
                    newCLICommand = ""
                    isShowingAddCustomCLI = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Add custom AI CLI")
                .popover(isPresented: $isShowingAddCustomCLI) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Add Custom CLI")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.foreground)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Name")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.mutedForeground)
                            TextField("e.g. Klaude Fast", text: $newCLITitle)
                                .textFieldStyle(.roundedBorder)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Command")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.mutedForeground)
                            TextField("e.g. klaude --fast", text: $newCLICommand)
                                .textFieldStyle(.roundedBorder)
                        }

                        HStack {
                            Button("Cancel") {
                                isShowingAddCustomCLI = false
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Spacer()

                            Button("Add") {
                                manager.addCustomCLI(title: newCLITitle, command: newCLICommand)
                                isShowingAddCustomCLI = false
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(newCLITitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                      newCLICommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(.top, 4)
                    }
                    .padding(14)
                    .frame(width: 240)
                }

                if !manager.selectedCLI.isBuiltIn {
                    Button {
                        manager.removeCustomCLI(manager.selectedCLI)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(.red.opacity(0.8))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Delete this custom CLI")
                }

                if manager.isProcessRunning, manager.terminalTitle != "NF Browser Agent" {
                    Text(manager.terminalTitle)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.mutedForeground)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 120, alignment: .leading)
                }

                Spacer(minLength: 4)

                if manager.isProcessRunning {
                    Button {
                        manager.stopCurrentSession()
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Stop the terminal session")
                } else if !manager.isStarting {
                    Button {
                        manager.startSelectedCLI()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Restart terminal session")
                }

                Button {
                    manager.togglePanel()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Hide the agent terminal")
            }
            .padding(.horizontal, 10)
            .frame(height: 42)
            .background(theme.subtleWindowBackgroundColor)

            if manager.selectedCLI.id == "antigravity" {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                    Text(googleAccountNote)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11))
                .foregroundStyle(theme.mutedForeground)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.subtleWindowBackgroundColor.opacity(0.75))
            }

            HStack(spacing: 6) {
                Image(systemName: "lock.open")
                Text("The selected CLI runs with your macOS user permissions and uses its own local sign-in.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 10))
            .foregroundStyle(theme.mutedForeground)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.subtleWindowBackgroundColor.opacity(0.55))

            if let error = manager.setupError {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }

            Group {
                if let terminal = manager.terminalView {
                    BrowserAgentTerminalHost(terminal: terminal)
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))

            HStack(spacing: 6) {
                Circle()
                    .fill(manager.browserBridge.isRunning ? Color.green : Color.gray)
                    .frame(width: 6, height: 6)
                Text(manager.statusMessage ?? "Sign-in and billing stay with the selected CLI")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Text(manager.setupError == nil ? "Browser skill ready" : "Skill unavailable")
                    .foregroundStyle(manager.setupError == nil ? theme.mutedForeground : .red)
            }
            .font(.system(size: 10))
            .padding(.horizontal, 11)
            .frame(height: 25)
            .background(theme.subtleWindowBackgroundColor)
        }
        .background(theme.background)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "terminal.fill")
                .font(.system(size: 22))
                .foregroundStyle(theme.mutedForeground)
            Text("Run your agent beside the page")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.foreground)
            Text(
                "NF Browser opens the CLI you already use. Its sign-in and account stay with that CLI. The ora-browser skill lets it read and control this browser's active tab."
            )
            .font(.system(size: 12))
            .foregroundStyle(theme.mutedForeground)
            .fixedSize(horizontal: false, vertical: true)
            Text("Select an agent above to start automatically. Choose Shell to run commands manually.")
                .font(.system(size: 11))
                .foregroundStyle(theme.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 340, alignment: .leading)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var googleAccountNote: String {
        "Google's terms restrict third-party apps from accessing Antigravity with personal accounts. Use an Enterprise account."
    }
}

private struct BrowserAgentTerminalHost: NSViewRepresentable {
    let terminal: LocalProcessTerminalView

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        terminal
    }

    func updateNSView(_ nsView: LocalProcessTerminalView, context: Context) {}
}
