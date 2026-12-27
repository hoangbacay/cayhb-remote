# Sáu cải tiến, kế hoạch làm

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Làm sáu việc trong [thiết kế](../specs/2026-12-26-six-improvements-design.md).

**Architecture:** Ứng dụng Mac giữ danh sách thiết bị trong tệp của root và đưa nó cho phần mạng qua ống dẫn. Phần mạng không đụng tới tệp nào. Con trỏ và ô mật khẩu là hai tin mới từ Mac tới trang, đi cùng đường với "screen" và "pointer". Nhịp hình do một bộ luật nhỏ trong lõi quyết định, thử được trên Linux.

**Tech Stack:** Swift 5.9, Go 1.27, JavaScript thuần. Không thêm thư viện.

**Spec:** [2026-12-26-six-improvements-design.md](../specs/2026-12-26-six-improvements-design.md)

## Global Constraints

- Chạy từ macOS 13, dịch được bằng Swift 5.9 với bộ thư viện macOS 14.
- Không đưa dữ liệu của máy lên GitHub. Không ghi mật khẩu, mã, khóa, màn hình hay chữ gõ vào nhật ký.
- Dòng lệnh chạy bằng quyền root chỉ dùng chương trình của macOS theo đường dẫn đầy đủ, nội dung đi qua ống dẫn chứ không qua tham số.
- Bài thử viết trước, thấy nó hỏng rồi mới viết mã.

## Review Focus

- Bấm Dừng hay hết giờ đúng lúc cửa sổ mật khẩu đang mở: không thiết bị nào được vào, quyền vừa xin bị hủy.
- Tệp danh sách bị cắt cụt, bị sửa, hay chủ của nó không phải root: ứng dụng không chạy và báo rõ.
- Chế độ mật khẩu bật mãi không tắt: vẫn gõ được tiếng Việt sau khi bấm "Hiện chữ".
- Hình con trỏ tới lúc trang chưa nối xong, hay hai hình tới ngược thứ tự: trang hiện hình mới nhất.
- Bộ nén chậm hay mạng yếu ngay sau khi lên 60: về 30 trong 1 giây, không nhảy qua nhảy lại.

### Task 1: Từ đang gõ dở trên iPhone

Xong, commit `372640f`. `control.js` giữ đồng hồ 1 giây cho mọi thiết bị.

### Task 2: Cuộn có đà

Xong, commit `2dd4ba6`. `Trackpad` nhận thời gian qua `later(fn, ms)`, `fn(now)`.

### Task 3: Con trỏ đổi hình

**Files:** `internal/link/link.go`, `internal/helper/helper.go`, `mac/Sources/CayhbCore/Link.swift`, `mac/Sources/CayhbMac/Shape.swift` (mới), `mac/Sources/CayhbMac/ThisMac.swift`, `internal/page/static/{index.html,style.css,control.js,shape.js}`

**Interfaces, produces:**
- Tin `{"t":"cursor","png":<base64>,"x":<đỉnh>,"y":<đỉnh>,"w":<rộng>,"h":<cao>}`, tính bằng điểm. Ảnh có gấp đôi số điểm ảnh.
- Go `Msg.PNG []byte`, Swift `Message.png: Data?`.
- `helper.keep` nhớ tin `cursor` gần nhất cho máy nối sau.

- [x] Go: `TestLatePhoneGetsEverything` trong `helper_test.go` có thêm `cursor`. Chạy, thấy "unknown message", rồi thêm vào `obey` và `keep`.
- [x] Trang: tình huống "con trỏ đổi hình theo Mac" trong `e2e.mjs`: gửi một ảnh đỏ 10x20 đỉnh (3, 4), đếm điểm ảnh đỏ quanh con trỏ; gửi hai ảnh liền nhau thì hiện ảnh sau; đang kéo thì con trỏ có viền xanh.
- [x] Mac: `LiveTests.testTellsHowThePointerLooks`: mở cửa sổ có ô chữ, đưa con trỏ vào ra, thấy tin `cursor` khác nhau, ảnh đọc được, cỡ và đỉnh hợp lý.
- [x] Commit.

### Task 4: Ô mật khẩu

**Files:** `ThisMac.swift`, `helper.go`, `internal/page/static/{index.html,style.css,control.js,typing.js}`

**Interfaces, produces:** tin `{"t":"secret","on":true|vắng}`, gửi lúc bắt đầu phiên và mỗi lần đổi. `helper.keep` nhớ tin gần nhất.

- [x] Thử trên iPhone giả lập trước: đổi loại ô đang gõ, hay chuyển sang ô thứ hai, cách nào bàn phím không tắt và không mời lưu mật khẩu.
- [x] Trang, `e2e.mjs`: tin `secret` tới thì chữ bị che, gõ "aB1" sang ngay từng chữ, Enter vẫn là phím Enter, hết `secret` thì ô trống và gõ tiếng Việt như cũ, nút "Hiện chữ" quay lại ô thường. PC: vẫn là ô chữ, chữ bị che.
- [x] Mac: `LiveTests` vào ô mật khẩu thấy `secret` bật, ra thấy tắt.
- [x] iPhone giả lập: thêm một bước vào ô mật khẩu trong `Phone.swift`.
- [x] Commit.

