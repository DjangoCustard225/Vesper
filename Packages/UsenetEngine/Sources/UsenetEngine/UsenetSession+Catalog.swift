import Foundation

/// Works out which videos a release holds, without downloading more than their first articles.
extension UsenetSession {
    /// Something in the release that can hold videos: a plain file, or an archive in several volumes.
    private struct Volume {
        let number: Int
        let fileID: Int
    }

    /// Videos, with the file they start in, to list them in the release's order.
    private struct Found {
        let firstFileID: Int
        let videos: [UsenetVideo]
    }

    public func catalog(
        password: String? = nil, includingAuxiliaryVideos: Bool = false, selectedVideoIndex: Int? = nil
    ) async throws -> [UsenetVideo] {
        guard !stopped else { throw UsenetError.cancelled }
        keyStores = Self.keyStores(for: password.map { [$0] } ?? manifest.passwords)

        let names = try await usefulFileNames(includingAuxiliaryVideos: includingAuxiliaryVideos)
        let found = try await plainVideos(names) + archivedVideos(names)
        var videos = found.sorted { $0.firstFileID < $1.firstFileID }.flatMap(\.videos).enumerated()
            .map { index, video in
                UsenetVideo(
                    id: index, name: video.name, extents: video.extents, cipher: video.cipher,
                    plainLength: video.plainLength)
            }
        if let selectedVideoIndex {
            guard videos.indices.contains(selectedVideoIndex) else { throw UsenetError.noVideo }
            videos = [videos[selectedVideoIndex]]
        }
        // Only now, so a broken file that wasn't selected can't get in the way.
        videos = try await measured(videos, dropsBroken: selectedVideoIndex == nil)
        guard !videos.isEmpty else { throw UsenetError.noVideo }
        return videos
    }

    /// Old archives cut passwords with unusual characters short, so those are tried both ways.
    private static func keyStores(for passwords: [String]) -> [RARKeyStore] {
        passwords.flatMap { password -> [RARKeyStore] in
            let current = RARKeyStore(password: password)
            let needsLegacy = password.unicodeScalars.contains { $0.value > 0xffff }
            return needsLegacy ? [current, RARKeyStore(password: password, legacyUnicode: true)] : [current]
        }
    }

    // MARK: - Files

    /// The names of the files worth looking at, by file ID. Files whose names say nothing are asked for
    /// their real one, which costs an article each, so only the first few are.
    private func usefulFileNames(includingAuxiliaryVideos: Bool) async throws -> [Int: String] {
        let ignored = ["par2", "sfv", "nfo", "txt", "srr", "jpg", "png"]
        // Samples are skipped only when there is something else. In a title that has "Sample" or
        // "Proof" in its name, every file looks like one, so nothing is skipped.
        let skipsSamples =
            !includingAuxiliaryVideos
            && manifest.files.contains {
                Self.mayHoldVideo($0.name) && !UsenetVideo.isAuxiliary($0.name)
            }
        var names: [Int: String] = [:]
        var lookedUp = 0
        for file in manifest.files {
            if skipsSamples, UsenetVideo.isAuxiliary(file.name) { continue }
            if Self.mayHoldVideo(file.name) {
                names[file.id] = file.name
                continue
            }
            let type = (file.name as NSString).pathExtension.lowercased()
            guard !ignored.contains(type), lookedUp < 32 else { continue }
            lookedUp += 1
            if let reader = readers[file.id] { names[file.id] = try await reader.authoritativeName() }
        }
        return names
    }

    private static func mayHoldVideo(_ name: String) -> Bool {
        UsenetVideo.isVideo(name) || RARVolumeName(name) != nil
    }

    /// Videos posted as they are. Their lengths aren't known yet; see `measured`.
    private func plainVideos(_ names: [Int: String]) -> [Found] {
        manifest.files.compactMap { file in
            guard let name = names[file.id], readers[file.id] != nil, UsenetVideo.isVideo(name) else {
                return nil
            }
            let whole = VideoExtent(fileID: file.id, offset: 0, length: 0)
            return Found(firstFileID: file.id, videos: [UsenetVideo(id: 0, name: name, extents: [whole])])
        }
    }

    // MARK: - Archives

    private func archivedVideos(_ names: [Int: String]) async throws -> [Found] {
        var archives: [String: [Volume]] = [:]
        for file in manifest.files {
            guard let name = names[file.id], readers[file.id] != nil, !UsenetVideo.isVideo(name),
                let volume = RARVolumeName(name)
            else { continue }
            archives[volume.archive, default: []].append(Volume(number: volume.number, fileID: file.id))
        }
        var found: [Found] = []
        for (_, unsorted) in archives.sorted(by: { $0.key < $1.key }) {
            let volumes = unsorted.sorted { $0.number < $1.number }
            guard let first = volumes.first, first.number == 0 || first.number == 1,
                volumes.enumerated().allSatisfy({ $0.element.number == first.number + $0.offset })
            else { throw UsenetError.missingArticle }
            let files = volumes.map(\.fileID)
            found.append(Found(firstFileID: files.min()!, videos: try await unlock(files)))
        }
        return found
    }

    /// Tries each password on an archive. What one try downloads is there for the next.
    private func unlock(_ files: [Int]) async throws -> [UsenetVideo] {
        var failure = UsenetError.encrypted
        for keys in keyStores.isEmpty ? [nil] : keyStores.map(Optional.some) {
            do {
                return try await videos(inArchive: files, keys: keys)
            } catch UsenetError.encrypted {
                failure = .encrypted
            } catch UsenetError.badPassword {
                failure = .badPassword
            }
        }
        throw failure
    }

