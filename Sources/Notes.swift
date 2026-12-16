import SwiftUI

struct Note: Codable, Identifiable {
    var id = UUID()
    var body: String
    var updated = Date()
    /// The note in the "NotchDeck" folder of the Notes app, once it has been created there.
    var appleID: String?
    /// The text both sides agreed on at the last sync, to tell which side changed since.
    var synced: String?
    var title: String {
        body.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
    }
}

struct RemoteNote: Decodable {
    let id: String
    let text: String
}

/// Notes kept in a JSON file in Application Support and synced with the "NotchDeck" folder of the Notes app.
@MainActor
final class Notes: ObservableObject {
    @Published private(set) var all: [Note] = []
    @Published var selected: UUID?
    @Published private(set) var problem: String?
    @Published private(set) var syncing = false
    private let file = supportFolder.appendingPathComponent("NotchDeck/notes.json")
    private var pending: DispatchWorkItem?
    private var lastSync = Date.distantPast
    /// Notes deleted here, still to be deleted in the Notes app.
    private var deletes: [String] = UserDefaults.standard.stringArray(forKey: "notesDeletes") ?? [] {
        didSet { UserDefaults.standard.set(deletes, forKey: "notesDeletes") }
    }

    init() {
        if let data = try? Data(contentsOf: file), let notes = try? JSONDecoder().decode([Note].self, from: data) {
            all = notes
        } else if let old = try? String(contentsOf: supportFolder.appendingPathComponent("NotchDeck/notes.md"), encoding: .utf8),
                  !old.isEmpty {
            // Quick notes from version 0.4 and earlier become the first note.
            all = [Note(body: L("Note rapide", "Quick notes") + "\n" + old)]
            save()
        }
        selected = all.first?.id
    }

    var latest: [String] { all.prefix(2).map(\.title) }

    /// A note written from the Today card.
    func add(_ text: String) {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        all.insert(Note(body: line), at: 0)
        save()
    }

    func create() {
        let note = Note(body: "")
        all.insert(note, at: 0)
        selected = note.id
        save()
    }

    func delete(_ id: UUID) {
        if let appleID = all.first(where: { $0.id == id })?.appleID { deletes.append(appleID) }
        all.removeAll { $0.id == id }
        if selected == id { selected = all.first?.id }
        save()
    }

    func body(_ id: UUID) -> String { all.first { $0.id == id }?.body ?? "" }

