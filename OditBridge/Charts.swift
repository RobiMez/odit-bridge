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

/// A square a day, darker for more transactions, the latest on the right. A
/// long time with none is one block that says how long. A day opens in the list.
private struct ActivityMap: View {
    let activity: Activity
    let show: (Date) -> Void
    @State private var under: String?
    @State private var room: CGFloat = 0

    private static let side: CGFloat = 12
    private static let gap: CGFloat = 3
    private static let quietWidth: CGFloat = 84
    private static let height = side * 7 + gap * 6

    var body: some View {
        let stretches = activity.stretches
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom, spacing: 8) {
                weekdays
                ScrollView(.horizontal) {
                    HStack(alignment: .bottom, spacing: Self.gap) {
                        ForEach(stretches) { stretch in
                            switch stretch {
                            case .busy(let weeks): busy(weeks)
                            case .quiet(let weeks, let from, let through): quiet(weeks, from, through)
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
                .defaultScrollAnchor(width(stretches) > room ? .trailing : .leading)
                // The anchor is read once, so a new width starts the map again.
                .id(room)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            }
            HStack(spacing: 8) {
                Text(under ?? " ").foregroundStyle(Theme.inkSecondary).monospacedDigit()
                Spacer(minLength: 16)
                HStack(spacing: Self.gap) {
                    Text("Less").padding(.trailing, 4)
                    ForEach(0..<5) { level in
                        Theme.corner(3).fill(Self.color(level)).frame(width: Self.side, height: Self.side)
                    }
                    Text("More").padding(.leading, 4)
                }
                .foregroundStyle(Theme.inkTertiary)
                .accessibilityHidden(true)
            }
            .font(.small)
        }
    }

    private func width(_ stretches: [Activity.Stretch]) -> CGFloat {
        stretches.reduce(0) { sum, stretch in
            if case .busy(let weeks) = stretch { sum + CGFloat(weeks.count) * (Self.side + Self.gap) } else { sum + Self.quietWidth + Self.gap }
        }
    }

    private static func color(_ level: Int) -> Color {
        level == 0 ? Theme.card : Theme.primary.opacity([0, 0.28, 0.5, 0.75, 1][level])
    }

    /// Every other day's letter, which is what fits beside the squares.
    private var weekdays: some View {
        let calendar = Calendar.current
        return VStack(spacing: Self.gap) {
            ForEach(0..<7) { row in
                let letter = calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + row) % 7]
                Text(row % 2 == 1 ? letter : " ").font(.lexend(10)).foregroundStyle(Theme.inkTertiary)
                    .frame(width: 10, height: Self.side)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Busy

    private func busy(_ weeks: [[Activity.Cell]]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: CGFloat(weeks.count) * (Self.side + Self.gap) - Self.gap, height: 14)
                ForEach(names(weeks), id: \.0) { week, name in
                    Text(name).font(.small).foregroundStyle(Theme.inkTertiary).fixedSize()
                        .offset(x: CGFloat(week) * (Self.side + Self.gap))
                }
            }
            .accessibilityHidden(true)
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(weeks.indices, id: \.self) { week in
                    VStack(spacing: Self.gap) {
                        ForEach(weeks[week]) { square($0) }
                    }
                }
            }
        }
    }

    /// Each month over its first whole week. The first one, and every January,
    /// says the year too.
    private func names(_ weeks: [[Activity.Cell]]) -> [(Int, String)] {
        var last = (month: -1, free: 0), found: [(Int, String)] = []
        for (i, week) in weeks.enumerated() {
            guard let day = week.first?.day else { continue }
            let month = Calendar.current.component(.month, from: day)
            guard month != last.month, i >= last.free else { continue }
            let hasYear = found.isEmpty || month == 1
            found.append((i, hasYear ? day.formatted(.dateTime.month(.abbreviated).year()) : day.formatted(.dateTime.month(.abbreviated))))
            last = (month, i + (hasYear ? 5 : 3))
        }
        return found
    }

    private func square(_ cell: Activity.Cell) -> some View {
        let words = "\(Words.day(cell.day).1): \(Words.count(cell.count, "transaction", "transactions"))"
        return Button { show(cell.day) } label: {
            Theme.corner(3).fill(Self.color(cell.level)).frame(width: Self.side, height: Self.side)
        }
        .buttonStyle(.plain)
        .disabled(cell.count == 0)
        .onHover { hover($0, words) }
        .accessibilityLabel(words)
        .accessibilityHidden(cell.count == 0)
    }

    private func hover(_ isOver: Bool, _ words: String) {
        if isOver { under = words } else if under == words { under = nil }
    }

    // MARK: Quiet

    private func quiet(_ weeks: Int, _ from: Date, _ through: Date) -> some View {
        let style = Date.FormatStyle.dateTime.month(.abbreviated).year()
        let words = "No transactions, \(from.formatted(style)) to \(through.formatted(style))"
        return VStack(spacing: 2) {
            Text(Words.length(weeks: weeks)).foregroundStyle(Theme.inkSecondary)
            Text("Nothing").foregroundStyle(Theme.inkTertiary)
        }
        .font(.small)
        .frame(width: Self.quietWidth, height: Self.height)
        .background(Theme.card, in: Theme.corner(8))
        .onHover { hover($0, words) }
        .accessibilityElement()
        .accessibilityLabel(words)
    }
}
