# Bản thử điều khiển MacBook từ trình duyệt iPhone: kế hoạch

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** Bản thử chạy đủ các luồng thêm thiết bị, vào lại bằng Face ID, xem hình, điều khiển, gõ tiếng Việt và dừng, ở địa chỉ nội bộ.

**Architecture:** Ứng dụng Mac (Swift) giữ quyền hệ thống, hộp thoại duyệt và nút dừng. Nó chạy phần mạng (Go) làm tiến trình con và nói chuyện qua stdin/stdout. Phần mạng phục vụ trang web, kiểm tra thiết bị, chuyển H.264 và lệnh điều khiển qua WebRTC.

**Tech Stack:** Go 1.27, Pion WebRTC v4, JavaScript thuần trong trình duyệt, Swift 5 với ScreenCaptureKit, VideoToolbox, CGEvent, AppKit.

**Spec:** [2026-12-24-iphone-browser-remote-design.md](../specs/2026-12-24-iphone-browser-remote-design.md)

## Global Constraints

- Yêu cầu trong `CLAUDE.md` đứng trên kế hoạch này. Không ghi dữ liệu máy của chủ dự án vào bất kỳ tệp nào.
- Go: thư viện ngoài duy nhất khai báo trực tiếp là họ `github.com/pion/*`. Trang web và Swift không dùng thư viện ngoài. Công cụ thử có sẵn trên máy phát triển thì được dùng nhưng không khai báo làm thư viện của sản phẩm.
- Mac: đích `x86_64-apple-macos13.0`.
- HTTP chỉ nghe `127.0.0.1:8787`, địa chỉ trang `http://localhost:8787`. Không có Tailscale, STUN hay TURN trong bản thử.
- Nhật ký chỉ có sự kiện, không có chữ gõ, mã, số xác nhận, khóa, cookie, SDP.
- Hạn: mã thêm thiết bị 10 số, 120 giây. Số xác nhận 6 số, sai 3 lần thì hủy. Thử thách Face ID 120 giây, dùng một lần. Rớt mạng chờ 60 giây.
- Giao diện tiếng Việt. Mã và tên hàm tiếng Anh. Mỗi task một commit.

## Review Focus

1. Bàn phím iPhone thay lại từ đã gửi (gợi ý, sửa lỗi, bỏ dấu muộn): chữ trên Mac vẫn phải trùng ô soạn. Task 6.
2. Đổi Wi-Fi sang 4G hoặc chuyển ứng dụng giữa lúc gõ: không mất chữ, không lặp chữ. Task 4 và 8.
3. Chủ máy bấm Dừng khi iPhone đang quét Face ID hoặc đang chờ duyệt: không phiên nào được mở. Task 3 và 8.
4. Emoji, chữ dạng tổ hợp rời, đoạn dán dài: gửi đủ và xóa đúng số lần. Task 6 và 9.
5. Xoay iPhone, mở bàn phím, phóng to: con trỏ vẫn đúng chỗ. Task 7.

---

### Task 1: Ống dẫn giữa ứng dụng Mac và phần mạng

**Files:** Create `go.mod`, `.gitignore`, `internal/link/link.go`, `internal/link/input.go`. Test `internal/link/link_test.go`, `internal/link/input_test.go`.

**Produces:**

```go
// Khung: 1 byte loại, 4 byte độ dài big-endian, nội dung.
const (KindJSON byte = 'J'; KindVideo byte = 'V'; MaxFrame = 8 << 20)
type Video struct{ Key bool; Time time.Duration; Data []byte } // 1 byte cờ, 8 byte micro giây, Annex B
type Msg struct{ /* t, on, round, id, name, code, seconds, digits, keep, allow, kbps, devices, error, input, x, y, w, h */ }
type Device struct{ ID, Name string; Added, Seen int64 }
func NewReader(io.Reader) *Reader; func (*Reader) Next() (kind byte, payload []byte, err error)
func ParseVideo([]byte) (Video, error)
func NewWriter(io.Writer) *Writer // dùng chung nhiều goroutine được
func (*Writer) JSON(Msg) error; func (*Writer) Video(Video) error
type Input struct{ T string; X, Y float64; B, K, F, N int; Down bool; S string; Q uint64 }
func ParseInput([]byte) (Input, error)
```

