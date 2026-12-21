//
//  MediaDetailInfoChips.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/23/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

extension MediaDetailView {

    nonisolated enum InfoBadgeKind: Sendable {
        case plain
        case icon(String)
        case emoji(String)
        case dolby
        case audioDescription
    }

    nonisolated struct InfoChipItem: Sendable {
        let kind: InfoBadgeKind
        let text: String
        let accessibilityLabel: String?

        init(kind: InfoBadgeKind = .plain, text: String, accessibilityLabel: String? = nil) {
            self.kind = kind
            self.text = text
            self.accessibilityLabel = accessibilityLabel
        }
    }

    // MARK: - Chips & Metadata Summary

    var infoChipData: [InfoChipItem] {
        var chips: [InfoChipItem] = []

        let rating = displayItem.officialRating
            ?? (displayItem.type == .episode ? detailVM.parentSeries?.officialRating : nil)
        if let rating, !rating.isEmpty {
            chips.append(.init(text: rating))
        }

        let (badgeItem, badgeSource, preferredAudioIndex) = detailVM.activeBadgeMediaSource
        let streams = badgeSource?.mediaStreams ?? badgeItem?.mediaStreams ?? []

        if let resolution = Self.resolutionBadge(for: badgeItem, streams: streams) {
            chips.append(.init(text: resolution))
        }

        if let dynamicRange = Self.dynamicRangeBadge(from: streams) {
            chips.append(dynamicRange)
        }

        if let audioBadge = Self.audioBadge(
            from: streams,
            source: badgeSource,
            preferredIndex: preferredAudioIndex
        ) {
            chips.append(audioBadge)
        }

        let hasSubtitles = streams.contains(where: { $0.type == .subtitle }) || (badgeItem?.hasSubtitles == true)
        if hasSubtitles {
            chips.append(.init(text: "CC", accessibilityLabel: "Closed Captions"))
        }

        let audioStreams = streams.filter { $0.type == .audio }
        if audioStreams.contains(where: Self.isAudioDescriptionStream) {
            chips.append(.init(kind: .audioDescription, text: "AD", accessibilityLabel: "Audio Description"))
        }

        if let critic = displayItem.criticRating {
            chips.append(.init(kind: .emoji("🍅"), text: "\(Int(critic))%"))
        }
        if let community = displayItem.communityRating {
            chips.append(.init(kind: .icon("star.fill"), text: String(format: "%.1f", community)))
        }

        return chips
    }

