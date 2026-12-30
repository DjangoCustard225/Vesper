import Foundation
import VesperCore

/// Where the download pages load a picture from: its own address online, and offline the copy saved with
/// the download.
enum DownloadArtwork {
    @MainActor static func url(_ raw: String?, record: DownloadRecord, downloads: DownloadManager)
        -> String?
    {
        guard let raw, !downloads.networkAvailable else { return raw }
        return downloads.localArtwork(raw, record: record)?.absoluteString ?? raw
    }
}
