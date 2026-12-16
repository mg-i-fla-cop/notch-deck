import AppKit
import SwiftUI

/// Files dropped on the panel, waiting to be shared or dragged elsewhere. Kept in memory only.
@MainActor
final class Shelf: NSObject, ObservableObject, NSSharingServiceDelegate, NSSharingServicePickerDelegate {
    @Published private(set) var files: [URL] = []
    @Published var selected: Set<URL> = []
    /// True while a sharing window (AirDrop, Mail…) is on screen, so the panel stays open behind it.
    @Published private(set) var busy = false { didSet { onBusy?(busy) } }
    /// Lets the panel step down below the sharing and file windows while they are open.
    var onBusy: ((Bool) -> Void)?
    private var service: NSSharingService?

    /// The selected files, or all of them when nothing is selected.
    var targets: [URL] { selected.isEmpty ? files : files.filter(selected.contains) }

    func add(_ urls: [URL]) {
        for url in urls where url.isFileURL && !files.contains(url) { files.append(url) }
    }

    func remove(_ url: URL) {
        files.removeAll { $0 == url }
        selected.remove(url)
    }

    func clear() {
        files = []
        selected = []
    }

    func toggle(_ url: URL) {
        if selected.contains(url) { selected.remove(url) } else { selected.insert(url) }
    }

    func selectAll() { selected = selected.count == files.count ? [] : Set(files) }

    func canShare(_ name: NSSharingService.Name) -> Bool {
        !targets.isEmpty && (NSSharingService(named: name)?.canPerform(withItems: targets) ?? false)
    }

    func share(_ name: NSSharingService.Name) {
        let items = targets
        guard let service = NSSharingService(named: name), service.canPerform(withItems: items) else { return }
        service.delegate = self
        self.service = service
        busy = true
        // The app is an accessory: without this the sharing window can open behind other apps.
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: items)
    }

    /// The system share menu, for every other channel.
    func more(from view: NSView) {
        let picker = NSSharingServicePicker(items: targets)
        picker.delegate = self
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(targets as [NSURL])
    }

    func reveal() { NSWorkspace.shared.activateFileViewerSelecting(targets) }

    /// Alternative to dragging, for keyboard and assistive technology users.
    func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        busy = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { add(panel.urls) }
        busy = false
    }

    nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> NSSharingServiceDelegate? { self }

    nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        guard service != nil else { return }
        Task { @MainActor in
            self.busy = true
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        Task { @MainActor in self.finished() }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        Task { @MainActor in self.finished() }
    }

    private func finished() {
        busy = false
        service = nil
    }
}

struct ShelfView: View {
    @ObservedObject var shelf: Shelf
    var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.shelf.title, detail: detail) {
                if !shelf.files.isEmpty {
                    IconButton(symbol: shelf.selected.count == shelf.files.count ? "checkmark.circle.fill" : "checkmark.circle",
                               help: L("Seleziona tutto", "Select all")) { shelf.selectAll() }
                    IconButton(symbol: "trash", help: L("Svuota lo shelf", "Clear the shelf")) { shelf.clear() }
                }
                IconButton(symbol: "plus", help: L("Scegli file…", "Choose files…")) { shelf.choose() }
            }
            if shelf.files.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 30))
                    Text(L("Trascina qui i file", "Drag files here")).font(.system(size: 14, weight: .semibold))
                    Muted(L("Poi condividili con AirDrop, Messaggi, Mail e altro", "Then share them with AirDrop, Messages, Mail and more"))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                    .foregroundStyle(targeted ? Color.blue : Color.white.opacity(0.3)))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shelf.files, id: \.self) { url in tile(url) }
                    }
                    .padding(.vertical, 4)
                }
                .frame(height: 150)
                HStack(spacing: 14) {
                    Muted(shelf.selected.isEmpty ? L("Condividi tutto", "Share all")
                                                 : L("Condividi \(shelf.selected.count) selezionati", "Share \(shelf.selected.count) selected"))
                    Spacer()
                    channel(.sendViaAirDrop, "AirDrop")
                    channel(.composeMessage, L("Messaggi", "Messages"))
                    channel(.composeEmail, "Mail")
                    ShareIcon(image: NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil),
                              title: L("Copia", "Copy"), enabled: true) { shelf.copy() }
                    ShareIcon(image: NSImage(systemSymbolName: "folder", accessibilityDescription: nil),
                              title: L("Mostra nel Finder", "Show in Finder"), enabled: true) { shelf.reveal() }
                    MoreButton(shelf: shelf)
                }
            }
        }
        .frame(height: 300, alignment: .top)
    }

    private var detail: String {
        shelf.files.isEmpty ? "" : L("\(shelf.files.count) file", "\(shelf.files.count) files")
    }

    private func channel(_ name: NSSharingService.Name, _ title: String) -> some View {
        ShareIcon(image: NSSharingService(named: name)?.image, title: title, enabled: shelf.canShare(name)) { shelf.share(name) }
    }

    private func tile(_ url: URL) -> some View {
        let isSelected = shelf.selected.contains(url)
        return VStack(spacing: 6) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 64, height: 64)
            Text(url.lastPathComponent).font(.system(size: 11)).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(width: 104, height: 130)
        .background(isSelected ? Color.blue.opacity(0.35) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .topTrailing) {
            Button { shelf.remove(url) } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 15)) }
                .buttonStyle(.plain).padding(5)
                .accessibilityLabel(L("Togli \(url.lastPathComponent)", "Remove \(url.lastPathComponent)"))
        }
        .overlay(alignment: .topLeading) {
            if isSelected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue).padding(5) }
        }
        .contentShape(Rectangle())
        .onTapGesture { shelf.toggle(url) }
        // Files can be dragged back out of the shelf, into any app.
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { shelf.toggle(url) }
    }
}

/// A sharing channel shown by its icon; the name is in the tooltip and for VoiceOver.
struct ShareIcon: View {
    let image: NSImage?
    let title: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let image { Image(nsImage: image).resizable().scaledToFit() } else { Image(systemName: "square.and.arrow.up") }
            }
            .frame(width: 26, height: 26)
            .padding(6)
            .background(Color.white.opacity(0.1), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Opens the system share menu, anchored to the button itself.
private struct MoreButton: NSViewRepresentable {
    let shelf: Shelf

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: L("Altro…", "More…"))!,
                              target: context.coordinator, action: #selector(Coordinator.open(_:)))
        button.isBordered = false
        button.contentTintColor = .white
        button.toolTip = L("Altri canali…", "More channels…")
        button.setAccessibilityLabel(L("Altri canali", "More channels"))
        button.widthAnchor.constraint(equalToConstant: 38).isActive = true
        button.heightAnchor.constraint(equalToConstant: 38).isActive = true
        return button
    }

    func updateNSView(_ view: NSButton, context: Context) { context.coordinator.shelf = shelf }

    func makeCoordinator() -> Coordinator { Coordinator(shelf: shelf) }

    @MainActor
    final class Coordinator: NSObject {
        var shelf: Shelf
        init(shelf: Shelf) { self.shelf = shelf }
        @objc func open(_ sender: NSButton) { shelf.more(from: sender) }
    }
}
