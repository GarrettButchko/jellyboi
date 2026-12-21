//
//  MediaDetailSheet.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/18/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

/// Presentation payload for opening `MediaDetailView` inside a modal sheet.
struct MediaDetailSheetPresentation: Identifiable, Hashable {
    let id: String
    let item: BaseItemDto

    init(item: BaseItemDto) {
        self.id = item.id ?? UUID().uuidString
        self.item = item
    }
}

extension View {
    func mediaDetailSheet(item: Binding<MediaDetailSheetPresentation?>) -> some View {
        sheet(item: item) { presentation in
            MediaDetailSheetContainer(presentation: presentation)
        }
    }
}

private struct MediaDetailSheetContainer: View {
    let presentation: MediaDetailSheetPresentation

    @Environment(AppDependencies.self) private var dependencies
    @State private var organizationSheet: MediaOrganizationSheet?

    var body: some View {
        NavigationStack {
            MediaDetailView(
                item: presentation.item,
                isSheetRoot: true,
                dependencies: dependencies
            )
        }
        .environment(\.presentMediaOrganizationSheet) { sheet in
            organizationSheet = sheet
        }
        .sheet(item: $organizationSheet) { sheet in
            AddToMediaContainerSheet(sheet: sheet, dependencies: dependencies)
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.bg)
    }
}
