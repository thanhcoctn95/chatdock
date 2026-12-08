import AppKit
import SwiftUI

/// Asks the user before a message written by an AI assistant is sent. The panel floats above
/// every app and can be clicked without bringing ChatDock to the front. It does not take the
/// keyboard from the app being typed in until it is clicked; after that Esc cancels. Closing it
/// or waiting `timeout` also cancels.
@MainActor
final class SendConfirmation: NSObject, NSWindowDelegate {
    struct Request {
        let accountName: String
        let serviceName: String
        let conversation: String
        let text: String
    }

    private static var open: [SendConfirmation] = []
    /// Shown to the user as “2 phút” in the panel, the activity list and Settings.
    static let timeout: TimeInterval = 120

    private let panel: NSPanel
    private var continuation: CheckedContinuation<Bool, Never>?

    static func ask(_ request: Request) async -> Bool {
        let confirmation = SendConfirmation(request)
        open.append(confirmation)
        defer { open.removeAll { $0 === confirmation } }
        return await withCheckedContinuation { continuation in
            confirmation.continuation = continuation
            confirmation.show(offset: open.count - 1)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout) { [weak confirmation] in
                confirmation?.finish(false)
            }
        }
    }

    private init(_ request: Request) {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
            styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        super.init()
        panel.title = "Xác nhận gửi tin nhắn"
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        let view = SendConfirmationView(request: request) { [weak self] send in self?.finish(send) }
        let host = NSHostingView(rootView: view)
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
    }

    private func show(offset: Int) {
        panel.center()
        if offset > 0 {
            panel.setFrameOrigin(NSPoint(x: panel.frame.minX + CGFloat(offset * 24), y: panel.frame.minY - CGFloat(offset * 24)))
        }
        panel.orderFrontRegardless()
        NSSound(named: "Glass")?.play()
    }

    private func finish(_ send: Bool) {
        guard let continuation else { return }
        self.continuation = nil
        panel.delegate = nil
        panel.close()
        continuation.resume(returning: send)
    }

    func windowWillClose(_ notification: Notification) {
        finish(false)
    }
}

private struct SendConfirmationView: View {
    let request: SendConfirmation.Request
    let decide: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Trình AI muốn gửi tin nhắn", systemImage: "sparkles")
                .font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                GridRow {
                    Text("Tài khoản").foregroundStyle(.secondary)
                    Text("\(request.accountName) (\(request.serviceName))").bold()
                }
                GridRow {
                    Text("Gửi tới").foregroundStyle(.secondary)
                    Text(request.conversation).bold()
                }
            }
            ScrollView {
                Text(request.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(minHeight: 60, maxHeight: 220)
            .fixedSize(horizontal: false, vertical: true)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25)))
            Text("Tin chỉ được gửi khi bạn bấm Gửi. Tự huỷ sau 2 phút.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Huỷ") { decide(false) }
                    .keyboardShortcut(.cancelAction)
                Button("Gửi") { decide(true) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 18)
        .frame(width: 440)
    }
}
