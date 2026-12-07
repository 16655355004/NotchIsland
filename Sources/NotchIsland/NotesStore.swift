import AppKit
import Foundation
import Combine

struct QuickNote: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var content: String
    var updatedAt: Date
}

@MainActor
final class NotesStore: ObservableObject {
    @Published var notes: [QuickNote] = []
    @Published var selectedNoteID: UUID?
    @Published private(set) var copiedFeedback = false
    @Published private(set) var saveHint = "自动保存"

    private let maxNotes = 5
    private var saveWorkItem: DispatchWorkItem?
    private var copiedResetTask: Task<Void, Never>?

    private var storageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("NotchIsland", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("notes.json")
    }

    init() {
        load()
        if notes.isEmpty {
            let initial = QuickNote(id: UUID(), title: "草稿 1", content: "", updatedAt: Date())
            notes = [initial]
            selectedNoteID = initial.id
        } else if selectedNoteID == nil {
            selectedNoteID = notes.first?.id
        }
    }

    var currentNote: QuickNote? {
        guard let id = selectedNoteID else { return notes.first }
        return notes.first(where: { $0.id == id }) ?? notes.first
    }

    var currentText: String {
        currentNote?.content ?? ""
    }

    func updateCurrentText(_ text: String) {
        guard let id = currentNote?.id,
              let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        guard notes[idx].content != text else { return }

        notes[idx].content = text
        notes[idx].updatedAt = Date()
        saveHint = "保存中..."
        scheduleSave()
    }

    func selectNote(_ id: UUID) {
        selectedNoteID = id
    }

    func addNote() {
        guard notes.count < maxNotes else { return }
        let nextIndex = notes.count + 1
        let note = QuickNote(id: UUID(), title: "草稿 \(nextIndex)", content: "", updatedAt: Date())
        notes.append(note)
        selectedNoteID = note.id
        saveImmediately()
    }

    func deleteNote(_ id: UUID) {
        guard notes.count > 1 else {
            updateCurrentText("")
            saveImmediately()
            return
        }
        notes.removeAll { $0.id == id }
        if selectedNoteID == id {
            selectedNoteID = notes.first?.id
        }
        renumberTitles()
        saveImmediately()
    }

    func clearCurrentNote() {
        updateCurrentText("")
        saveImmediately()
    }

    func appendSelectionText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let id = currentNote?.id,
              let idx = notes.firstIndex(where: { $0.id == id }) else { return }

        let existing = notes[idx].content.trimmingCharacters(in: .whitespacesAndNewlines)
        if existing.isEmpty {
            notes[idx].content = trimmed
        } else {
            notes[idx].content = existing + "\n\n" + trimmed
        }
        notes[idx].updatedAt = Date()
        saveImmediately()
    }

    func copyCurrentNote() {
        let text = currentText
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)

        copiedFeedback = true
        copiedResetTask?.cancel()
        copiedResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.copiedFeedback = false
        }
    }

    func flushSave() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        saveImmediately()
    }

    private func renumberTitles() {
        for i in notes.indices {
            notes[i].title = "草稿 \(i + 1)"
        }
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.saveImmediately()
            }
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func saveImmediately() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(notes)
            try data.write(to: storageURL, options: .atomic)
            saveHint = "已保存"
        } catch {
            saveHint = "保存失败"
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([QuickNote].self, from: data) else {
            return
        }
        notes = decoded
        selectedNoteID = decoded.first?.id
    }
}
