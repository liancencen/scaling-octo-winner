import Foundation

final class StorageService {
    static let shared = StorageService()

    private let fileName = "portfolio_ios.json"
    private let deviceIdKey = "mystock_device_id"

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent(fileName)
    }

    var deviceId: String {
        if let existing = UserDefaults.standard.string(forKey: deviceIdKey), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        UserDefaults.standard.set(created, forKey: deviceIdKey)
        return created
    }

    func load() -> PortfolioData {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return PortfolioData()
        }
        do {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode(PortfolioData.self, from: data)
        } catch {
            return PortfolioData()
        }
    }

    func save(_ portfolio: PortfolioData) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(portfolio)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("[StorageService] Save failed: \(error.localizedDescription)")
        }
    }
}