Mac gửi: `access{on,round}`, `pair-open`, `pair-close`, `pair-answer{id,digits,allow,keep}`, `forget{id}`, `screen{w,h}`, `pointer{x,y}`. Phần mạng gửi: `ready`, `pair-code{code,seconds}`, `pair-ask{id,name}`, `pair-wrong{id}`, `pair-done{id}`, `devices{devices}`, `session{round,on,name}`, `input{input}`, `keyframe`, `bitrate{kbps}`, `error{error}`.

- [x] Viết `TestRoundTrip`, `TestTooBig` (độ dài `MaxFrame+1` trả `ErrTooBig`, không cấp phát), `TestCutShort` (`io.ErrUnexpectedEOF`), `TestManyWriters` (50 goroutine, 100 khung mỗi cái, đọc lại đủ 5000).
- [x] Viết `TestParseInput` dạng bảng. Nhận: `move/down/up` với x, y trong 0..1, b 0 hoặc 1; `wheel` trong ±1000; `key` k 0..126, f 0..15; `text` 1..2000 byte UTF-8 không có ký tự điều khiển; `erase` n 1..200; `reset`. Từ chối mọi loại khác, giá trị ngoài khoảng, trường lạ.
- [x] Chạy `go test ./internal/link`, thấy FAIL. Viết mã. Chạy `go test -race ./internal/link`, thấy PASS. Commit.

### Task 2: Nhớ thiết bị, khóa Face ID, hạn mức theo nguồn

**Files:** Create `internal/device/device.go`, `internal/passkey/passkey.go`, `internal/limit/limit.go`, mỗi gói một tệp test.

**Produces:**

```go
package device
type Device struct{ ID, Name string; KeyID, Key []byte; CookieHash []byte; Added, Seen time.Time }
func Open(dir string) (*Store, error)
func (*Store) Add(name string, keyID, key []byte) (Device, string, error) // chuỗi là giá trị cookie
func (*Store) ByCookie(string) (Device, bool); func (*Store) Seen(id string) error
func (*Store) Remove(id string) error; func (*Store) List() []Device

package passkey
type Bytes []byte // base64url không đệm trong JSON
type Site struct{ Origin, ID string }
type Registration struct{ ClientData, AuthData Bytes }
type Assertion struct{ KeyID, ClientData, AuthData, Signature Bytes }
func (Site) Register(Registration, challenge []byte) (keyID, key []byte, err error)
func (Site) Verify(a Assertion, challenge, keyID, key []byte) error

package limit
func New(burst int, every time.Duration) *Limiter; func (*Limiter) Allow(key string) bool
func Source(hostport string) string // IPv4 đầy đủ, IPv6 gộp /64
```

- [x] `device`: `TestSurvivesRestart`, `TestCookieIsNotOnDisk`, `TestPrivateModes` (thư mục 0700, tệp 0600), `TestDamagedFileIsRefused` (báo lỗi, không xóa danh sách), `TestRemove`, `TestAtMost20`.
- [x] `passkey`: khóa giả lập trong bài thử ký đúng thì đạt. `TestRegisterRefuses` và `TestVerifyRefuses` dạng bảng: sai `type`, thử thách, nguồn, RP ID, `crossOrigin: true`, thiếu cờ UP hoặc UV, khóa không phải ES256, dữ liệu cụt, chữ ký đổi một bit, khóa khác, KeyID khác.
- [x] `limit` (dùng `testing/synctest`): `TestBurstThenRefill`, `TestSourcesAreSeparate`, `TestIPv6SharesPrefix`, `TestTableIsBounded` (10 000 nguồn, giữ tối đa 4096).
- [x] Thấy FAIL, viết mã, thấy PASS với `-race`, commit.

### Task 3: Cổng cho phép

**Files:** Create `internal/gate/gate.go`, `internal/gate/pair.go`, `internal/gate/session.go`. Test `internal/gate/gate_test.go`.

