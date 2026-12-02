import SwiftUI
import UIKit

@main
struct MyStockApp: App {
    @StateObject private var viewModel = PortfolioViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        UIApplication.shared.isIdleTimerDisabled = viewModel.portfolio.settings.keepScreenAwake
                        viewModel.liveActivityManager.restoreExistingActivityIfNeeded()
                        viewModel.startPolling()
                    case .background, .inactive:
                        UIApplication.shared.isIdleTimerDisabled = false
                        viewModel.stopPolling()
                    @unknown default:
                        break
                    }
                }
                .onChange(of: viewModel.portfolio.settings.keepScreenAwake) { _, keepAwake in
                    UIApplication.shared.isIdleTimerDisabled = keepAwake
                }
                .onAppear {
                    UIApplication.shared.isIdleTimerDisabled = viewModel.portfolio.settings.keepScreenAwake
                    viewModel.startPolling()
                }
        }
    }
}
