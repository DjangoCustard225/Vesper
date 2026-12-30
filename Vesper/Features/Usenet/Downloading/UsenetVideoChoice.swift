import Foundation
import UsenetEngine
import VesperCore

/// Picks the video a download was for out of those in its release.
struct UsenetVideoChoice {
    let record: DownloadRecord
    let source: StreamSource

    /// Throws `videoSelection` with the names when it can't tell, so the user can choose.
    func choose(from files: [URL], in folder: URL) throws -> URL {
        guard !files.isEmpty else { throw UsenetError.noVideo }
        let names = files.map { String($0.path.dropFirst(folder.path.count + 1)) }
        if let chosen = record.usenetSelectedFile, let index = names.firstIndex(of: chosen) {
            return files[index]
        }

        let videos = zip(files, names).enumerated().map { index, file in
            let whole = VideoExtent(fileID: index, offset: 0, length: DownloadFiles.size(file.0))
            return UsenetVideo(id: index, name: file.1, extents: [whole])
        }
        let candidates = try UsenetSelection.candidates(
            videos, fileIndex: record.episode == nil ? source.fileIdx : nil, pattern: source.fileMustInclude)
        let matches =
            if let target = UsenetEpisodeTarget(record.episode) {
                candidates.filter(target.matches)
            } else {
                candidates.filter { !Self.isSample($0.name) }
            }
        if matches.count == 1 { return files[matches[0].id] }
        // Without the episode's file, any of them could be it.
        let choices = UsenetEpisodeTarget(record.episode) == nil ? matches : candidates
        throw UsenetDownloadError.videoSelection(choices.map(\.name))
    }

    private static func isSample(_ name: String) -> Bool {
        let pattern = #"(?i)(?:^|[ ._/-])(?:sample|proof)(?:[ ._/-]|$)"#
        return name.range(of: pattern, options: .regularExpression) != nil
    }
}
