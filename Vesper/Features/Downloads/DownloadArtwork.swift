import Foundation
import VesperCore

/// Where the download pages load a picture from. Online it asks the host for its largest copy; offline
/// it uses the copy saved with the download.
enum DownloadArtwork {
    @MainActor static func url(_ raw: String?, record: DownloadRecord, downloads: DownloadManager)
        -> String?
    {
        guard let raw else { return nil }
        guard downloads.networkAvailable else {
            return downloads.localArtwork(raw, record: record)?.absoluteString ?? raw
        }
        return largest(raw)
    }

    /// TMDB serves each image at several widths under `/t/p/<size>/`, and Metahub under
    /// `/<kind>/<small|medium|large>/`. Other hosts are left as they are.
    static func largest(_ raw: String) -> String {
        guard var components = URLComponents(string: raw), let host = components.host?.lowercased() else {
            return raw
        }
        var parts = components.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if host == "image.tmdb.org", parts.count >= 5, parts[1] == "t", parts[2] == "p",
            parts[3].hasPrefix("w")
        {
            parts[3] = "original"
        } else if host == "images.metahub.space", parts.count >= 4, ["small", "medium"].contains(parts[2]) {
            parts[2] = "large"
        } else {
            return raw
        }
        components.path = parts.joined(separator: "/")
        return components.string ?? raw
    }
}
