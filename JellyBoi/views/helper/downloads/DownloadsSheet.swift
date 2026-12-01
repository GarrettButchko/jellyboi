//
//  DownloadsSheet.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/23/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

// MARK: - Downloads Sheet Configuration

enum DownloadsSheetMode: Identifiable, Equatable {
    case allActive
    case group(id: String)

    var id: String {
        switch self {
        case .allActive: return "allActive"
        case .group(let id): return "group-\(id)"
        }
    }
}

private enum SheetAlert: Identifiable {
    case cancelLeaf(DownloadEntry)
    case deleteLeaf(DownloadEntry)
    case cancelGroup(DownloadEntry)
    case cancelAll

    var id: String {
        switch self {
        case .cancelLeaf(let entry): return "cancel-\(entry.id)"
        case .deleteLeaf(let entry): return "delete-\(entry.id)"
        case .cancelGroup(let entry): return "cancelGroup-\(entry.id)"
        case .cancelAll: return "cancelAll"
        }
    }

    var title: String {
        switch self {
        case .cancelLeaf(let entry): return entry.status == .failed ? "Download Failed" : "Cancel Download?"
        case .deleteLeaf: return "Delete Download?"
        case .cancelGroup, .cancelAll: return "Cancel All Downloads?"
        }
    }
}

struct DownloadsSheet: View {
    let initialMode: DownloadsSheetMode

    init(mode: DownloadsSheetMode = .allActive) {
        self.initialMode = mode
    }

    private static let sheetAnimation = Animation.snappy(duration: 0.34, extraBounce: 0.04)
    private static let progressAnimation = Animation.smooth(duration: 0.28)

    @Environment(DownloadManager.self) private var downloadManager
    @Environment(LibraryViewModel.self) private var library
    @Environment(ServerViewModel.self) private var serverViewModel

    @State private var selectedGroupID: String?
    @State private var activeAlert: SheetAlert?
    @State private var isScrolledUnder = false
    @State private var topBarHeight: CGFloat = 0
    @State private var listHeight: CGFloat = 0

    // MARK: - Navigation & Data

    private var activeGroupID: String? {
        if let selectedGroupID { return selectedGroupID }
        if case .group(let id) = initialMode { return id }
        return nil
    }

    private var activeGroupName: String? {
        activeGroupID.flatMap { library[$0]?.name }
    }

    private var isDisplayingGroup: Bool { activeGroupID != nil }
    private var canNavigateBack: Bool { selectedGroupID != nil }

    private var overviewEntries: [DownloadEntry] {
        downloadManager.activeEntries
    }

    private var activeLeaves: [DownloadEntry] {
        downloadManager.activeLeaves
    }

    private var groupLeaves: [DownloadEntry] {
        guard let groupID = activeGroupID else { return [] }
        let raw: [DownloadEntry]
        if let groupEntry = downloadManager.queue.first(where: { $0.id == groupID && $0.isGroup }) {
            raw = groupEntry.leaves
        } else {
            raw = downloadManager.allLeaves.filter {
                library[$0.id]?.seriesID == groupID || library[$0.id]?.parentBackdropItemID == groupID
            }
        }
        return raw.sorted { a, b in
            let itemA = library[a.id]
            let itemB = library[b.id]
            let sA = itemA?.parentIndexNumber ?? 1
            let sB = itemB?.parentIndexNumber ?? 1
            if sA != sB { return sA < sB }
            let eA = itemA?.indexNumber ?? 1
            let eB = itemB?.indexNumber ?? 1
            if eA != eB { return eA < eB }
            return a.displayTitle(using: library).localizedStandardCompare(b.displayTitle(using: library)) == .orderedAscending
        }
    }

    private var groupActiveLeaves: [DownloadEntry] {
        groupLeaves.filter { $0.status != .completed }
    }

    private var isCollectionGroup: Bool {
        guard let groupID = activeGroupID else { return false }
        let kind = library[groupID]?.type
        return kind == .boxSet || kind == .playlist
    }

    private var overallProgress: Double {
        let leaves = isDisplayingGroup ? groupLeaves : activeLeaves
        guard !leaves.isEmpty else { return 0 }
        let sum = leaves.reduce(0.0) { $0 + downloadManager.progress(for: $1.id).fraction }
        return sum / Double(leaves.count)
    }

