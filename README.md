# ChatDock

App macOS (SwiftUI + WKWebView) gom Zalo, Messenger, Telegram, WhatsApp, Instagram, Discord,
các kênh bán hàng (Shopee, TikTok Shop, Lazada, Zalo OA, Pancake, Meta Business Suite), công cụ
làm việc (Gmail, Slack, Teams, Lark, Outlook, Google Calendar), mạng xã hội và trang tuỳ chỉnh vào một cửa sổ. Mỗi tài khoản có kho cookie riêng
(`WKWebsiteDataStore(forIdentifier:)`), nên có thể đăng nhập nhiều tài khoản của cùng một dịch vụ.

## Tính năng

- Thanh bên trái: tài khoản kèm số tin chưa đọc, ⌘1…⌘9 để chuyển, kéo thả để đổi thứ tự, chuột
  phải để có thêm tuỳ chọn.
  Nút thanh bên trên thanh công cụ (hoặc ⌃⌘S) đổi giữa dạng hẹp (biểu tượng) và dạng rộng (tên,
  trạng thái, ghi chú, số tin chưa đọc).
- Thanh trên cùng: tên tài khoản, bảng lệnh (⌘K), tải xuống (tiến độ, mở/hiện tệp), tải lại và menu
  "…" (Cho ngủ, Về trang chủ, Đặt trang này làm trang chủ, Nhân bản, Cài đặt, Xoá).
- Thông báo macOS cho tin nhắn mới. Bấm vào thông báo sẽ mở đúng tài khoản và cuộc trò chuyện.
- Hộp thư thông báo (⇧⌘I): lịch sử lưu trong SQLite, tìm kiếm không cần gõ dấu.
- Tổng số tin chưa đọc hiện trên Dock và trên thanh menu. Bấm biểu tượng thanh menu để xem tài
  khoản, tin chưa đọc gần đây, bật Không làm phiền hoặc thoát. ⌘J nhảy tới tài khoản có tin chưa đọc.
- Không làm phiền (⇧⌘D) và giờ yên lặng theo lịch (chọn giờ và ngày trong tuần, hỗ trợ qua đêm).
- Khoá app (⌃⌘L) bằng Touch ID hoặc mật khẩu máy Mac; tự khoá sau một thời gian không dùng hoặc khi
  khoá màn hình. Có thể làm mờ nội dung khi chuyển sang app khác và ẩn nội dung trong thông báo.
- Cài đặt chia mục: Chung, Tài khoản & dịch vụ, Lưu trữ (dung lượng dữ liệu/cache từng tài khoản,
  xoá cache, đăng xuất), Thông báo, Tập trung, Phím tắt, Quyền riêng tư, Khoá app, Trình AI
  (MCP), Hiệu năng (RAM, CPU từng tài khoản, treo, crash, lỗi trang, tốc độ; chỉ lưu trên máy),
  Giấy phép (miễn phí), Giới thiệu.
- Nhóm làm việc: chia tài khoản thành nhóm (Bán hàng, Công việc…), chuyển nhóm ở đầu thanh bên hoặc
  bằng ⌃⌘0…⌃⌘9. Chấm đỏ cho biết nhóm khác có tin chưa đọc.
- Proxy HTTP/SOCKS5 riêng cho từng tài khoản (mật khẩu lưu trong Chuỗi khoá). WebRTC có thể chỉ đi
  qua máy chủ trung gian để ẩn IP, hoặc chặn hẳn.
- Phím tắt toàn cục để hiện/ẩn ChatDock từ mọi ứng dụng (Cài đặt › Phím tắt).
- Tìm trong trang (⌘F, ⌘G / ⇧⌘G), kiểm tra chính tả và thay thế văn bản trong menu Sửa.
- Tuỳ chọn riêng từng tài khoản: màu nhận diện (viền quanh biểu tượng), ghi chú (hiện khi rê chuột),
  giao diện trang sáng/tối, đảo màu, CSS tuỳ chỉnh (áp dụng ngay), tắt tiếng trang, âm báo riêng,
  ẩn nội dung xem trước trong thông báo và làm mờ nội dung khi không dùng.
- Hộp thư chia theo ngày (Hôm nay, Hôm qua…), hiện ảnh người gửi, xoá tin đã đọc hoặc xoá tất cả;
  có thể chọn không lưu nội dung tin nhắn.
- Chế độ "Ngủ khi không dùng" giúp tiết kiệm RAM. Có thể giới hạn số tài khoản thức cùng lúc, mở lại
  các tài khoản đang chạy khi khởi động, và kiểm tra tin mới khi ngủ (mở trang nền khoảng 40 giây để
  đọc số chưa đọc, mỗi lần một tài khoản, không áp dụng cho Zalo).
