import BridgeCore
import Charts
import SwiftUI

/// A period's money, where it went, and which days were busy.
struct ChartsPage: View {
    let bridge: Bridge
    /// Shows one day in the list.
    let show: (Date) -> Void

    @AppStorage("odit.chartSpan") private var span = Span.month
    @State private var bars: [NetBar] = []
    @State private var unit = Calendar.Component.day
    @State private var spending: [CategorySpend] = []
    @State private var activity = Activity([])
    @State private var failed = false

    private struct Asked: Equatable {
        let span: Span
        let rows: Int
        let summary: ChartSummary?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            VStack(alignment: .leading, spacing: 24) {
                Choices(values: Span.allCases, selection: $span) { Self.name($0) }
                figures
            }
            section("Net") { net }
            section("Spending") { ring }
            if !activity.weeks.isEmpty { section("Activity") { ActivityMap(activity: activity, show: show) } }
        }
        .task {
            guard bridge.summary == nil else { return }
            await load()
        }
        .task(id: Asked(span: span, rows: bridge.transactions.count, summary: bridge.summary)) { work() }
    }

    private static func name(_ span: Span) -> String { span == .all ? "All" : span.rawValue.capitalizedFirst }

    private func load() async {
        failed = false
        await bridge.loadSummary()
        failed = bridge.summary == nil
    }

    private func work() {
        let all = bridge.transactions
        let rows: [BridgeCore.Transaction]
        if span != .all, let interval = bridge.summary?[span]?.period.interval {
            rows = all.filter { interval.contains($0.date) }
            unit = NetBar.unit(for: interval)
        } else {
            rows = all
            unit = NetBar.unit(for: DateInterval(start: min(all.last?.date ?? .now, .now), end: .now))
        }
        bars = NetBar.over(rows, by: unit)
        spending = CategorySpend.birr(rows)
        activity = Activity(bridge.days)
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.heading).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    // MARK: Figures

    @ViewBuilder private var figures: some View {
        if let money = bridge.summary?[span]?.combined {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Words.birr(money.net, sign: true)).font(.lexend(36)).monospacedDigit()
                    Text("ETB").font(.body).foregroundStyle(Theme.inkTertiary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Net \(Words.birr(money.net, sign: true)) birr")
                HStack(alignment: .top, spacing: 40) {
                    figure("Money in", Words.birr(money.totalIncoming))
                    figure("Money out", Words.birr(money.totalOutgoing))
                    figure("Fees", Words.birr(money.totalFees))
                    figure("Transactions", money.totalTransactions.formatted())
                }
            }
        } else if failed {
            HStack(spacing: 16) {
                Text("Couldn't load these figures.").font(.body).foregroundStyle(Theme.inkSecondary)
                Button("Try again") { Task { await load() } }.buttonStyle(OditButton(kind: .tonal))
            }
        } else {
            VStack(alignment: .leading, spacing: 20) {
                Theme.corner(6).fill(Theme.card).frame(width: 210, height: 34).padding(.vertical, 6)
                HStack(spacing: 40) {
                    ForEach(0..<4) { _ in Theme.corner(5).fill(Theme.card).frame(width: 84, height: 38) }
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Loading")
        }
    }

    private func figure(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.small).foregroundStyle(Theme.inkSecondary)
            Text(value).font(.heading).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Net

    @ViewBuilder private var net: some View {
        if bars.isEmpty {
            nothing
        } else {
            Chart(bars) { bar in
                BarMark(x: .value("When", bar.start, unit: unit), y: .value("Net", NSDecimalNumber(decimal: bar.net).doubleValue))
                    .foregroundStyle(bar.net > 0 ? Theme.moneyIn : Theme.outBadge)
                    .cornerRadius(3)
                    .accessibilityLabel(Words.bar(bar.start, unit))
                    .accessibilityValue("\(Words.birr(bar.net, sign: true)) birr")
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Theme.divider)
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(amount.formatted(.number.notation(.compactName).locale(Locale(identifier: "en_US"))))
                                .font(.small).foregroundStyle(Theme.inkTertiary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { value in
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(Words.bar(date, unit)).font(.small).foregroundStyle(Theme.inkTertiary)
                        }
                    }
                }
            }
            .frame(height: 200)
        }
    }

    private var nothing: some View {
        Text("Nothing in this period").font(.body).foregroundStyle(Theme.inkSecondary)
    }

    // MARK: Spending

    @ViewBuilder private var ring: some View {
        let categories = Dictionary(bridge.categories.map { ($0.id, $0) }) { first, _ in first }
        if spending.isEmpty {
            nothing
        } else {
            HStack(alignment: .top, spacing: 40) {
                Chart(spending) { part in
                    SectorMark(angle: .value("Spent", NSDecimalNumber(decimal: part.amount).doubleValue),
                               innerRadius: .ratio(0.68), angularInset: 1)
                        .cornerRadius(3)
                        .foregroundStyle(color(part, categories))
                }
                .frame(width: 180, height: 180)
                .accessibilityHidden(true)
                VStack(spacing: 12) {
                    ForEach(spending) { part in
                        HStack(spacing: 8) {
                            Theme.corner(3).fill(color(part, categories)).frame(width: 10, height: 10)
                            Text(part.categoryId.flatMap { categories[$0]?.name } ?? "No category").lineLimit(1)
                            Spacer(minLength: 16)
                            Text(Words.birr(part.amount)).monospacedDigit()
                        }
                        .font(.body)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func color(_ part: CategorySpend, _ categories: [Int: BridgeCore.Category]) -> Color {
        part.categoryId.flatMap { categories[$0] }.flatMap { Color(hex: $0.color) } ?? Theme.cardHigh
    }
}

/// A square a day, darker for more transactions, the latest on the right.
/// A day opens in the list.
private struct ActivityMap: View {
    let activity: Activity
    let show: (Date) -> Void
    @State private var under: Activity.Cell?
    @State private var room: CGFloat = 0

    private static let side: CGFloat = 12
    private static let gap: CGFloat = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 6) {
                    months
                    HStack(alignment: .top, spacing: Self.gap) {
                        ForEach(activity.weeks.indices, id: \.self) { week in
                            VStack(spacing: Self.gap) {
                                ForEach(activity.weeks[week]) { square($0) }
                            }
                        }
                    }
                }
                .padding(.bottom, 10)
            }
            .defaultScrollAnchor(CGFloat(activity.weeks.count) * (Self.side + Self.gap) > room ? .trailing : .leading)
            // The anchor is read once, so a new width starts the map again.
            .id(room)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            Text(caption).font(.small).foregroundStyle(Theme.inkSecondary).monospacedDigit()
        }
    }

    private var caption: String {
        let cell = under ?? activity.weeks.last?.last
        guard let cell else { return " " }
        return "\(Words.day(cell.day).1): \(Words.count(cell.count, "transaction", "transactions"))"
    }

    /// Each month's name over its first whole week.
    private var months: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: CGFloat(activity.weeks.count) * (Self.side + Self.gap), height: 14)
            ForEach(starts, id: \.0) { week, name in
                Text(name).font(.small).foregroundStyle(Theme.inkTertiary).fixedSize()
                    .offset(x: CGFloat(week) * (Self.side + Self.gap))
            }
        }
        .accessibilityHidden(true)
    }

    private var starts: [(Int, String)] {
        var last = (month: -1, week: -10), found: [(Int, String)] = []
        for (i, week) in activity.weeks.enumerated() {
            guard let day = week.first?.day else { continue }
            let month = Calendar.current.component(.month, from: day)
            // Three weeks is as close as two names fit.
            if month != last.month, i - last.week >= 3 {
                found.append((i, month == 1 ? day.formatted(.dateTime.year()) : day.formatted(.dateTime.month(.abbreviated))))
                last = (month, i)
            }
        }
        return found
    }

    private func square(_ cell: Activity.Cell) -> some View {
        let shape = Theme.corner(3)
        return Button { show(cell.day) } label: {
            shape.fill(cell.level == 0 ? Theme.card : Theme.primary.opacity([0, 0.28, 0.5, 0.75, 1][cell.level]))
                .frame(width: Self.side, height: Self.side)
        }
        .buttonStyle(.plain)
        .disabled(cell.count == 0)
        .onHover { isOver in
            if isOver { under = cell } else if under == cell { under = nil }
        }
        .accessibilityLabel("\(Words.day(cell.day).1): \(Words.count(cell.count, "transaction", "transactions"))")
        .accessibilityHidden(cell.count == 0)
    }
}
