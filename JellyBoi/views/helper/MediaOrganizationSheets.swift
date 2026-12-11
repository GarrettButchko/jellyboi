//
//  MediaOrganizationSheets.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

extension Notification.Name {
    static let mediaContainerContentsChanged = Notification.Name("mediaContainerContentsChanged")
}

enum MediaOrganizationSheet: Identifiable {
    case collection(BaseItemDto)
    case playlist(BaseItemDto)

    var id: String {
        switch self {
        case .collection(let item):
            return "collection-\(item.id ?? "")"
        case .playlist(let item):
            return "playlist-\(item.id ?? "")"
        }
    }

    var item: BaseItemDto {
        switch self {
        case .collection(let item), .playlist(let item):
            return item
        }
    }
}

extension EnvironmentValues {
    @Entry var presentMediaOrganizationSheet: (MediaOrganizationSheet) -> Void = { _ in }
}

// MARK: - Add to Collection / Playlist Sheet

struct AddToMediaContainerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: MediaOrganizationViewModel

    init(sheet: MediaOrganizationSheet, dependencies: AppDependencies) {
        _viewModel = State(initialValue: dependencies.makeMediaOrganizationViewModel(sheet: sheet))
    }

    var body: some View {
        @Bindable var viewModel = viewModel

        OrganizationSheetContainer(title: viewModel.sheetTitle) {
            if viewModel.isCollection {
                Text("Collections allow you to create personalized groupings of movies and other library content.")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(Color.mainOpp.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }

            OrganizationDropdownField(
                label: viewModel.fieldLabel,
                icon: viewModel.fieldIcon,
                value: viewModel.selectedContainerTitle
            ) {
                Button {
                    viewModel.selectContainer(nil)
                } label: {
                    if viewModel.selectedContainerID == nil {
                        Label("New...", systemImage: "checkmark")
                    } else {
                        Text("New...")
                    }
                }

                if !viewModel.containers.isEmpty {
                    Divider()
                    ForEach(viewModel.containers, id: \.id) { container in
                        if let id = container.id {
                            let title = container.name ?? viewModel.fieldLabel
                            Button {
                                viewModel.selectContainer(id)
                            } label: {
                                if viewModel.selectedContainerID == id {
                                    Label(title, systemImage: "checkmark")
                                } else {
                                    Text(title)
                                }
                            }
                        }
                    }
                }
            }

            if viewModel.isCreatingNew {
                OrganizationTextField(
                    label: "Name",
                    placeholder: viewModel.namePlaceholder,
                    text: $viewModel.newName
                )
                .transition(.opacity.combined(with: .move(edge: .top)))

                OrganizationToggleRow(
                    title: viewModel.isCollection
                        ? "Search the internet for artwork and metadata"
                        : "Allow public access",
                    caption: viewModel.isCollection
                        ? nil
                        : "Allow this playlist to be viewed by any logged in user.",
                    isOn: $viewModel.optionToggleValue
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if viewModel.isLoadingList && viewModel.containers.isEmpty {
                ProgressView()
                    .tint(Color.appAccent)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
                    .font(.system(.footnote, design: .rounded, weight: .medium))
                    .foregroundStyle(Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            OrganizationSubmitButton(
                title: viewModel.submitTitle,
                isLoading: viewModel.isSubmitting,
                isEnabled: viewModel.canSubmit,
                action: submit
            )
        }
        .animation(.smooth(duration: 0.2), value: viewModel.isCreatingNew)
        .task {
            await viewModel.loadContainers()
        }
    }

    private func submit() {
        Task {
            if await viewModel.submit() {
                dismiss()
            }
        }
    }
}

// MARK: - Shared Sheet UI Components

private struct OrganizationSheetContainer<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(title)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.mainOpp)

                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .presentationDragIndicator(.visible)
    }
}

private struct OrganizationDropdownField<MenuContent: View>: View {
    let label: String
    let icon: String
    let value: String
    @ViewBuilder let menuContent: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .foregroundStyle(Color.mainOpp.opacity(0.55))
                .padding(.horizontal, 4)

            Menu {
                menuContent
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.appAccent)
                        .frame(width: 20)

                    Text(value)
                        .font(.system(size: 15, weight: .regular, design: .rounded))
                        .foregroundStyle(Color.mainOpp)
                        .lineLimit(1)

                    Spacer()

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.mainOpp.opacity(0.35))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxWidth: .infinity)
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .menuStyle(.button)
        }
    }
}

private struct OrganizationTextField: View {
    let label: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .foregroundStyle(Color.mainOpp.opacity(0.55))
                .padding(.horizontal, 4)

            TextField(placeholder, text: $text)
                .font(.system(size: 15, weight: .regular, design: .rounded))
                .foregroundStyle(Color.mainOpp)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

private struct OrganizationToggleRow: View {
    let title: String
    var caption: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.mainOpp)
                    .fixedSize(horizontal: false, vertical: true)

                if let caption {
                    Text(caption)
                        .font(.system(.footnote, design: .rounded))
                        .foregroundStyle(Color.mainOpp.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(.switch)
        .tint(.green)
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
    }
}

private struct OrganizationSubmitButton: View {
    let title: String
    let isLoading: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .glassEffect(.regular.tint(Color.appAccent).interactive(), in: Capsule())
        .foregroundStyle(.white)
        .opacity(isEnabled ? 1.0 : 0.45)
        .disabled(!isEnabled)
        .buttonStyle(.plain)
        .padding(.top, 4)
    }
}
