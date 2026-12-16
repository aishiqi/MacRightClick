import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct OpenAppsTabView: View {
    @EnvironmentObject private var store: ConfigStore
    @State private var installed: Set<AppItem.ID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Table(store.config.apps) {
                TableColumn("Enabled") { item in
                    EnabledCell(enabled: $store.config.apps[item: item].enabled)
                }
                .width(ConfigTableWidth.enabled)
                TableColumn("Name") { item in
                    HStack(spacing: 8) {
                        AppRowIcon(item: item, installed: installed.contains(item.id))
                        Text(item.name)
                            .lineLimit(1)
                    }
                    .opacity(installed.contains(item.id) ? 1 : 0.7)
                }
                TableColumn("Identifier") { item in
                    Text(item.bundleIdentifiers.first ?? item.customPath ?? "")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                TableColumn("Status") { item in
                    if installed.contains(item.id) {
                        Text("Installed")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Not installed")
                            .foregroundStyle(.orange)
                    }
                }
                .width(min: 80, ideal: 90, max: 120)
                TableColumn("Main Menu") { item in
                    MainMenuCell(placement: $store.config.apps[item: item].placement)
                }
                .width(ConfigTableWidth.mainMenu)
                TableColumn("Delete") { item in
                    RemoveCell(isCustom: !item.isPreset) { store.removeApp(id: item.id) }
                }
                .width(ConfigTableWidth.remove)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .padding(.horizontal, 16)

            HStack {
                Button(action: addAppFromPanel) {
                    Label("Add app", systemImage: "plus")
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .onAppear(perform: refreshInstalled)
        .onChange(of: store.config.apps.map(\.id)) { refreshInstalled() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshInstalled()
        }
    }

    private func refreshInstalled() {
        AppLocator.invalidate()
        installed = Set(store.config.apps.filter(AppLocator.isInstalled).map(\.id))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Open Apps")
                .font(.title2.weight(.semibold))
            Text("Apps that are not installed stay listed here but stay hidden in Finder. Add any .app to the list.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    private func addAppFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        // Do not open the chosen .app with Bundle() — that reads Info.plist and
        // triggers “想访问其他App的数据”.
        let name = url.deletingPathExtension().lastPathComponent
        store.addApp(name: name, bundleIdentifier: nil, path: url.path)
        if let added = store.config.apps.last {
            IconProvider.invalidateMemory()
            _ = IconProvider.appIcon(for: added, size: IconProvider.rowSize)
        }
    }
}

/// Loads a flattened bitmap so SwiftUI does not get a multi-rep workspace icon
/// whose `size` was only adjusted in memory (those often draw blank).
private struct AppRowIcon: View {
    let item: AppItem
    let installed: Bool
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 20, height: 20)
            } else {
                Image(systemName: "app.dashed")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
        }
        .onAppear(perform: load)
        .onChange(of: installed) { load() }
    }

    private func load() {
        image = IconProvider.appIcon(for: item, size: IconProvider.rowSize)
    }
}