**Consumes:** Task 2. **Produces:**

```go
type Mac interface{ Ask(id, name string); Close(id string); Session(round uint64, on bool, name string); Devices() }
func New(passkey.Site, *device.Store, Mac) *Gate
// Ứng dụng Mac gọi
func (*Gate) Access(on bool, round uint64)
func (*Gate) OpenPairing() (code string, seconds int, err error); func (*Gate) ClosePairing()
func (*Gate) Answer(id, digits string, allow, keep bool) error // ErrWrong khi số không khớp
func (*Gate) Forget(id string) error
// Trang web gọi
func (*Gate) Known(cookie string) (device.Device, bool)
func (*Gate) On() bool
func (*Gate) Enter(code, name string) (ticket, digits string, err error)
func (*Gate) Wait(ctx context.Context, ticket string) (Reply, error) // Reply{State: "pending|denied|allowed|enroll", Token, Challenge}
func (*Gate) Enroll(ticket string, r passkey.Registration) (token, cookie string, err error)
func (*Gate) Challenge(device.Device) ([]byte, error)
func (*Gate) Login(device.Device, passkey.Assertion) (token string, err error)
func (*Gate) Find(token string) (*Session, error); func (*Gate) Leave(token string)
func (*Session) Context() context.Context; func (*Session) Connected(bool)
var ErrOff, ErrDenied, ErrBusy, ErrWrong error
```

Mọi thay đổi trạng thái nằm dưới một khóa. `Access(false, …)` xóa mã, câu hỏi, thử thách và phiên trong cùng một lần giữ khóa.

- [x] Viết các bài thử với `synctest`, mỗi dòng một bài:

| Bài thử | Điều phải đúng |
| --- | --- |
| `TestDeniedByDefault` | Chưa bật truy cập, hoặc chưa mở thêm thiết bị: `Enter` với mọi mã trả `ErrDenied`, Mac không nhận câu hỏi nào |
| `TestAllowOnce` | Đúng mã, đúng 6 số, không nhớ: có token, `device.List()` rỗng |
| `TestRememberThenReturn` | Nhớ, tạo khóa, rời phiên, vào lại bằng chữ ký mới |
| `TestCodeExpires` | Sau 120 giây mã bị từ chối |
| `TestCodeSurvivesWrongGuesses` | 1000 mã sai không hủy mã đúng |
| `TestCodeWorksOnce` | Mã đã dùng không dùng lại được |
| `TestThreeWrongDigitsCancel` | Lần thứ 3 sai thì `Wait` trả `denied` |
| `TestDeny` | Chủ máy từ chối thì `Wait` trả `denied` |
| `TestStopDuringWait`, `TestStopDuringEnroll`, `TestStopDuringFaceID` | Dừng rồi bật lại: lượt cũ không mở được phiên |
| `TestStopEndsSession` | `Context()` kết thúc, Mac nhận `Session(on=false)`, token hết hiệu lực |
| `TestReplayRefused` | Chữ ký dùng lần hai bị từ chối |
| `TestSecondDeviceIsBusy` | Thiết bị khác nhận `ErrBusy`, phiên đang chạy không đổi |
| `TestSameDeviceTakesOver` | Phiên cũ kết thúc, phiên mới chạy |
| `TestNoPairingDuringSession` | `OpenPairing` trả `ErrBusy`; đang mở thêm thiết bị thì `Login` trả `ErrBusy` |
| `TestDropGrace` | Ngắt 59 giây còn phiên, 61 giây thì đóng |
| `TestForgetEndsItsSession` | Xóa thiết bị đang điều khiển thì phiên đóng, cookie hết hiệu lực |

- [x] Thấy FAIL, viết mã, thấy PASS với `-race`, commit.

### Task 4: Hình và lệnh qua WebRTC

**Files:** Create `internal/stream/peer.go`, `internal/stream/order.go`, `internal/stream/rate.go`. Test `internal/stream/stream_test.go`.

**Consumes:** `link.Video`, `link.Input`, `link.ParseInput`. **Produces:**

