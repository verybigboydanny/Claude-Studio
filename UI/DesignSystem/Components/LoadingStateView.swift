import SwiftUI

/// System progress while a store call is in flight. Source: Docs/UI/design-system.md section 5.
struct LoadingStateView: View {
    var title: LocalizedStringKey = "Loading…"

    var body: some View {
        ProgressView(title)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview("Loading") {
    LoadingStateView()
        .frame(width: 320, height: 200)
}
