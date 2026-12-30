import SwiftUI
import VesperCore

/// A site's logo as a plain white outline. Every logo has the same line thickness, so they read as one set.
struct PersonLinkGlyph: View {
    private static let height: CGFloat = 26

    let site: PersonLink.Site

    /// IMDb's logo is a word, which needs more room to be readable.
    private var width: CGFloat { site == .imdb ? Self.height * 1.25 : Self.height }

    var body: some View {
        SiteOutline(site: site).fill(.white.opacity(0.85)).frame(width: width, height: Self.height)
    }
}

/// The logos, drawn on a grid of 24 by 24 (30 by 24 for IMDb) and scaled to the height.
private struct SiteOutline: Shape {
    private static let grid: CGFloat = 24
    private static let lineWidth: CGFloat = 1.7

    let site: PersonLink.Site

    func path(in rect: CGRect) -> Path {
        let scale = rect.height / Self.grid
        return logo.applying(
            CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale))
    }

    private var logo: Path {
        switch site {
        case .imdb:
            var logo = outlined {
                $0.addRoundedRect(
                    in: CGRect(x: 1, y: 3.75, width: 28, height: 16.5),
                    cornerSize: CGSize(width: 4.5, height: 4.5))
            }
            // The word is centred at (12.08, 11.95) in its own drawing, and at (15, 12) here.
            logo.addPath(
                BrandMark.imdbLetters.path.applying(
                    CGAffineTransform(translationX: 15, y: 12).scaledBy(x: 1.3, y: 1.3)
                        .translatedBy(x: -12.08, y: -11.95)))
            return logo
        case .instagram:
            var logo = outlined {
                $0.addRoundedRect(
                    in: CGRect(x: 2, y: 2, width: 20, height: 20), cornerSize: CGSize(width: 6, height: 6))
                $0.addEllipse(in: CGRect(x: 7.4, y: 7.4, width: 9.2, height: 9.2))
            }
            logo.addEllipse(in: CGRect(x: 16.15, y: 5.35, width: 2.5, height: 2.5))
            return logo
        case .x:
            // Already an outline: its thick bar is hollow.
            return shrunk(BrandMark.x.path, to: 0.84)
        case .tiktok:
            return outlined { $0.addPath(shrunk(BrandMark.tiktok.path, to: 0.86)) }
        case .youtube:
            return outlined {
                $0.addRoundedRect(
                    in: CGRect(x: 1, y: 4.5, width: 22, height: 15),
                    cornerSize: CGSize(width: 4.5, height: 4.5))
                $0.addLines([CGPoint(x: 10, y: 9), CGPoint(x: 15, y: 12), CGPoint(x: 10, y: 15)])
                $0.closeSubpath()
            }
        case .website:
            return outlined {
                $0.addEllipse(in: CGRect(x: 2, y: 2, width: 20, height: 20))
                $0.addEllipse(in: CGRect(x: 7.6, y: 2, width: 8.8, height: 20))
                $0.move(to: CGPoint(x: 2, y: 12))
                $0.addLine(to: CGPoint(x: 22, y: 12))
            }
        }
    }

    private func outlined(_ draw: (inout Path) -> Void) -> Path {
        var path = Path()
        draw(&path)
        return path.strokedPath(StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round, lineJoin: .round))
    }

    /// Smaller, around the middle of the grid.
    private func shrunk(_ path: Path, to scale: CGFloat) -> Path {
        let margin = Self.grid * (1 - scale) / 2
        return path.applying(CGAffineTransform(translationX: margin, y: margin).scaledBy(x: scale, y: scale))
    }
}

