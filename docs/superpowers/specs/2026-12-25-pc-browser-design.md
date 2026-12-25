# Điều khiển MacBook từ trình duyệt trên PC

Ngày 25/12/2026. Chủ dự án đã duyệt. Đây là phần thêm vào [thiết kế cho iPhone](2026-12-24-iphone-browser-remote-design.md). Yêu cầu bắt buộc trong [CLAUDE.md](../../../CLAUDE.md) vẫn đứng trên cả hai.

## Mục đích

Dùng chuột và bàn phím của PC điều khiển MacBook ngay trong trình duyệt, không cài gì trên PC. Cách duyệt, nhớ, xóa thiết bị, nút Dừng và mã hóa giữ nguyên như iPhone.

## Chủ máy đã duyệt

- **Chuột:** trỏ tới đâu trên hình thì con trỏ Mac tới đó. Có nhấp, nhấp phải, kéo và cuộn.
- **Bàn phím:** bấm vào hình là gõ thẳng sang Mac. Ctrl thành ⌘. Dùng được với Unikey, tiếng Việt chuẩn như bên iPhone.
- **Đăng nhập:** Windows Hello, tức quét mặt, vân tay hoặc mã PIN. PC dùng chung thì chọn Chỉ lần này.
- **Màn hình lớn:** hình Mac chiếm gần hết cửa sổ, có nút phóng toàn màn hình.

## Không làm trong bản này

Chép dán hay chép tệp giữa hai máy, nút chuột giữa, nhiều màn hình, chơi game, cách bày riêng cho iPad.

## Coi là hỏng nếu

- iPhone chạy khác trước.
- Chữ trên Mac khác chữ gõ trên PC, có hay không có Unikey.
- Bấm một phím tắt mà cả PC lẫn Mac cùng làm.
- Nhả chuột rồi mà Mac vẫn giữ nút.

## Các cách đã cân nhắc

| Cách | Được | Mất |
| --- | --- | --- |
| **A. Thêm chuột và bàn phím vào cùng một trang (đã chọn)** | Một đường vào, một chỗ kiểm tra an toàn | Trang phải tự biết mình đang ở PC |
| B. Trang riêng cho PC | Bày tự do hơn | Hai trang phải giữ an toàn và gõ chữ giống nhau |
| C. Dùng VNC có sẵn của macOS | Không phải viết | PC phải cài ứng dụng, phải mở thêm cổng, không có duyệt thiết bị kiểu này |

## Cách làm

- **Nhận ra PC:** trình duyệt báo có chuột và rê được. Mọi phần cho PC chỉ chạy khi đó, nên iPhone không đổi.
- **Con trỏ:** ẩn con trỏ của PC trên hình, vẽ con trỏ Mac đúng chỗ chuột, nên không phải chờ mạng.
- **Chữ:** vẫn đi qua ô gõ chữ, vì Unikey và bộ gõ của Windows sửa chữ ngay trong ô đang có con trỏ. Bấm vào hình là ô đó nhận bàn phím.
- **Phím:** Ctrl là ⌘, Alt là ⌥, phím Windows là ⌃. Phím do bộ gõ tự bấm thì để cho ô gõ chữ. Chúng không có vị trí trên bàn phím, nhờ vậy mà nhận ra được.
- **Khóa:** phần mạng nhận thêm chữ ký RSA 2048 bit với SHA-256 (RS256). Nhiều bản Windows Hello chỉ có loại này. Kiểm tra bằng thư viện chuẩn của Go.

## Claude tự quyết, chủ máy sửa được

- Ngừng tay 1 giây thì từ đang gõ dở cũng sang Mac. Trên PC người ta nhìn hình chứ không nhìn ô gõ, và ô tìm kiếm cần chữ mới hiện kết quả.
- Xóa bằng Backspace khi ô gõ đã trống thì xóa trên Mac.
- F11 để cho trình duyệt. Các phím F khác sang Mac, nên F5 không làm mất phiên.
- Ngoài toàn màn hình, trình duyệt giữ riêng Ctrl+W, Ctrl+T, Ctrl+N và Ctrl+Tab. Lỡ bấm Ctrl+W thì trang hỏi lại trước khi đóng.
- Ở toàn màn hình, Esc sang Mac nếu trình duyệt cho phép. Giữ Esc 2 giây để thoát.
- Dán chữ từ PC: bấm chuột phải vào ô gõ rồi chọn Dán. Ctrl+V là dán những gì đã chép trên Mac.
