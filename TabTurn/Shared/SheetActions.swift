import SwiftUI

extension View {
    /// Keep Save, Cancel and Back available while scrolling a long sheet on Duo.
    @ViewBuilder func persistentSheetActions() -> some View {
        if #available(iOS 27.0, *) {
            toolbarMinimizationBehavior(.never, for: .navigationBar)
        } else {
            self
        }
    }
}
