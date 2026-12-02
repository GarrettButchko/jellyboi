//
//  YouTubeTrailer.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import Foundation

/// Extracts a YouTube video ID from the remote trailer URLs stored in Jellyfin metadata.
nonisolated enum YouTubeTrailer {

    static func videoID(from urlString: String?) -> String? {
        guard let urlString, let url = URL(string: urlString) else { return nil }
        guard let host = url.host?.lowercased() else { return nil }

        if host == "youtu.be" || host.hasSuffix(".youtu.be") {
            return sanitized(url.pathComponents.dropFirst().first)
        }

        guard host.contains("youtube.com") || host.contains("youtube-nocookie.com") else {
            return nil
        }

        if let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
           let value = queryItems.first(where: { $0.name == "v" })?.value {
            return sanitized(value)
        }

        let pathComponents = url.pathComponents.filter { $0 != "/" }
        if let markerIndex = pathComponents.firstIndex(where: { ["embed", "v", "shorts"].contains($0) }),
           pathComponents.indices.contains(markerIndex + 1) {
            return sanitized(pathComponents[markerIndex + 1])
        }

        return nil
    }

    /// Keeps only URL-safe ID characters and rejects anything that is not a full video ID.
    private static func sanitized(_ value: String?) -> String? {
        guard let value else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = value.unicodeScalars.filter { allowed.contains($0) }
        let id = String(String.UnicodeScalarView(cleaned))
        return id.count == 11 ? id : nil
    }
}
