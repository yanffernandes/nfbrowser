import SwiftUI

struct UpdateCard: View {
    enum Action {
        case confirm, dismiss, minimize, expand, retry
    }

    let phase: UpdatePhase
    let release: BrowserUpdate?
    let minimized: Bool
    let restartWarning: String?
    let action: (Action) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    private let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)

    var body: some View {
        Group {
            if minimized {
                Button { action(.expand) } label: {
                    HStack(spacing: 9) {
                        mark(size: 22)
                        Text(title).font(.callout.weight(.medium))
                        if let percent {
                            Text("\(percent)%").monospacedDigit().foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.up").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show update")
                .accessibilityLabel("Show update, \(title)")
            } else {
                VStack(alignment: .leading, spacing: 13) {
                    header
                    details
                    controls
                }
                .padding(15)
                .frame(width: 324, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background {
            shape.fill(.regularMaterial)
            shape.fill(Color(nsColor: .windowBackgroundColor).opacity(solid ? 1 : 0.86))
        }
        .overlay { shape.strokeBorder(.primary.opacity(0.12), lineWidth: 0.8).allowsHitTesting(false) }
        .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.12), radius: 12, y: 5)
        .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NFUpdateCard")
    }

    private func mark(size: CGFloat) -> some View {
        Image("NFLabColorLogo")
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(spacing: 11) {
            mark(size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 2)
            if phase == .checking || phase == .restarting {
                ProgressView().controlSize(.small)
            } else if let percent {
                Text("\(percent)%").font(.callout.weight(.medium)).monospacedDigit()
            }
            if phase != .restarting {
                let label = phase.canMinimize ? "Minimize update" : "Dismiss update"
                Button { action(phase.canMinimize ? .minimize : .dismiss) } label: {
                    Image(systemName: phase.canMinimize ? "minus" : "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 23, height: 23)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(label)
                .accessibilityLabel(label)
            }
        }
    }

    @ViewBuilder private var details: some View {
        switch phase {
        case .available:
            if let summary = release?.summary {
                Text(verbatim: summary).lineLimit(3).font(.callout)
            }
        case .downloading, .preparing:
            if let percent {
                GeometryReader { proxy in
                    Capsule().fill(.primary.opacity(0.1))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(Color(red: 0.93, green: 0.14, blue: 0.24))
                                .frame(width: proxy.size.width * CGFloat(percent) / 100)
                        }
                }
                .frame(height: 5)
                .accessibilityRepresentation {
                    ProgressView(value: Double(percent), total: 100)
                        .accessibilityLabel(title)
                }
            } else {
                ProgressView().progressViewStyle(.linear).accessibilityLabel(title)
            }
        case .ready:
            if let restartWarning {
                Label(restartWarning, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.primary).font(.callout)
            } else {
                Text("Save any unfinished forms. Your regular tabs will reopen after the restart.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private var controls: some View {
        switch phase {
        case .available, .downloading, .ready, .failed, .manual:
            HStack(spacing: 10) {
                if let url = release?.notesURL, phase != .ready {
                    Link(destination: url) {
                        HStack(spacing: 4) {
                            Text("What’s new")
                            Image(systemName: "arrow.up.right").font(.caption2.weight(.semibold))
                        }
                    }
                    .foregroundStyle(.secondary)
                } else if case .failed = phase {
                    releasesLink
                }
                Spacer(minLength: 0)
                switch phase {
                case let .manual(version):
                    Button("Later") { action(.dismiss) }.buttonStyle(.plain)
                    if let url = UpdateChannel.releasePage(for: version) {
                        Link("View Release ↗", destination: url).buttonStyle(.borderedProminent)
                    }
                case .available:
                    Button("Later") { action(.dismiss) }.buttonStyle(.plain)
                    primary("Update", symbol: "arrow.down.circle", action: .confirm)
                case .downloading:
                    Button("Cancel") { action(.dismiss) }.buttonStyle(.bordered)
                case .ready:
                    Button("Install on Quit") { action(.dismiss) }.buttonStyle(.plain)
                    primary("Restart Now", symbol: "arrow.clockwise", action: .confirm)
                case .failed:
                    primary("Try Again", symbol: "arrow.clockwise", action: .retry)
                default: EmptyView()
                }
            }
            .font(.callout)
        default: EmptyView()
        }
    }

    private var releasesLink: some View {
        Link("View Releases ↗", destination: UpdateChannel.releases)
    }

    private func primary(_ label: String, symbol: String, action intent: Action) -> some View {
        Button { action(intent) } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(label)
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 13)
            .frame(height: 30)
            .foregroundStyle(scheme == .dark ? Color.black : .white)
            .background(.primary, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var percent: Int? {
        switch phase {
        case let .preparing(value), let .downloading(value): value
        default: nil
        }
    }

    private var title: String {
        switch phase {
        case .idle: "NF Browser"
        case .checking: "Checking for updates…"
        case .unpublished: "No release available yet"
        case .current: "NF Browser is up to date"
        case let .manual(version): "NF Browser \(version) is available"
        case .available: "Update available"
        case .downloading: "Downloading update"
        case .preparing: "Preparing update"
        case .ready: "Ready to restart"
        case .restarting: "Restarting NF Browser…"
        case .failed: "Update interrupted"
        }
    }

    private var subtitle: String {
        switch phase {
        case .unpublished: return "There’s no public update package for NF Browser yet."
        case .manual: return "This development build requires a manual update. View the release on GitHub."
        case .checking: return "Looking for a stable release"
        case .current: return "No newer compatible release was found."
        case let .failed(message): return message
        default:
            guard let release else { return "NF Browser" }
            var detail = "NF Browser \(release.version)"
            if phase == .available, release.bytes > 0, let size = Int64(exactly: release.bytes) {
                detail += "  ·  " + ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            }
            return detail
        }
    }
}
