import Foundation

enum TabFileError: LocalizedError {
    case unreadable, tooLarge, older, noStrings

    var errorDescription: String? {
        switch self {
        case .unreadable: localized("This Guitar Pro file is damaged or can’t be read.")
        case .tooLarge: localized("This file is too large to open as a tab.")
        case .older: localized("Save this file as Guitar Pro 5 (.gp5) or .gp, then import it again.")
        case .noStrings: localized("This file only has drums or parts without strings. Choose one with a guitar or bass part.")
        }
    }
}

/// Files from outside are read by what they contain, whatever they are called.
enum TabFile {
    static let extensions = ["gp", "gp5", "gp3", "gp4", "gpx"]
    static let limit = 32 << 20

    static func read(_ data: Data) throws -> TabTune {
        guard data.count <= limit else { throw TabFileError.tooLarge }
        let head = String(decoding: data.prefix(31), as: UTF8.self)
        if head.hasPrefix("PK") { return try GuitarProArchive.read(data) }
        if head.contains("FICHIER GUITAR PRO v5") { return try GuitarProStream.read(data) }
        if head.contains("FICHIER GUITAR PRO") || head.hasPrefix("BCF") { throw TabFileError.older }
        throw TabFileError.unreadable
    }
}
