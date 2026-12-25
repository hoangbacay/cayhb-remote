# Điều khiển từ PC: kế hoạch

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Chuột, bàn phím và Windows Hello của PC dùng được trên cùng một trang.

**Architecture:** Phần cho PC nằm trong `desk.js` và chỉ được gọi khi `DESK`. Chuột đi qua `Trackpad`, chữ đi qua `Typist`, phím đi qua `press` như cũ. Phần mạng chỉ thêm một loại chữ ký.

**Tech Stack:** Go chuẩn, JavaScript không thư viện, Swift chỉ đổi lời.

**Spec:** [2026-12-25-pc-browser-design.md](../specs/2026-12-25-pc-browser-design.md)

## Global Constraints

- Không thêm thư viện. Không đổi các tiêu đề an toàn của trang.
- Không nới các giới hạn của `link.ParseInput`: nút 0 và 1, mã phím 0 tới 126, cuộn tối đa 1000.
- Mọi bài thử cũ vẫn qua. Nhật ký không có chữ gõ, mã hay khóa.
- `DESK` là `matchMedia('(hover: hover) and (pointer: fine)').matches`.

## Review Focus

- CapsLock đang bật mà bấm Ctrl+C: phải là ⌘C, không phải ⇧⌘C.
- Kéo chuột ra ngoài hình hay ngoài cửa sổ rồi nhả: Mac phải nhả nút.
- Bấm hai nút chuột cùng lúc: Mac không được giữ nút nào sau khi nhả hết.
- Unikey sửa từ đã sang Mac sau khi ngừng tay: chữ cuối cùng phải đúng.
- Bộ gõ của Windows đang soạn dở mà bấm mũi tên: chữ sang đủ, đúng một lần.

### Task 1: Khóa RS256

**Files:** Modify `internal/passkey/passkey.go`, `internal/passkey/passkeytest/phone.go`. Test `internal/passkey/passkey_test.go`.

**Interfaces:** Produces `passkeytest.NewRSA(site) *Phone`. `Register` trả khóa RSA là 256 byte của số n, e luôn là 65537. Khóa ES256 vẫn là 65 byte.

- [x] Bài thử `TestWindowsHello`: đăng ký, ký, xác nhận. Sai thử thách, sai chữ ký, khóa của máy khác đều bị từ chối.
- [x] Bài thử `TestRefusesOtherRSAKeys`: n 1024 bit, n có bit đầu bằng 0, e khác 65537, thiếu byte, chữ ký PSS đều bị từ chối.
- [x] Chạy, thấy hỏng. Viết `Register` và `Verify`. Chạy lại, thấy qua. Lưu.

### Task 2: Chuột trong Trackpad

**Files:** Modify `internal/page/static/touch.js`. Test `test/touch.test.mjs`.

**Interfaces:** Produces `aim(x, y)` theo điểm trên khung hình, `press(b, f)`, `release(b, f)`, `wheel(x, y)`, `get pressed()`.

- [x] Bài thử: trỏ đúng chỗ khi hình có viền và khi phóng to, ra ngoài thì dừng ở mép, một nút mỗi lúc, `cancel` nhả nút, cuộn không quá 1000.
- [x] Chạy, thấy hỏng. Viết. Chạy lại, thấy qua. Lưu.

### Task 3: Phím của bàn phím thật

**Files:** Modify `internal/page/static/keys.js`, `internal/page/static/typing.js`. Test `test/keys.test.mjs`, `test/typing.test.mjs`.

**Interfaces:** Produces `pressed(event) → { k, f } | undefined`. `undefined` nghĩa là để cho ô gõ chữ.

- [x] Bài thử: phím có tên, Ctrl, Alt, Windows, CapsLock, chữ đã đổi bởi Shift, AltGr, phím không có `code`, `keyCode` 229, F11.
- [x] Bài thử: ký tự rỗng U+202F của OpenKey không sang Mac.
- [x] Chạy, thấy hỏng. Viết. Chạy lại, thấy qua. Lưu.

### Task 4: Trang trên PC

**Files:** Create `internal/page/static/device.js`, `internal/page/static/desk.js`. Modify `control.js`, `app.js`, `passkey.js`, `index.html`, `style.css`. Test `test/e2e.mjs`.

**Interfaces:** Consumes Task 1 tới 3. Produces `DESK`, `NAME`, `LOCK` và `desk({ on, glass, field, pad, typist, press, draw, works, takeFlags })`.

- [x] Các tình huống trên Chromium cỡ PC: nhớ PC bằng khóa giả, chuột, kéo ra ngoài, bàn phím, Unikey giả, bộ gõ soạn dở, ngừng tay, bố cục 1280×720 và cửa sổ hẹp, toàn màn hình, hỏi lại khi đóng, PC chưa bật Windows Hello.
- [x] Chạy, thấy hỏng. Viết. Chạy lại cùng 19 tình huống cũ, thấy qua. Lưu.

### Task 5: Trên Mac ảo

**Files:** Modify `mac/Tests/live/story.mjs`, `mac/Tests/CayhbMacTests/LiveTests.swift`, `mac/Sources/cayhb-remote/Menu.swift`, `internal/helper/helper.go`.

- [x] Chuột thật của Safari đi hết đường tới ô nhập trên Mac. Chữ sang từng nửa từ vì ngừng tay vẫn đúng.
- [x] Lời trên Mac nói về thiết bị, không chỉ iPhone.
- [x] Đẩy lên, đọc kết quả của Mac ảo và iPhone giả lập.

### Task 6: Cố ý làm hỏng, tài liệu

- [x] Làm hỏng từng chỗ mới, bài thử phải bắt được.
- [x] Cập nhật `README.md`, `HANDOFF.md`, `CLAUDE.md` và bảng quyết định.
