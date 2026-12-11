//
//  StorageSettingsView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 11/04/26.
//

import SwiftUI
import BaseColors
import StatusOverlayKit

struct StorageSettingsView: View {
    @Environment(DownloadManager.self) private var downloadManager

    @State private var viewModel: StorageSettingsViewModel
    @State private var showDeleteAllDownloadsAlert = false

    init(dependencies: AppDependencies) {
        _viewModel = State(initialValue: dependencies.makeStorageSettingsViewModel())
    }

    var body: some View {
        List {
            // MARK: - Device Storage Overview
            Section {
                deviceStorageView
            } header: {
                Text("Device Storage")
            }

            // MARK: - Image Cache
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Image Cache")
                        Text("Thumbnails, posters, and backdrops cached for fast browsing.")
                            .font(.subheadline)
                            .foregroundStyle(Color.mainOpp.opacity(0.6))
                    }
                    Spacer()
                    Text(viewModel.formattedBytes(Int64(viewModel.imageCacheBytes)))
                        .foregroundStyle(Color.mainOpp.opacity(0.75))
                }
                .padding(.vertical, 4)

                Button {
                    refreshMediaArtwork()
                } label: {
                    HStack {
                        Text("Refresh Media Artwork")
                        Spacer()
                        if viewModel.isRefreshingArtwork {
                            ProgressView()
                        }
                    }
                }
                .disabled(viewModel.isRefreshingArtwork || viewModel.isClearingImageCache)

                Button(role: .destructive) {
                    clearImageCache()
                } label: {
                    HStack {
                        Text("Clear Image Cache")
                        Spacer()
                        if viewModel.isClearingImageCache {
                            ProgressView()
                                .tint(.red)
                        }
                    }
                }
                .disabled(viewModel.isClearingImageCache || viewModel.isRefreshingArtwork || viewModel.imageCacheBytes == 0)
            } header: {
                Text("Artwork & Caches")
            } footer: {
                Text("Refreshing artwork purges cached images and reloads the latest artwork from your server. Clearing image cache removes all cached images to free disk space.")
            }

            // MARK: - Downloads Storage
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Offline Media")
                        Text("\(viewModel.offlineItemsCount) item(s) saved for offline playback.")
                            .font(.subheadline)
                            .foregroundStyle(Color.mainOpp.opacity(0.6))
                    }
                    Spacer()
                    Text(viewModel.formattedBytes(viewModel.downloadsBytes))
                        .foregroundStyle(Color.mainOpp.opacity(0.75))
                }
                .padding(.vertical, 4)

                Button(role: .destructive) {
                    showDeleteAllDownloadsAlert = true
                } label: {
                    HStack {
                        Text("Delete All Downloads")
                    }
                }
                .disabled(viewModel.isDeleteDownloadsDisabled)
            } header: {
                Text("Offline Downloads")
            } footer: {
                Text("Deleting all downloads will remove all stored media files and cannot be undone.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.bg.ignoresSafeArea())
        .navigationTitle("Storage & Cache")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.refreshSizes()
        }
        .onChange(of: downloadManager.queue) {
            Task {
                await viewModel.refreshSizes()
            }
        }
        .confirmationDialog(
            "Delete All Downloads?",
            isPresented: $showDeleteAllDownloadsAlert,
            titleVisibility: .visible
        ) {
            Button("Delete All Downloads", role: .destructive) {
                Task {
                    await viewModel.deleteAllDownloads()
                    TransientStatusSignal.shared.pending = StatusMessage(
                        title: "Downloads Cleared",
                        subtitle: "All offline media files deleted",
                        icon: "trash",
                        tint: .red
                    )
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will permanently delete all downloaded movies, episodes, and remuxed video files from your device.")
        }
    }

    // MARK: - Device Storage View

    @ViewBuilder
    private var deviceStorageView: some View {
        let available = viewModel.availableBytes
        let total = viewModel.totalBytes
        let jellyBoiBytes = Int64(viewModel.imageCacheBytes) + viewModel.downloadsBytes
        let used = max(0, total - available)
        let otherUsed = max(0, used - jellyBoiBytes)
        let usedFraction = total > 0 ? Double(used) / Double(total) : 0.0
        let jellyBoiFraction = total > 0 ? Double(jellyBoiBytes) / Double(total) : 0.0
        let otherFraction = total > 0 ? Double(otherUsed) / Double(total) : 0.0

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Available Capacity")
                Spacer()
                Text("\(viewModel.formattedBytes(available)) free of \(viewModel.formattedBytes(total))")
                    .font(.subheadline)
                    .foregroundStyle(Color.mainOpp.opacity(0.6))
            }

            GeometryReader { proxy in
                let totalWidth = proxy.size.width
                let totalUsedWidth = used > 0 ? max(8, min(totalWidth, totalWidth * usedFraction)) : 0

                let (displayOtherWidth, displayJellyBoiWidth): (CGFloat, CGFloat) = {
                    guard totalUsedWidth > 0 else { return (0, 0) }

                    if jellyBoiBytes > 0 && otherUsed > 0 {
                        let rawJellyBoi = totalWidth * jellyBoiFraction
                        let rawOther = totalWidth * otherFraction
                        let minSegmentWidth: CGFloat = 6

                        if rawJellyBoi < minSegmentWidth {
                            let jelly = min(minSegmentWidth, totalUsedWidth / 2)
                            return (totalUsedWidth - jelly, jelly)
                        } else if rawOther < minSegmentWidth {
                            let other = min(minSegmentWidth, totalUsedWidth / 2)
                            return (other, totalUsedWidth - other)
                        } else {
                            return (totalUsedWidth - rawJellyBoi, rawJellyBoi)
                        }
                    } else if jellyBoiBytes > 0 {
                        return (0, totalUsedWidth)
                    } else {
                        return (totalUsedWidth, 0)
                    }
                }()

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.subTwo)
                        .frame(height: 8)

                    if totalUsedWidth > 0 {
                        HStack(spacing: 0) {
                            if displayOtherWidth > 0 {
                                Rectangle()
                                    .fill(Color.blue)
                                    .frame(width: displayOtherWidth)
                            }
                            if displayJellyBoiWidth > 0 {
                                Rectangle()
                                    .fill(Color.purple)
                                    .frame(width: displayJellyBoiWidth)
                            }
                        }
                        .frame(width: totalUsedWidth, height: 8)
                        .clipShape(Capsule())
                    }
                }
            }
            .frame(height: 8)

            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    Circle().fill(Color.blue).frame(width: 8, height: 8)
                    Text("Other: \(viewModel.formattedBytes(otherUsed))")
                        .font(.caption)
                        .foregroundStyle(Color.mainOpp.opacity(0.6))
                }
                HStack(spacing: 6) {
                    Circle().fill(Color.purple).frame(width: 8, height: 8)
                    Text("JellyBoi: \(viewModel.formattedBytes(jellyBoiBytes))")
                        .font(.caption)
                        .foregroundStyle(Color.mainOpp.opacity(0.6))
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Helpers

    private func refreshMediaArtwork() {
        Task {
            guard await viewModel.refreshMediaArtwork() else { return }
            TransientStatusSignal.shared.pending = StatusMessage(
                title: "Artwork Refreshed",
                subtitle: "Updated media artwork",
                icon: "arrow.clockwise",
                tint: .green
            )
        }
    }

    private func clearImageCache() {
        Task {
            await viewModel.clearImageCache()
            TransientStatusSignal.shared.pending = StatusMessage(
                title: "Image Cache Cleared",
                subtitle: "Freed artwork disk storage",
                icon: "checkmark.circle.fill",
                tint: .green
            )
        }
    }
}
