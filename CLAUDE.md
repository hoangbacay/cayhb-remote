# cayhb-remote

Điều khiển MacBook từ trình duyệt trên iPhone. Trạng thái mã và lịch sử nằm trong [HANDOFF.md](HANDOFF.md).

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

## Đã kiểm chứng ngày 24/12/2026

Mọi kết quả dưới đây chạy trên máy ảo Linux với phần Mac giả lập. Chưa có gì được thử trên Mac hay iPhone thật.

- **An toàn của mã hiện có** (`main` tại `15e74ee`, `wip/browser-host` tại `ce37bdc`): đọc toàn bộ, quét ký tự ẩn và chuỗi mã hóa, không thấy mã độc. Khi chạy chỉ kết nối trong 127.0.0.1. Thư viện ngoài duy nhất là `ws` 8.23.4, không có script cài đặt, `npm audit` báo 0 lỗ hổng.
- **Đăng nhập:** 15/19 tình huống đạt. Bốn lỗi trong `server.js` của nhánh nháp:
  - `stop` không hủy lượt đăng nhập đang xử lý, phiên vẫn mở sau khi đã dừng (dòng 43 và 132).
  - 5 lần đăng nhập rác từ người lạ khóa luôn chủ máy 60 giây (dòng 136).
  - 6 kết nối treo từ người lạ chặn thiết bị thật tới 15 giây (dòng 35 và 102).
  - 5 lần nhập sai mã hủy mã, phải ra tận Mac tạo lại (dòng 141).
- **Gõ chữ:** `Host.swift:82` gửi mọi ký tự bằng mã phím 0, trùng phím A. Thử 30 câu tiếng Việt qua lõi OpenKey: Mac đang bật Telex thì sai cả 30 câu. Gửi khi gõ xong từng từ, bằng mã phím 49 (phím cách), thì đúng cả 30 câu và không cần gửi phím xóa, kể cả trong ô có gợi ý tự điền. Chưa thử EVKey và bộ gõ có sẵn của macOS.
- **Nhớ thiết bị:** nhánh nháp lưu khóa trong IndexedDB. Safari xóa vùng lưu này sau 7 ngày không mở trang ([WebKit](https://webkit.org/tracking-prevention/)), nên cần cách lưu khác.
- **Hình ảnh:** cảnh cuộn trang ở cùng chất lượng cần khoảng 25 Mbps với JPEG, 5 Mbps với H.264. Trên mạng giả lập 50 ms và 20 Mbps, JPEG chờ từng khung đạt 9 hình/giây, H.264 đạt 30 hình/giây.