    private var subtitleText: String {
        let count = isDisplayingGroup ? groupActiveLeaves.count : activeLeaves.count
        let allEpisodes = isDisplayingGroup ? !isCollectionGroup : (!activeLeaves.isEmpty && activeLeaves.allSatisfy { library[$0.id]?.type == .episode })
        let word = allEpisodes ? (count == 1 ? "episode" : "episodes") : (count == 1 ? "item" : "items")
        let percent = Int((overallProgress * 100).rounded())
        return "\(count) \(word) left • \(percent)%"
    }

    private var hasActiveItems: Bool {
        isDisplayingGroup ? !groupActiveLeaves.isEmpty : !activeLeaves.isEmpty
    }

    private var shouldShowTopBar: Bool {
        isDisplayingGroup ? !groupLeaves.isEmpty : overviewEntries.count > 1
    }

    // MARK: - Presentation Detents

    @MainActor
    private var halfScreenHeight: CGFloat {
        #if canImport(UIKit)
        if let windowScene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
           let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first {
            return window.bounds.height * 0.5
        }
        #endif
        return 420
    }

    private var presentationDetents: Set<PresentationDetent> {
        let topH = shouldShowTopBar ? topBarHeight : 0
        let spacing: CGFloat = shouldShowTopBar ? 16 : 24
        let total = topH + listHeight + spacing
        let minHeight: CGFloat = isDisplayingGroup ? 160 : 90
        return (listHeight > 0 && total < halfScreenHeight)
            ? [.height(max(minHeight, total))]
            : [.fraction(0.5)]
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView {
                ZStack(alignment: .top) {
                    if isDisplayingGroup {
                        contentList(items: groupLeaves)
                            .id(activeGroupID ?? "group")
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    } else {
                        contentList(items: overviewEntries)
                            .id("overview")
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                }
                .animation(Self.sheetAnimation, value: activeGroupID)
            }
            .clipped()
            .animation(Self.sheetAnimation, value: shouldShowTopBar)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                (geometry.contentOffset.y + geometry.contentInsets.top) > 2
            } action: { _, isScrolled in
                isScrolledUnder = isScrolled
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if shouldShowTopBar {
                    integratedTopBar
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .alert(
                activeAlert?.title ?? "",
                isPresented: Binding(get: { activeAlert != nil }, set: { if !$0 { activeAlert = nil } }),
                presenting: activeAlert
            ) { alert in
                alertButtons(for: alert)
            } message: { alert in
                alertMessage(for: alert)
            }
        }
        .presentationDetents(presentationDetents)
        .presentationDragIndicator(.visible)
        .animation(Self.sheetAnimation, value: presentationDetents)
    }

    // MARK: - Content

    @ViewBuilder
    private func contentList(items: [DownloadEntry]) -> some View {
        ZStack(alignment: .top) {
            if !items.isEmpty {
                VStack(spacing: 10) {
                    ForEach(items) { entry in
                        Group {
                            if !isDisplayingGroup && entry.isGroup {
                                groupRow(entry)
                            } else {
                                leafRow(entry)
                            }
                        }
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.96)),
                            removal: .opacity.combined(with: .scale(scale: 0.9))
                        ))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, isDisplayingGroup || shouldShowTopBar ? 12 : 24)
            } else {
                EmptyStateView(
                    icon: isDisplayingGroup ? "tv" : "arrow.down.circle",
                    title: isDisplayingGroup ? "No Downloads" : "No Active Downloads",
                    message: isDisplayingGroup
                        ? "No downloaded items found for \(activeGroupName ?? "group")."
                        : "Media you download will appear here while downloading."
                )
                .padding(.top, shouldShowTopBar ? 40 : 28)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(Self.sheetAnimation, value: items.isEmpty)
        .animation(Self.sheetAnimation, value: items.map(\.id))
        .animation(Self.sheetAnimation, value: items.map(\.status))
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { newHeight in
            if abs(newHeight - listHeight) >= 1 {
                listHeight = newHeight
            }
        }
    }

    // MARK: - Integrated Top Bar