    var metadataSummaryText: String? {
        var parts: [String] = []

        if let year = resolvedProductionYear {
            parts.append("\(year)")
        }

        if displayItem.type == .series {
            if let count = detailVM.seasonCount, count > 0 {
                parts.append("\(count) \(count == 1 ? "Season" : "Seasons")")
            }
        } else if displayItem.type == .boxSet {
            let count = displayItem.childCount ?? (detailVM.collectionItems.isEmpty ? nil : detailVM.collectionItems.count)
            if let count {
                parts.append("\(count) \(count == 1 ? "Item" : "Items")")
            }
        } else if displayItem.type == .playlist {
            let count = detailVM.playlistEntries.isEmpty ? displayItem.childCount : detailVM.playlistEntries.count
            if let count {
                parts.append("\(count) \(count == 1 ? "Item" : "Items")")
            }
        } else if let runtime = displayItem.formattedRuntime {
            parts.append(runtime)
        }

        let genres = (displayItem.genres?.isEmpty == false ? displayItem.genres : nil)
            ?? (displayItem.type == .episode ? detailVM.parentSeries?.genres : nil)
            ?? []
        if !genres.isEmpty {
            parts.append(genres.prefix(3).joined(separator: ", "))
        }

        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    var hasMetadataContent: Bool {
        !infoChipData.isEmpty || metadataSummaryText != nil
    }

    private var resolvedProductionYear: Int? {
        if let year = displayItem.productionYear {
            return year
        }
        if let premiereDate = displayItem.premiereDate {
            return Calendar.current.component(.year, from: premiereDate)
        }
        if displayItem.type == .episode {
            return detailVM.parentSeries?.productionYear
        }
        return nil
    }

    @ViewBuilder
    var infoChipsScrollView: some View {
        let chips = infoChipData
        let summary = metadataSummaryText

        VStack(spacing: 10) {
            if !chips.isEmpty {
                content(chips: chips)
            }

            if let summary {
                Text(summary)
                    .font(.system(size: 13.5, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.mainOpp.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 20)
            }
        }
    }

    @ViewBuilder
    func content(chips: [InfoChipItem]) -> some View {
        let chipRow = HStack(spacing: 6) {
            ForEach(chips.indices, id: \.self) { index in
                InfoCapsule(item: chips[index])
            }
        }
        .padding(.horizontal, 20)

        ViewThatFits(in: .horizontal) {
            chipRow
                .frame(maxWidth: .infinity)

            ScrollView(.horizontal) {
                chipRow
            }
            .scrollIndicators(.hidden)
            .rememberHorizontalScrollPosition(id: detailScrollKey("infoChips"))
        }
    }

    // MARK: - Stream Badge Helpers

    private nonisolated static func resolutionBadge(for item: BaseItemDto?, streams: [MediaStream]) -> String? {
        if let video = streams.first(where: { $0.type == .video }) {
            let width = video.width ?? 0
            let height = video.height ?? 0
            if width >= 7600 || height >= 4300 {
                return "8K"
            } else if width >= 3800 || height >= 2100 {
                return "4K"
            } else if width >= 1280 || height >= 720 {
                return "HD"
            } else if width > 0 || height > 0 {
                return "SD"
            }
        }
        if item?.isHD == true {
            return "HD"
        }
        return nil
    }

    private nonisolated static func dynamicRangeBadge(from streams: [MediaStream]) -> InfoChipItem? {
        guard let video = streams.first(where: { $0.type == .video }) else { return nil }

        switch video.videoRangeType {
        case .dovi, .doviWithHDR10, .doviWithHLG, .doviWithSDR, .doviWithEL, .doviWithHDR10Plus, .doviWithELHDR10Plus:
            return .init(kind: .dolby, text: "Dolby Vision")
        case .hdr10Plus:
            return .init(text: "HDR10+")
        case .hdr10:
            return .init(text: "HDR10")
        case .hlg:
            return .init(text: "HLG")
        case .sdr, .doviInvalid, .unknown, nil:
            break
        }

        if video.videoDoViTitle != nil || video.dvProfile != nil {
            return .init(kind: .dolby, text: "Dolby Vision")
        }
        if video.isHdr10PlusPresentFlag == true {
            return .init(text: "HDR10+")
        }
        if video.videoRange == .hdr {
            return .init(text: "HDR")
        }
        return nil
    }

    private nonisolated static func audioBadge(
        from streams: [MediaStream],
        source: MediaSourceInfo?,
        preferredIndex: Int?
    ) -> InfoChipItem? {
        let audioStreams = streams.filter { $0.type == .audio }
        guard !audioStreams.isEmpty else { return nil }

        let primaryAudio: MediaStream?
        if let preferredIndex,
           let match = audioStreams.first(where: { $0.index == preferredIndex }) {
            primaryAudio = match
        } else if let defaultIdx = source?.defaultAudioStreamIndex,
                  let match = audioStreams.first(where: { $0.index == defaultIdx }) {
            primaryAudio = match
        } else if let defaultNonAD = audioStreams.first(where: { $0.isDefault == true && !isAudioDescriptionStream($0) }) {
            primaryAudio = defaultNonAD
        } else {
            primaryAudio = audioStreams
                .filter { !isAudioDescriptionStream($0) }
                .max { ($0.channels ?? 0) < ($1.channels ?? 0) }
                ?? audioStreams.first
        }

        guard let stream = primaryAudio else { return nil }

        let titleCheck = "\(stream.title ?? "") \(stream.displayTitle ?? "")"
        if stream.audioSpatialFormat == .dolbyAtmos || titleCheck.localizedCaseInsensitiveContains("atmos") {
            return .init(kind: .dolby, text: "Dolby Atmos")
        }
        if stream.audioSpatialFormat == .dtsx {
            return .init(text: "DTS:X")
        }

        let channels = stream.channels ?? 0
        let layout = (stream.channelLayout ?? "").lowercased()
        if channels >= 8 || layout.contains("7.1") {
            return .init(text: "7.1")
        }
        if channels >= 6 || layout.contains("5.1") {
            return .init(text: "5.1")
        }
        if channels == 2 || layout.contains("stereo") || layout.contains("2.0") {
            return .init(text: "2.0")
        }
        if channels == 1 || layout.contains("mono") {
            return .init(text: "1.0")
        }
        return nil
    }

    nonisolated static func isAudioDescriptionStream(_ stream: MediaStream) -> Bool {
        guard stream.type == .audio else { return false }
        let combined = [stream.title, stream.displayTitle, stream.comment]
            .compactMap { $0 }
            .joined(separator: " ")
            .lowercased()
        guard !combined.isEmpty else { return false }

        if combined.contains("audio description")
            || combined.contains("descriptive audio")
            || combined.contains("descriptive")
            || combined.contains("visual impaired")
            || combined.contains("visually impaired") {
            return true
        }

        let tokens = combined.components(separatedBy: CharacterSet.alphanumerics.inverted)
        return tokens.contains("ad") || tokens.contains("vi")
    }
}

// MARK: - InfoCapsule

struct InfoCapsule: View {
    let kind: MediaDetailView.InfoBadgeKind
    let text: String
    let accessibilityLabelText: String?

    init(item: MediaDetailView.InfoChipItem) {
        self.kind = item.kind
        self.text = item.text
        self.accessibilityLabelText = item.accessibilityLabel
    }

    init(icon: String? = nil, emoji: String? = nil, text: String) {
        if let emoji {
            self.kind = .emoji(emoji)
        } else if let icon {
            self.kind = .icon(icon)
        } else {
            self.kind = .plain
        }
        self.text = text
        self.accessibilityLabelText = nil
    }

    var body: some View {
        HStack(spacing: 4) {
            switch kind {
            case .plain:
                Text(text)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            case .icon(let icon):
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(text)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            case .emoji(let emoji):
                Text(emoji)
                    .font(.system(size: 12))
                Text(text)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            case .dolby:
                DolbyMarkView()
                Text(text)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            case .audioDescription:
                HStack(spacing: 1.5) {
                    Text(text)
                        .font(.system(size: 11.5, weight: .heavy, design: .rounded))
                        .italic()
                    Image(systemName: "wave.3.right")
                        .font(.system(size: 9.5, weight: .bold))
                }
            }
        }
        .foregroundStyle(Color.mainOpp)
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(Color.mainOpp.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText ?? text)
    }
}

private struct DolbyMarkView: View {
    var body: some View {
        HStack(spacing: 1) {
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 4.5,
                topTrailingRadius: 4.5,
                style: .continuous
            )
            .frame(width: 5.5, height: 9)

            UnevenRoundedRectangle(
                topLeadingRadius: 4.5,
                bottomLeadingRadius: 4.5,
                bottomTrailingRadius: 0,
                topTrailingRadius: 0,
                style: .continuous
            )
            .frame(width: 5.5, height: 9)
        }
    }
}
