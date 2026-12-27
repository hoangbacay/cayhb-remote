# Sáu cải tiến: hai việc an toàn, bốn việc cho mượt

Ngày 26/12/2026. Chủ dự án duyệt bằng câu "làm hết các cải tiến đi em", sau khi đọc bảng đề xuất trong [HANDOFF.md](../../../HANDOFF.md). Yêu cầu bắt buộc trong [CLAUDE.md](../../../CLAUDE.md) đứng trên tài liệu này. Việc "nét hơn khi phóng to" không nằm trong sáu việc: phải đo tải trên máy thật trước.

Không làm lần này: mở ra Internet, nối iPhone hay PC thật, sửa cách đăng nhập của phiên.

## 1. Mật khẩu của Mac khi thêm hay xóa thiết bị

**Vì sao.** Ai mượn máy đang mở khóa vài phút, hay người được cho vào một lần, đang tự thêm được thiết bị của họ. Chương trình lạ chạy trong tài khoản của chủ máy cũng sửa được tệp danh sách.

**Các cách đã cân nhắc**

| Cách | Được | Mất |
| --- | --- | --- |
| Chỉ hỏi mật khẩu trước khi duyệt | Dễ làm | Tệp danh sách vẫn ai cũng sửa được, hỏi cũng như không |
| Cất trong Chuỗi khóa của macOS | Chương trình khác muốn đọc thì bị hỏi | Xóa thì không bị hỏi. Mỗi lần dựng lại ứng dụng là một lần rối quyền |
| **Danh sách ở chỗ chỉ quản trị viên ghi được, chính macOS hỏi mật khẩu** | Không có mật khẩu thì hệ thống không cho ghi, dù là chương trình nào | Dùng một lệnh của Apple đã ghi là lỗi thời nhưng macOS 13 tới 26 vẫn có |

Chọn cách thứ ba.

**Luật**

- Bấm "Nhớ thiết bị này" hay "Chỉ lần này" thì macOS hỏi mật khẩu trước, rồi thiết bị mới được vào. Bấm hủy thì trở lại câu hỏi. Mỗi lần thêm hay xóa là một lần hỏi, không nhớ lại lần trước.
- Quyền vừa xin chỉ dùng cho đúng câu hỏi đó, và bị hủy ngay khi câu hỏi xong, hết giờ hay chủ máy bấm Dừng.
- Danh sách nằm ở `/Library/Application Support/cayhb-remote`, chủ là root. Chỉ tài khoản đang dùng đọc được danh sách của mình. Lúc mở, ứng dụng xem tệp và thư mục có đúng là của root và không ai khác ghi được không. Không đúng hay đọc không ra thì báo ở menu và không chạy, chứ không âm thầm quên hết.
- Phần mạng không đụng tới tệp nào nữa. Ứng dụng đưa danh sách cho nó qua ống dẫn, và hộp cát không cho nó đọc ghi tệp nào ngoài chính nó.
- iPhone chỉ được vào và nhận cookie sau khi danh sách đã ghi xong và đọc lại đúng.
- Ngày vào lần cuối chỉ để xem, nên để trong tài khoản của chủ máy, không cần mật khẩu.

**Không chặn được:** người biết mật khẩu của Mac, và chương trình xấu đã có quyền quản trị. Người đang được cho điều khiển vẫn làm được mọi việc khác như chủ máy.

## 2. Ô mật khẩu trên iPhone

Mac đang ở ô mật khẩu thì trang được báo, và ô gõ chữ che chữ lại. Trên iPhone đó là ô mật khẩu thật, nên bàn phím của hãng khác không được đọc. Mỗi ký tự sang Mac ngay, đúng như phím đã bấm: bàn phím Telex của iPhone ghép dấu cả trong ô mật khẩu. Trên PC ô chỉ che chữ, không phải ô mật khẩu thật, để trình duyệt không mời lưu mật khẩu của Mac.

Có ứng dụng giữ chế độ mật khẩu mãi không trả, như Terminal khi bật nhập an toàn. Vì vậy có nút "Hiện chữ" để quay lại gõ bình thường cho tới lần đổi kế tiếp.

## 3. Tới 60 hình/giây

Đang cố định 30. Cách làm: bắt đầu ở 30, chuyển lên 60 khi màn hình đang động và cả bộ nén lẫn mạng đều còn dư sức, trở về 30 khi không theo kịp. Mỗi lần phải lùi thì chờ lâu gấp đôi rồi mới thử lại, từ 5 giây tới 2 phút. Lên 60 mà không được thêm hình thì cũng lùi. Máy nóng thì ở 30.

Cố định 60 thì đơn giản hơn nhưng máy yếu lại kém hơn: trên Mac Intel ảo vẫn 28 hình/giây và có lúc đứng 266 phần nghìn giây thay vì 133. Đổi nhịp lúc đang chụp mất khoảng 25 phần nghìn giây và không hụt hình nào.

## 4. Cuộn hai ngón có đà

Nhấc tay khi đang cuộn thì trang còn trôi, chậm dần đúng như trên iPhone, rồi dừng. Chạm vào hình là dừng, và cú chạm đó không thành cú nhấp. Bấm Dừng, rớt mạng hay rời trang cũng dừng.

## 5. Từ đang gõ dở

Ngừng tay 1 giây thì từ đang gõ dở sang Mac, như phần cho PC đang làm. Sửa lại từ đó thì Mac xóa và gõ lại.

## 6. Con trỏ đổi hình

| Cách | Được | Mất |
| --- | --- | --- |
| Đoán tên con trỏ rồi vẽ hình tương tự | Ít dữ liệu | Chỉ có vài hình, hình lạ thì sai |
| Để con trỏ nằm luôn trong hình truyền về | Đúng tuyệt đối | Con trỏ trễ theo mạng, mất cái hay nhất đang có |
| **Gửi đúng hình con trỏ của macOS, trang tự vẽ** | Đúng mọi hình, không trễ | Mỗi lần đổi hình tốn 1 đến 4 KB |

Chọn cách thứ ba. Mac chỉ nhìn lại con trỏ sau khi ngón tay hay chuột vừa làm gì đó, và mỗi giây một lần.

## Đã thử trước trên Mac ảo

- Cửa sổ mật khẩu của hệ thống hiện đúng tên ứng dụng và lời nhắc tiếng Việt, với ứng dụng ký kiểu của dự án.
- Chương trình chạy nền đọc được đúng 15 hình con trỏ khác nhau trong Safari, trên macOS 15 và 26, mỗi lần 1 đến 2 phần nghìn giây.
- Đổi nhịp chụp từ 30 lên 60: 57 hình/giây ngay sau đó, trên Mac ảo chip Apple.

## Claude tự quyết, chủ máy sửa được

- "Chỉ lần này" cũng hỏi mật khẩu. Không hỏi thì người mượn máy tự cho mình vào rồi mang điện thoại đi chỗ khác vẫn điều khiển được.
- Bỏ câu hỏi "Xóa thiết bị này?" của ứng dụng. Cửa sổ mật khẩu đã nói sẽ xóa thiết bị nào, và hủy được.
- Không chuyển danh sách kiểu cũ sang, vì chưa có máy thật nào dùng bản cũ.

## Chỉ máy thật mới trả lời được

Có lên được 60 hình/giây không, máy có nóng hơn không, và bàn phím tiếng Việt của hãng khác trên iPhone nhường chỗ ở ô mật khẩu ra sao.
