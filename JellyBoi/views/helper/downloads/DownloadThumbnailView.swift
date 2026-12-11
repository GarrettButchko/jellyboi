//
//  DownloadThumbnailView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/23/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI
import SDWebImageSwiftUI

enum DownloadThumbnailSize: Equatable {
    case compact
    case regular

    var height: CGFloat {
        self == .compact ? 28 : 54
    }

    func width(isEpisode: Bool) -> CGFloat {
        switch self {
        case .compact: return isEpisode ? 44 : 20
        case .regular: return isEpisode ? 86 : 38
        }
    }

    var cornerRadius: CGFloat {
        self == .compact ? 6 : 14
    }

    var logoSize: CGFloat {
        self == .compact ? 14 : 26
    }
}

struct DownloadThumbnailView: View, Equatable {
    let imageURL: URL?
    let isEpisode: Bool
    var size: DownloadThumbnailSize

    init(
        imageURL: URL?,
        isEpisode: Bool,
        size: DownloadThumbnailSize = .regular
    ) {
        self.imageURL = imageURL
        self.isEpisode = isEpisode
        self.size = size
    }

    init(
        entry: DownloadEntry,
        library: LibraryViewModel,
        client: JellyfinClient?,
        size: DownloadThumbnailSize = .regular
    ) {
        self.init(
            imageURL: entry.artworkURL(client: client, library: library),
            isEpisode: entry.isEpisode(using: library),
            size: size
        )
    }

    private var placeholder: some View {
        Color.subTwo
            .overlay {
                Image("Jellyboi")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size.logoSize, height: size.logoSize)
                    .foregroundStyle(Color.mainOpp.opacity(0.10))
                    .rotationEffect(.degrees(45))
            }
    }

    var body: some View {
        ZStack {
            Color.subTwo

            if let imageURL {
                WebImage(url: imageURL) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    placeholder
                }
            } else {
                placeholder
            }
        }
        .frame(width: size.width(isEpisode: isEpisode), height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous))
    }

    static func == (lhs: DownloadThumbnailView, rhs: DownloadThumbnailView) -> Bool {
        lhs.imageURL == rhs.imageURL &&
        lhs.isEpisode == rhs.isEpisode &&
        lhs.size == rhs.size
    }
}
