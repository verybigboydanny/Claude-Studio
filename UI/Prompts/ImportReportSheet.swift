import SwiftUI

/// Summarises the outcome of importing a prompt bundle JSON file.
struct ImportReportSheet: View {
    let report: ImportReport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Import Complete")
                .font(.headline)

            Text("Added \(report.added.count), skipped \(report.skipped.count), failed \(report.failed.count).")
                .foregroundStyle(.secondary)

            if !report.skipped.isEmpty || !report.failed.isEmpty {
                List {
                    if !report.skipped.isEmpty {
                        Section("Skipped") {
                            ForEach(Array(report.skipped.enumerated()), id: \.offset) { _, issue in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(issue.itemDescription).font(.subheadline.weight(.medium))
                                    Text(issue.reason).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if !report.failed.isEmpty {
                        Section("Failed") {
                            ForEach(Array(report.failed.enumerated()), id: \.offset) { _, issue in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(issue.itemDescription).font(.subheadline.weight(.medium))
                                    Text(issue.reason).font(.caption).foregroundStyle(.red)
                                }
                            }
                        }
                    }
                }
                .frame(height: 180)
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(Spacing.l)
        .frame(width: 440)
    }
}
