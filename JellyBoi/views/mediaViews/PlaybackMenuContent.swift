//
//  PlaybackMenuContent.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/29/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

// MARK: - Download Menu Action

enum MediaDownloadMenuAction: Equatable {
    case download
    case cancel
    case remove
}

// MARK: - Shared Action Metadata

enum MediaActionDescriptor {
    case addToCollection
    case addToPlaylist
    case favorite(isFavorite: Bool)

    var title: String {
        switch self {
        case .addToCollection: "Add to Collection"
        case .addToPlaylist: "Add to Playlist"
        case .favorite(let isFavorite): isFavorite ? "Remove from Favorites" : "Add to Favorites"
        }
    }

    var systemImage: String {
        switch self {
        case .addToCollection: "square.stack.3d.up"
        case .addToPlaylist: "music.note.list"
        case .favorite(let isFavorite): isFavorite ? "star.fill" : "star"
        }
    }
}

// MARK: - Shared Library & Download Actions Section

struct MediaActionsMenuSection: View {
    var isFavorite: Bool? = nil
    var downloadAction: MediaDownloadMenuAction? = nil
    var onAddToCollection: (() -> Void)? = nil
    var onAddToPlaylist: (() -> Void)? = nil
    var onToggleFavorite: (() -> Void)? = nil
    var onDownloadAction: (() -> Void)? = nil
    var removeFromParentTitle: String? = nil
    var onRemoveFromParent: (() -> Void)? = nil

    var hasAnyAction: Bool {
        onAddToCollection != nil
            || onAddToPlaylist != nil
            || (isFavorite != nil && onToggleFavorite != nil)
            || (downloadAction != nil && onDownloadAction != nil)
            || (removeFromParentTitle != nil && onRemoveFromParent != nil)
    }

    var body: some View {
        if let onAddToCollection {
            let descriptor = MediaActionDescriptor.addToCollection
            Button(action: onAddToCollection) {
                Label(descriptor.title, systemImage: descriptor.systemImage)
                    .tint(Color.mainOpp)
            }
        }

        if let onAddToPlaylist {
            let descriptor = MediaActionDescriptor.addToPlaylist
            Button(action: onAddToPlaylist) {
                Label(descriptor.title, systemImage: descriptor.systemImage)
                    .tint(Color.mainOpp)
            }
        }

        if let isFavorite, let onToggleFavorite {
            let descriptor = MediaActionDescriptor.favorite(isFavorite: isFavorite)
            Button(action: onToggleFavorite) {
                Label(descriptor.title, systemImage: descriptor.systemImage)
                    .tint(Color.mainOpp)
            }
        }

        if let downloadAction, let onDownloadAction {
            switch downloadAction {
            case .download:
                Button(action: onDownloadAction) {
                    Label("Download", systemImage: "arrow.down.circle")
                        .tint(Color.mainOpp)
                }
            case .cancel:
                Button(role: .destructive, action: onDownloadAction) {
                    Label("Stop Download", systemImage: "stop.circle")
                        .tint(Color.red)
                }
            case .remove:
                Button(role: .destructive, action: onDownloadAction) {
                    Label("Remove Download", systemImage: "trash")
                        .tint(Color.red)
                }
            }
        }

        if let removeFromParentTitle, let onRemoveFromParent {
            Button(role: .destructive, action: onRemoveFromParent) {
                Label(removeFromParentTitle, systemImage: "minus.circle")
                    .tint(Color.red)
            }
        }
    }
}

// MARK: - Playback + Card Context Menu

struct PlaybackMenuContent: View {
    var title: String? = nil
    var isInProgress: Bool = false
    var isWatched: Bool = false
    var isFavorite: Bool? = nil
    var downloadAction: MediaDownloadMenuAction? = nil
    var onContinueWatching: (() -> Void)? = nil
    var onStartFromBeginning: (() -> Void)? = nil
    var onStart: (() -> Void)? = nil
    var onResetProgress: (() -> Void)? = nil
    var onToggleFavorite: (() -> Void)? = nil
    var onAddToCollection: (() -> Void)? = nil
    var onAddToPlaylist: (() -> Void)? = nil
    var onDownloadAction: (() -> Void)? = nil
    var removeFromParentTitle: String? = nil
    var onRemoveFromParent: (() -> Void)? = nil

    private var actionsSection: MediaActionsMenuSection {
        MediaActionsMenuSection(
            isFavorite: isFavorite,
            downloadAction: downloadAction,
            onAddToCollection: onAddToCollection,
            onAddToPlaylist: onAddToPlaylist,
            onToggleFavorite: onToggleFavorite,
            onDownloadAction: onDownloadAction,
            removeFromParentTitle: removeFromParentTitle,
            onRemoveFromParent: onRemoveFromParent
        )
    }

