# cayhb-remote

Điều khiển MacBook từ trình duyệt trên iPhone và PC. Trạng thái mã và lịch sử nằm trong [HANDOFF.md](HANDOFF.md).

## Yêu cầu bắt buộc

Chủ dự án chốt ngày 24/12/2026. Phần in đậm là yêu cầu của chủ dự án. Phần sau là cách áp dụng do Claude đề xuất. Bốn điều đầu là quan trọng nhất.

1. **Không có mã độc, virus.** Chỉ dùng thư viện mã nguồn mở, khóa phiên bản và mã băm. Không dùng file chạy sẵn của bên lạ, không tải thêm mã khi đang chạy.
2. **Không cho phép thì không ai điều khiển được MacBook.** Mặc định từ chối. Thiết bị mới chỉ vào được sau khi chủ máy duyệt trực tiếp trên Mac. Bấm dừng là phải dừng thật.
3. **Không lộ dữ liệu ra ngoài.** Mã hóa từ iPhone tới Mac. Không ghi màn hình, chữ gõ, mật khẩu hay khóa vào nhật ký. Không gửi số liệu cho bên thứ ba.
4. **Dữ liệu của máy MacBook không được đưa lên GitHub.** Repo này công khai. Số sê-ri, cấu hình, tên máy, ảnh màn hình, nhật ký, danh sách thiết bị, khóa, mật khẩu và địa chỉ truy cập chỉ nằm trên Mac, ngoài thư mục mã nguồn. Không nhắc chúng trong tài liệu, mã, bài thử hay nội dung commit.
5. **iPhone điều khiển MacBook bằng trình duyệt.** Không yêu cầu cài app trên iPhone, không cần mua tên miền.
6. **Bắt buộc nhớ thiết bị đã cho phép để truy cập dễ dàng.** Thu hồi được từng thiết bị.
7. **Nhập chữ phải chuẩn**, nhất là tiếng Việt có dấu.
8. **Tốc độ tốt** trên Wi-Fi và 4G/5G, chạy nhẹ trên Mac Intel đời cũ.

Ngày 25/12/2026 chủ dự án duyệt làm thêm phần cho PC, theo cùng các yêu cầu trên. Ngày 26/12/2026 chủ dự án duyệt làm [sáu cải tiến](docs/superpowers/specs/2026-12-26-six-improvements-design.md): mật khẩu của Mac khi thêm hay xóa thiết bị, ô mật khẩu trên iPhone, tới 60 hình/giây, cuộn có đà, gửi cả từ đang gõ dở, con trỏ đổi hình.

## Đã kiểm chứng tới ngày 27/12/2026

Bản thử chạy trên máy ảo Linux, trên Mac ảo của GitHub (Intel và chip Apple, macOS 15) và trên iPhone giả lập (iOS 18). Phần cho PC chạy trên Chromium và Safari. **Chưa có gì được thử trên MacBook, iPhone hay PC thật.** Phần lớn bài thử chạy lại trên GitHub mỗi lần đẩy mã. Chỗ ghi "chạy riêng" thì không.

| Yêu cầu | Đã thử | Kết quả |
| --- | --- | --- |
| 1. Không có mã độc | Đọc hết 16 tệp của hai nhánh cũ. Khóa phiên bản và mã băm của mọi thư viện Go. Quét lỗ hổng đã biết | Không thấy mã lạ. Không có lỗ hổng nào đã biết |
| 2. Không cho phép thì không vào được, bấm Dừng là dừng | Trọn luồng với ứng dụng thật trên Mac ảo. Mật khẩu của Mac: hủy thì không đổi gì, đúng thì thiết bị mới vào, chương trình khác của cùng tài khoản không ghi, xóa hay tráo được danh sách. Chủ máy đưa chuột tới nút Dừng trong lúc phía bên kia kéo con trỏ đi liên tục. Chạy riêng: 39 tình huống trên Chromium, 15 cho PC, dữ liệu ngẫu nhiên vào mọi chỗ người lạ chạm tới được, cố ý làm hỏng khoảng 420 chỗ trong mã (kịch bản làm hỏng không nằm trong repo) | Người lạ không vào được. Bài thử bắt được mọi chỗ hỏng, trừ 4 chỗ mà một lớp khác đã chặn trước. Bấm Dừng thì ứng dụng ngừng gửi ngay. Đoạn chữ đã giao cho macOS trước đó còn có thể hiện nốt khi máy bận: thường là 0, nhiều nhất đo được 1.012 ký tự trong 1,9 giây, lúc dán đoạn hơn 17.000 ký tự |
| 3. Không lộ dữ liệu | Phần mạng chạy trong hộp cát trên Mac ảo rồi thử đọc và ghi tệp, chạy chương trình khác, chụp màn hình, gọi ra ngoài. Đặt chương trình lạ vào chỗ của phần mạng, sửa cả tờ khai, tráo cả bộ tệp lúc ứng dụng đang mở. Đọc lại mọi dòng nhật ký | Hệ thống chặn hết. Ứng dụng không chạy chương trình lạ. Nhật ký không có màn hình, chữ gõ, mã hay khóa |
| 4. Dữ liệu máy không lên GitHub | Quét từng lần lưu trước khi đẩy | Các tệp trên nhánh này không có dữ liệu máy |
| 5. iPhone chỉ cần trình duyệt | Safari trên iPhone giả lập, không cài gì: xin vào, xem màn hình, rê và chạm, chụm để phóng to, xoay ngang, rời trang rồi quay lại | Làm được hết, không phải cài gì |
| PC cũng chỉ cần trình duyệt | Chromium: trỏ, nhấp, nhấp phải, kéo ra ngoài hình, cuộn, phím tắt, toàn màn hình, cửa sổ từ 700 tới 1.920 điểm ảnh. Safari trên Mac ảo: chuột và bàn phím đi hết đường tới ô nhập thật | Làm được hết. Firefox và Edge chưa thử |
| 6. Nhớ thiết bị | Safari trên iPhone giả lập: tạo khóa Face ID, tắt hẳn Safari, mở lại rồi quét mặt. PC: khóa giả đúng loại của Windows Hello. Chromium: thu hồi từng thiết bị, cookie cũ hay khóa sai không vào được | Vào lại chỉ bằng một lần quét mặt. Thiết bị đã thu hồi phải được duyệt lại từ đầu |
| 7. Nhập chữ chuẩn | Trên Mac ảo: 30 câu, 1.446 ký tự vào ô nhập và TextEdit, 10 câu đầu gõ 9 lượt vào trang web trong Safari và trong Chrome, một mật khẩu vào ô mật khẩu của ứng dụng, của Safari và của Chrome. Có cả lúc ngừng tay giữa mật khẩu, lúc OpenKey hay Telex của macOS đang bật, lúc sửa chữ và lúc ô có gợi ý. Mac ở ô mật khẩu thì trang cũng đổi sang ô mật khẩu. Trên iPhone giả lập: gõ Telex bằng bàn phím của nó. Trên PC: bốn cách sửa chữ của Unikey và OpenKey, làm giả trên Chromium, và chữ sang từng nửa từ vì ngừng tay | Trong các bài thử này chữ có dấu đúng hết, phím xóa bỏ đúng từng ký tự, kể cả ở ô số và ô mã. Còn sai: xóa ở ô chữ đã đầy trong trang web của Chrome thì mất hai ký tự. Chữ không dấu có thể bị macOS tự thêm dấu, giống khi gõ bằng bàn phím của Mac |
| 8. Tốc độ | Safari trên Mac ảo không có card đồ họa | Mac ảo Intel: 26 đến 31 hình/giây, máy này không kham nổi 60 nên ứng dụng tự về 30. Mac ảo chip Apple: lên 51 đến 57 hình/giây sau 2 giây. Trễ từ màn hình Mac tới Safari khoảng 50 ms trên chip Apple, thường 55 đến 145 ms trên máy Intel, có lúc hơn 300 ms |