### Task 5: Nhịp hình

**Files:** `mac/Sources/CayhbCore/Pace.swift` (mới), `mac/Sources/CayhbMac/{Screen,Encoder}.swift`, `mac/Tests/CayhbCoreTests/PaceTests.swift` (mới)

**Interfaces, produces:** `struct Pace { static let slow = 30, fast = 60; private(set) var rate: Int; mutating func came(_ now: Double); mutating func late(_ now: Double); mutating func done(_ now: Double, took: Double); mutating func network(kbps: Int); mutating func hot(_ yes: Bool) }`

- [x] Bài thử lõi: đang động và nhanh thì sau 1 giây lên 60; nén lâu, thiếu chỗ, mạng dưới 3 Mbps hay máy nóng thì không lên; đang 60 mà hỏng thì về 30 trong 1 giây, chờ 5, 10, 20 giây rồi mới thử lại, nhiều nhất 120; màn hình đứng yên thì giữ nguyên nhịp.
- [x] `Screen` đổi `minimumFrameInterval` bằng `updateConfiguration`, `Encoder` báo hình vào, hình ra và hình không có chỗ.
- [x] `LiveTests`: đổi nhịp giữa chừng không hụt hình.
- [x] Commit.

### Task 6: Mật khẩu khi thêm, xóa thiết bị

**Files:** `internal/device`, `internal/link`, `internal/gate`, `internal/helper`, `cmd/cayhb-helper`, `mac/Sources/CayhbCore/{Link,Control,Vault}.swift`, `mac/Sources/CayhbMac/{Owner,Helper}.swift`, `mac/Sources/cayhb-remote/{App,Menu,PairingWindow}.swift`, bài thử của từng phần, `test/mac.mjs`

**Interfaces, produces:**
- Ống dẫn: ứng dụng gửi `devices` (cả danh sách, lúc đầu và sau mỗi lần đổi) và `pair-kept {id, allow}`. Phần mạng gửi `pair-key {id, device}` thay cho `devices`, và `session` có thêm `id` của thiết bị đã nhớ. Bỏ `forget`.
- Go: `device.Device{ID, Name, KeyID, Key, CookieHash, Added int64}`, `device.New(name, keyID, key) (Device, cookie)`, `Store.Set(list)`. `gate.Devices(list)`, `gate.Kept(id, ok)`, `gate.Mac.Key(id, device)`. Bỏ `-dir`.
- Swift: `protocol Vault { func unlock(_ reason: String, then: @escaping (Permit?) -> Void) }`, `protocol Permit { func keep(_ list: [Device]) -> Bool; func drop() }`, `Control.Pairing.password(id:name:)`, `Control.start(devices:)`.

- [x] Lõi Swift, `ControlTests`: chưa có mật khẩu thì không có `pair-answer`; hủy thì trở lại câu hỏi; bấm Dừng lúc đang hỏi thì mật khẩu tới sau không cho ai vào; `pair-key` chỉ được ghi khi đúng câu hỏi đã được phép nhớ; ghi hỏng thì `pair-kept` không có `allow`; xóa thì gửi lại danh sách sau khi ghi xong.
- [x] Go: bài thử của `device`, `gate`, `helper` theo giao diện mới, gồm: chưa có `pair-kept` thì chưa có phiên và chưa có cookie; Dừng lúc đang chờ ghi; danh sách mới thiếu thiết bị đang điều khiển thì phiên hết.
- [x] Mac, `Owner.swift`: hỏi quyền `system.privilege.admin` với lời nhắc, ghi bằng `/bin/sh -p -c` với nội dung qua ống dẫn, đọc lại và so, kiểm chủ và quyền của tệp khi đọc.
- [x] Mac ảo: gõ mật khẩu vào cửa sổ thật của macOS, thấy tệp là của root, tài khoản khác không đọc được, bấm Esc thì không có gì đổi.
- [x] Hộp cát bỏ hẳn quyền đọc ghi thư mục.
- [x] `story.mjs` và `iphone.mjs` gõ mật khẩu khi thêm và xóa thiết bị.
- [x] Commit.

### Task 7: Kiểm tra trọn bộ, tài liệu

- [ ] `all.sh`, `check` và `iphone` trên GitHub, dựng bằng bộ công cụ thời macOS 13.
- [x] Gỡ `measure/`. Sửa `HANDOFF.md`, `README.md`, `CLAUDE.md`, sổ quyết định.
- [x] Tự đọc lại toàn bộ thay đổi, ghi rõ là tự đọc.
