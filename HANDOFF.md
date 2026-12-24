# Bàn giao phát triển cayhb-remote

**Ngày 24/12/2026 · Tạm dừng · Chưa có bản chạy hoàn chỉnh**

Mục tiêu là xem và điều khiển màn hình chính của MacBook từ Safari trên iPhone, trình duyệt Windows hoặc Mac khác. Ưu tiên phản hồi chuột, gõ tiếng Việt chính xác và tải thấp trên Intel. Mã nguồn công khai, chưa triển khai dịch vụ điều khiển.

**Đọc trước:** yêu cầu bắt buộc của chủ dự án và kết quả kiểm chứng mới nhất nằm trong [CLAUDE.md](CLAUDE.md).

## Tiếp tục trên máy khác

1. Đăng nhập GitHub bằng tài khoản có quyền ghi. Đọc báo cáo này trước khi sửa mã.
2. Mở [nhánh bản nháp](https://github.com/hoangbacay/cayhb-remote/tree/wip/browser-host) trên GitHub. Có thể nhấn phím `.` để sửa trực tuyến. Cần macOS để biên dịch và thử phần Swift.
3. Nếu cần chạy kiểm thử trên máy phát triển, lấy một nhánh nông và tạo nhánh làm việc riêng.

```sh
git clone --depth 1 --branch wip/browser-host https://github.com/hoangbacay/cayhb-remote.git
cd cayhb-remote
git switch -c dev/input-and-tests
npm ci --ignore-scripts
node --check server.js
node --check devices.js
node --check client.js
swiftc -swift-version 5 -target x86_64-apple-macos13.0 -typecheck Host.swift
```

Dùng Node.js 22 trở lên, npm và Xcode Command Line Tools có SDK phù hợp. Các lệnh trên chỉ kiểm tra cú pháp và kiểu. **Chưa chạy npm start, chưa bật tunnel và chưa cấp quyền trên máy thật** cho tới khi hoàn tất kiểm thử xác thực với host giả. Không dùng nhánh nháp để điều khiển máy chứa dữ liệu thật.

## Phạm vi đã thống nhất

- Nhắm macOS Ventura 13 trên Intel trước. Phiên bản thực, RAM, tình trạng pin, khả năng chạy khi gập nắp chưa xác minh.
- Thiết bị xem chỉ cần trình duyệt, dùng được qua Wi-Fi và 4G/5G, không cần mua tên miền. Đề xuất thử [Tailscale Funnel](https://tailscale.com/docs/features/tailscale-funnel) ở máy chủ để có HTTPS ổn định. Chưa cấu hình. Khi bật, trang đăng nhập có thể được truy cập từ Internet.
- Thiết bị lạ cần mã một lần cùng xác nhận trực tiếp trên Mac. Chủ máy được chọn cho phép một lần hoặc tin cậy trình duyệt đó. Mỗi lần quay lại vẫn phải chứng minh có khóa thiết bị và nhập mật khẩu riêng. Cần thu hồi được từng thiết bị.
- Mục tiêu cuối là truy cập khi Mac đang bật, đã đăng nhập và còn thức. Chưa có cơ chế tự chạy khi đăng nhập. Không hứa mở khóa FileVault sau khi khởi động lại.
- Tự viết mã, MIT thuộc hoangbacay. Chỉ tham khảo ý tưởng từ [Tailview](https://github.com/Stoffbergie/tailview), [TailRemote](https://github.com/LewisOrton/tailremote) và [CrossDesk](https://github.com/kunkundi/crossdesk). Không sao chép mã của các dự án này.

## Hiện có gì

| Vị trí | Nội dung | Giới hạn |
| --- | --- | --- |
| [Host.swift](Host.swift) trên main | ScreenCaptureKit, JPEG tối đa 1440 px chiều ngang, cấu hình tối đa 30 fps, CGEvent và Unicode | Đã kiểm tra kiểu Swift gồm đích Intel macOS 13. Chưa chạy trên Mac thật |
| server.js trên nhánh nháp | HTTP cục bộ 127.0.0.1 cổng 8787, WebSocket, duyệt phiên qua Terminal, một người điều khiển | Chưa kiểm thử tích hợp hoặc kiểm toán bảo mật |
| devices.js | Khóa công khai P-256, thử thách ngẫu nhiên, scrypt với salt riêng | Chưa thử đăng ký, đăng nhập lại, thu hồi hoặc khởi động lại |
| index.html, style.css, client.js | Giao diện tiếng Việt, IndexedDB, Web Crypto, giải mã JPEG | Thiếu controls.js nên máy chủ chưa khởi động được |
| package.json và package-lock.json | Node, ws, lệnh build và test dự kiến | Thiếu test.js. Số phiên bản trong package là dự kiến, chưa phát hành |

Luồng hiện tại dùng WebSocket và JPEG, chưa có WebRTC hoặc H.264. Swift đọc từng dòng JSON từ stdin, ghi độ dài JPEG 4 byte big-endian rồi ghi ảnh vào stdout. Máy xem gửi ack sau khi vẽ. Cách này giới hạn hàng đợi nhưng mỗi ảnh phải đợi một vòng mạng. Cần đo trước khi chọn cách tối ưu. Chưa có số đo độ trễ, FPS, CPU hoặc kết quả gõ tiếng Việt trên thiết bị thật.

## Thứ tự làm tiếp

1. **Tạo test.js và host giả.** Dùng node:test, tạo registry tạm và giả lập stdin/stdout. Kiểm tra sai Origin, sai mã, mã hết hạn, duyệt sai số, từ chối, hai kết nối đồng thời, phát lại chữ ký, mật khẩu sai, thu hồi trong phiên và mất kết nối. Không cho phép chụp ảnh hoặc chuyển đầu vào trước xác thực. Kiểm tra chặn phiên đăng nhập đang xử lý khi chủ máy bấm dừng.
2. **Viết controls.js.** client.js cần hàm xuất tên controls(send) trả về hàm reset. Ánh xạ con trỏ theo phần ảnh, tọa độ x và y từ 0 đến 1. Gộp sự kiện move theo nhịp vẽ, giữ đúng thứ tự down/up, hỗ trợ kéo, nhấp phải và cuộn. Gửi reset khi mất focus. Xem Input trong Host.swift để đối chiếu trường dữ liệu. f dùng bit Shift 1, Control 2, Option 4, Command 8.
3. **Tách nhập chữ và phím tắt.** Dùng sự kiện composition và input để gửi chữ đã ghép dấu theo NFC đúng một lần. Có ô soạn rồi gửi cho iPhone và UniKey. Tránh gửi cả phím vật lý và chữ đã ghép cho cùng thao tác. Thử câu “Tôi đang ở Đà Nẵng, đường Nguyễn Huệ.”, xóa, sửa giữa câu, Enter và tổ hợp phím trên cả ba nền tảng.
4. **Rà soát bảo mật trước khi mở mạng.** Cô lập phê duyệt khỏi vùng máy khách có thể điều khiển. Kiểm tra thu hồi khóa, giới hạn thử sai, giới hạn tài nguyên và kết thúc tiến trình con khi mất kết nối. Không ghi mật khẩu, mã, khóa riêng, màn hình hoặc nội dung gõ vào log. Không commit dữ liệu thiết bị. Quyền điều khiển cho phép thao tác với cả phiên macOS, kể cả Terminal. Chỉ cấp cho người tin cậy.
5. **Thử cục bộ trên Mac riêng.** Sau khi các bài kiểm thử đạt, dùng npm run build, npm test và npm start. Xác minh quyền Ghi màn hình và Trợ năng, nhả phím khi rớt mạng, tắt phiên từ Mac, đo CPU, RAM, băng thông và độ trễ. Sau đó mới kiểm tra HTTPS/WSS, Host và Origin qua Funnel với PUBLIC_ORIGIN đúng địa chỉ HTTPS, không có dấu gạch chéo cuối. Không chuyển tiếp trực tiếp cổng 8787 ra mạng.
6. **Hoàn thiện vận hành và phát hành.** Xác minh tự khởi động sau đăng nhập, nút dừng dễ thấy, tài liệu cài/gỡ, SECURITY.md, CI macOS và ghi chú phát hành. Lần ghi workflow trước nhận HTTP 404, chưa xác định nguyên nhân. Chỉ gắn tag phiên bản sau khi có bản chạy được và nêu rõ giới hạn.

## Câu lệnh giao việc cho phiên Codex mới

> Đọc HANDOFF.md trên main của hoangbacay/cayhb-remote và kiểm tra nhánh wip/browser-host. Tiếp tục từ bản nháp trên nhánh mới, viết kiểm thử xác thực với host giả rồi hoàn thiện controls.js. Giữ mã nguồn công khai, không đưa bí mật lên GitHub, chưa bật truy cập Internet hay điều khiển máy thật. Báo rõ kết quả đã kiểm chứng và phần còn thiếu.
