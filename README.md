<div align="center">

# 💬 ChatDock

**Mọi ứng dụng chat và kênh bán hàng trong một cửa sổ macOS.**

Zalo, Messenger, Telegram, WhatsApp, Shopee, TikTok Shop, Gmail, Slack… mỗi tài khoản một kho cookie riêng,
đăng nhập bao nhiêu tài khoản cũng được.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111111?style=flat-square&logo=apple)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-F05138?style=flat-square&logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-WKWebView-0A84FF?style=flat-square)
![MCP](https://img.shields.io/badge/AI-MCP%20server-7c3aed?style=flat-square)

[Tính năng](#-tính-năng-nổi-bật) · [Dịch vụ hỗ trợ](#-dịch-vụ-hỗ-trợ) · [Phím tắt](#️-phím-tắt) · [AI qua MCP](#-điều-khiển-bằng-ai-mcp) · [Cài đặt](#-cài-đặt--build)

</div>

---

## ✨ Tính năng nổi bật

| | |
|---|---|
| 👥 **Nhiều tài khoản** | Mỗi tài khoản có kho cookie riêng (`WKWebsiteDataStore`), đăng nhập nhiều tài khoản của cùng một dịch vụ. |
| 🔔 **Thông báo thông minh** | Thông báo macOS cho tin mới, bấm vào mở đúng cuộc trò chuyện. Hộp thư lưu lịch sử, tìm kiếm không cần dấu. |
| 🔢 **Đếm tin chưa đọc** | Số tin trên thanh bên, Dock và thanh menu; ⌘J nhảy tới tài khoản có tin mới. |
| 🗂️ **Nhóm làm việc** | Chia tài khoản theo nhóm (Bán hàng, Công việc…), chuyển nhanh bằng ⌃⌘0…9. |
| 🌙 **Tập trung** | Không làm phiền, giờ yên lặng theo lịch, chế độ ngủ tiết kiệm RAM. |
| 🔒 **Riêng tư** | Khoá app bằng Touch ID, làm mờ khi rời app, ẩn nội dung thông báo, chặn tracker. |
| 🌐 **Proxy từng tài khoản** | HTTP/SOCKS5 riêng (mật khẩu trong Chuỗi khoá), WebRTC chỉ qua relay hoặc chặn hẳn. |
| 🤖 **AI qua MCP** | Máy chủ `chatdock-mcp` cho Claude, ChatGPT, Cursor… đọc và gửi tin (có hộp xác nhận). |
| 📊 **Hiệu năng** | RAM, CPU, treo, crash từng tài khoản; chỉ lưu trên máy. |

## 🧩 Dịch vụ hỗ trợ

| Nhóm | Dịch vụ |
|---|---|
| **Nhắn tin** | <img src="Resources/ServiceIcons/zalo.png" width="32" height="32" alt="zalo" title="zalo"> <img src="Resources/ServiceIcons/messenger.png" width="32" height="32" alt="messenger" title="messenger"> <img src="Resources/ServiceIcons/telegram.png" width="32" height="32" alt="telegram" title="telegram"> <img src="Resources/ServiceIcons/whatsapp.png" width="32" height="32" alt="whatsapp" title="whatsapp"> <img src="Resources/ServiceIcons/instagram.png" width="32" height="32" alt="instagram" title="instagram"> <img src="Resources/ServiceIcons/discord.png" width="32" height="32" alt="discord" title="discord"> |
| **Bán hàng** | <img src="Resources/ServiceIcons/shopee-seller.png" width="32" height="32" alt="shopee-seller" title="shopee-seller"> <img src="Resources/ServiceIcons/lazada-seller.png" width="32" height="32" alt="lazada-seller" title="lazada-seller"> <img src="Resources/ServiceIcons/tiktok.png" width="32" height="32" alt="tiktok" title="tiktok"> <img src="Resources/ServiceIcons/zalo-oa.png" width="32" height="32" alt="zalo-oa" title="zalo-oa"> <img src="Resources/ServiceIcons/pancake.png" width="32" height="32" alt="pancake" title="pancake"> <img src="Resources/ServiceIcons/meta-business.png" width="32" height="32" alt="meta-business" title="meta-business"> |
| **Công việc** | <img src="Resources/ServiceIcons/gmail.png" width="32" height="32" alt="gmail" title="gmail"> <img src="Resources/ServiceIcons/slack.png" width="32" height="32" alt="slack" title="slack"> <img src="Resources/ServiceIcons/teams.png" width="32" height="32" alt="teams" title="teams"> <img src="Resources/ServiceIcons/lark.png" width="32" height="32" alt="lark" title="lark"> <img src="Resources/ServiceIcons/outlook.png" width="32" height="32" alt="outlook" title="outlook"> <img src="Resources/ServiceIcons/google-calendar.png" width="32" height="32" alt="google-calendar" title="google-calendar"> |
| **Mạng xã hội** | <img src="Resources/ServiceIcons/facebook.png" width="32" height="32" alt="facebook" title="facebook"> <img src="Resources/ServiceIcons/threads.png" width="32" height="32" alt="threads" title="threads"> <img src="Resources/ServiceIcons/x.png" width="32" height="32" alt="x" title="x"> <img src="Resources/ServiceIcons/youtube.png" width="32" height="32" alt="youtube" title="youtube"> |
| **Tuỳ chỉnh** | Thêm bất kỳ trang web nào bằng URL riêng |

## ⌨️ Phím tắt

| Phím | Tác dụng |
|---|---|
| <kbd>⌘</kbd> <kbd>1</kbd>…<kbd>9</kbd> | Chuyển tài khoản |
| <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>0</kbd>…<kbd>9</kbd> | Chuyển nhóm làm việc |
| <kbd>⌘</kbd> <kbd>K</kbd> | Bảng lệnh |
| <kbd>⌘</kbd> <kbd>J</kbd> | Tới tài khoản có tin chưa đọc |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>I</kbd> | Hộp thư thông báo |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>D</kbd> | Không làm phiền |
| <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>L</kbd> | Khoá app |
| <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>S</kbd> | Đổi thanh bên hẹp / rộng |
| <kbd>⌘</kbd> <kbd>F</kbd> · <kbd>⌘</kbd> <kbd>G</kbd> | Tìm trong trang |
| <kbd>⌘</kbd> <kbd>=</kbd> · <kbd>⌘</kbd> <kbd>-</kbd> | Cỡ chữ |

## 🚀 Cài đặt & build

### Tải app

Tải bản mới nhất ở [**Releases**](https://github.com/thanhcoctn95/chatdock/releases/latest), giải nén và kéo **ChatDock.app** vào **Applications**.
Lần mở đầu: bấm chuột phải → **Open** (app chưa notarize), hoặc chạy `xattr -dr com.apple.quarantine /Applications/ChatDock.app`.

### Tự build

Yêu cầu **macOS 14+** và **Xcode / Swift 5.9+**.

```sh
git clone https://github.com/thanhcoctn95/chatdock.git
cd chatdock
./scripts/install.sh     # build, cài vào /Applications và mở app
```

---

## 📖 Chi tiết

## Tất cả tính năng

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

## 🤖 Điều khiển bằng AI (MCP)

ChatDock có sẵn máy chủ MCP chuẩn (stdio) `chatdock-mcp`, dùng được với mọi trình AI hỗ trợ MCP
(Claude, ChatGPT, Codex, Cursor, VS Code, Droid…): xem tài khoản, bật Không làm phiền, tìm thông báo,
đọc và gửi tin (có hộp xác nhận) trên Zalo, Telegram, Messenger, WhatsApp, xem báo cáo hiệu năng. Bật, chọn quyền, chọn tài
khoản và chép cấu hình trong Cài đặt › Trình AI (MCP). Hướng dẫn đầy đủ: [docs/MCP.md](docs/MCP.md).

## 🛠️ Build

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
