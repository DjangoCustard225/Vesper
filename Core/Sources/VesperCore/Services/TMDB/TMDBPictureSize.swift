import Foundation

/// Asks TMDB for a poster no larger than the card showing it. Its server is a long way from many
/// people, and a small poster arrives in one round trip where the usual size takes two.
public enum TMDBPictureSize {
    private static let widths = [185, 342, 500, 780, 1280]

    /// The same poster at the smallest size that fills `size`, or `url` itself for anything else: other
    /// servers, pictures already that small, and frames that aren't poster-shaped, where a wide picture
    /// may be cropped and need its full height.
    public static func fitting(_ url: URL, _ size: ArtworkDecodeSize?) -> URL {
        guard let size, url.host == "image.tmdb.org",
            abs(Double(size.width) / Double(size.height) - 2.0 / 3.0) < 0.08
        else { return url }
        var parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 4, parts[0] == "t", parts[1] == "p" else { return url }
        let current = parts[2] == "original" ? Int.max : Int(parts[2].dropFirst()) ?? 0
        // Sizes are rounded up for sharing, so a shade under is still sharp.
        let needed = Double(size.width) * 0.88
        guard let width = widths.first(where: { Double($0) >= needed }), width < current else { return url }
        parts[2] = "w\(width)"
        var components = URLComponents()
        components.scheme = url.scheme
        components.host = url.host
        components.path = "/" + parts.joined(separator: "/")
        return components.url ?? url
    }
}