    private func videos(inArchive files: [Int], keys: RARKeyStore?) async throws -> [UsenetVideo] {
        let videos: [UsenetVideo]
        if let layout = try await regularLayout(files, keys: keys) {
            videos = layout
        } else {
            let scanned = try await scan(Array(files.indices), of: files, keys: keys)
            videos = try StoredRAR.videos(files.indices.map { (files[$0], scanned[$0]!) }, startingAt: 0)
        }
        // Some archives can't tell a wrong password themselves, so the video's first bytes decide.
        for video in videos where video.cipher?.passwordChecked == false {
            let head = try await read(video: video, offset: 0, count: Int(min(video.length, 512)))
            guard UsenetVideo.looksLikeVideo(head) else { throw UsenetError.badPassword }
        }
        return videos
    }

    /// Reads the headers of some volumes, many at once, as each costs a whole article.
    private func scan(
        _ indices: [Int], of files: [Int], keys: RARKeyStore?
    ) async throws -> [Int: RARVolume] {
        try await withThrowingTaskGroup(of: (Int, RARVolume).self) { group in
            var cursor = 0, result: [Int: RARVolume] = [:]
            func schedule() {
                guard cursor < indices.count else { return }
                let index = indices[cursor]
                cursor += 1
                let reader = readers[files[index]]!
                group.addTask { (index, try await StoredRAR.scan(reader, keys: keys)) }
            }
            for _ in 0..<min(24, indices.count) { schedule() }
            while let (index, volume) = try await group.next() {
                result[index] = volume
                schedule()
            }
            return result
        }
    }

    /// The videos of an archive cut into equal volumes, worked out from a few of them, or nil when it
    /// isn't cut that way. Reading every volume would download an article from each before playback, tens
    /// of megabytes for a large release. The result is only used when the parts add up to exactly the
    /// size the archive records for the video, so an odd volume anywhere is noticed.
    private func regularLayout(_ files: [Int], keys: RARKeyStore?) async throws -> [UsenetVideo]? {
        let last = files.count - 1
        guard last >= 4, haveEqualSizes(Array(files[1..<last])) else { return nil }
        // RAR5 numbers its volumes in their headers, which grow by a byte from the 128th on.
        let longer = last > 128 ? 128 : nil
        let middles = [1, longer].compactMap { $0 }
        let samples = try await scan([0, last] + middles, of: files, keys: keys)

        // The video starts in the first volume, fills the ones between, and ends in the last.
        guard let first = samples[0]!.parts.last, first.after, !first.before, first.unpacked != nil,
            UsenetVideo.isVideo(first.name),
            let final = samples[last]!.parts.first, final.before, !final.after,
            middles.allSatisfy({ index in
                let parts = samples[index]!.parts
                return parts.count == 1 && parts[0].before && parts[0].after
            })
        else { return nil }

        let volumes = files.indices.map { index -> (Int, RARVolume) in
            let likeIt = if let longer, index > longer { longer } else { 1 }
            return (files[index], samples[index] ?? samples[likeIt]!)
        }
        do {
            return try StoredRAR.videos(volumes, startingAt: 0)
        } catch UsenetError.corrupt {
            return nil
        } catch UsenetError.missingArticle {
            return nil
        }
    }

    /// Whether the NZB lists the same number of articles, and near enough bytes, for each of these files.
    private func haveEqualSizes(_ ids: [Int]) -> Bool {
        let wanted = Set(ids)
        let files = manifest.files.filter { wanted.contains($0.id) }
        guard files.count == ids.count, let first = files.first else { return false }
        func size(_ file: NZBFile) -> Double { Double(file.segments.reduce(0) { $0 + $1.encodedBytes }) }
        let expected = size(first)
        return files.allSatisfy {
            $0.segments.count == first.segments.count && abs(size($0) - expected) <= expected * 0.02
        }
    }

    // MARK: - Lengths

    /// Finds the lengths of videos posted as they are, all at once. A broken one is left out when there
    /// are others, and otherwise its error is thrown.
    private func measured(_ videos: [UsenetVideo], dropsBroken: Bool) async throws -> [UsenetVideo] {
        var lengths: [Int: Result<Int64, Error>] = [:]
        await withTaskGroup(of: (Int, Result<Int64, Error>).self) { group in
            for (index, video) in videos.enumerated() {
                guard video.extents.count == 1, let extent = video.extents.first, extent.length == 0,
                    let reader = readers[extent.fileID]
                else { continue }
                group.addTask {
                    do {
                        async let size = reader.size()
                        async let tail: Void = reader.verifyTail()
                        let length = try await size
                        try await tail
                        return (index, .success(length))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            for await (index, length) in group { lengths[index] = length }
        }
        try Task.checkCancellation()

        var firstFailure: Error?
        let usable = videos.enumerated().compactMap { index, video -> UsenetVideo? in
            switch lengths[index] {
            case nil: return video
            case .success(let length)?:
                let whole = VideoExtent(fileID: video.extents[0].fileID, offset: 0, length: length)
                return UsenetVideo(id: video.id, name: video.name, extents: [whole])
            case .failure(let error)?:
                firstFailure = firstFailure ?? error
                return nil
            }
        }
        if let firstFailure, usable.isEmpty || !dropsBroken { throw firstFailure }
        return usable
    }
}