    private var integratedTopBar: some View {
        VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                if canNavigateBack {
                    Button {
                        withAnimation(Self.sheetAnimation) {
                            selectedGroupID = nil
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.mainOpp)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DownloadsSquareActionButtonStyle())
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(isDisplayingGroup ? (activeGroupName ?? "Downloads") : "Downloads")
                        .font(isDisplayingGroup ? .system(.title3, design: .rounded, weight: .bold) : .system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(Color.mainOpp)
                        .lineLimit(1)
                        .contentTransition(.opacity)

                    if isDisplayingGroup ? !groupLeaves.isEmpty : !activeLeaves.isEmpty {
                        Text(subtitleText)
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color.mainOpp.opacity(0.6))
                            .contentTransition(.numericText())
                            .animation(Self.progressAnimation, value: subtitleText)
                    }
                }

                Spacer()

                if hasActiveItems {
                    Button { activeAlert = .cancelAll } label: {
                        Image(systemName: "square.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Color.mainOpp)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DownloadsSquareActionButtonStyle())
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }

            if hasActiveItems {
                ProgressView(value: overallProgress)
                    .tint(Color.appAccent)
                    .animation(Self.progressAnimation, value: overallProgress)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 12)
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { newHeight in
            if abs(newHeight - topBarHeight) >= 1 {
                topBarHeight = newHeight
            }
        }
        .background(
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(isScrolledUnder ? 1 : 0)
                .ignoresSafeArea(edges: .top)
        )
        .overlay(alignment: .bottom) {
            Divider().opacity(isScrolledUnder ? 0.35 : 0)
        }
        .animation(.easeInOut(duration: 0.2), value: isScrolledUnder)
        .animation(Self.sheetAnimation, value: hasActiveItems)
        .animation(Self.sheetAnimation, value: activeGroupID)
    }

    // MARK: - Rows

    private func groupRow(_ entry: DownloadEntry) -> some View {
        let active = entry.activeLeaves
        let leftCount = active.count
        let groupProgress = downloadManager.progress(for: entry)
        let groupPercent = Int(groupProgress * 100)
        let status = entry.status
        let isCollection = library[entry.id]?.type == .boxSet || library[entry.id]?.type == .playlist
        let itemWord = isCollection ? (leftCount == 1 ? "item" : "items") : (leftCount == 1 ? "episode" : "episodes")

        let subtitle: String = {
            if status == .failed {
                return "\(leftCount) \(itemWord) left (Failed)"
            }
            if active.count == 1, let single = active.first,
               single.status == .downloading || single.status.isConverting,
               let time = DownloadEntry.formattedRemainingTime(from: downloadManager.progress(for: single.id).eta) {
                return "\(leftCount) left • \(time)"
            }
            return "\(leftCount) \(itemWord) left"
        }()

        return HStack(spacing: 12) {
            Button {
                withAnimation(Self.sheetAnimation) {
                    selectedGroupID = entry.id
                }
            } label: {
                HStack(spacing: 12) {
                    DownloadThumbnailView(entry: entry, client: serverViewModel.client, size: .regular)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.displayTitle(using: library))
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.mainOpp)
                            .lineLimit(1)

                        ProgressView(value: groupProgress)
                            .tint(Color.accentColor)
                            .animation(Self.progressAnimation, value: groupProgress)

                        HStack {
                            HStack(spacing: 4) {
                                Image(systemName: status.icon)
                                    .font(.system(size: 11, weight: .medium))
                                    .contentTransition(.symbolEffect(.replace))
                                Text(subtitle)
                                    .contentTransition(.opacity)
                            }
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Color.mainOpp.opacity(0.6))
                            .animation(Self.progressAnimation, value: subtitle)

                            Spacer()

                            Text("\(groupPercent)%")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Color.mainOpp.opacity(0.8))
                                .contentTransition(.numericText())
                                .animation(Self.progressAnimation, value: groupPercent)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Button { activeAlert = .cancelGroup(entry) } label: {
                    Image(systemName: "square.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.mainOpp)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DownloadsSquareActionButtonStyle())

                Button {
                    withAnimation(Self.sheetAnimation) {
                        selectedGroupID = entry.id
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.mainOpp.opacity(0.35))
                        .frame(width: 16, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .animation(Self.sheetAnimation, value: status)
    }

    private func leafRow(_ leaf: DownloadEntry) -> some View {
        let itemProgress = downloadManager.progress(for: leaf.id)
        let itemPercent = Int(itemProgress.fraction * 100)
        let statusText = leaf.statusText(progress: itemProgress)
        let isCompleted = leaf.status == .completed
        let isFailed = leaf.status == .failed

        return HStack(spacing: 12) {
            DownloadThumbnailView(entry: leaf, client: serverViewModel.client, size: .regular)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(leaf.displayTitle(using: library))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.mainOpp)
                        .lineLimit(1)

                    if isFailed {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white, Color.red)
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    }
                }

                if isCompleted {
                    Text(leaf.formattedFileSize(progress: itemProgress))
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Color.mainOpp.opacity(0.6))
                        .transition(.opacity)
                } else if isFailed {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.red)
                        Text(leaf.errorMessage ?? "Download or conversion failed")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.red)
                            .lineLimit(1)
                    }
                    .transition(.opacity)
                } else {
                    ProgressView(value: itemProgress.fraction)
                        .tint(Color.accentColor)
                        .animation(Self.progressAnimation, value: itemProgress.fraction)

                    HStack {
                        HStack(spacing: 4) {
                            Image(systemName: leaf.status.icon)
                                .font(.system(size: 11, weight: .medium))
                                .contentTransition(.symbolEffect(.replace))
                            Text(statusText)
                                .contentTransition(.opacity)
                        }
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Color.mainOpp.opacity(0.6))
                        .animation(Self.progressAnimation, value: statusText)

                        Spacer()

                        if leaf.status != .queued {
                            Text("\(itemPercent)%")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Color.mainOpp.opacity(0.8))
                                .contentTransition(.numericText())
                                .animation(Self.progressAnimation, value: itemPercent)
                                .transition(.opacity)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                if isCompleted {
                    Button { activeAlert = .deleteLeaf(leaf) } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.red)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DownloadsSquareActionButtonStyle())
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                } else {
                    if isFailed {
                        Button {
                            withAnimation(Self.sheetAnimation) {
                                downloadManager.resumeDownload(id: leaf.id, client: serverViewModel.client)
                            }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.mainOpp)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(DownloadsSquareActionButtonStyle())
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                    }

                    Button { activeAlert = .cancelLeaf(leaf) } label: {
                        Image(systemName: "square.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Color.mainOpp)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DownloadsSquareActionButtonStyle())
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
        }
        .padding(14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .animation(Self.sheetAnimation, value: leaf.status)
    }

    // MARK: - Alerts

    @ViewBuilder
    private func alertButtons(for alert: SheetAlert) -> some View {
        switch alert {
        case .cancelLeaf(let entry):
            if entry.status == .failed {
                Button("Remove", role: .destructive) {
                    withAnimation(Self.sheetAnimation) {
                        downloadManager.cancelDownload(id: entry.id)
                    }
                }
                Button("Retry") {
                    withAnimation(Self.sheetAnimation) {
                        downloadManager.resumeDownload(id: entry.id, client: serverViewModel.client)
                    }
                }
                Button("Acknowledge", role: .cancel) {
                    withAnimation(Self.sheetAnimation) {
                        downloadManager.cancelDownload(id: entry.id)
                    }
                }
            } else {
                Button("Cancel Download", role: .destructive) {
                    withAnimation(Self.sheetAnimation) {
                        downloadManager.cancelDownload(id: entry.id)
                    }
                }
                Button("Keep", role: .cancel) {}
            }
        case .deleteLeaf(let entry):
            Button("Delete", role: .destructive) {
                withAnimation(Self.sheetAnimation) {
                    downloadManager.deleteDownload(id: entry.id)
                }
            }
            Button("Cancel", role: .cancel) {}
        case .cancelGroup(let entry):
            Button("Cancel All", role: .destructive) {
                withAnimation(Self.sheetAnimation) {
                    downloadManager.cancelDownloads(ids: entry.activeLeaves.map(\.id))
                }
            }
            Button("Keep", role: .cancel) {}
        case .cancelAll:
            Button("Cancel All", role: .destructive) {
                withAnimation(Self.sheetAnimation) {
                    let ids = (isDisplayingGroup ? groupActiveLeaves : activeLeaves).map(\.id)
                    downloadManager.cancelDownloads(ids: ids)
                }
            }
            Button("Keep", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func alertMessage(for alert: SheetAlert) -> some View {
        switch alert {
        case .cancelLeaf(let entry):
            if entry.status == .failed {
                Text(entry.errorMessage ?? "An error occurred during download or transcoding.")
            } else {
                Text("Are you sure you want to cancel the download for '\(entry.displayTitle(using: library))'?")
            }
        case .deleteLeaf(let entry):
            Text("Are you sure you want to delete '\(entry.displayTitle(using: library))' from your device?")
        case .cancelGroup(let entry):
            Text("Are you sure you want to cancel all in-progress downloads for '\(entry.displayTitle(using: library))'?")
        case .cancelAll:
            if isDisplayingGroup, let name = activeGroupName {
                Text("Are you sure you want to cancel all in-progress downloads for '\(name)'?")
            } else {
                Text("Are you sure you want to cancel all in-progress downloads?")
            }
        }
    }
}

private struct DownloadsSquareActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.78 : 1.0)
            .opacity(configuration.isPressed ? 0.65 : 1.0)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