- **Chạy riêng, phần mạng:** 7% một lõi 2,1 GHz khi truyền hình động 8 Mbps, 23 MB bộ nhớ, 0% khi không có ai. Nối lại 16 lần khi đang truyền hình thì bộ nhớ và số cổng không tăng.
- **Chạy riêng, phiên bỏ quên:** 10 phút thật không ai chạm iPhone thì phiên tự hết sau 600,2 giây.
- **Chạy riêng, nhiều từ tới Chrome cùng lúc:** trên trang chậm, cách gõ trước đó sai 7 trong 96 lượt vì macOS chèn thừa dấu chấm. Cách đang dùng đúng cả 96 lượt.
- **Chạy riêng, cách truyền hình:** trên mạng giả lập 50 ms và 20 Mbps, cách của bản nháp cũ (JPEG chờ từng khung) đạt 9 hình/giây, H.264 đạt 30 hình/giây.
- **Mac Intel đời cũ, ngày 26/12/2026:** bộ nén video giữ lại vài hình thì hình vẫn ra và không bị chậm, đang bật truy cập và cắm sạc thì Mac không tự ngủ. Chỗ nào chỉ máy thật mới trả lời được thì ghi trong [thiết kế cho loại máy này](docs/superpowers/specs/2026-12-26-intel-macbook-design.md).
- **Dựng cho Mac Intel đời cũ:** ứng dụng là bản Intel, chạy từ macOS 13. Mã cũng dịch được bằng Swift 5.9 và 5.10 với bộ thư viện macOS 14, tức bộ công cụ mà macOS 13 cài được.
- **Lỗi của bản nháp cũ trên `wip/browser-host`:** bấm Dừng không hủy lượt đăng nhập đang xử lý, người lạ khóa được chủ máy, và gõ sai cả 30 câu khi Mac bật Telex. Bản mới viết lại phần này.
- **Lỗi tìm ra khi đọc lại mã ngày 26/12/2026, đã sửa:** chương trình lạ đặt vào chỗ của phần mạng thì ứng dụng vẫn chạy nó và đưa cho nó hình với chữ gõ. Bộ nén video loại hay giữ hình thì làm mỗi hình trễ thêm 0,1 giây.
- **Lỗi do một trợ lý khác tìm ra khi đọc độc lập ngày 27/12/2026, đã sửa:** ứng dụng tin lời phần mạng rằng ai được vào, phím xóa bỏ hai ký tự ở ô số và ô mã, phía bên kia rê chuột liên tục thì chủ máy không tới được nút Dừng, kẻ lấy trộm cookie làm chủ máy hết lượt thử, chương trình khác chiếm được một trong hai địa chỉ của trang trên máy Mac.
- **Lỗi chỉ lộ ra trên Mac ảo và iPhone giả lập, đã sửa:** chữ còn chạy thêm 5 giây sau khi bấm Dừng, dải đỏ kéo được ra ngoài màn hình, chữ dài sang Safari bị đảo thứ tự, macOS tự sửa chữ gõ từng ký tự, macOS chèn thừa dấu chấm trong Chrome khi nhiều từ tới cùng lúc, macOS nuốt một đoạn chữ khi đang mời chọn mật khẩu đã lưu, hai ngón chạm cùng lúc bị đếm hai lần, con trỏ nhảy về chỗ cũ sau khi rớt mạng, hình đứng hẳn khi bộ nén video giữ lại vài hình.
