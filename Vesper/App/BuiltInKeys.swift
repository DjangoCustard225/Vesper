import Foundation
import VesperCore

/// The app's own TMDB key, written into the packaged Info.plist by `Scripts/OptimizeIPA.py`. It is never
/// in the source, so a build made without it has none and setup asks for a key instead. A key saved in
/// Settings is always used in place of this one.
enum BuiltInKeys {
    static let tmdb = (Bundle.main.object(forInfoDictionaryKey: "VesperTMDBKey") as? String)
        .flatMap { try? TMDBClient.normalizedCredential($0) }
}
