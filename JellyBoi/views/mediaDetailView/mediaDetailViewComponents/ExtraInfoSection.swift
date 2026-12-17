//
//  MediaDetailExtraInfoSection.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/23/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

// MARK: - Extra Info Section

extension MediaDetailView {

    private struct InfoItem {
        let label: String
        let value: String
    }

    @ViewBuilder
    var extraInfoSection: some View {
        let infoItems = informationItems
        let languageItems = languageRowItems
        let accessibility = accessibilityFeatures

        if !infoItems.isEmpty || !languageItems.isEmpty || accessibility.hasAny {
            VStack(alignment: .leading, spacing: 28) {
                if !infoItems.isEmpty {
                    infoBlock(title: "Information", items: infoItems)
                }

                if !languageItems.isEmpty {
                    infoBlock(title: "Languages", items: languageItems)
                }

                if accessibility.hasAny {
                    accessibilityBlock(hasCC: accessibility.hasCC, hasAD: accessibility.hasAD)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func infoBlock(title: String, items: [InfoItem]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.mainOpp)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(items.indices, id: \.self) { index in
                    ExtraInfoRow(label: items[index].label, value: items[index].value)
                }
            }
        }
    }

    private func accessibilityBlock(hasCC: Bool, hasAD: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Accessibility")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.mainOpp)

            VStack(alignment: .leading, spacing: 16) {
                if hasCC {
                    AccessibilityFeatureRow(kind: .closedCaptions)
                }
                if hasAD {
                    AccessibilityFeatureRow(kind: .audioDescription)
                }
            }
        }
    }

    // MARK: - Information Data

    private var informationItems: [InfoItem] {
        var items: [InfoItem] = []

        let studioNames: [String] = {
            let names = (displayItem.studios ?? []).compactMap(\.name).filter { !$0.isEmpty }
            if !names.isEmpty { return names }
            if let seriesStudio = displayItem.seriesStudio, !seriesStudio.isEmpty {
                return [seriesStudio]
            }
            return []
        }()
        if !studioNames.isEmpty {
            items.append(.init(label: studioNames.count == 1 ? "Studio" : "Studios", value: studioNames.joined(separator: ", ")))
        }

        let genres = (displayItem.genres?.isEmpty == false ? displayItem.genres : nil)
            ?? (displayItem.type == .episode ? detailVM.parentSeries?.genres : nil)
            ?? []
        if !genres.isEmpty {
            items.append(.init(label: "Genres", value: genres.joined(separator: ", ")))
        }

        let people = displayItem.people ?? []
        let directors = people.filter { $0.type == .director }.compactMap(\.name).filter { !$0.isEmpty }
        if !directors.isEmpty {
            items.append(.init(label: directors.count == 1 ? "Director" : "Directors", value: directors.joined(separator: ", ")))
        }

        let writers = people.filter { $0.type == .writer }.compactMap(\.name).filter { !$0.isEmpty }
        if !writers.isEmpty {
            items.append(.init(label: writers.count == 1 ? "Writer" : "Writers", value: writers.joined(separator: ", ")))
        }

        if let year = displayItem.productionYear ?? displayItem.premiereDate.map({ Calendar.current.component(.year, from: $0) }) {
            items.append(.init(label: "Released", value: "\(year)"))
        }

        if let runtime = detailVM.infoRuntimeText {
            items.append(.init(label: "Run Time", value: runtime))
        }

        let rating = displayItem.officialRating
            ?? (displayItem.type == .episode ? detailVM.parentSeries?.officialRating : nil)
        if let rating, !rating.isEmpty {
            items.append(.init(label: "Rated", value: rating))
        }

        if let locations = displayItem.productionLocations?.filter({ !$0.isEmpty }), !locations.isEmpty {
            items.append(.init(label: locations.count == 1 ? "Region of Origin" : "Regions of Origin", value: locations.joined(separator: ", ")))
        }

        if let originalTitle = displayItem.originalTitle,
           !originalTitle.isEmpty,
           originalTitle != displayItem.name {
            items.append(.init(label: "Original Title", value: originalTitle))
        }

        return items
    }

    // MARK: - Languages & Accessibility Data

    private var activeStreams: [MediaStream] {
        let (badgeItem, badgeSource, _) = detailVM.activeBadgeMediaSource
        return badgeSource?.mediaStreams ?? badgeItem?.mediaStreams ?? []
    }

    private var accessibilityFeatures: (hasCC: Bool, hasAD: Bool, hasAny: Bool) {
        let (badgeItem, _, _) = detailVM.activeBadgeMediaSource
        let streams = activeStreams
        let hasCC = streams.contains { $0.type == .subtitle } || (badgeItem?.hasSubtitles == true)
        let hasAD = streams.contains { Self.isAudioDescriptionStream($0) }
        return (hasCC, hasAD, hasCC || hasAD)
    }

    private var languageRowItems: [InfoItem] {
        let streams = activeStreams
        let audioStreams = streams.filter { $0.type == .audio }
        let subtitleStreams = streams.filter { $0.type == .subtitle }

        var items: [InfoItem] = []

        if let originalAudio = Self.formattedOriginalAudio(item: displayItem, audioStreams: audioStreams) {
            items.append(.init(label: "Original Audio", value: originalAudio))
        }

        if let audioText = Self.formattedAudioLanguages(from: audioStreams) {
            items.append(.init(label: "Audio", value: audioText))
        }

        if let subtitleText = Self.formattedSubtitleLanguages(from: subtitleStreams) {
            items.append(.init(label: "Subtitles", value: subtitleText))
        }

        return items
    }

    private nonisolated static func localizedLanguageName(for stream: MediaStream) -> String {
        if let localized = stream.localizedLanguage, !localized.isEmpty {
            return localized
        }
        if let code = stream.language, !code.isEmpty {
            return localizedLanguageName(forCode: code)
        }
        return "Unknown"
    }

