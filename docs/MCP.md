# ChatDock MCP: cho trình AI điều khiển ChatDock

ChatDock có sẵn một máy chủ MCP (Model Context Protocol) chuẩn tên `chatdock-mcp`. Trình AI nào hỗ
trợ MCP qua stdio cũng dùng được: Claude (ứng dụng và Claude Code), ChatGPT bản mới, Codex, Cursor,
VS Code (Copilot), Droid… Trình AI có thể xem tài khoản, bật Không làm phiền, tìm thông báo, đọc và
gửi tin trên Zalo, Telegram, Messenger, WhatsApp. Mỗi tin gửi đi đều phải được bạn xác nhận.

## 1. Bật trong ChatDock

Mở **Cài đặt › Trình AI (MCP)**:

- **Cho phép trình AI điều khiển ChatDock**: công tắc chính, mặc định tắt. Tắt là ngắt ngay mọi
  trình AI.
- **Kiểm tra kết nối**: chạy thử `chatdock-mcp --check`, báo số tài khoản và các quyền đang bật.
- **Trình AI được làm gì**:
  - *Đọc tin nhắn và thông báo*: `list_conversations`, `read_messages`, `search_notifications`.
  - *Gửi tin nhắn*: `send_message` (luôn hỏi bạn trước).
  - *Điều khiển app*: mở, đánh thức, cho ngủ, tải lại tài khoản, Không làm phiền, đánh dấu thông
    báo đã đọc.
  - Xem trạng thái và danh sách tài khoản luôn được phép.
- **Tài khoản trình AI được dùng**: tắt một tài khoản là ẩn hẳn nó với trình AI (không có trong
  danh sách, không đọc được tin hay thông báo).
- **Hoạt động gần đây**: các yêu cầu trình AI đã gửi (giờ, việc, tài khoản, kết quả). Chỉ giữ trong
  bộ nhớ, không có nội dung tin nhắn.

## 2. Thêm vào trình AI

Lệnh chạy (không cần tham số hay biến môi trường):

```
/Applications/ChatDock.app/Contents/MacOS/chatdock-mcp
```

| Trình AI | Cách thêm |
| --- | --- |
| Claude (ứng dụng) | Settings › Developer › Edit Config, thêm vào `claude_desktop_config.json` (xem JSON bên dưới), thoát hẳn rồi mở lại Claude |
| Claude Code | `claude mcp add --scope user chatdock -- /Applications/ChatDock.app/Contents/MacOS/chatdock-mcp` |
| ChatGPT (ứng dụng mới) | Settings › MCP servers › Add server, chọn STDIO, dán lệnh chạy (dùng chung cấu hình với Codex) |
| Codex | `codex mcp add chatdock -- /Applications/ChatDock.app/Contents/MacOS/chatdock-mcp` |
| Cursor | Cursor Settings › MCP, hoặc thêm vào `~/.cursor/mcp.json` |
| VS Code (Copilot) | `code --add-mcp '{"name":"chatdock","command":"/Applications/ChatDock.app/Contents/MacOS/chatdock-mcp"}'` |
| Droid | `droid mcp add chatdock /Applications/ChatDock.app/Contents/MacOS/chatdock-mcp` |

Cấu hình JSON dùng cho Claude, Cursor và đa số trình AI khác:

```json
{
  "mcpServers": {
    "chatdock": {
      "command": "/Applications/ChatDock.app/Contents/MacOS/chatdock-mcp"
    }
  }
}
```

Trang Cài đặt có sẵn từng đoạn trên kèm nút **Chép**. Nếu ChatDock chưa mở mà công tắc đang bật,
trình AI gọi tới thì ChatDock tự mở dưới nền.

## 3. Công cụ

| Công cụ | Quyền | Việc |
| --- | --- | --- |
| `chatdock_status` | luôn được | Phiên bản, đang khoá hay không, Không làm phiền, tổng tin chưa đọc, quyền đang bật |
| `list_accounts` | luôn được | Tài khoản: tên, dịch vụ, số chưa đọc, đang thức/ngủ, có đọc/gửi tin được không (`messaging`) |
| `list_conversations` | đọc | `account`, `unread_only`, `limit`: hội thoại gần đây, tin cuối, số chưa đọc |
| `read_messages` | đọc | `account`, `conversation`, `limit`: các tin mới nhất (`me`, `from`, `text`, `time`, `day`) |
| `search_notifications` | đọc | `query`, `account`, `unread_only`, `limit`: tìm trong hộp thư thông báo (mọi dịch vụ) |
| `send_message` | gửi | `account`, `conversation`, `text` (tối đa 4000 ký tự, 200 dòng): gửi sau khi bạn bấm Gửi |
| `open_account` | điều khiển | `account`, `bring_to_front`: chuyển sang tài khoản |
| `wake_account`, `sleep_account`, `reload_account` | điều khiển | `account` |
| `set_do_not_disturb` | điều khiển | `mode`: `off`, `one_hour`, `until_morning`, `on` |
| `mark_notifications_read` | điều khiển | `ids` hoặc `account`, bỏ trống cả hai là tất cả; `ids` rỗng thì không đánh dấu gì |

