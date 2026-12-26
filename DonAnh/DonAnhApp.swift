import SwiftUI

@main
struct DonAnhApp: App {
    @StateObject private var store = PhotoStore()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store)
        }
    }
}
