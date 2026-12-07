import SwiftUI

/// Compact area + line sparkline graph for CPU % and Memory usage history.
struct ResourceGraphView: View {
    let samples: [ProfileResourceUsage]
    var compact: Bool = false

    private var cpuValues: [Double] {
        samples.map(\.cpuPercent)
    }

    private var memoryMBValues: [Double] {
        samples.map { Double($0.memoryBytes) / (1024.0 * 1024.0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? Spacing.xs : Spacing.s) {
            SparklineGraph(
                title: "CPU",
                values: cpuValues,
                maxValue: max(100, cpuValues.max() ?? 100),
                tint: .accentColor,
                height: compact ? 20 : 54)

            SparklineGraph(
                title: "Memory",
                values: memoryMBValues,
                maxValue: max(512, (memoryMBValues.max() ?? 512) * 1.2),
                tint: .teal,
                height: compact ? 20 : 54)
        }
    }
}

private struct SparklineGraph: View {
    let title: String
    let values: [Double]
    let maxValue: Double
    let tint: Color
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if let latest = values.last {
                    Text(title == "CPU" ? String(format: "%.1f%%", latest) : String(format: "%.0f MB", latest))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            GeometryReader { geo in
                let pts = normalizedPoints(in: geo.size)
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(.quaternary.opacity(0.25))

                    if pts.count >= 2 {
                        Path { path in
                            path.move(to: CGPoint(x: pts[0].x, y: geo.size.height))
                            for p in pts { path.addLine(to: p) }
                            path.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: geo.size.height))
                            path.closeSubpath()
                        }
                        .fill(tint.opacity(0.20))

                        Path { path in
                            path.move(to: pts[0])
                            for p in pts.dropFirst() { path.addLine(to: p) }
                        }
                        .stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    } else if let only = pts.first {
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: only.y))
                            path.addLine(to: CGPoint(x: geo.size.width, y: only.y))
                        }
                        .stroke(tint, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    }
                }
            }
            .frame(height: height)
            .animation(.easeInOut(duration: 0.35), value: values)
        }
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        guard !values.isEmpty, size.width > 0, size.height > 0 else { return [] }
        let denom = max(maxValue, 1)
        if values.count == 1 {
            let y = size.height * (1 - CGFloat(min(values[0] / denom, 1)))
            return [CGPoint(x: size.width, y: y)]
        }
        return values.enumerated().map { idx, val in
            let x = size.width * CGFloat(idx) / CGFloat(values.count - 1)
            let y = size.height * (1 - CGFloat(min(val / denom, 1)))
            return CGPoint(x: x, y: y)
        }
    }
}
