import DesignSystem
import SwiftUI
import T3Models

struct RootView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if model.connections.connections.isEmpty {
            WelcomeView()
        } else {
            NavigationStack(path: $model.path) {
                InboxView()
                    .navigationDestination(for: ConversationID.self) { id in
                        if let store = model.conversationStore(for: id) {
                            ConversationView(store: store).id(id)
                        } else {
                            ContentUnavailableView("Thread unavailable", systemImage: "text.bubble")
                        }
                    }
            }
        }
    }
}

struct WelcomeView: View {
    @Environment(WatchModel.self) private var model
    @State private var asked = false

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "iphone.and.arrow.forward").font(.title2).foregroundStyle(Color(Tokens.primaryText))
                Text("Sign in on iPhone").font(.headline)
                Text("Open Wrist on your iPhone, connect to T3 Code, then authorize this watch.")
                    .font(.footnote)
                    .foregroundStyle(Color(Tokens.foregroundMuted))
                    .multilineTextAlignment(.center)
                Button(asked ? "Asked iPhone" : "Already signed in?") {
                    model.link.requestSignIns()
                    asked = true
                    Task {
                        try? await Task.sleep(for: .seconds(10))
                        asked = false
                    }
                }
                .font(.footnote)
                .disabled(asked)
            }
            .padding(.horizontal, 6)
        }
    }
}
