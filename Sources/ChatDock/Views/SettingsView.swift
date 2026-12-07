import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Cài đặt") { EmptyView() }
            Form {
                Section("Thông báo") {
                    Toggle("Hiện thông báo hệ thống", isOn: $model.settings.notificationsEnabled)
                    Toggle("Phát âm thanh", isOn: $model.settings.playSound)
                        .disabled(!model.settings.notificationsEnabled)
                    Toggle("Không làm phiền (vẫn lưu vào hộp thư)", isOn: $model.settings.doNotDisturb)
                    Toggle("Hiện tổng số tin chưa đọc trên Dock", isOn: $model.settings.dockBadge)
                    Button("Mở cài đặt Thông báo của macOS…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }
                }

                Section {
                    Stepper(value: $model.settings.sleepAfterMinutes, in: 5...240, step: 5) {
                        Text("Cho ngủ sau \(model.settings.sleepAfterMinutes) phút không xem")
                    }
                } header: {
                    Text("Tiết kiệm RAM")
                } footer: {
                    Text("Chỉ áp dụng cho tài khoản đặt chế độ “Ngủ khi không dùng”. Tài khoản đang ngủ không nhận thông báo.")
                        .foregroundStyle(.secondary)
                }

                Section("Hộp thư thông báo") {
                    Picker("Giữ lịch sử", selection: $model.settings.inboxKeepDays) {
                        Text("7 ngày").tag(7)
                        Text("30 ngày").tag(30)
                        Text("90 ngày").tag(90)
                        Text("1 năm").tag(365)
                    }
                }

                Section("Tải về") {
                    Toggle("Hỏi nơi lưu mỗi lần tải tệp", isOn: $model.settings.askDownloadLocation)
                }

                Section("Hệ thống") {
                    Toggle("Mở ChatDock khi đăng nhập máy", isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.launchAtLogin = $0 }
                    ))
                    LabeledContent("Phiên bản", value: Bundle.main.shortVersion)
                    HStack {
                        Button("Mở thư mục dữ liệu") {
                            NSWorkspace.shared.open(model.paths.support)
                        }
                        Button("Mở thư mục Tải về") {
                            NSWorkspace.shared.open(FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0])
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