    func update(_ id: UUID, _ body: String) {
        guard let index = all.firstIndex(where: { $0.id == id }), all[index].body != body else { return }
        all[index].body = body
        all[index].updated = Date()
        // Saved shortly after typing stops, not on every key.
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: file, options: .atomic)
    }

    func syncIfDue() {
        if Date().timeIntervalSince(lastSync) > 10 { sync() }
    }

    /// Two passes: send deletions and new notes and read the folder, then send the edits made only here.
    func sync() {
        guard !syncing else { return }
        syncing = true
        lastSync = Date()
        let creates = all.filter { $0.appleID == nil && !Notes.clean($0.body).isEmpty }
            .map { ["key": $0.id.uuidString, "html": Notes.html($0.body)] }
        let first: [String: Any] = ["creates": creates, "deletes": deletes]
        let sentDeletes = deletes
        Task {
            guard let reply = await Notes.run(first) else { return fail() }
            deletes.removeAll { sentDeletes.contains($0) }
            for (key, appleID) in reply.created {
                if let index = all.firstIndex(where: { $0.id.uuidString == key }) {
                    all[index].appleID = appleID
                    all[index].synced = Notes.clean(all[index].body)
                }
            }
            let merged = Notes.merge(all, reply.notes)
            all = merged.notes
            if selected.map({ id in !all.contains { $0.id == id } }) ?? true { selected = all.first?.id }
            let updates = all.filter { merged.push.contains($0.id) }
            if !updates.isEmpty {
                let second: [String: Any] = ["updates": updates.map { ["id": $0.appleID ?? "", "html": Notes.html($0.body)] }]
                guard await Notes.run(second) != nil else { return fail() }
                for note in updates {
                    if let index = all.firstIndex(where: { $0.id == note.id }) { all[index].synced = Notes.clean(note.body) }
                }
            }
            problem = nil
            syncing = false
            save()
        }
    }

    private func fail() {
        problem = L("Note non raggiungibile: consenti l'accesso in Impostazioni di Sistema > Privacy > Automazione",
                    "Cannot reach Notes: allow access in System Settings > Privacy > Automation")
        syncing = false
    }

    /// Decides, note by note, which side changed since the last sync. Notes edited on both sides keep the Notes app
    /// version, and the local text survives as a new note.
    nonisolated static func merge(_ local: [Note], _ remote: [RemoteNote]) -> (notes: [Note], push: Set<UUID>) {
        let byID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var notes: [Note] = []
        var push = Set<UUID>()
        for var note in local {
            guard let appleID = note.appleID else { notes.append(note); continue }
            let mine = clean(note.body)
            guard let other = byID[appleID] else {
                // Deleted in the Notes app: follow it, unless it was edited here meanwhile.
                if mine != note.synced {
                    note.appleID = nil
                    note.synced = nil
                    notes.append(note)
                }
                continue
            }
            let theirs = clean(other.text)
            if theirs == mine {
                note.synced = mine
            } else if mine == note.synced {
                note.body = theirs
                note.synced = theirs
                note.updated = Date()
            } else if theirs == note.synced {
                push.insert(note.id)
            } else {
                notes.append(Note(body: note.body))
                note.body = theirs
                note.synced = theirs
            }
            notes.append(note)
        }
        let known = Set(local.compactMap(\.appleID))
        for other in remote where !known.contains(other.id) {
            let text = clean(other.text)
            notes.insert(Note(body: text, appleID: other.id, synced: text), at: 0)
        }
        return (notes, push)
    }

    /// The Notes app adds non-breaking spaces and trailing blanks; compare without them.
    nonisolated static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in String(line.reversed().drop { $0 == " " || $0 == "\t" }.reversed()) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)
    }

    nonisolated static func html(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let escaped = line.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            return escaped.isEmpty ? "<div><br></div>" : "<div>\(escaped)</div>"
        }.joined()
    }

    private struct Reply: Decodable {
        let created: [String: String]
        let notes: [RemoteNote]
    }

    /// Runs the JavaScript for Automation script below in a background thread; the request goes on standard input.
    nonisolated private static func run(_ request: [String: Any]) async -> Reply? {
        guard let data = try? JSONSerialization.data(withJSONObject: request),
              let input = String(data: data, encoding: .utf8) else { return nil }
        return await Task.detached {
            let result = runTool("/usr/bin/osascript", ["-l", "JavaScript", "-e", script], timeout: 30, input: input)
            guard result.status == 0 else { return nil }
            return try? JSONDecoder().decode(Reply.self, from: Data(result.output.utf8))
        }.value
    }

    nonisolated private static let script = """
    ObjC.import('Foundation')
    function run() {
      const data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile
      const input = JSON.parse($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding).js || '{}')
      const app = Application('Notes')
      const account = app.defaultAccount()
      let folder = account.folders.whose({name: 'NotchDeck'})()[0]
      if (!folder) folder = app.make({new: 'folder', at: account, withProperties: {name: 'NotchDeck'}})
      const created = {}
      for (const c of input.creates || []) {
        created[c.key] = app.make({new: 'note', at: folder, withProperties: {body: c.html}}).id()
      }
      for (const u of input.updates || []) { try { app.notes.byId(u.id).body = u.html } catch (e) {} }
      for (const id of input.deletes || []) { try { app.delete(app.notes.byId(id)) } catch (e) {} }
      const ids = folder.notes.id(), texts = folder.notes.plaintext()
      return JSON.stringify({created: created, notes: ids.map((id, i) => ({id: id, text: texts[i]}))})
    }
    """
}

struct NotesView: View {
    @ObservedObject var notes: Notes
    var inWindow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.notes.title,
                         detail: notes.syncing ? L("sincronizzazione con Note…", "syncing with Notes…") : "\(notes.all.count)") {
                IconButton(symbol: "plus", help: L("Nuova nota", "New note")) { notes.create() }
                if let id = notes.selected {
                    IconButton(symbol: "trash", help: L("Elimina nota", "Delete note")) { notes.delete(id) }
                }
                if !inWindow {
                    IconButton(symbol: "macwindow", help: L("Apri la finestra Note", "Open the Notes window")) {
                        Windows.toggle("notes", Module.notes.title, size: NSSize(width: 760, height: 520)) {
                            NotesView(notes: notes, inWindow: true)
                        }
                    }
                }
            }
            if let problem = notes.problem { Muted(problem).foregroundStyle(.orange) }
            HStack(alignment: .top, spacing: 12) {
                ScrollView {
                    LeadingStack(spacing: 4) {
                        if notes.all.isEmpty { Muted(L("Nessuna nota", "No notes")) }
                        ForEach(notes.all) { note in
                            Button { notes.selected = note.id } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(note.title.isEmpty ? L("Nuova nota", "New note") : note.title)
                                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    Muted(note.updated.formatted(date: .abbreviated, time: .shortened))
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(notes.selected == note.id ? Color.white.opacity(0.12) : .clear,
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(width: inWindow ? 240 : 200)
                if let id = notes.selected {
                    TextEditor(text: Binding(get: { notes.body(id) }, set: { notes.update(id, $0) }))
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel(L("Testo della nota", "Note text"))
                } else {
                    Muted(L("Crea una nota con +", "Create a note with +"))
                }
            }
        }
        .frame(height: inWindow ? nil : 300, alignment: .top)
        .frame(minHeight: inWindow ? 440 : nil)
        .onDisappear { notes.save() }
    }
}
