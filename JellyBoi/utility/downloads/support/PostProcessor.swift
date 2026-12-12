//
//  PostProcessor.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/15/26.
//

import Foundation
import LoggingKit

/// Moves a completed download into place. AetherEngine plays the original container, so no
/// remuxing or transcoding is performed on device.
public enum DownloadPostProcessor {
    public static func processDownloadedFile(
        itemTitle: String,
        tempLocation: URL,
        destinationURL: URL
    ) throws -> Int64 {
        let fileManager = FileManager.default

        if fileManager.fileExists(atPath: destinationURL.path) {
            try? fileManager.removeItem(at: destinationURL)
        }

        do {
            try fileManager.moveItem(at: tempLocation, to: destinationURL)
            AppLogger.info("Finalized download for '\(itemTitle)' as \(destinationURL.lastPathComponent)")

            let attributes = try fileManager.attributesOfItem(atPath: destinationURL.path)
            return attributes[.size] as? Int64 ?? 0
        } catch {
            try? fileManager.removeItem(at: destinationURL)
            throw error
        }
    }
}
