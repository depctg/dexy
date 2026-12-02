import SwiftUI

struct HomeView: View {
    var body: some View {
        NavigationStack {
            SessionBrowser(recents: true)
        }
    }
}
