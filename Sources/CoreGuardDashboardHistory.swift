import SwiftUI

struct CoreGuardDashboardHistory: View {
    let samples: [CoreGuardHistorySample]
    let columns: [GridItem]
    let onClear: () -> Void

    var body: some View {
        if samples.isEmpty {
            Text("No measurements yet")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: columns, spacing: 10) {
                    HistorySparkline(
                        title: "Peers",
                        samples: historySeries { $0.peers.map(Double.init) }
                    )
                    HistorySparkline(
                        title: "Confirmed Tor peers",
                        samples: historySeries { $0.torPeers.map(Double.init) }
                    )
                    HistorySparkline(
                        title: "Received / minute", samples: trafficSeries(\.bytesReceived),
                        unit: .bytes
                    )
                    HistorySparkline(
                        title: "Sent / minute", samples: trafficSeries(\.bytesSent),
                        unit: .bytes
                    )
                }
                HistorySparkline(
                    title: "Sync progress",
                    samples: historySeries { $0.syncProgress },
                    unit: .percent,
                    height: 46
                )
                Button("Clear local history", systemImage: "trash", action: onClear)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("coreguard.history.clear")
            }
        }
    }

    private func historySeries(_ value: (CoreGuardHistorySample) -> Double?) -> [HistorySparkline
        .Sample]
    {
        samples.compactMap { sample in
            value(sample).map { HistorySparkline.Sample(time: sample.date, value: $0) }
        }
    }

    private func trafficSeries(
        _ keyPath: KeyPath<CoreGuardHistorySample, Int?>
    ) -> [HistorySparkline.Sample] {
        zip(samples, samples.dropFirst()).compactMap { first, second in
            let seconds = second.date.timeIntervalSince(first.date)
            guard seconds > 0, seconds <= HistorySparkline.maximumGap,
                let start = first[keyPath: keyPath], start >= 0,
                let end = second[keyPath: keyPath], end >= start
            else { return nil }
            return HistorySparkline.Sample(
                time: second.date, value: Double(end - start) * 60 / seconds)
        }
    }
}

struct CoreGuardDashboardAlerts: View {
    let entries: [CoreGuardNotificationHistoryEntry]
    let clearIdentifier: String
    let onClear: () -> Void

    var body: some View {
        if entries.isEmpty {
            Text("No recent alerts")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(entries.prefix(8)) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.message)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    Divider()
                }
                Button("Clear alert history", systemImage: "trash", action: onClear)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier(clearIdentifier)
            }
        }
    }
}

private struct HistorySparkline: View {
    struct Sample {
        let time: Date
        let value: Double
    }

    enum Unit { case count, bytes, percent }

    static let maximumGap = CoreGuardHistoryStore.sampleInterval * 2.5

    let title: String
    let samples: [Sample]
    var unit: Unit = .count
    var height: CGFloat = 56

    private var latestValue: String {
        guard let value = samples.last?.value else { return "—" }
        switch unit {
        case .count:
            return value.formatted(.number.precision(.fractionLength(0)))
        case .bytes:
            let byteCount = Int64(exactly: value.rounded()) ?? Int64.max
            return byteCount.formatted(.byteCount(style: .decimal))
        case .percent:
            return value.formatted(.percent.precision(.fractionLength(1)))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let label = Text(CoreGuardStrings.localized(title))
                .font(.caption)
                .foregroundStyle(.secondary)
            let value = Text(latestValue).font(.caption.monospacedDigit())
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    label
                    Spacer(minLength: 0)
                    value
                }
                VStack(alignment: .leading, spacing: 2) {
                    label
                    value
                }
            }
            Canvas { context, size in
                guard let firstTime = samples.first?.time, let lastTime = samples.last?.time,
                    lastTime > firstTime, let minimum = samples.lazy.map(\.value).min(),
                    let maximum = samples.lazy.map(\.value).max()
                else { return }

                let duration = lastTime.timeIntervalSince(firstTime)
                var path = Path()
                var previousTime: Date?
                for sample in samples {
                    let x = size.width * sample.time.timeIntervalSince(firstTime) / duration
                    let y =
                        maximum == minimum
                        ? size.height / 2
                        : size.height * (1 - (sample.value - minimum) / (maximum - minimum))
                    let point = CGPoint(x: x, y: y)
                    if let previousTime,
                        sample.time.timeIntervalSince(previousTime) <= Self.maximumGap
                    {
                        path.addLine(to: point)
                    } else {
                        path.move(to: point)
                    }
                    previousTime = sample.time
                }
                context.stroke(path, with: .color(.accentColor), lineWidth: 1.7)
            }
            .frame(height: height)
            .accessibilityHidden(true)
        }
        .padding(8)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}
