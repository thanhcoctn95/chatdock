import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Hiệu năng: memory and CPU per account, hangs, crashes, page errors and timings,
/// all measured on this Mac.
struct PerformanceSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var hours = 24
    @State private var report: PerformanceReport?
    @State private var loading = false
    @State private var confirmClear = false
    @State private var showAllEvents = false

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 18) {
                        metric(report.map { Self.memory($0.memoryNow) } ?? "–", "RAM đang dùng")
                        metric(report?.cpuNow.map { "\(Int($0.rounded()))%" } ?? "–", "CPU (1 lõi = 100%)")
                        metric(report.map { "\(incidentTotal($0))" } ?? "–", "sự cố trong \(periodName)")
                        Spacer()
                        if loading { ProgressView().controlSize(.small) }
                        Button("Đo lại") {
                            model.performance.sampleNow()
                            Task { try? await Task.sleep(for: .milliseconds(400)); await load() }
                        }
                        .disabled(loading)
                    }
                    Picker("Khoảng thời gian", selection: $hours) {
                        Text("1 giờ").tag(1)
                        Text("24 giờ").tag(24)
                        Text("7 ngày").tag(168)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .padding(.vertical, 4)
            } footer: {
                Text("ChatDock đo mỗi phút và chỉ lưu trên máy này (giữ 7 ngày số đo, 30 ngày sự cố). RAM là bộ nhớ thực mỗi tiến trình dùng, như Activity Monitor hiển thị.")
                    .settingsFooter()
            }

            Section("Bộ nhớ và CPU") {
                if let report, !report.processes.isEmpty {
                    ForEach(report.processes, id: \.process) { stats in
                        processRow(stats, report: report)
                    }
                } else {
                    Text(loading ? "Đang đọc…" : "Chưa có số đo. ChatDock đo lần đầu sau khi mở khoảng 20 giây.")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                if let report {
                    ForEach(PerfEventKind.allCases.filter { $0 != .timing }, id: \.self) { kind in
                        LabeledContent(kind.title) {
                            HStack(spacing: 6) {
                                Text("\(report.counts[kind] ?? 0)").monospacedDigit()
                                    .foregroundStyle(Self.isSerious(kind) && (report.counts[kind] ?? 0) > 0 ? .orange : .secondary)
                                if kind == .hang, report.longestHang > 0 {
                                    Text("· lâu nhất \(Self.seconds(report.longestHang))").foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if !report.events.isEmpty {
                        DisclosureGroup(isExpanded: $showAllEvents) {
                            ForEach(Array(report.events.prefix(50).enumerated()), id: \.offset) { _, event in
                                eventRow(event)
                            }
                        } label: {
                            Text("Chi tiết \(min(report.events.count, 50)) sự cố gần nhất")
                        }
                    }
                }
            } header: {
                Text("Sự cố trong \(periodName)")
            } footer: {
                Text("Treo: cửa sổ ChatDock không phản hồi từ 0,5 giây. Trang web bị dừng: tiến trình của trang tắt đột ngột (thường do thiếu bộ nhớ) và đã được tải lại. Lỗi script là lỗi trong mã của chính trang dịch vụ, phần lớn vô hại.")
                    .settingsFooter()
            }

            Section("Tốc độ trong \(periodName)") {
                let timings = report?.timings.filter { $0.account == nil } ?? []
                if timings.isEmpty {
                    Text("Chưa có số đo.").foregroundStyle(.secondary)
                } else {
                    ForEach(timings, id: \.name) { timing in
                        LabeledContent(PerformanceReport.timingTitle(timing.name)) {
                            Text("thường \(Self.seconds(timing.median)) · chậm nhất \(Self.seconds(timing.max)) · \(timing.count) lần")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    if let slowest = slowestPage {
                        LabeledContent("Tải trang chậm nhất") {
                            Text("\(name(of: slowest.account)) · thường \(Self.seconds(slowest.median))")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                HStack {
                    Button("Xuất báo cáo…") { export() }.disabled(report == nil)
                    Button("Xoá số liệu…", role: .destructive) { confirmClear = true }
                }
            } footer: {
                Text("Trình AI xem được báo cáo này bằng công cụ get_performance_report (Cài đặt › Trình AI (MCP)); tài khoản bạn ẩn với trình AI không có trong đó.")
                    .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .task(id: hours) { await load() }
        .confirmationDialog("Xoá toàn bộ số liệu hiệu năng?", isPresented: $confirmClear) {
            Button("Xoá", role: .destructive) {
                model.performance.clear()
                Task { try? await Task.sleep(for: .milliseconds(300)); await load() }
            }
        }
    }

    private var periodName: String { hours == 1 ? "1 giờ qua" : hours == 24 ? "24 giờ qua" : "7 ngày qua" }

    private var slowestPage: PerformanceReport.Timing? {
        report?.timings.filter { $0.name == "pageLoad" && $0.account != nil }.max { $0.median < $1.median }
    }

    private func load() async {
        loading = true
        report = await model.performance.report(hours: hours)
        loading = false
    }

    private func incidentTotal(_ report: PerformanceReport) -> Int {
        [PerfEventKind.hang, .crash, .webCrash, .pageError].reduce(0) { $0 + (report.counts[$1] ?? 0) }
    }

    private static func isSerious(_ kind: PerfEventKind) -> Bool {
        [.hang, .crash, .webCrash].contains(kind)
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 24, weight: .semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func name(of account: UUID?) -> String {
        account.flatMap { id in model.accounts.first { $0.id == id }?.name } ?? "Tài khoản đã xoá"
    }

    @ViewBuilder
    private func processRow(_ stats: PerformanceReport.ProcessStats, report: PerformanceReport) -> some View {
        let account = UUID(uuidString: stats.process).flatMap { id in model.accounts.first { $0.id == id } }
        let live = report.to.timeIntervalSince(stats.latestTime) < 180
        HStack(spacing: 10) {
            if let account {
                AccountTile(account: account, size: 26)
            } else {
                Image(systemName: stats.process == "gpu" ? "cpu" : stats.process == "network" ? "network" : "app.badge")
                    .font(.system(size: 14))
                    .frame(width: 26, height: 26)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(PerformanceReport.processTitle(stats.process) { id in model.accounts.first { $0.id == id }?.name })
                Text(details(stats, live: live)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Sparkline(values: stats.series.map(Double.init))
                .frame(width: 90, height: 22)
            Text(live ? Self.memory(stats.latest) : "đang ngủ")
                .monospacedDigit()
                .foregroundStyle(live ? .primary : .secondary)
                .frame(width: 70, alignment: .trailing)
        }
    }

    private func details(_ stats: PerformanceReport.ProcessStats, live: Bool) -> String {
        var parts = ["TB \(Self.memory(stats.average))", "cao nhất \(Self.memory(stats.peak))"]
        if let cpu = stats.cpuAverage { parts.append("CPU TB \(Self.percent(cpu))") }
        if let peak = stats.cpuPeak, peak >= 20 { parts.append("cao nhất \(Self.percent(peak))") }
        return parts.joined(separator: " · ")
    }

    private func eventRow(_ event: PerfEvent) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(event.kind.title).fontWeight(.medium)
                if event.account != nil { Text(name(of: event.account)).foregroundStyle(.secondary) }
                Spacer()
                Text(event.time.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            }
            let summary = Self.summary(event)
            if !summary.isEmpty {
                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(4).textSelection(.enabled)
            }
        }
        .padding(.vertical, 2)
    }

    private static func summary(_ event: PerfEvent) -> String {
        switch event.kind {
        case .hang:
            return [event.duration.map(seconds) ?? "", PerformanceReport.operationTitle(event.name)].filter { !$0.isEmpty }.joined(separator: " ")
        case .reload:
            let reasons = ["stuck": "trang kẹt ở màn chờ", "realtime": "mất kết nối trực tiếp", "retry": "thử lại sau lỗi tải",
                           "network.failed": "mạng có lại", "network.outage": "mạng có lại sau khi mất lâu", "proxy": "proxy hoạt động lại"]
            return reasons[event.name] ?? event.name
        case .crash:
            return ([event.name] + [event.detail]).filter { !$0.isEmpty }.joined(separator: "\n")
        default:
            return [event.name, event.detail].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    private func export() {
        guard let report else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "ChatDock-hieu-nang-\(Date().formatted(.iso8601.year().month().day())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let accounts = Dictionary(model.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let json = report.json(hours: hours) { id in accounts[id].map { (name: $0.name, service: $0.service.name) } }
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            try? data.write(to: url)
        }
    }

    static func memory(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }

    static func seconds(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f giây", value).replacingOccurrences(of: ".", with: ",") : "\(Int(value.rounded())) giây"
    }

    static func percent(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f%%", value).replacingOccurrences(of: ".", with: ",") : "\(Int(value.rounded()))%"
    }
}

/// A small line of memory over the period.
private struct Sparkline: View {
    let values: [Double]

    var body: some View {
        GeometryReader { geometry in
            if values.count > 1, let low = values.min(), let high = values.max() {
                let range = max(high - low, high * 0.05, 1)
                Path { path in
                    for (index, value) in values.enumerated() {
                        let point = CGPoint(
                            x: geometry.size.width * CGFloat(index) / CGFloat(values.count - 1),
                            y: geometry.size.height * (1 - CGFloat((value - low) / range))
                        )
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
    }
}