- Chặn tracker (thử nghiệm, WebKit content rule list, chỉ chặn yêu cầu bên thứ ba tới danh sách máy
  chủ quảng cáo/đo lường), tự xoá cache khi vượt ngưỡng, chọn trình duyệt mở liên kết ngoài.
- Xuất/nhập cài đặt ra tệp JSON (không có cookie, mật khẩu hay tin nhắn), đặt lại mặc định, xuất
  nhật ký chẩn đoán, lịch sử phiên bản trong Cài đặt › Giới thiệu. Đăng xuất từng tài khoản, chỉnh cỡ chữ (⌘= / ⌘-).
- Hỗ trợ tải tệp về thư mục Tải về, chọn tệp để gửi, camera và micro khi gọi.
- Điều khiển bằng AI qua MCP: đọc và gửi tin (có hộp xác nhận) trên Zalo, Telegram, Messenger, WhatsApp.

## Điều khiển bằng AI (MCP)

ChatDock có sẵn máy chủ MCP chuẩn (stdio) `chatdock-mcp`, dùng được với mọi trình AI hỗ trợ MCP
(Claude, ChatGPT, Codex, Cursor, VS Code, Droid…): xem tài khoản, bật Không làm phiền, tìm thông báo,
đọc và gửi tin (có hộp xác nhận) trên Zalo, Telegram, Messenger, WhatsApp, xem báo cáo hiệu năng. Bật, chọn quyền, chọn tài
khoản và chép cấu hình trong Cài đặt › Trình AI (MCP). Hướng dẫn đầy đủ: [docs/MCP.md](docs/MCP.md).

## Build

```sh
./scripts/build-app.sh   # tạo build/ChatDock.app (tự ký bằng chứng chỉ Apple Development nếu có)
./scripts/install.sh     # build, cài vào /Applications và mở app
swift test               # test hộp thư (FTS5), nguồn tin nhắn, script đếm tin chưa đọc, giờ yên lặng, dung lượng, tuỳ chọn trang, chặn tracker, sao lưu
```

Mở thẳng một màn hình để kiểm tra: `open /Applications/ChatDock.app --args -debugOpen settings:storage`
(hoặc `add-service`, `inbox`, `palette`, `edit-account`, `find -debugFind <chữ>`, `settings:<mục>`,
`toggle-sidebar`, `drag -debugDrag x0,y0,x1,y1` để thử kéo chuột trong cửa sổ).
Thêm `-debugSupportDir /tmp/thu-muc` để chạy với một hồ sơ thử thay vì hồ sơ thật. Với `install.sh`, đặt
`CHATDOCK_APP_ARGS="-debugOpen settings"` và `CHATDOCK_OPEN_ARGS=-g` để mở dưới nền.

Yêu cầu macOS 14 trở lên và Xcode/Swift 5.9 trở lên.

## Cách hoạt động

- `Scripts.pageShim` chạy trong trang web: tạo `Notification` và `showNotification` rồi chuyển
  chúng cho app. Shim cũng báo trang là "ẩn" khi tài khoản đó không hiển thị, để trang vẫn gửi
  thông báo và không tự đánh dấu đã đọc.
- `Scripts.probe` chạy trong vùng JS cô lập (trang web không nhìn thấy) và đếm tin chưa đọc
  2 giây một lần.
- App chỉ nhận tin từ khung chính của chính dịch vụ đó; iframe quảng cáo, khung nhúng và cửa sổ
  bật lên không thể tạo thông báo giả hay đổi số chưa đọc. Trang không tự mở cửa sổ hay ứng dụng
  khác nếu người dùng không bấm.
- `ServiceDefinition.css` / `hideByText` dọn giao diện từng dịch vụ (ví dụ ẩn dải "Tải Zalo PC").
- Icon dịch vụ nằm trong `Resources/ServiceIcons`, tải bằng `scripts/fetch-icons.py` từ chính trang
  của dịch vụ. Dịch vụ gắn nhãn "Thử nghiệm" chưa được kiểm chứng đếm tin với tài khoản thật.
- Nếu Zalo, Messenger… đổi giao diện khiến số chưa đọc sai, hãy sửa selector trong `Scripts.swift`.

## Dữ liệu

- `~/Library/Application Support/ChatDock/`: `profile.json`, `inbox.sqlite`, `diagnostics.jsonl`
  (nhật ký sự kiện, không chứa nội dung tin nhắn), `metrics.sqlite` (số đo hiệu năng: 7 ngày số đo,
  30 ngày sự cố), `control.sock` và `control-token` (cổng điều khiển
  cho `chatdock-mcp`, chỉ có khi bật Trình AI (MCP)).
- `~/Library/WebKit/vn.chatdock.ChatDock/`: cookie và dữ liệu đăng nhập của từng tài khoản.

Xem `CREDITS.md` để biết phần tham khảo từ ferdium-recipes (MIT).
