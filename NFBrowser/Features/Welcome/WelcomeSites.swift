import AppKit
import SwiftUI

struct WelcomeSite: Identifiable {
    let name: String
    let url: URL
    let bundleID: String?
    let onlyWithApp: Bool

    var id: String {
        name
    }

    var appIcon: NSImage? {
        guard let bundleID,
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return nil }
        return NSWorkspace.shared.icon(forFile: app.path)
    }
}

enum WelcomeSites {
    static func offered() -> [WelcomeSite] {
        let installed = all.filter { site in
            guard let bundleID = site.bundleID else { return false }
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        }
        let installedNames = Set(installed.map(\.name))
        let rest = all.filter { site in
            if site.onlyWithApp {
                return false
            }
            return !installedNames.contains(site.name)
        }
        return Array((installed + rest).prefix(12))
    }

    static func hostKey(_ url: URL) -> String? {
        guard var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") {
            host = String(host.dropFirst(4))
        }
        return host
    }

    private static let all: [WelcomeSite] = [
        site("Gmail", "https://mail.google.com"),
        site("Calendar", "https://calendar.google.com"),
        site("YouTube", "https://www.youtube.com"),
        site("Drive", "https://drive.google.com", "com.google.drivefs"),
        site("Notion", "https://www.notion.so", "notion.id"),
        site("ChatGPT", "https://chatgpt.com", "com.openai.chat"),
        site("Claude", "https://claude.ai", "com.anthropic.claudefordesktop"),
        site("Spotify", "https://open.spotify.com", "com.spotify.client"),
        site("Slack", "https://app.slack.com", "com.tinyspeck.slackmacgap"),
        site("Figma", "https://www.figma.com", "com.figma.Desktop"),
        site("GitHub", "https://github.com"),
        site("WhatsApp", "https://web.whatsapp.com", "net.whatsapp.WhatsApp", onlyWithApp: true),
        site("Discord", "https://discord.com/app", "com.hnc.Discord"),
        site("X", "https://x.com"),
        site("Instagram", "https://www.instagram.com")
    ]

    private static func site(
        _ name: String,
        _ page: String,
        _ bundleID: String? = nil,
        onlyWithApp: Bool = false
    ) -> WelcomeSite {
        WelcomeSite(
            name: name,
            url: URL(string: page) ?? URL(fileURLWithPath: "/"),
            bundleID: bundleID,
            onlyWithApp: onlyWithApp
        )
    }
}

enum WelcomePins {
    @MainActor
    static func prepare(gate: WelcomeGate, tabManager: TabManager) {
        guard !gate.sitesPrepared else { return }
        let offered = WelcomeSites.offered()
        let hosts = existingHosts(tabManager)
        gate.offeredSites = offered
        gate.pickedSites = Set(offered.compactMap { site in
            guard let key = WelcomeSites.hostKey(site.url), hosts.contains(key) else { return nil }
            return site.id
        })
        gate.sitesPrepared = true
    }

    /// New favorites are not focused and are not loaded, so the page under the welcome stays put.
    @MainActor
    static func apply(gate: WelcomeGate, tabManager: TabManager, history: HistoryManager) {
        let hosts = existingHosts(tabManager)
        let picked = gate.offeredSites.filter { gate.pickedSites.contains($0.id) }
        for site in picked {
            guard let key = WelcomeSites.hostKey(site.url), !hosts.contains(key) else { continue }
            guard let tab = tabManager.openTab(
                url: site.url,
                historyManager: history,
                focusAfterOpening: false,
                isPrivate: false
            ), tab.type != .fav else { continue }
            tabManager.toggleFavTab(tab)
        }
    }

    @MainActor
    private static func existingHosts(_ tabManager: TabManager) -> Set<String> {
        let tabs = tabManager.activeContainer?.tabs ?? []
        return Set(tabs.compactMap { tab in
            guard tab.type == .fav || tab.type == .pinned else { return nil }
            return WelcomeSites.hostKey(tab.url)
        })
    }
}

struct WelcomeSitesView: View {
    @ObservedObject var gate: WelcomeGate
    @Environment(\.theme) private var theme

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(gate.offeredSites) { site in
                siteTile(site)
            }
        }
    }

    private func siteTile(_ site: WelcomeSite) -> some View {
        let selected = gate.pickedSites.contains(site.id)
        return Button {
            gate.toggleSite(site.id)
        } label: {
            VStack(spacing: 6) {
                siteIcon(site)
                Text(site.name)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(theme.foreground)
            }
            .frame(maxWidth: .infinity, minHeight: 84)
            .background(selected ? theme.accent.opacity(0.16) : theme.sidebarField)
            .overlay(tileStroke(selected))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func siteIcon(_ site: WelcomeSite) -> some View {
        if let icon = site.appIcon {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 28, height: 28)
        } else {
            Text(String(site.name.prefix(1)))
                .font(.system(size: 15, weight: .medium))
                .frame(width: 28, height: 28)
                .background(theme.foreground.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    private func tileStroke(_ selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(selected ? theme.accent : Color.clear, lineWidth: 1.5)
    }
}