```go
type Sink interface{ Input(link.Input); KeyFrame(); Bitrate(kbps int) }
type Order struct{ /* số thứ tự cuối đã chuyển, sống qua các lần nối lại */ }
func (*Order) Next(q uint64) (fresh bool, err error); func (*Order) Stale(q uint64) bool
func Answer(offer string, o *Order, s Sink, state func(connected bool), set func(*webrtc.SettingEngine)) (*Peer, string, error)
func (*Peer) Video(link.Video) error; func (*Peer) Tell(any) error; func (*Peer) Close() error
```

Kênh `keys` có thứ tự, tin cậy, mỗi lệnh mang `q` tăng dần từ 1 và được trả `{"a":q}` sau khi chuyển cho Mac. Kênh `move` không thứ tự, không gửi lại, `q` là số cuối của `keys` lúc tạo. H.264 `42e01f`, packetization-mode 1, dấu thời gian RTP lấy từ giờ chụp. Tốc độ do GCC của Pion ước lượng, từ 300 đến 12000 kbps, báo Mac khi đổi quá 10% và tối đa 2 lần mỗi giây. Rớt kết nối thì gửi `reset` cho Mac.

- [x] Bài thử hai đầu Pion trong cùng tiến trình: `TestVideoArrives` (100 khung, đúng dấu thời gian, đủ NAL), `TestInputOnceAndInOrder` (gửi lại 1..5 rồi 3..8, Mac nhận đúng 1..8), `TestGapClosesPeer`, `TestReconnectKeepsOrder`, `TestStaleMoveIsDropped`, `TestBadInputClosesPeer`, `TestPictureLossAsksForKeyFrame`, `TestDropReleasesKeys`.
- [x] `TestFourGPlusRelayDelay` với mạng ảo của Pion, trễ khứ hồi 50 ms, 20 Mbps: ít nhất 28 hình/giây ở nguồn 5 Mbps.
- [x] Thấy FAIL, viết mã, thấy PASS với `-race`, commit.

### Task 5: Trang web và tiến trình phần mạng

**Files:** Create `internal/page/page.go`, `internal/page/static/` (tệp tạm cho tới Task 7), `internal/helper/helper.go`, `cmd/cayhb-helper/main.go`. Test `internal/page/page_test.go`, `internal/helper/helper_test.go`.

**Produces:**

```go
package page
type Connect func(s *gate.Session, offer string) (answer string, err error)
func New(*gate.Gate, passkey.Site, Connect, source func(*http.Request) string) http.Handler
package helper
type Config struct{ Dir, Addr, Origin string }
func Run(ctx context.Context, c Config, in io.Reader, out io.Writer) error // xong khi in đóng
```

| POST | Vào | Ra |
| --- | --- | --- |
| `/api/hello` | `{}` | `{state:"stranger"}`, `{state:"off",name}` hoặc `{state:"known",name,challenge,key}` |
| `/api/code` | `{code,name}` | `{ticket,digits}` |
| `/api/wait` | `{ticket}` | `Reply`, chờ tối đa 25 giây |
| `/api/enroll` | `{ticket,clientData,authData}` | `{token}` và cookie |
| `/api/login` | `{keyId,clientData,authData,signature}` | `{token}` và gia hạn cookie |
| `/api/connect` | `{token,offer}` | `{answer}` |
| `/api/leave` | `{token}` | 204 |

Cookie `__Host-cayhb`, HttpOnly, Secure, SameSite=Strict, 400 ngày. Lỗi trả `{error:"off|denied|busy|slow"}` với mã 403, 403, 409, 429. Người lạ: 5 mã sai rồi mỗi 12 giây thêm một lượt, theo từng nguồn. Thiết bị đã nhớ: hạn mức riêng theo thiết bị.

