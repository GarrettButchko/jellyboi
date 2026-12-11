//
//  MediaEventBus.swift
//  JellyBoi
//

import Foundation
import JellyfinAPI

/// Typed domain events published across ViewModels and services, replacing
/// untyped `NotificationCenter` broadcasts and `userInfo` dictionaries.
enum MediaEvent: @unchecked Sendable {
    case userDataChanged([UserItemDataDto])
    case progressUpdated(itemID: String, positionTicks: Int, durationTicks: Int?)
    case containerContentsChanged(containerID: String)
}

/// Multi-subscriber typed `AsyncStream` event bus isolated to the main actor.
@MainActor
final class MediaEventBus {
    private var continuations: [UUID: AsyncStream<MediaEvent>.Continuation] = [:]

    init() {}

    /// Creates a new stream of domain events. Each subscriber maintains its own stream
    /// until its consuming task is cancelled.
    func events() -> AsyncStream<MediaEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            continuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.continuations.removeValue(forKey: id)
                }
            }
        }
    }

    func publish(_ event: MediaEvent) {
        for continuation in continuations.values {
            continuation.yield(event)
        }
    }

    func publishUserData(_ dtos: [UserItemDataDto]) {
        guard !dtos.isEmpty else { return }
        publish(.userDataChanged(dtos))
    }

    func publishProgress(itemID: String, positionTicks: Int, durationTicks: Int?) {
        publish(.progressUpdated(itemID: itemID, positionTicks: positionTicks, durationTicks: durationTicks))
    }

    func publishContainerContentsChanged(containerID: String) {
        guard !containerID.isEmpty else { return }
        publish(.containerContentsChanged(containerID: containerID))
    }
}
