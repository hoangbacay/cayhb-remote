# cayhb-remote

Xem và điều khiển MacBook từ trình duyệt trên iPhone, từ iOS 16 trở lên. iPhone không phải cài gì, không cần mua tên miền, gõ được tiếng Việt có dấu.

**Đang là bản thử.** Bản này chỉ mở trang ngay trên chính máy Mac, chưa ra Internet và chưa vào được từ iPhone. Chưa chạy trên MacBook hay iPhone thật.

## Dùng thế nào

1. Trên Mac, bấm biểu tượng màn hình trên thanh menu, chọn **Bật điều khiển từ xa**, rồi **Thêm thiết bị…**. Mac hiện mã 10 số.
2. Trên iPhone, mở trang và nhập mã. iPhone hiện 6 số.
3. Gõ 6 số đó trên Mac, chọn **Nhớ thiết bị này** hoặc **Chỉ lần này**.
4. Nếu nhớ, iPhone tạo khóa bằng Face ID. Lần sau mở trang và quét mặt là vào.

Trong lúc bị điều khiển, Mac hiện dải đỏ có nút **Dừng**. Bấm Dừng là ngắt ngay và tắt truy cập cho tới khi chủ máy bật lại.

## An toàn thế nào

- Mặc định tắt. Thiết bị chưa được duyệt trên Mac thì không thấy hình, không điều khiển được.
- Thiết bị đã nhớ cần cả khóa Face ID lẫn cookie. Xóa được từng thiết bị trong menu.
- Phiên tự hết khi 10 phút không ai chạm iPhone, vào lại phải quét Face ID.
- Hình và chữ được mã hóa từ iPhone tới Mac. Không ghi màn hình, chữ gõ, mã hay khóa vào nhật ký.
- Phần nói chuyện với mạng bị nhốt riêng: không đọc được tệp khác, không chạy được chương trình khác, không tự chụp được màn hình. Nó chỉ nhận hình khi thiết bị được phép đang điều khiển.
- Ai được cho điều khiển thì làm được mọi việc như người ngồi trước máy. Chỉ duyệt máy mình đang cầm trên tay.

Yêu cầu bắt buộc của dự án nằm trong [CLAUDE.md](CLAUDE.md).

## Dựng và kiểm tra

Cần macOS 13 trở lên, Xcode Command Line Tools và Go 1.27.

```sh
mac/build.sh
```

Lệnh trên tạo `build/cayhb-remote.app` từ mã nguồn trong repo và ký cho riêng máy đó. Các bài kiểm tra và những gì còn phải làm nằm trong [HANDOFF.md](HANDOFF.md).

[Giấy phép MIT](LICENSE) © 2026 hoangbacay