    private nonisolated static func localizedLanguageName(forCode code: String) -> String {
        if let name = Locale.current.localizedString(forLanguageCode: code), !name.isEmpty {
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        return code.uppercased()
    }

    private nonisolated static func formattedOriginalAudio(item: BaseItemDto, audioStreams: [MediaStream]) -> String? {
        var languages: [String] = []
        if let originalCode = item.originalLanguage, !originalCode.isEmpty {
            languages.append(localizedLanguageName(forCode: originalCode))
        }
        for stream in audioStreams where stream.isOriginal == true {
            let name = localizedLanguageName(for: stream)
            if !languages.contains(name) {
                languages.append(name)
            }
        }
        return languages.isEmpty ? nil : languages.joined(separator: ", ")
    }

    private nonisolated static func formattedAudioLanguages(from streams: [MediaStream]) -> String? {
        guard !streams.isEmpty else { return nil }

        var order: [String] = []
        var tagsByLanguage: [String: [String]] = [:]

        for stream in streams {
            let language = localizedLanguageName(for: stream)
            if tagsByLanguage[language] == nil {
                order.append(language)
                tagsByLanguage[language] = []
            }

            var tags = tagsByLanguage[language] ?? []
            func appendTag(_ tag: String) {
                if !tag.isEmpty && !tags.contains(tag) {
                    tags.append(tag)
                }
            }

            let titleCheck = "\(stream.title ?? "") \(stream.displayTitle ?? "")"
            if stream.audioSpatialFormat == .dolbyAtmos || titleCheck.localizedCaseInsensitiveContains("atmos") {
                appendTag("Dolby Atmos")
            } else if stream.audioSpatialFormat == .dtsx {
                appendTag("DTS:X")
            }

            let channels = stream.channels ?? 0
            let layout = (stream.channelLayout ?? "").lowercased()
            if channels >= 8 || layout.contains("7.1") {
                appendTag("7.1")
            } else if channels >= 6 || layout.contains("5.1") {
                appendTag("5.1")
            } else if channels == 2 || layout.contains("stereo") || layout.contains("2.0") {
                appendTag("Stereo")
            } else if channels == 1 || layout.contains("mono") {
                appendTag("Mono")
            }

            if let codec = formattedAudioCodec(stream.codec) {
                appendTag(codec)
            }

            if isAudioDescriptionStream(stream) {
                appendTag("AD")
            }

            tagsByLanguage[language] = tags
        }

        let formatted = order.map { language -> String in
            let tags = tagsByLanguage[language] ?? []
            return tags.isEmpty ? language : "\(language) (\(tags.joined(separator: ", ")))"
        }
        return formatted.isEmpty ? nil : formatted.joined(separator: ", ")
    }

    private nonisolated static func formattedAudioCodec(_ rawCodec: String?) -> String? {
        guard let raw = rawCodec?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        switch raw.lowercased() {
        case "eac3":
            return "EAC3"
        case "ac3":
            return "AC3"
        case "aac":
            return "AAC"
        case "dts":
            return "DTS"
        case "truehd":
            return "TrueHD"
        case "flac":
            return "FLAC"
        case "opus":
            return "Opus"
        case "mp3":
            return "MP3"
        default:
            return raw.uppercased()
        }
    }

    private nonisolated static func formattedSubtitleLanguages(from streams: [MediaStream]) -> String? {
        guard !streams.isEmpty else { return nil }

        var order: [String] = []
        var tagsByLanguage: [String: [String]] = [:]

        for stream in streams {
            let language = localizedLanguageName(for: stream)
            if tagsByLanguage[language] == nil {
                order.append(language)
                tagsByLanguage[language] = []
            }

            var tags = tagsByLanguage[language] ?? []
            if stream.isHearingImpaired == true, !tags.contains("CC") {
                tags.append("CC")
            } else if stream.isForced == true, !tags.contains("Forced") {
                tags.append("Forced")
            }
            tagsByLanguage[language] = tags
        }

        let formatted = order.map { language -> String in
            let tags = tagsByLanguage[language] ?? []
            return tags.isEmpty ? language : "\(language) (\(tags.joined(separator: ", ")))"
        }
        return formatted.isEmpty ? nil : formatted.joined(separator: ", ")
    }
}

// MARK: - ExtraInfoRow

private struct ExtraInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.mainOpp)

            Text(value)
                .font(.system(size: 13, weight: .regular, design: .rounded))
                .foregroundStyle(Color.mainOpp.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - AccessibilityFeatureRow

private struct AccessibilityFeatureRow: View {
    enum Kind {
        case closedCaptions
        case audioDescription
    }

    let kind: Kind

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            badgeView
            Text(descriptionText)
                .font(.system(size: 13, weight: .regular, design: .rounded))
                .foregroundStyle(Color.mainOpp.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var badgeView: some View {
        switch kind {
        case .closedCaptions:
            Text("CC")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Color.mainOpp)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .overlay {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(Color.mainOpp.opacity(0.7), lineWidth: 1.2)
                }
        case .audioDescription:
            HStack(spacing: 1.5) {
                Text("AD")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .italic()
                Image(systemName: "wave.3.right")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(Color.mainOpp)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(Color.mainOpp.opacity(0.7), lineWidth: 1.2)
            }
        }
    }

    private var descriptionText: String {
        switch kind {
        case .closedCaptions:
            return "Closed captions (CC) refer to subtitles in available languages with the addition of relevant non-dialogue information."
        case .audioDescription:
            return "Audio descriptions (AD) refer to a narration track describing what is happening on screen, to provide context for those who are blind or have low vision."
        }
    }
}
