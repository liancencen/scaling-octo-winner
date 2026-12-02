import Foundation
import SwiftUI

public enum StockFormatters {
    // 台灣股市慣例：紅漲綠跌
    public static let upColor = Color(red: 0.96, green: 0.30, blue: 0.34)
    public static let downColor = Color(red: 0.18, green: 0.82, blue: 0.48)
    public static let flatColor = Color(white: 0.68)

    public static func pnlColor(_ value: Double) -> Color {
        if value > 0.0001 { return upColor }
        if value < -0.0001 { return downColor }
        return flatColor
    }

    public static func signedCurrency(_ value: Double, masked: Bool = false) -> String {
        if masked { return "••••" }
        let rounded = Int(value.rounded())
        let sign = rounded > 0 ? "+" : (rounded < 0 ? "-" : "")
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let formatted = formatter.string(from: NSNumber(value: abs(rounded))) ?? "\(abs(rounded))"
        return "\(sign)\(formatted)"
    }

    public static func currency(_ value: Double, masked: Bool = false) -> String {
        if masked { return "••••" }
        let rounded = Int(value.rounded())
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: rounded)) ?? "\(rounded)"
    }

    public static func compactIslandAmount(_ value: Double) -> String {
        let sign = value > 0.5 ? "+" : (value < -0.5 ? "-" : "")
        let absVal = abs(value)
        if absVal >= 100_000 {
            let wan = absVal / 10_000.0
            return String(format: "%@%.1f萬", sign, wan)
        }
        let rounded = Int(absVal.rounded())
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let formatted = formatter.string(from: NSNumber(value: rounded)) ?? "\(rounded)"
        return "\(sign)\(formatted)"
    }

    public static func signedPercent(_ value: Double, masked: Bool = false) -> String {
        if masked { return "••%" }
        let sign = value > 0.0001 ? "+" : ""
        return String(format: "%@%.2f%%", sign, value)
    }

    public static func price(_ value: Double) -> String {
        if value <= 0 { return "--" }
        return String(format: "%.2f", value)
    }

    public static func sharesLabel(_ shares: Int) -> String {
        if shares >= 1000 && shares % 1000 == 0 {
            return "\(shares / 1000) 張"
        }
        return "\(shares) 股"
    }

    public static func taipeiTimeString(from date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Asia/Taipei")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    public static func taiwanMarketStatus(for date: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei") ?? .current
        let weekday = calendar.component(.weekday, from: date)
        if weekday == 1 || weekday == 7 {
            return "休市"
        }
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let minutes = hour * 60 + minute
        if minutes < 9 * 60 { return "盤前" }
        if minutes <= 13 * 60 + 30 { return "盤中" }
        return "收盤"
    }
}
