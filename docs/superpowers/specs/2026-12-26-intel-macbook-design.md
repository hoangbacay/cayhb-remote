# Bản cho MacBook Intel, từ macOS 13

Ngày 26/12/2026. Ứng dụng hỗ trợ MacBook Intel từ macOS 13, nên phải chạy tốt trên máy đời cũ. Đây là phần thêm vào [thiết kế cho iPhone](2026-12-24-iphone-browser-remote-design.md) và [thiết kế cho PC](2026-12-25-pc-browser-design.md). Yêu cầu bắt buộc trong [CLAUDE.md](../../../CLAUDE.md) đứng trên cả ba. Tài liệu này không nói về máy của riêng ai.

## Vì sao cần

Mọi bài thử tới nay chạy trên Mac ảo macOS 15, không có pin và không có bộ nén video của chip Intel. GitHub không còn máy macOS 13. Tài liệu này ghi chỗ nào khác, đã làm gì, và chỗ nào chỉ máy thật mới trả lời được.

## Đã chỉnh cho loại máy này

| Khác máy ảo ở đâu | Cách làm | Đã kiểm chứng |
| --- | --- | --- |
| Bộ nén video của máy Intel có thể giữ lại vài hình, chờ thêm hình mới chịu đưa ra. Bản trước chỉ đưa vào tối đa 2 hình một lúc, nên hai bên chờ nhau và hình đứng hẳn | Quá 0,1 giây chưa thấy hình ra thì đẩy hết ra, và từ đó hình nào vào cũng đẩy ra ngay. Xin bộ nén giữ ít hình nhất có thể | Trên Mac Intel ảo, với kiểu nén giữ 9 hình: bản đầu không ra hình nào, bản chỉ biết chờ 0,1 giây ra 26 trên 60 hình và mỗi hình trễ 138 phần nghìn giây, bản này ra 53 hình và trễ 35, đo trên cùng một máy. Lời xin giữ ít hình thì bộ nén của máy ảo từ chối, nên chưa thử được |
| Máy xách tay tự ngủ, ngủ rồi thì không vào từ xa được | Đang bật truy cập và cắm sạc thì máy không tự ngủ, màn hình vẫn tắt để đỡ hao. Dùng pin thì ngủ như thường. Tắt truy cập, bấm Dừng hay phần mạng hỏng thì trả lại ngay. Menu nhắc cắm sạc và để mở nắp | Lõi chạy trên Linux, lời xin giữ máy chạy trên Mac ảo |
| macOS 13 chỉ nhận bộ công cụ của Apple tới bản 15.1, và có thể tự mời bản cũ hơn | Lệnh dựng xem trước, thiếu thì báo đúng thứ phải cài | Mã dịch được bằng đúng bản Swift 5.9.2 đi kèm bộ đó, với thư viện macOS 14 |

## Vốn đã hợp, không phải sửa

- **Không cần Touch ID.** Duyệt thiết bị bằng cách gõ 6 số trên Mac.
- **Hình chụp theo cỡ hiển thị**, ít việc hơn bốn lần so với từng điểm Retina, để máy đời cũ chạy nhẹ.
- **Hệ điều hành cũ, ít được vá.** Phần nói chuyện với mạng dùng thư viện mã hóa của Go, đóng gói sẵn trong ứng dụng, không dựa vào thư viện mã hóa của macOS. Lỗ hổng thì vá bằng cách dựng lại ứng dụng. Phần này còn bị nhốt trong hộp cát.
- **Go 1.27** có bản cho Mac Intel từ macOS 13.

## Claude tự quyết, chủ máy sửa được

- Chỉ giữ máy thức khi cắm sạc. Muốn vào được cả lúc dùng pin thì máy sẽ hết pin khi bỏ quên.
- Chưa tăng độ nét cho màn hình PC lớn. Đo tải trên máy thật trước rồi mới tính.

## Chỉ máy thật mới trả lời được

1. Bộ nén của chip Intel có chạy không, giữ mấy hình, máy có nóng và quạt có kêu không.
2. Hộp cát trên macOS 13 có cho phần mạng chạy không. Nếu không thì menu báo phần mạng không chạy, chứ không mở cửa cho ai.
3. Màn hình khóa có hiện và mở khóa được từ xa không.
4. Gập nắp lúc cắm sạc thì máy có ngủ không.
5. Gõ với bộ gõ đang dùng, trong ứng dụng đang dùng.

Không chạy bộ bài thử tự động trên máy này: nó gõ và bấm lung tung, và cần cả Xcode. Thử bằng tay theo năm câu trên.
