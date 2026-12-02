import ActivityKit
import Foundation

@MainActor
final class LiveActivityManager: ObservableObject {
    @Published private(set) var isActivityActive: Bool = false
    @Published private(set) var pushTokenHex: String?
    @Published private(set) var backendSyncStatus: String = "尚未連線"
    @Published private(set) var lastError: String?

    private var currentActivity: Activity<StockLiveActivityAttributes>?
    private var tokenObservationTask: Task<Void, Never>?

    init() {
        restoreExistingActivityIfNeeded()
    }

    func restoreExistingActivityIfNeeded() {
        if let existing = Activity<StockLiveActivityAttributes>.activities.first {
            currentActivity = existing
            isActivityActive = true
            if let token = existing.pushToken {
                pushTokenHex = hexString(from: token)
            }
        } else {
            currentActivity = nil
            isActivityActive = false
        }
    }

    func start(summary: PortfolioSummary, holdings: [StockHolding], settings: AppSettings) async {
        lastError = nil
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastError = "請至 iPhone「設定 → App → 即時動態」開啟權限"
            return
        }

        // 先結束任何殘留的舊動態島，避免重複
        await stopExistingActivitiesOnly()

        let attributes = StockLiveActivityAttributes(portfolioName: "台股即時損益")
        let initialState = summary.toLiveActivityState(displayMode: settings.islandDisplayMode)
        let content = ActivityContent(state: initialState, staleDate: Date().addingTimeInterval(300))
        let hasWorker = !settings.pushWorkerUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        // 若有設定推播後端，優先嘗試 .token 模式；免費 Apple ID 無推播權限時自動退回本機模式 (pushType: nil)
        if hasWorker {
            do {
                let activity = try Activity.request(
                    attributes: attributes,
                    content: content,
                    pushType: .token
                )
                currentActivity = activity
                isActivityActive = true
                backendSyncStatus = "等待 APNs Token..."
                observePushToken(for: activity, holdings: holdings, settings: settings)
                return
            } catch {
                // 免費 Apple ID 側載沒有推播權限，自動改用本機模式啟動動態島
            }
        }

        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            currentActivity = activity
            isActivityActive = true
            backendSyncStatus = "本機模式運作中（打開 App 時即時刷新動態島）"
        } catch {
            lastError = "無法啟動動態島：\(error.localizedDescription)"
            isActivityActive = false
        }
    }

    func updateLocal(summary: PortfolioSummary, displayMode: IslandDisplayMode) async {
        guard let activity = currentActivity ?? Activity<StockLiveActivityAttributes>.activities.first else {
            isActivityActive = false
            return
        }
        currentActivity = activity
        isActivityActive = true

        let state = summary.toLiveActivityState(displayMode: displayMode)
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(180))
        await activity.update(content)
    }

    func syncConfigToBackend(holdings: [StockHolding], settings: AppSettings) async {
        guard isActivityActive, let token = pushTokenHex, !token.isEmpty else { return }
        await registerWithWorker(pushToken: token, holdings: holdings, settings: settings)
    }

    func stop(summary: PortfolioSummary?, settings: AppSettings) async {
        tokenObservationTask?.cancel()
        tokenObservationTask = nil

        let finalState = summary?.toLiveActivityState(displayMode: settings.islandDisplayMode)
        for activity in Activity<StockLiveActivityAttributes>.activities {
            if let state = finalState {
                await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        currentActivity = nil
        isActivityActive = false
        pushTokenHex = nil
        backendSyncStatus = "已停止"

        await unregisterFromWorker(settings: settings)
    }

    private func stopExistingActivitiesOnly() async {
        tokenObservationTask?.cancel()
        tokenObservationTask = nil
        for activity in Activity<StockLiveActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        currentActivity = nil
        isActivityActive = false
    }

    private func observePushToken(
        for activity: Activity<StockLiveActivityAttributes>,
        holdings: [StockHolding],
        settings: AppSettings
    ) {
        tokenObservationTask?.cancel()
        tokenObservationTask = Task { [weak self] in
            for await tokenData in activity.pushTokenUpdates {
                guard let self else { return }
                let hex = self.hexString(from: tokenData)
                await MainActor.run {
                    self.pushTokenHex = hex
                }
                await self.registerWithWorker(pushToken: hex, holdings: holdings, settings: settings)
            }
        }
    }

    private func registerWithWorker(pushToken: String, holdings: [StockHolding], settings: AppSettings) async {
        let baseUrl = settings.pushWorkerUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !baseUrl.isEmpty, let url = URL(string: "\(baseUrl)/api/register") else {
            backendSyncStatus = "僅本機更新（未設定推播後端 URL）"
            return
        }

        struct WorkerHoldingPayload: Encodable {
            let symbol: String
            let name: String
            let market: String
            let shares: Int
            let averageCost: Double
            let isEtf: Bool
        }

        struct RegisterPayload: Encodable {
            let deviceId: String
            let pushToken: String
            let bundleId: String
            let displayMode: String
            let includeFeesAndTax: Bool
            let brokerFeeRate: Double
            let feeDiscount: Double
            let holdings: [WorkerHoldingPayload]
        }

        let payload = RegisterPayload(
            deviceId: StorageService.shared.deviceId,
            pushToken: pushToken,
            bundleId: Bundle.main.bundleIdentifier ?? "com.mystock.app",
            displayMode: settings.islandDisplayMode.rawValue,
            includeFeesAndTax: settings.includeFeesAndTax,
            brokerFeeRate: settings.brokerFeeRate,
            feeDiscount: settings.feeDiscount,
            holdings: holdings.map {
                WorkerHoldingPayload(
                    symbol: $0.symbol,
                    name: $0.name,
                    market: $0.market.rawValue,
                    shares: $0.shares,
                    averageCost: $0.averageCost,
                    isEtf: $0.isEtf || $0.symbol.hasPrefix("00")
                )
            }
        )

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let secret = settings.pushWorkerSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }

        do {
            req.httpBody = try JSONEncoder().encode(payload)
            let (_, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                backendSyncStatus = "盤中推播已連線（鎖屏自動更新）"
                lastError = nil
            } else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                backendSyncStatus = "後端註冊失敗 (HTTP \(code))"
            }
        } catch {
            backendSyncStatus = "後端連線錯誤：\(error.localizedDescription)"
        }
    }

    private func unregisterFromWorker(settings: AppSettings) async {
        let baseUrl = settings.pushWorkerUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !baseUrl.isEmpty, let url = URL(string: "\(baseUrl)/api/stop") else { return }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let secret = settings.pushWorkerSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try? JSONEncoder().encode(["deviceId": StorageService.shared.deviceId])
        _ = try? await URLSession.shared.data(for: req)
    }

    private func hexString(from data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}
