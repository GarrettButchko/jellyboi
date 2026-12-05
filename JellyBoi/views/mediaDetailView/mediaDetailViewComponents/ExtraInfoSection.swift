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

    @ViewBuilder
    var extraInfoSection: some View {
        if detailVM.hasExtraInfo {
            extraInfoContent
                .padding(.horizontal, 20)
        }
    }

    private var extraInfoTitle: some View {
        Text("Extra Info")
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(Color.mainOpp)
    }

    private var extraInfoContent: some View {
        let people = displayItem.people ?? []
        let directors = people.filter { $0.type == .director }.compactMap(\.name)
        let writers   = people.filter { $0.type == .writer   }.compactMap(\.name)

        return VStack(alignment: .leading, spacing: 12) {
            extraInfoTitle

            if let genres = displayItem.genres, !genres.isEmpty {
                ExtraInfoRow(label: "Genres", value: genres.joined(separator: ", "), scrollKey: detailScrollKey("extraInfo.Genres"))
            }
            if !directors.isEmpty {
                ExtraInfoRow(label: "Director", value: directors.joined(separator: ", "), scrollKey: detailScrollKey("extraInfo.Director"))
            }
            if !writers.isEmpty {
                ExtraInfoRow(label: "Writers", value: writers.joined(separator: ", "), scrollKey: detailScrollKey("extraInfo.Writers"))
            }
            if let studios = displayItem.studios {
                let names = studios.compactMap(\.name)
                if !names.isEmpty {
                    ExtraInfoRow(label: "Studios", value: names.joined(separator: ", "), scrollKey: detailScrollKey("extraInfo.Studios"))
                }
            }
        }
    }
}

// MARK: - ExtraInfoRow

private struct ExtraInfoRow: View {
    let label: String
    let value: String
    var scrollKey: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Color.mainOpp.opacity(0.55))
                .frame(width: 80, alignment: .leading)

            ScrollView(.horizontal) {
                HStack{
                    Text(value)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.mainOpp)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .scrollIndicators(.hidden)
            .rememberHorizontalScrollPosition(id: scrollKey)
        }
    }
}