    var body: some View {
        Section {
            if isInProgress || isWatched {
                if isInProgress, let onContinueWatching {
                    Button(action: onContinueWatching) {
                        Label("Continue Watching", systemImage: "play.fill")
                            .tint(Color.mainOpp)
                    }
                }

                if let onStartFromBeginning {
                    Button(action: onStartFromBeginning) {
                        Label("Start from Beginning", systemImage: "arrow.counterclockwise")
                            .tint(Color.mainOpp)
                    }
                }

                if let onResetProgress {
                    Button(role: .destructive, action: onResetProgress) {
                        Label("Reset Progress", systemImage: "xmark.circle")
                            .tint(Color.red)
                    }
                }
            } else {
                let startAction = onStart ?? onStartFromBeginning ?? onContinueWatching
                if let startAction {
                    Button(action: startAction) {
                        Label("Start", systemImage: "play.fill")
                            .tint(Color.mainOpp)
                    }
                }
            }
        } header: {
            if let title, !title.isEmpty {
                Text(title)
            }
        }

        if actionsSection.hasAnyAction {
            Section {
                actionsSection
            }
        }
    }
}

// MARK: - Shared Card Action & Context Menu Helpers

@MainActor
enum MediaCardActions {
    static func play(
        item: BaseItemDto,
        fromBeginning: Bool,
        playbackManager: PlaybackManager?,
        serverViewModel: ServerViewModel?,
        fallback: () -> Void
    ) {
        if item.type == .boxSet || item.type == .playlist {
            playbackManager?.playContainer(
                item: item,
                fromBeginning: fromBeginning,
                client: serverViewModel?.client,
                userID: serverViewModel?.currentUser?.id
            )
        } else if let type = item.type, [.movie, .episode, .series, .video, .trailer].contains(type) {
            playbackManager?.play(
                item: item,
                fromBeginning: fromBeginning,
                client: serverViewModel?.client,
                userID: serverViewModel?.currentUser?.id
            )
        } else {
            fallback()
        }
    }

    static func handleDownloadAction(
        for item: BaseItemDto,
        downloadManager: DownloadManager,
        client: JellyfinClient?,
        userID: String?,
        isOnline: Bool
    ) {
        switch downloadManager.downloadMenuAction(for: item, isOnline: isOnline) {
        case .download:
            guard let client else { return }
            downloadManager.startDownload(for: item, client: client, userID: userID)
        case .cancel:
            downloadManager.cancelDownloads(for: item)
        case .remove:
            downloadManager.deleteDownloads(for: item)
        case nil:
            break
        }
    }
}

struct CardContextMenuView: View {
    let item: BaseItemDto
    let isInProgress: Bool
    let isWatched: Bool
    let isFavorite: Bool
    let serverViewModel: ServerViewModel?
    let onContinueWatching: () -> Void
    let onStartFromBeginning: () -> Void
    let onStart: () -> Void
    let onResetProgress: () -> Void
    let onToggleFavorite: () -> Void
    var removeFromParentTitle: String? = nil
    var onRemoveFromParent: (() -> Void)? = nil

    @Environment(DownloadManager.self) private var downloadManager
    @Environment(\.presentMediaOrganizationSheet) private var presentOrganizationSheet

    var body: some View {
        let isOnline = serverViewModel?.isOnline == true
        let canOrganize = serverViewModel?.canOrganize(item) == true
        let downloadAction = downloadManager.downloadMenuAction(for: item, isOnline: isOnline)

        PlaybackMenuContent(
            title: item.contextMenuTitle(),
            isInProgress: isInProgress,
            isWatched: isWatched,
            isFavorite: isOnline ? isFavorite : nil,
            downloadAction: downloadAction,
            onContinueWatching: onContinueWatching,
            onStartFromBeginning: onStartFromBeginning,
            onStart: onStart,
            onResetProgress: onResetProgress,
            onToggleFavorite: isOnline ? onToggleFavorite : nil,
            onAddToCollection: canOrganize ? {
                presentOrganizationSheet(.collection(item))
            } : nil,
            onAddToPlaylist: canOrganize ? {
                presentOrganizationSheet(.playlist(item))
            } : nil,
            onDownloadAction: downloadAction != nil ? {
                MediaCardActions.handleDownloadAction(
                    for: item,
                    downloadManager: downloadManager,
                    client: serverViewModel?.client,
                    userID: serverViewModel?.currentUser?.id,
                    isOnline: isOnline
                )
            } : nil,
            removeFromParentTitle: removeFromParentTitle,
            onRemoveFromParent: onRemoveFromParent
        )
    }
}
