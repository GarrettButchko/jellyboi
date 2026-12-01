import SwiftUI

struct MediaView: View {
    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(MediaTabViewModel.self) private var viewModel

    var body: some View {
        @Bindable var bindableViewModel = viewModel
        MediaScopeBrowserView(
            viewModel: viewModel,
            scope: $bindableViewModel.scope,
            isOffline: false,
            onRefresh: refreshLibrary
        )
    }

    private func refreshLibrary() async {
        guard let client = serverViewModel.client else { return }
        await viewModel.refresh(using: client)
    }
}
