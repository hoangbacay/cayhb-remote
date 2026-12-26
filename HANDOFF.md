# Bàn giao cayhb-remote

**Cập nhật 26/12/2026 · Bản thử · Chưa chạy trên MacBook, iPhone và PC thật, chưa ra Internet**

Mục tiêu: chủ máy dùng Safari trên iPhone hoặc trình duyệt trên PC để xem và điều khiển MacBook của mình, gõ đúng tiếng Việt, phản hồi nhanh, không ai khác vào được.

Đọc theo thứ tự: [yêu cầu bắt buộc và kết quả kiểm chứng](CLAUDE.md), [thiết kế đã duyệt](docs/superpowers/specs/2026-12-24-iphone-browser-remote-design.md), [kế hoạch](docs/superpowers/plans/2026-12-24-iphone-browser-remote.md), [những điều Claude tự quyết khi làm](docs/superpowers/plans/2026-12-24-decisions.md). Phần cho PC có [thiết kế](docs/superpowers/specs/2026-12-25-pc-browser-design.md) và [kế hoạch](docs/superpowers/plans/2026-12-25-pc-browser.md) riêng. [Bản cho MacBook Intel, từ macOS 13](docs/superpowers/specs/2026-12-26-intel-macbook-design.md) ghi chỗ nào của máy thật khác máy ảo.

## Ranh giới đang có hiệu lực

