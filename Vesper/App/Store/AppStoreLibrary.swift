import Foundation
import VesperCore

/// Saved titles.
extension AppStore {
    func contains(_ item: MediaItem) -> Bool { savedTitles.contains(item) }

    /// Reads and decodes the library off the main actor so launch isn't held up. Library changes queue
    /// behind this load.
    func loadLibrary() {
        let load = Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try LibraryStorage.load() }
            }.value
            switch result {
            case .success(let loaded):
                self.library = loaded.state
                self.libraryWritable = true
                if loaded.recovered {
                    self.localStorageError =
                        "Your library was recovered from its last saved copy. The damaged file has been preserved."
                }
            case .failure:
                self.libraryWritable = false
                self.localStorageError = "Your saved library couldn’t be read. Its file has been preserved."
            }
        }
        libraryLoad = load
        librarySave = load
    }

    func toggleLibrary(_ item: MediaItem) {
        commitLibrary { current in
            var proposed = current
            if current.items.contains(where: { $0.isSameTitle(as: item) }) {
                proposed.items.removeAll { $0.isSameTitle(as: item) }
            } else {
                proposed.items.insert(item, at: 0)
            }
            return proposed
        }
    }

    /// Adds a title unless it is already saved.
    func addToLibrary(_ item: MediaItem) {
        commitLibrary { current in
            guard !current.items.contains(where: { $0.isSameTitle(as: item) }) else { return nil }
            var proposed = current
            proposed.items.insert(item, at: 0)
            return proposed
        }
    }

    /// Saves a library change in the background and shows it once it is on disk, so the screen never
    /// shows a change that wasn't saved. `change` starts from the previous change's result, which keeps
    /// quick taps in order; it returns nil to skip saving.
    private func commitLibrary(_ change: @escaping @MainActor (LibraryState) -> LibraryState?) {
        guard libraryWritable else {
            localStorageError =
                "Your library couldn’t be read. Restore a valid backup before making changes."
            return
        }
        let previous = librarySave
        librarySave = Task {
            await previous?.value
            // A change queued while loading must not overwrite a library that turned out unreadable.
            guard self.libraryWritable else {
                self.localStorageError =
                    "Your library couldn’t be read. Restore a valid backup before making changes."
                return
            }
            guard let proposed = change(self.library) else { return }
            do {
                self.library = try await self.libraryWriter.save(proposed)
                self.userDataChanged()
            } catch {
                self.localStorageError = error.localizedDescription
            }
        }
    }

    /// Waits for library changes still being saved.
    func flushLibrary() async { await librarySave?.value }

    /// Returns once saved watch progress and the library have been read. Anything that would act on
    /// them being empty, such as sync, the widgets or a link opened at launch, waits for this first.
    func waitUntilLoaded() async {
        await history.waitUntilLoaded()
        await libraryLoad?.value
    }

    func exportLibrary() throws -> Data {
        guard libraryWritable else { throw LibraryError.unreadable }
        return try LibraryRepository.encode(library)
    }

    /// Library or watch state changed: refresh the widgets.
    func userDataChanged() {
        WidgetPublisher.shared.schedule(store: self)
    }

    func restoreLibrary(_ data: Data) async throws {
        let restored = try LibraryRepository.decode(data)
        // Queued like any other change, so a tap during the restore can't save over the merge.
        let previous = librarySave
        let restore = Task {
            await previous?.value
            let merged = LibraryRepository.merging(restored, into: self.library)
            self.library = try await self.libraryWriter.save(merged)
            self.libraryWritable = true
        }
        librarySave = Task { _ = try? await restore.value }
        try await restore.value
        userDataChanged()
    }
}
