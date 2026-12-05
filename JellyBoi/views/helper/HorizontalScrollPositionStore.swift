//
//  HorizontalScrollPositionStore.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/4/26.
//

import SwiftUI
import Observation

/// Session-scoped storage for horizontal scroll positions across views.
///
/// Stored offsets use `@ObservationIgnored` so continuous scroll updates never trigger
/// SwiftUI view invalidations; views only read from the store when mounting or restoring.
@Observable
@MainActor
final class HorizontalScrollPositionStore {

    static let shared = HorizontalScrollPositionStore()

    struct EpisodeScrollState: Equatable, Sendable {
        var episodeID: String
        var seasonIndex: Int
    }

    @ObservationIgnored
    private var xOffsets: [String: CGFloat] = [:]

    @ObservationIgnored
    private var episodeStates: [String: EpisodeScrollState] = [:]

    func xOffset(for key: String) -> CGFloat {
        xOffsets[key] ?? 0
    }

    func setXOffset(_ offset: CGFloat, for key: String) {
        let sanitized = max(0, offset)
        if sanitized <= 0.5 {
            xOffsets.removeValue(forKey: key)
        } else {
            xOffsets[key] = sanitized
        }
    }

    func episodeState(for key: String) -> EpisodeScrollState? {
        episodeStates[key]
    }

    func setEpisodeState(_ state: EpisodeScrollState?, for key: String) {
        if let state {
            episodeStates[key] = state
        } else {
            episodeStates.removeValue(forKey: key)
        }
    }

    func reset() {
        xOffsets.removeAll()
        episodeStates.removeAll()
    }
}

extension EnvironmentValues {
    @Entry var horizontalScrollStore: HorizontalScrollPositionStore = .shared
}

// MARK: - View Modifier

private struct HorizontalScrollMetrics: Equatable, Sendable {
    let offsetX: CGFloat
    let maxOffsetX: CGFloat
    let hasValidLayout: Bool
}

private struct HorizontalScrollPersistenceModifier: ViewModifier {
    let id: String?
    @Environment(\.horizontalScrollStore) private var store

    @ViewBuilder
    func body(content: Content) -> some View {
        if let id, !id.isEmpty {
            HorizontalScrollPersistenceContainer(
                id: id,
                store: store,
                initialOffset: store.xOffset(for: id),
                content: content
            )
        } else {
            content
        }
    }
}

private struct HorizontalScrollPersistenceContainer<Content: View>: View {
    let id: String
    let store: HorizontalScrollPositionStore
    let content: Content

    @State private var position: ScrollPosition
    @State private var targetOffset: CGFloat
    @State private var hasRestored: Bool
    @State private var restorationAttempts: Int = 0
    @State private var isUserInteracting: Bool = false

    init(
        id: String,
        store: HorizontalScrollPositionStore,
        initialOffset: CGFloat,
        content: Content
    ) {
        self.id = id
        self.store = store
        self.content = content

        let clampedInitial = max(0, initialOffset)
        self._position = State(initialValue: clampedInitial > 0 ? ScrollPosition(x: clampedInitial) : ScrollPosition())
        self._targetOffset = State(initialValue: clampedInitial)
        self._hasRestored = State(initialValue: clampedInitial <= 0)
    }

    var body: some View {
        content
            .scrollPosition($position)
            .onScrollPhaseChange { _, newPhase in
                if newPhase == .interacting {
                    isUserInteracting = true
                    hasRestored = true
                } else if newPhase == .idle {
                    isUserInteracting = false
                }
            }
            .onScrollGeometryChange(for: HorizontalScrollMetrics.self) { geometry in
                let offsetX = max(0, geometry.contentOffset.x + geometry.contentInsets.leading)
                let totalWidth = geometry.contentSize.width + geometry.contentInsets.leading + geometry.contentInsets.trailing
                let maxOffsetX = max(0, totalWidth - geometry.containerSize.width)
                return HorizontalScrollMetrics(
                    offsetX: offsetX,
                    maxOffsetX: maxOffsetX,
                    hasValidLayout: geometry.containerSize.width > 0 && geometry.contentSize.width > 0
                )
            } action: { _, newMetrics in
                handleMetricsChange(newMetrics)
            }
            .onChange(of: id) { _, newID in
                let saved = max(0, store.xOffset(for: newID))
                targetOffset = saved
                restorationAttempts = 0
                hasRestored = saved <= 0
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    position.scrollTo(x: saved)
                }
            }
    }

    private func handleMetricsChange(_ metrics: HorizontalScrollMetrics) {
        guard metrics.hasValidLayout else { return }

        if !hasRestored && targetOffset > 0 && !isUserInteracting {
            // Wait until the content is wider than its container before restoring,
            // so transient LazyHStack sizing frames don't clobber the saved offset.
            guard metrics.maxOffsetX > 0 else { return }

            let clampedTarget = min(targetOffset, metrics.maxOffsetX)
            let delta = abs(metrics.offsetX - clampedTarget)

            if delta <= 2.0 || (restorationAttempts > 0 && metrics.offsetX > 0 && delta <= 24.0) {
                hasRestored = true
                store.setXOffset(metrics.offsetX, for: id)
                return
            }

            if restorationAttempts < 3 {
                restorationAttempts += 1
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    position.scrollTo(x: clampedTarget)
                }
                return
            }

            hasRestored = true
        }

        if hasRestored {
            store.setXOffset(metrics.offsetX, for: id)
        }
    }
}

extension View {
    /// Remembers and restores the horizontal scroll offset of a `ScrollView(.horizontal)`
    /// across view appearances and navigation changes for the current app session.
    func rememberHorizontalScrollPosition(id: String?) -> some View {
        modifier(HorizontalScrollPersistenceModifier(id: id))
    }
}
