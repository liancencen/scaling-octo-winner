import ActivityKit
import SwiftUI
import WidgetKit

struct StockLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StockLiveActivityAttributes.self) { context in
            // 鎖定畫面 / 通知橫幅樣式
            LockScreenLiveActivityView(state: context.state)
                .activityBackgroundTint(Color(red: 0.06, green: 0.08, blue: 0.13).opacity(0.94))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            let isMasked = state.displayMode == .masked
            let trendColor = isMasked ? Color(white: 0.72) : StockFormatters.pnlColor(state.todayPnL)

            return DynamicIsland {
                // 長按展開：左上（今日損益金額）
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Image(systemName: trendSymbolName(for: state.todayPnL, masked: isMasked))
                                .font(.caption2)
                                .foregroundStyle(trendColor)
                            Text("今日損益")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(StockFormatters.signedCurrency(state.todayPnL, masked: isMasked))
                            .font(.title3.bold())
                            .monospacedDigit()
                            .foregroundStyle(trendColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(.leading, 4)
                }

                // 長按展開：右上（漲跌幅與更新時間）
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(StockFormatters.signedPercent(state.todayPnLPercent, masked: isMasked))
                            .font(.subheadline.bold())
                            .monospacedDigit()
                            .foregroundStyle(trendColor)
                        Text("\(state.marketStatus) · \(shortTime(state.updatedTime))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.trailing, 4)
                }

                // 長按展開：底部（總未實現 + 焦點個股）
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        HStack {
                            Text("總未實現")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            let totalColor = isMasked ? Color(white: 0.72) : StockFormatters.pnlColor(state.totalUnrealizedPnL)
                            Text("\(StockFormatters.signedCurrency(state.totalUnrealizedPnL, masked: isMasked)) (\(StockFormatters.signedPercent(state.totalUnrealizedPnLPercent, masked: isMasked)))")
                                .font(.caption.bold())
                                .monospacedDigit()
                                .foregroundStyle(totalColor)
                        }

                        if !state.topMovers.isEmpty {
                            Divider().overlay(Color.white.opacity(0.12))
                            VStack(spacing: 4) {
                                ForEach(state.topMovers.prefix(3)) { item in
                                    let itemColor = isMasked ? Color(white: 0.72) : StockFormatters.pnlColor(item.todayPnL)
                                    HStack(spacing: 6) {
                                        Text(item.name)
                                            .font(.caption2.bold())
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(item.symbol)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text(StockFormatters.signedPercent(item.changePercent, masked: isMasked))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(itemColor)
                                        Text(StockFormatters.signedCurrency(item.todayPnL, masked: isMasked))
                                            .font(.caption2.bold().monospacedDigit())
                                            .foregroundStyle(itemColor)
                                            .frame(minWidth: 52, alignment: .trailing)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                // 收合狀態：左側圖示與短標籤
                HStack(spacing: 4) {
                    Image(systemName: trendSymbolName(for: state.todayPnL, masked: isMasked))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(trendColor)
                    Text("台股")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .padding(.leading, 2)
            } compactTrailing: {
                // 收合狀態：右側即時損益（可依設定切換金額 / 百分比 / 遮罩）
                Text(compactTrailingText(for: state))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(trendColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.trailing, 2)
            } minimal: {
                // 最小化圓形狀態（同時有其他動態島活動時）
                Image(systemName: trendSymbolName(for: state.todayPnL, masked: isMasked))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(trendColor)
            }
        }
    }

    private func compactTrailingText(for state: StockLiveActivityAttributes.ContentState) -> String {
        switch state.displayMode {
        case .amount:
            return StockFormatters.compactIslandAmount(state.todayPnL)
        case .percent:
            return StockFormatters.signedPercent(state.todayPnLPercent)
        case .masked:
            return "••••"
        }
    }

    private func trendSymbolName(for value: Double, masked: Bool) -> String {
        if masked { return "eye.slash.fill" }
        if value > 0.0001 { return "arrowtriangle.up.fill" }
        if value < -0.0001 { return "arrowtriangle.down.fill" }
        return "minus"
    }

    private func shortTime(_ fullTime: String) -> String {
        let parts = fullTime.split(separator: ":")
        if parts.count >= 2 {
            return "\(parts[0]):\(parts[1])"
        }
        return fullTime
    }
}

private struct LockScreenLiveActivityView: View {
    let state: StockLiveActivityAttributes.ContentState

    var body: some View {
        let isMasked = state.displayMode == .masked
        let todayColor = isMasked ? Color(white: 0.72) : StockFormatters.pnlColor(state.todayPnL)
        let totalColor = isMasked ? Color(white: 0.72) : StockFormatters.pnlColor(state.totalUnrealizedPnL)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(.caption.bold())
                        .foregroundStyle(.cyan)
                    Text("台股即時損益")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                    Text(state.marketStatus)
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white.opacity(0.9))
                }
                Spacer()
                Text("更新 \(state.updatedTime)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
            }

            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("今日損益")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(StockFormatters.signedCurrency(state.todayPnL, masked: isMasked))
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(todayColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                        Text(StockFormatters.signedPercent(state.todayPnLPercent, masked: isMasked))
                            .font(.caption.bold())
                            .monospacedDigit()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(todayColor.opacity(0.2), in: Capsule())
                            .foregroundStyle(todayColor)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("總未實現")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                    Text(StockFormatters.signedCurrency(state.totalUnrealizedPnL, masked: isMasked))
                        .font(.subheadline.bold())
                        .monospacedDigit()
                        .foregroundStyle(totalColor)
                    Text(StockFormatters.signedPercent(state.totalUnrealizedPnLPercent, masked: isMasked))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(totalColor.opacity(0.9))
                }
            }

            if !state.topMovers.isEmpty {
                Divider().overlay(Color.white.opacity(0.1))
                HStack(spacing: 8) {
                    ForEach(state.topMovers.prefix(3)) { item in
                        let c = isMasked ? Color(white: 0.72) : StockFormatters.pnlColor(item.todayPnL)
                        HStack(spacing: 4) {
                            Text(item.name)
                                .font(.caption2.bold())
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(1)
                            Text(StockFormatters.signedPercent(item.changePercent, masked: isMasked))
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundStyle(c)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.07), in: Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}