- [x] `page`: `TestRefusesWrongHost`, `TestRefusesWrongOrigin`, `TestRefusesNonJSON`, `TestRefusesBigBody` (trên 64 KB), `TestSecurityHeaders` (CSP `default-src 'none'`, không nhúng khung, `no-store`), `TestOnlyKnownFiles`, `TestStrangerCannotLockOutOwner` (nguồn bị chặn 429, thiết bị đã nhớ cùng nguồn vẫn vào được), `TestCookieFlags`, `TestStrangerLearnsNothing` (tắt truy cập, chưa mở thêm thiết bị và sai mã cho cùng một câu trả lời).
- [x] `helper`: `TestWholeFlowOverPipes` (đóng vai ứng dụng Mac qua ống dẫn và vai iPhone qua HTTP với Pion), `TestStopCutsVideoAndInput`, `TestExitsWhenMacAppGoesAway`, `TestLogHasNoSecrets` (nhật ký không chứa mã, số, token, cookie, chữ đã gõ).
- [x] Thấy FAIL, viết mã, thấy PASS với `-race`, commit.

### Task 6: Gõ chữ trên trang

**Files:** Create `internal/page/static/typing.js`. Test `test/typing.test.mjs`.

**Produces:**

```js
export class Typist {
  constructor(send)      // send({t:'text',s}), send({t:'erase',n}), send({t:'key',k,down,f})
  input(value)           // gửi phần đã xong: mọi thứ trước dãy chữ cái cuối cùng
  flush(value)           // gửi nốt phần còn lại
  enter(value)           // flush, phím Return (36), rồi quên nội dung
  reset()
}
```

So sánh theo cụm ký tự (`Intl.Segmenter`) sau khi chuẩn hóa NFC. `text` dài quá 200 cụm thì chia nhỏ, `erase` quá 200 thì chia nhỏ.

- [x] Bài thử với ô nhập giả của Mac: 30 câu mẫu gõ Telex từng bước; mỗi từ chỉ gửi một lần khi không sửa lại; gợi ý thay từ đã gửi; sửa giữa câu; bỏ dấu muộn; emoji gia đình và cờ; chữ dạng rời; dán 3000 ký tự; 2000 chuỗi sửa ngẫu nhiên có hạt giống cố định. Sau mỗi bước `flush`, ô Mac trùng ô soạn ở dạng NFC.
- [x] Chạy lại phép thử với lõi OpenKey ở máy phát triển, dùng chính `typing.js`. Không đưa mã OpenKey (GPL) vào repo.
- [x] Thấy FAIL, viết mã, thấy PASS với `node --test test/typing.test.mjs`, commit.

### Task 7: Chạm và giao diện

**Files:** Create `internal/page/static/touch.js`, `app.js`, `index.html`, `style.css`. Test `test/touch.test.mjs`.

**Produces:**

```js
export class Trackpad {
  constructor({send, later})          // later(fn, ms) trả hàm hủy
  layout({view:{w,h}, screen:{w,h}})  // gọi lại khi xoay máy, mở bàn phím
  start(points); move(points); end(points); cancel()   // points: [{id,x,y}] theo điểm ảnh CSS, kèm thời gian t
  get state()                         // {x, y, scale, left, top, holding}
}
```

Một ngón rê: di con trỏ. Chạm: nhấp. Giữ yên 400 ms: nắm để kéo. Hai ngón chạm: nhấp phải. Hai ngón rê: cuộn. Chụm: phóng 1 đến 4 lần, khung nhìn đi theo con trỏ.

- [x] Bài thử: từng cử chỉ ở trên; con trỏ không ra ngoài 0..1; sau `layout` với kích thước khác, `x, y` không đổi và con trỏ vẫn nằm trong khung nhìn; `cancel` luôn nhả nút đang giữ.
- [x] Trang có các màn hình: thiết bị lạ, hiện 6 số, tạo khóa Face ID, vào máy, đang điều khiển, đã tắt. Thanh phím: gõ chữ, esc, tab, xóa, bốn mũi tên, ⌘ ⌥ ⌃ ⇧ giữ một lần, sao chép, dán, hoàn tác, thoát. Mọi chữ trên trang đặt bằng `textContent`.
- [x] Thấy FAIL, viết mã, thấy PASS, commit.

### Task 8: Thử trọn luồng bằng trình duyệt thật