/// Brand marks from Simple Icons (CC0) on a grid of 24 by 24, pre-converted to absolute
/// move (M), line (L), cubic curve (C) and close (Z) commands.
private enum BrandMark: String {
    case imdbLetters =
        "M 4.795 8.26 L 4.795 15.62 L 2.89 15.62 L 2.89 8.26 L 4.795 8.26 Z M 11.33 8.26 L 11.33 15.62 L 9.671 15.62 L 9.671 10.65 L 9 15.62 L 7.813 15.62 L 7.114 10.76 L 7.108 15.62 L 5.44 15.62 L 5.44 8.26 L 7.908 8.26 C 7.983 8.708 8.057 9.23 8.139 9.834 L 8.41 11.71 L 8.85 8.26 L 11.33 8.26 Z M 14.31 9.589 C 14.38 9.63 14.43 9.697 14.45 9.793 C 14.48 9.888 14.49 10.1 14.49 10.44 L 14.49 13.29 C 14.49 13.78 14.45 14.08 14.39 14.19 C 14.33 14.3 14.16 14.36 13.89 14.36 L 13.89 9.521 C 14.09 9.521 14.23 9.542 14.31 9.589 Z M 14.29 15.62 C 14.74 15.62 15.09 15.6 15.31 15.55 C 15.54 15.5 15.73 15.41 15.88 15.28 C 16.04 15.16 16.15 14.99 16.21 14.76 C 16.27 14.54 16.31 14.1 16.31 13.44 L 16.31 10.86 C 16.31 10.16 16.28 9.691 16.24 9.454 C 16.19 9.217 16.09 8.999 15.92 8.81 C 15.75 8.613 15.5 8.477 15.18 8.389 C 14.86 8.308 14.32 8.26 13.41 8.26 L 11.98 8.26 L 11.98 15.62 L 14.29 15.62 Z M 19.43 13.84 C 19.43 14.19 19.41 14.42 19.37 14.51 C 19.34 14.61 19.18 14.65 19.07 14.65 C 18.96 14.65 18.88 14.61 18.85 14.52 C 18.8 14.43 18.78 14.22 18.78 13.9 L 18.78 11.95 C 18.78 11.62 18.8 11.41 18.84 11.32 C 18.87 11.24 18.95 11.2 19.06 11.2 C 19.17 11.2 19.33 11.24 19.37 11.35 C 19.41 11.44 19.43 11.64 19.43 11.95 L 19.43 13.84 Z M 16.95 8.26 L 16.95 15.62 L 18.67 15.62 L 18.78 15.16 C 18.94 15.35 19.11 15.49 19.3 15.58 C 19.48 15.67 19.76 15.72 19.98 15.72 C 20.28 15.72 20.54 15.64 20.76 15.48 C 20.97 15.33 21.12 15.14 21.18 14.92 C 21.23 14.7 21.27 14.38 21.27 13.94 L 21.27 11.87 C 21.27 11.43 21.25 11.14 21.23 11 C 21.21 10.86 21.16 10.72 21.06 10.58 C 20.96 10.44 20.82 10.33 20.64 10.25 C 20.45 10.17 20.24 10.13 19.98 10.13 C 19.76 10.13 19.48 10.18 19.29 10.26 C 19.11 10.35 18.94 10.48 18.78 10.66 L 18.78 8.26 L 16.95 8.26 Z"
    case x =
        "M 18.9 1.153 L 22.58 1.153 L 14.54 10.34 L 24 22.85 L 16.59 22.85 L 10.79 15.26 L 4.156 22.85 L 0.474 22.85 L 9.074 13.02 L 0 1.154 L 7.594 1.154 L 12.84 8.086 Z M 17.61 20.64 L 19.65 20.64 L 6.486 3.24 L 4.298 3.24 Z"
    case tiktok =
        "M 12.53 0.02 C 13.84 0 15.13 0.01 16.44 0 C 16.52 1.53 17.07 3.09 18.19 4.17 C 19.31 5.28 20.89 5.79 22.43 5.96 L 22.43 9.99 C 20.99 9.94 19.54 9.64 18.23 9.02 C 17.66 8.76 17.13 8.43 16.61 8.09 C 16.6 11.01 16.62 13.93 16.59 16.84 C 16.51 18.24 16.05 19.63 15.24 20.78 C 13.93 22.7 11.66 23.95 9.325 23.99 C 7.895 24.07 6.465 23.68 5.245 22.96 C 3.225 21.77 1.805 19.59 1.595 17.25 C 1.575 16.75 1.565 16.25 1.585 15.76 C 1.765 13.86 2.705 12.04 4.165 10.8 C 5.825 9.36 8.145 8.67 10.32 9.08 C 10.34 10.56 10.28 12.04 10.28 13.52 C 9.285 13.2 8.125 13.29 7.255 13.89 C 6.625 14.3 6.145 14.93 5.895 15.64 C 5.685 16.15 5.745 16.71 5.755 17.25 C 5.995 18.89 7.575 20.27 9.255 20.12 C 10.38 20.11 11.45 19.46 12.03 18.51 C 12.22 18.18 12.43 17.84 12.44 17.45 C 12.54 15.66 12.5 13.88 12.51 12.09 C 12.52 8.06 12.5 4.04 12.53 0.02 Z"

    var path: Path {
        var tokens = rawValue.split(separator: " ").makeIterator()
        func point() -> CGPoint? {
            guard let x = tokens.next().flatMap({ Double($0) }), let y = tokens.next().flatMap({ Double($0) })
            else { return nil }
            return CGPoint(x: x, y: y)
        }
        var path = Path()
        while let command = tokens.next() {
            switch command {
            case "M": if let p = point() { path.move(to: p) }
            case "L": if let p = point() { path.addLine(to: p) }
            case "C":
                if let c1 = point(), let c2 = point(), let p = point() {
                    path.addCurve(to: p, control1: c1, control2: c2)
                }
            case "Z": path.closeSubpath()
            default: return path
            }
        }
        return path
    }
}
