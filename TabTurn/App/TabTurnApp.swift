import SwiftUI

@main
struct TabTurnApp: App {
    var body: some Scene {
        WindowGroup {
            Launch()
        }
    }
}

private struct Launch: View {
    @State private var started = false

    var body: some View {
        ZStack {
            // Load the shelf under the splash, but don't install its native toolbar yet.
            Reader(launching: !started)
            if !started {
                Splash { withAnimation(.easeOut(duration: 0.25)) { started = true } }
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
    }
}