**Files:** Create `test/e2e.mjs`, `test/mac.mjs` (đóng vai ứng dụng Mac qua ống dẫn, phát video thử do `ffmpeg` tạo lúc chạy).

- [x] Các tình huống trong Chromium cỡ màn hình iPhone với khóa Face ID giả lập: thêm thiết bị rồi thấy hình; mở lại chỉ cần Face ID; Dừng giữa lúc đang quét Face ID; Dừng khi đang điều khiển; rớt mạng giữa lúc gõ rồi tự nối lại, chữ đủ và không lặp; thiết bị thứ hai bị từ chối; cookie bị xóa thì phải duyệt lại; gõ câu mẫu và bấm Enter; trang không gọi ra ngoài `localhost`.
- [x] Chạy `node test/e2e.mjs`, mọi tình huống PASS. Chụp ảnh từng màn hình để xem lại bố cục. Commit.

### Task 9: Ứng dụng Mac

**Files:** Create `mac/Package.swift`, `mac/Sources/CayhbMac/{Link,Lock,Screen,Keyboard,Pointer,InputSource,Awake,Helper,Control}.swift`, `mac/Sources/cayhb-remote/{main,Menu,Panel}.swift`, `mac/Info.plist`, `mac/build.sh`. Test `mac/Tests/CayhbMacTests/`. Delete `Host.swift` (nội dung chuyển sang các tệp trên).

**Produces:** `Lock` là chốt cuối:

```swift
public final class Lock {           // an toàn khi gọi từ nhiều luồng
  public func turnOn() -> UInt64    // số lượt mới
  public func turnOff()
  public func session(round: UInt64, on: Bool) -> Bool // false nếu sai lượt hoặc đang tắt
  public var controlling: Bool { get }
}
```

Mỗi lệnh điều khiển và mỗi khung hình đều hỏi `controlling` trước khi làm. `Keyboard.type` gửi từng cụm ký tự NFC bằng mã phím 49. `InputSource` chuyển sang ABC khi phiên mở và trả lại khi phiên đóng. Cửa sổ của ứng dụng bỏ qua sự kiện do chính nó chèn vào, trừ nút Dừng.

- [x] Bài thử Swift: `Lock` (lượt cũ bị từ chối, tắt thì hết điều khiển), khung ống dẫn đọc được dữ liệu do Go ghi và ngược lại, chuyển AVCC sang Annex B, tách cụm ký tự (emoji, chữ rời).
- [x] `mac/build.sh` tạo `build/cayhb-remote.app` từ mã nguồn, ký tại chỗ. Commit.

### Task 10: Kiểm tra trên Mac ảo của GitHub

**Files:** Create `.github/workflows/check.yml`, `mac/Tests/live/` (kịch bản chạy trong phiên đồ họa).

Không dùng action của bên thứ ba: lấy mã bằng `git`, dùng Go và Xcode có sẵn trên máy ảo. Quyền workflow chỉ đọc.

- [x] Linux: `go vet`, `go test -race ./...`, `node --test`. Mac Intel: `swift build`, `swift test`, dựng ứng dụng, chạy thử thật.
- [x] Thử thật trên Mac ảo, ghi rõ phần nào máy ảo không cho phép: gõ 30 câu vào ô nhập AppKit khi bật ABC và khi bật bộ gõ Telex có sẵn của macOS; chụp, nén và mở trang bằng Safari để đếm khung hình giải mã được; bấm Dừng thì khung hình và lệnh ngừng.
- [x] Đẩy lên, đọc kết quả, sửa tới khi xanh hoặc ghi lại giới hạn. Commit.

### Task 11: Tài liệu và rà soát cuối

**Files:** Modify `README.md`, `HANDOFF.md`, `CLAUDE.md`.

- [x] Rà bảo mật toàn bộ thay đổi trên nhánh, sửa lỗi tìm được, thêm bài thử cho từng lỗi.
- [x] Cập nhật tài liệu: cách dựng, cách thử, kết quả thật, phần chưa thử. Quét dữ liệu máy và bí mật trước khi đẩy. Commit.
