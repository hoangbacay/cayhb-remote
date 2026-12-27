# Điều khiển MacBook từ trình duyệt trên iPhone

Ngày 24/12/2026. Chủ dự án đã duyệt hướng này. Yêu cầu bắt buộc nằm trong [CLAUDE.md](../../../CLAUDE.md) và luôn đứng trên tài liệu này.

## Mục đích

Chủ máy dùng iPhone để xem và điều khiển MacBook khi không ngồi trước máy, chỉ bằng Safari. Ba điều quyết định thành bại: không ai khác vào được, chữ tiếng Việt đúng, phản hồi nhanh.

## Chủ máy đã duyệt

- **Vào máy:** mở một địa chỉ cố định bằng Safari. iPhone không cài gì.
- **Cho phép:** thiết bị lạ phải được duyệt ngay trên Mac. Chưa duyệt thì không thấy hình, không điều khiển được.
- **Nhớ thiết bị:** thiết bị đã duyệt chỉ cần mở trang và quét Face ID. Cách này thay cho mật khẩu phải gõ mỗi lần trong HANDOFF cũ. Xóa được từng thiết bị.
- **Dừng:** khi đang bị điều khiển, Mac luôn hiện thông báo và nút ngắt ngay.
- **Gõ chữ:** gõ trong ô trên iPhone, xong từ nào gửi từ đó.
- **Hình ảnh:** Mac nén thành video và gửi thẳng sang iPhone khi mạng cho phép.
- **Dữ liệu:** mã hóa từ iPhone tới Mac, không lưu màn hình hay chữ gõ.
- **Đường truyền:** Tailscale nhúng trong chương trình, tắt việc gửi nhật ký về hãng.

## Không làm trong bản này

Âm thanh, chép tệp, nhiều màn hình, nhiều người xem cùng lúc, đánh thức máy đang ngủ, mở khóa FileVault, tự chạy khi đăng nhập.

## Coi là hỏng nếu

- Có đường nào thấy hình hoặc điều khiển được khi chưa được duyệt.
- Bấm dừng mà phiên còn sống hoặc tự mở lại.
- Chữ trên Mac khác chữ trong ô soạn trên iPhone.
- Dữ liệu máy, chữ gõ, mã hay khóa xuất hiện trong nhật ký hoặc trên GitHub.

## Các cách đã cân nhắc

