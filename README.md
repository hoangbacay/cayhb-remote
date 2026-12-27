# cayhb-remote

Xem và điều khiển MacBook từ trình duyệt trên iPhone (iOS 16 trở lên) hoặc PC. Không phải cài gì trên iPhone hay PC, không cần mua tên miền, gõ được tiếng Việt có dấu.

**Đang là bản thử.** Bản này chỉ mở trang ngay trên chính máy Mac, chưa ra Internet và chưa vào được từ iPhone hay PC. Chưa chạy trên MacBook, iPhone hay PC thật.

## Dùng thế nào

1. Trên Mac, bấm biểu tượng màn hình trên thanh menu, chọn **Bật điều khiển từ xa**, rồi **Thêm thiết bị…**. Mac hiện mã 10 số.
2. Trên iPhone hoặc PC, mở trang và nhập mã. Trang hiện 6 số.
3. Gõ 6 số đó trên Mac, chọn **Nhớ thiết bị này** hoặc **Chỉ lần này**. macOS hỏi mật khẩu của máy rồi thiết bị mới được vào.
4. Nếu nhớ, iPhone tạo khóa bằng Face ID (cần bật Chuỗi khóa iCloud), PC tạo khóa bằng Windows Hello (quét mặt, vân tay hoặc mã PIN). Lần sau mở trang và xác nhận là vào. PC dùng chung thì chọn **Chỉ lần này**.

Xóa thiết bị đã nhớ trong menu, macOS cũng hỏi mật khẩu.

Cắm sạc và để mở nắp MacBook. Khi đang bật điều khiển từ xa và cắm sạc, Mac không tự ngủ. Dùng pin thì Mac ngủ như thường, và lúc ngủ không thiết bị nào vào được.

Trong lúc bị điều khiển, Mac hiện dải đỏ có nút **Dừng**. Bấm Dừng là ngắt ngay và tắt truy cập cho tới khi chủ máy bật lại. Ai chạm chuột hay bàn rê của Mac thì được ưu tiên: con trỏ từ xa đứng yên cho tới 2 giây sau đó.

Khi Mac đang ở ô mật khẩu, ô gõ chữ trên trang che chữ lại. Bấm **Hiện chữ** nếu muốn gõ bình thường.

### Trên PC

- Trỏ chuột tới đâu trên hình thì con trỏ Mac tới đó. Có nhấp, nhấp phải, kéo và cuộn.
- Bấm vào hình rồi gõ. Ctrl là ⌘, Alt là ⌥, phím Windows là ⌃. Để Unikey bật như bình thường.
- Ctrl+C và Ctrl+V chép và dán ngay trên Mac. Muốn dán chữ của PC thì bấm chuột phải vào ô gõ chữ dưới hình, chọn Dán.
- Nút **Toàn màn hình** đưa gần hết phím tắt sang Mac, kể cả Ctrl+W. Giữ Esc 2 giây để thoát.

## An toàn thế nào

- Mặc định tắt. Thiết bị chưa được duyệt trên Mac thì không thấy hình, không điều khiển được.
- Thêm hay xóa thiết bị đều cần mật khẩu của Mac, do chính macOS hỏi. Danh sách nằm ở chỗ chỉ quản trị viên ghi được, nên chương trình khác không tự thêm thiết bị vào được.
- Thiết bị đã nhớ cần cả khóa Face ID hoặc Windows Hello lẫn cookie.
- Mỗi lúc chỉ một thiết bị điều khiển. Phiên tự hết khi 10 phút không ai dùng, vào lại phải xác nhận lại.
- Hình và chữ được mã hóa từ iPhone hay PC tới Mac. Không ghi màn hình, chữ gõ, mã hay khóa vào nhật ký.
- Phần nói chuyện với mạng bị nhốt riêng: không đọc hay ghi tệp nào khác, không chạy được chương trình khác, không tự chụp được màn hình. Nó chỉ nhận hình khi thiết bị được phép đang điều khiển, và không tự cho ai vào được vì ứng dụng tự kiểm chữ ký của thiết bị. Nếu chính nó bị chiếm thì kẻ chiếm còn lợi dụng được phiên đang mở, hay lúc chủ máy đang duyệt thiết bị mới. Chương trình lạ đặt vào chỗ của nó thì ứng dụng không chạy.
- Ai được cho điều khiển thì làm được mọi việc như người ngồi trước máy. Chỉ duyệt máy mình đang cầm trên tay.

Yêu cầu bắt buộc của dự án nằm trong [CLAUDE.md](CLAUDE.md).

## Dựng và kiểm tra

Cần macOS 13.5 trở lên, Xcode Command Line Tools 15.1 trở lên và Go 1.27. macOS 13 chỉ nhận Command Line Tools tới bản 15.1.

```sh
mac/build.sh
```

Lệnh trên tạo `build/cayhb-remote.app` từ mã nguồn trong repo và ký cho riêng máy đó. Mở trang ngay trên chính máy Mac đó thì chỉ nhìn, đừng bấm hay gõ vào trang: chữ gõ sẽ quay lại chính trang và lặp mãi cho tới khi bấm **Dừng**.

Menu báo danh sách thiết bị bị hỏng thì xóa nó bằng lệnh dưới rồi mở lại ứng dụng. Mọi thiết bị phải thêm lại từ đầu.

```sh
sudo rm -rf "/Library/Application Support/cayhb-remote"
```

Các bài kiểm tra và những gì còn phải làm nằm trong [HANDOFF.md](HANDOFF.md).

[Giấy phép MIT](LICENSE) © 2026 hoangbacay