- **Chưa mở ra Internet, chưa nối iPhone hay PC thật.** Mỗi việc này cần chủ dự án đồng ý riêng. Ngày 26/12/2026 chủ dự án đồng ý cài thử trên MacBook của mình, chỉ trong máy, chủ dự án tự làm theo hướng dẫn. Chưa có kết quả.
- Không chuyển tiếp trực tiếp cổng 8787 ra mạng.
- Không ghi mã, khóa, màn hình hay chữ gõ vào nhật ký. Không đưa dữ liệu của máy lên GitHub.
- Tự viết mã, giấy phép MIT thuộc hoangbacay. Chỉ tham khảo ý tưởng từ [Tailview](https://github.com/Stoffbergie/tailview), [TailRemote](https://github.com/LewisOrton/tailremote) và [CrossDesk](https://github.com/kunkundi/crossdesk), không sao chép mã.
- Quyền điều khiển cho phép làm mọi việc trong phiên macOS, kể cả Terminal. Chỉ cấp cho người tin cậy.

## Mã nằm ở đâu

| Vị trí | Việc của nó |
| --- | --- |
| `mac/Sources/CayhbCore` | Chốt cuối, luật của phiên, ống dẫn, tách chữ thành phím. Không gọi hệ thống nên thử được trên Linux |
| `mac/Sources/CayhbMac` | Chụp và nén màn hình, phím, chuột, bộ gõ, giữ máy thức, chạy đúng phần mạng dựng kèm và nhốt nó trong hộp cát |
| `mac/Sources/cayhb-remote` | Menu, cửa sổ duyệt thiết bị, dải đỏ có nút Dừng |
| `internal/gate` | Quyết định ai được vào: mã 10 số, 6 số xác nhận, Face ID, phiên |
| `internal/device`, `internal/passkey`, `internal/limit` | Danh sách thiết bị đã nhớ, kiểm tra chữ ký Face ID và Windows Hello, hạn mức thử |
| `internal/stream` | Hình và lệnh qua WebRTC, tự chỉnh độ nét theo mạng, lệnh đến đúng một lần |
| `internal/page` | Trang web và các lời gọi của nó. Giao diện nằm trong `internal/page/static`. `desk.js` là phần chỉ chạy trên PC |
| `internal/helper`, `cmd/cayhb-helper` | Ghép các phần trên thành tiến trình phần mạng |
| `internal/link` | Ống dẫn giữa hai phần. Bài thử Go và Swift dùng chung dữ liệu mẫu |

Bản nháp cũ dùng Node và JPEG còn ở [wip/browser-host](https://github.com/hoangbacay/cayhb-remote/tree/wip/browser-host). Không dùng nó để điều khiển máy: có bốn lỗi đăng nhập và gõ sai khi Mac bật Telex.

## Kiểm tra

```sh
go vet ./... && go test -race ./...   # phần mạng
node --test test/*.test.mjs           # gõ chữ, cử chỉ, phím của trang
node test/e2e.mjs                     # 32 tình huống trọn luồng, 13 cho PC, cần Playwright, Chromium và ffmpeg
swift test --package-path mac         # ứng dụng Mac
mac/build.sh                          # dựng build/cayhb-remote.app cho Intel, macOS 13
```

Mỗi lần đẩy mã, [GitHub](.github/workflows/check.yml) chạy lại các bài trên máy của họ và quét lỗ hổng của thư viện. Trên một Mac Intel ảo, họ thử thật với màn hình, phím và chuột, gõ vào Safari, Chrome và TextEdit, có cả bộ gõ OpenKey, rồi đi trọn luồng bằng Safari, có chuột và bàn phím như trên PC (`mac/Tests/live/story.mjs`).

Khi trang hay bài thử của nó thay đổi, [một lượt riêng](.github/workflows/iphone.yml) đi trọn luồng với Safari, bàn phím Telex và Face ID của iPhone giả lập (`mac/Tests/live/iphone.mjs`). Lượt này cần Mac ảo chip Apple, có lúc phải chờ lâu mới có máy.

Phần thử thật chỉ chạy khi có biến `CAYHB_LIVE`. **Đừng đặt biến đó trên máy đang dùng**: bài thử sẽ gõ và bấm lung tung.

Bài trình duyệt `test/e2e.mjs` không chạy trên GitHub, phải chạy tay khi sửa trang hay phần mạng.

Thay phần mạng trong một ứng dụng đã dựng thì phải ký lại bằng `mac/sign.sh`. Lệnh này ghi mã băm của phần mạng vào tờ khai của ứng dụng. Không khớp thì ứng dụng không chạy nó.

## Giới hạn đã biết

- Trang chỉ mở được ngay trên máy Mac, tại `http://localhost:8787`. iPhone và PC chưa vào được cho tới khi có bước 2 bên dưới.
- Safari không giữ cookie an toàn trên địa chỉ không mã hóa `http://localhost` ([lỗi của WebKit](https://bugs.webkit.org/show_bug.cgi?id=281149)). Vì vậy khi thử ngay trên máy Mac, Safari vào được nhưng không nhớ được thiết bị, còn Chrome thì nhớ. Khi trang có địa chỉ mã hóa ở bước 2 thì không còn vướng.
- Mac đang ngủ thì không gọi dậy được. Trong phiên, Mac được giữ thức. Đang bật truy cập mà chưa có phiên thì Mac chỉ được giữ thức khi cắm sạc. Gập nắp thì chưa biết, phải thử trên máy thật.
- Con trỏ trên iPhone luôn là mũi tên. Chữ đang gõ hiện trên iPhone, kể cả mật khẩu.
- macOS tự sửa chữ gõ từ iPhone giống như khi gõ bằng bàn phím của Mac, tùy ứng dụng: từ không dấu được thêm dấu ("duong" thành "đường"), nháy thẳng thành nháy cong, hai gạch nối thành gạch dài, hai dấu cách thành dấu chấm. Tiếng Việt gõ đủ dấu thì không bị đổi. Muốn tắt thì vào Cài đặt hệ thống, mục Bàn phím, sửa phần nhập văn bản. Nếu macOS vừa đổi độ dài của một từ mà sửa lại từ đó trên iPhone thì có thể xóa lệch một ký tự.
- Mật khẩu có chữ có dấu, hay ký tự không nằm trên bàn phím Latinh của Mac, có thể thiếu một đoạn nếu ngừng tay khoảng 1 giây giữa chừng. Lúc đó macOS mở ô gợi ý mật khẩu và nuốt đoạn kế tiếp. Mật khẩu chỉ có chữ không dấu, số và dấu thường thì không bị.
- Trang web vừa mở trong Chrome mà chưa hiện hình thì chưa nhận phím, kể cả phím của bàn phím Mac. Gõ đúng lúc đó có thể thiếu dấu cách và chữ số. Trang nặng tới mức hiện chữ chậm hơn 1/4 giây thì macOS vẫn có thể tưởng hai dấu cách liền nhau và chèn thừa dấu chấm.
- iPhone lỡ xóa khóa Face ID trong mục Mật khẩu thì trang vẫn chỉ mời quét mặt. Xóa thiết bị đó trong menu trên Mac rồi thêm lại.
- Hình chụp theo cỡ hiển thị, không theo từng điểm Retina, để máy Intel cũ chạy nhẹ. Phóng to thì chữ kém nét hơn.
- Chỉ thấy màn hình chính, không có tiếng, không chép được tệp. Nút Chép và Dán làm việc ngay trên Mac. Chữ chép trên iPhone thì dán vào ô gõ được, chữ chép trên Mac thì chưa sang iPhone được. Phím tắt tính theo bàn phím kiểu Mỹ.
- Trên PC, ngoài toàn màn hình thì trình duyệt giữ riêng Ctrl+W, Ctrl+T, Ctrl+N và Ctrl+Tab. Trang hỏi lại trước khi bị đóng. Ở toàn màn hình, Firefox và Safari không cho trang nhận phím Esc, bấm là thoát.
- Trên PC, Ctrl+V dán chữ đã chép trên Mac. Muốn dán chữ của PC thì bấm chuột phải vào ô gõ chữ.
- Phần cho PC mới thử trên Chromium và Safari. Unikey và Windows Hello mới thử bằng bản giả làm đúng các cách gõ và loại khóa của chúng. Chưa thử Edge và Firefox.
- Mỗi lần dựng lại ứng dụng phải cấp lại hai quyền Ghi màn hình và Trợ năng, vì ứng dụng chỉ được ký riêng cho máy đó.
- Ai ngồi trước máy Mac đang mở khóa thì duyệt được thiết bị của họ. Chương trình xấu đã chạy sẵn trong máy, hay người đang được cho điều khiển, sửa được danh sách thiết bị đã nhớ.
- Phần mạng bị nhốt bằng `sandbox-exec`. Apple ghi công cụ này là lỗi thời nhưng macOS 13 tới 15 vẫn có.

## Việc tiếp theo

Mỗi việc cần chủ dự án đồng ý riêng. Việc 1 đã được đồng ý.

1. **Chạy trên MacBook thật, vẫn chỉ trong máy.** Cấp hai quyền, thử menu, dải đỏ và nút Dừng, gõ với bộ gõ đang dùng, đo tải CPU, xem màn hình khóa có mở được từ xa không.
2. **Nhúng Tailscale để iPhone và PC vào được từ xa.** Phải làm cùng lúc: giới hạn số kết nối của người lạ, lấy đúng địa chỉ người gọi sau trạm trung chuyển, nới luật hộp cát vừa đủ, có đường vòng khi hai máy không nối thẳng được. Mac có thể hỏi cho phép nhận kết nối đến, và từ macOS 15 hỏi thêm quyền Mạng nội bộ.
3. **Thử trên iPhone thật.** Face ID và cookie của Safari, bàn phím tiếng Việt, xoay ngang, 4G/5G. Trước đó iPhone phải bật Chuỗi khóa iCloud và xác thực hai yếu tố, không thì [không lưu được khóa Face ID](https://support.apple.com/guide/iphone/use-passkeys-to-sign-in-to-websites-and-apps-iphf538ea8d0/ios).
4. **Thử trên PC thật.** Windows Hello, Unikey, Chrome và Edge, toàn màn hình.

## Đề xuất chờ chủ dự án chọn

Tìm ra khi đọc lại mã ngày 26/12/2026. Chưa làm điều nào.

| Đề xuất | Vì sao | Đánh đổi |
| --- | --- | --- |
| Hỏi mật khẩu của Mac mỗi khi nhớ hay xóa thiết bị, và để danh sách ở chỗ chỉ quản trị viên ghi được | Ai mượn máy vài phút, hay người được cho vào một lần, đang tự thêm được thiết bị của họ | Thêm một lần gõ mật khẩu ở những lúc hiếm đó |
| Ô gõ trên iPhone thành ô mật khẩu khi Mac đang ở ô mật khẩu | Mật khẩu đang hiện rõ trên iPhone, và bàn phím của hãng khác có thể đọc được | Ô mật khẩu của iPhone có thể không cho gõ chữ có dấu, phải thử |
| Tới 60 hình/giây, tự hạ khi Mac hay mạng không theo kịp | Đang cố định 30. Đo riêng phần mạng và Chromium: 60 thì trang hiện 54 đến 56 hình/giây, trễ không tăng. Trên Mac Intel ảo, cố định 60 lại kém hơn: vẫn 28 hình/giây và có lúc đứng 266 phần nghìn giây thay vì 133 | Mac làm nhiều việc hơn khi hình đang động. Phải đo trên máy thật |
| Cuộn hai ngón trên iPhone có đà | Nhấc tay là trang đứng khựng, khác mọi ứng dụng iPhone | Không có |
| iPhone gửi từ đang gõ dở sau 1 giây ngừng tay, như PC | Đang phải bấm dấu cách hay Enter thì từ cuối mới hiện trên Mac | Sửa lại từ đó thì Mac phải xóa rồi gõ lại |
| Con trỏ đổi hình theo chỗ đang trỏ | Đang luôn là mũi tên, khó biết đang ở ô chữ, đường dẫn hay mép cửa sổ | Không có |
| Nét hơn khi phóng to | Hình đang theo cỡ hiển thị | Nặng máy hơn. Đo tải trên máy thật trước |