- `account` nhận tên tài khoản (không phân biệt hoa thường, có dấu hay không), id, 8 ký tự đầu của id,
  hoặc tên dịch vụ khi chỉ có một tài khoản của dịch vụ đó.
- `conversation` nhận id hoặc tên từ `list_conversations`. Hội thoại đặc biệt: `saved` (Tin nhắn đã
  lưu của Telegram), `cloud` (Cloud của tôi trên Zalo). Bỏ trống trong `read_messages` là đọc hội
  thoại đang mở.
- Ảnh, tệp, nhãn dán, tin thoại hiện thành `[Hình ảnh]`, `[Tệp] tên tệp`, `[Nhãn dán]`, `[Tin nhắn thoại]`.

Thử nói với trình AI: “Tóm tắt các tin chưa đọc trên Zalo và Telegram”, “Nhóm Gia đình trên WhatsApp
đang bàn gì?”, “Nhắn Lan trên Messenger: tối nay 7 giờ nhé”, “Bật Không làm phiền đến sáng mai”.

## 4. An toàn và giới hạn

- Tin gửi đi luôn qua hộp xác nhận nổi trên mọi cửa sổ, ghi rõ tài khoản, người nhận và nội dung.
  Huỷ, đóng hộp, Esc (sau khi đã bấm vào hộp) hoặc không bấm trong 2 phút đều là không gửi; trình AI
  nhận `sent: false`. Nếu trong lúc chờ bạn tắt quyền gửi, ẩn hay cho ngủ tài khoản thì tin cũng không đi.
- `chatdock-mcp` nói chuyện với ChatDock qua `~/Library/Application Support/ChatDock/control.sock`
  (quyền 0600, chỉ tài khoản macOS của bạn) kèm mã trong `control-token`.
- Nhật ký chẩn đoán chỉ ghi tên lệnh, số tin, độ dài, không ghi nội dung hay tên người.
- Khi ChatDock đang khoá, trình AI không đọc hay gửi được tin.
- Chỉ đọc được hội thoại đang có trong danh sách gần đây của trang và các tin trang đã tải. Mở một
  hội thoại để đọc sẽ đánh dấu đã đọc bên dịch vụ, như khi bạn mở bằng tay.
- WhatsApp không có id hội thoại; khi hai hội thoại trùng tên, trình AI nhận lỗi `ambiguous` thay vì
  đoán. Mở đúng hội thoại trong ChatDock rồi gọi `read_messages` không kèm `conversation` để đọc.
- Tắt công tắc chính là đóng ngay socket và mọi kết nối đang mở; yêu cầu đang chạy bị từ chối.
- Messenger không cho biết giờ của từng tin. Các dịch vụ khác (Discord, TikTok…) chỉ dùng được qua
  `search_notifications`.

## 5. Gỡ lỗi

- Chạy `/Applications/ChatDock.app/Contents/MacOS/chatdock-mcp --check` trong Terminal.
  - “Không kết nối được ChatDock…”: bật công tắc trong Cài đặt › Trình AI (MCP).
  - “Bạn đã tắt quyền…”: bật lại quyền tương ứng trong cùng trang.
- Trình AI không thấy công cụ: kiểm tra đường dẫn lệnh và khởi động lại trình AI.
- Khi chạy ChatDock với `-debugSupportDir /tmp/x` (hồ sơ thử), đặt biến môi trường
  `CHATDOCK_SUPPORT_DIR=/tmp/x` cho `chatdock-mcp` để nó tìm đúng socket. Nút Kiểm tra kết nối tự làm việc này.
- Tin không gửi được (`compose_failed`, `send_failed`): dịch vụ có thể đã đổi giao diện; bộ đọc/gửi
  của từng dịch vụ nằm trong `Sources/ChatDock/Messaging.swift`.

Giao thức: JSON-RPC 2.0 qua stdin/stdout, mỗi dòng một thông điệp, hỗ trợ phiên bản MCP 2025-06-18,
2025-03-26 và 2024-11-05. `send_message` gửi `notifications/progress` 5 giây một lần khi trình AI
có `progressToken`, để trình AI không bỏ cuộc trong lúc chờ bạn xác nhận.