| Cách | Được | Mất |
| --- | --- | --- |
| A. Hoàn thiện bản nháp: Node, WebSocket, ảnh JPEG | Ít việc nhất | Chậm trên mạng giả lập cỡ 4G, gõ sai khi Mac bật OpenKey kiểu Telex, bốn lỗi đăng nhập |
| **B. Chương trình riêng, video H.264, Tailscale nhúng (đã chọn)** | Nhanh, chỉ trang điều khiển ra mạng, tắt được nhật ký của Tailscale | Nhiều việc hơn, 49 thư viện mã nguồn mở phải khóa mã băm |
| C. Như B, dùng ứng dụng Tailscale cài sẵn | Ít mã hơn | [Không tắt được nhật ký gửi về hãng](https://tailscale.com/docs/features/logging), cả máy vào mạng Tailscale |

Đường hầm kiểu Cloudflare bị loại từ đầu vì bên trung gian giải mã được nội dung.

## Hai phần chạy trên Mac

**Ứng dụng Mac (Swift)** giữ quyền chụp màn hình và điều khiển. Nó hiện hộp thoại duyệt, thông báo đang bị điều khiển và nút dừng. Đây là chốt cuối: khi chưa có phiên hợp lệ, nó không chụp hình và bỏ qua mọi lệnh. Bản đầu tin lời phần mạng rằng phiên hợp lệ. Từ 27/12/2026 ứng dụng tự ra câu hỏi cho khóa của thiết bị và tự kiểm chữ ký, nên phần mạng bị chiếm không tự mở được phiên. Nó vẫn lợi dụng được hai lúc: khi một thiết bị được phép đang điều khiển, và khi chủ máy đang duyệt thiết bị mới. Bấm Dừng thì vẫn dừng.

**Phần mạng (Go)** là tiến trình con của ứng dụng Mac. Nó phục vụ trang web, kiểm tra thiết bị và chuyển video bằng WebRTC (thư viện mã nguồn mở Pion). Hai phần nói chuyện qua ống dẫn nội bộ, không mở cổng nào cho nhau.

## Các luồng chính

**Thêm thiết bị.** Chủ máy bấm Thêm thiết bị trên Mac, Mac hiện mã 10 số có hạn 2 phút. Nhập mã trên iPhone, iPhone hiện 6 số. Chủ máy gõ 6 số đó trên Mac rồi chọn Chỉ lần này hoặc Nhớ thiết bị này. Nếu nhớ, iPhone tạo khóa bằng Face ID. Khi chủ máy chưa bấm Thêm thiết bị, mọi yêu cầu từ thiết bị lạ đều bị từ chối.

**Vào lại.** Mac nhận ra thiết bị nhờ cookie do máy chủ đặt, rồi đòi chữ ký từ khóa Face ID cho một thử thách dùng một lần. Thiếu một trong hai thì phải duyệt lại. Nhờ vậy, máy khác dùng chung Apple ID vẫn phải được duyệt riêng.

**Rớt mạng.** iPhone tự nối lại trong 60 giây mà không cần quét lại. Quá 60 giây thì phiên đóng.

**Dừng.** Mỗi lần bật truy cập có một số lượt. Bấm dừng làm số lượt cũ hết hiệu lực, nên lượt đăng nhập đang dở không thể mở phiên nữa. Ứng dụng Mac ngừng chụp và ngừng nhận lệnh trước khi báo cho phần mạng.

**Gõ chữ.** Ô soạn trên iPhone giữ nguyên nội dung. Phần đã xong được gửi ở dạng NFC, đúng một lần, có xác nhận. Sửa chữ đã gửi thì xóa rồi gửi lại phần khác nhau. Mac chèn chữ bằng mã phím 49 và chuyển bộ gõ sang ABC trong lúc có phiên, xong thì trả lại.

**Hình ảnh.** ScreenCaptureKit, VideoToolbox H.264, WebRTC. Con trỏ vẽ ngay trên iPhone nên không phải chờ mạng. Độ nét tự giảm khi mạng yếu.

## Claude tự quyết, chủ máy sửa được

- Bấm Dừng là tắt hẳn truy cập từ xa cho tới khi bật lại trên Mac.
- Không thêm được thiết bị trong lúc có phiên điều khiển, để người điều khiển từ xa không tự duyệt thêm máy.
- Chỉ một thiết bị điều khiển tại một thời điểm. Cùng thiết bị vào lại thì thay phiên cũ.
- Người lạ thử sai chỉ bị chặn theo địa chỉ của họ. Thiết bị đã nhớ có hạn mức riêng nên không bị khóa lây.
- Máy chỉ được giữ thức khi đang có phiên. Từ 26/12/2026 thì cả khi đang bật truy cập và cắm sạc, xem [bản cho MacBook Intel](2026-12-26-intel-macbook-design.md).
- Danh sách thiết bị và khóa nằm trong `/Library/Application Support/cayhb-remote` (từ 26/12/2026), chỉ tài khoản chủ máy đọc được và chỉ quản trị viên ghi được.
- Kiểm tra chữ ký Face ID bằng thư viện chuẩn của Go, để không thêm thư viện ngoài.

## Bản thử đầu tiên

Chạy đủ các luồng trên ở địa chỉ nội bộ của chính máy đang thử. Chưa nhúng Tailscale, chưa mở Internet, chưa chạy trên máy của chủ dự án.

- Trên Linux: bài thử cho từng phần, một ứng dụng Mac giả và trình duyệt Chromium với khóa Face ID giả lập.
- Trên Mac ảo của GitHub: biên dịch phần Swift, chụp màn hình, nén video, gõ tiếng Việt vào ô nhập thật và mở trang bằng Safari, trong mức quyền mà máy ảo cho phép.

Bước sau cần chủ máy đồng ý riêng: nhúng Tailscale, chạy trên Mac và iPhone thật, đo độ trễ, tải CPU và thử với bộ gõ đang dùng. Lúc đó mới chọn máy chủ dò địa chỉ mạng cho đường truyền thẳng, vì máy chủ này sẽ thấy địa chỉ mạng của hai máy.
