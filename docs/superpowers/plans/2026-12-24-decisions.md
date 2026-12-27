# Những điều Claude tự quyết khi làm bản thử

Thiết kế và kế hoạch không nói tới những điều này, hoặc nói khác mà khi làm mới thấy không ổn. Chủ dự án sửa được điều nào cũng được. Sáu điều lớn nhất đã có sẵn trong [thiết kế](../specs/2026-12-24-iphone-browser-remote-design.md), mục "Claude tự quyết, chủ máy sửa được".

## Người dùng cảm nhận được

| Quyết định | Vì sao | Nếu sai thì mất gì |
| --- | --- | --- |
| Chủ máy có 2 phút để gõ 6 số xác nhận | Bằng các hạn khác trong thiết kế | Phải thêm lại từ đầu |
| Không xóa được thiết bị đã nhớ trong lúc có phiên, phải Dừng trước | Lúc đó có thể chính người ở xa đang bấm | Thêm một lần bấm |
| Phần mạng hỏng thì truy cập tắt, không tự chạy lại. Menu báo và chủ máy mở lại ứng dụng | Không để máy tự mở cửa lại khi chủ máy không biết | Đang ở xa thì phải chờ về nhà |
| Đóng hay tải lại trang là hết phiên ngay. Chuyển sang ứng dụng khác thì giữ phiên 60 giây | Đóng trang là ý muốn thoát | Lỡ tay thì phải quét Face ID lại |
| Chữ đang gõ dở chỉ sang Mac khi xong từ: sau dấu cách, Enter, khi chạm chỗ khác hoặc ngừng tay 1 giây | Gửi từng chữ cái thì phải xóa đi viết lại liên tục, đó là chỗ dễ sai dấu | Từ cuối hiện trên Mac chậm hơn |
| Dán nhiều dòng thì thành một dòng | Dấu xuống dòng có thể gửi mất tin nhắn, dấu tab nhảy sang ô khác | Dán đoạn nhiều dòng phải xuống dòng lại |
| Tắt tự sửa lỗi, tự viết hoa và kiểm tra chính tả trong ô gõ | Gõ gì thì sang đúng cái đó | Không có chữ hoa tự động |
| Mỗi phím mang trọn từ kèm dấu cách sau nó, nhiều nhất 20 mã, không gõ từng ký tự | Gõ từng ký tự thì macOS tự sửa, như "hom nay" thành "Hom nay". Cắt giữa chừng thì Safari trên Mac đảo thứ tự chữ | Ứng dụng nào chỉ nhận ký tự đầu của mỗi phím sẽ thiếu chữ |
| Để yên phần tự sửa chữ của macOS, giống khi gõ bằng bàn phím của Mac | Muốn tránh thì sau mỗi từ phải gõ thừa một ký tự rồi xóa. Làm vậy có thể xóa luôn người nhận mà ô thư vừa tạo ra từ chữ đó | Tùy ứng dụng, từ không dấu có thể bị thêm dấu, như "duong" thành "đường". Dấu nháy, hai gạch nối và hai dấu cách cũng có thể bị đổi. Chủ máy tắt được trong cài đặt bàn phím |
| Dấu cách đi riêng, như sau dấu chấm hay dấu phẩy, chờ 1/4 giây sau phím trước nó | Nhiều từ tới cùng lúc sau khi mạng khựng thì macOS có lần tưởng hai dấu cách liền nhau, chèn thừa dấu chấm trong Chrome | Sau khi mạng khựng, mỗi dấu câu làm chữ chậm thêm 1/4 giây. Gõ bình thường thì không thấy |
| Trong ô mật khẩu thì gõ từng phím, như người ngồi trước máy. Vừa rời ô đó mà macOS còn mở ô gợi ý mật khẩu thì một phím F13 kèm ký tự riêng của nó đi trước chữ | Khoảng 1 giây sau khi vào ô mật khẩu, macOS mở ô gợi ý và nuốt đoạn chữ gửi cả từ tới ngay sau đó. Nó để yên phím thường, và nuốt phím F13 kia thay cho chữ. Đổi mã phím hay dùng F20 đều không được: chữ vẫn mất, có lúc lại thêm ký tự vô hình | Mật khẩu có ký tự không nằm trên bàn phím Latinh của Mac vẫn gửi cả đoạn nên có thể thiếu. Bản macOS nào không nuốt thì phím F13 đi tới ứng dụng, trong bài thử nó không làm gì |
| Không đẩy trước quá 40 phím, sau đó mỗi phím nghỉ 10 phần nghìn giây | Phím đã vào hàng đợi của macOS thì không rút lại được. Nếu hàng dài, chữ vẫn chạy tiếp sau khi bấm Dừng | Xóa hay gõ hơn 40 phím liền một lúc chỉ còn khoảng 100 phím mỗi giây |
| ⌘, ⌥, ⌃, ⇧ cộng một chữ cái gõ trên iPhone thành phím tắt. Chữ ư tính là W | Bàn phím Telex đổi w thành ư | Phím tắt với phím ư thật sẽ bấm nhầm W |
| Trong phiên, Mac dùng bố cục phím Latinh mà chủ máy dùng gần nhất, không ép về ABC | macOS chỉ đổi được sang bố cục đã bật sẵn, mà có máy bật U.S. thay cho ABC | Máy chỉ có bố cục khác kiểu Mỹ, như tiếng Pháp, thì phím tắt bấm lệch phím |
| Thêm phím Enter, giữ phím xóa và mũi tên thì lặp lại | Thiếu thì không bấm được hộp thoại, khó xóa đoạn dài | Không có |
| Rớt mạng thì chạm vào hình không tính, chữ và phím được giữ lại, gửi đúng một lần khi nối lại | Hình lúc đó đã đứng, bấm là bấm mò | Phím bấm lúc rớt mạng tới trễ, nhiều nhất 60 giây |
| Lệnh gửi 4 giây chưa có xác nhận thì nối lại | Mạng di động hay chết ngầm | Mạng rất chậm bị nối lại thừa, không mất và không lặp chữ |
| Hình chụp theo cỡ hiển thị, không theo từng điểm Retina | Ít việc hơn bốn lần cho máy Intel cũ | Phóng to thì chữ kém nét |
| Hình đứng yên được nén lại thêm 5 lần trong một giây | Chữ nét dần khi mạng yếu | Tốn thêm ít dữ liệu sau mỗi lần đổi hình |
| Phiên tự hết khi 10 phút không ai chạm iPhone | Safari giữ iPhone sáng mãi khi đang chiếu hình trực tiếp. iPhone để quên trên bàn thì ai cầm lên cũng điều khiển được Mac, còn Mac thì thức cả đêm | Chỉ ngồi xem thì 10 phút phải chạm một lần, không thì quét Face ID lại |
| Hình hiện ngay khi tới, không để dành | Trễ ít nhất | Mạng chập chờn thì hình kém mượt hơn chút |

## Phần cho PC

Những điều đã có trong [thiết kế cho PC](../specs/2026-12-25-pc-browser-design.md), mục "Claude tự quyết, chủ máy sửa được", không nhắc lại ở đây.

| Quyết định | Vì sao | Nếu sai thì mất gì |
| --- | --- | --- |
| Coi là PC khi trình duyệt báo có chuột. MacBook khác hay iPad gắn chuột cũng vào cách này | Không dựa vào tên trình duyệt, vì tên đó hay sai | Tên gợi ý khi thêm là "PC", sửa được trước khi gửi |
| Ctrl cùng nút cuộn không làm gì | Trên PC đó là phóng to trang. Sang Mac thì thành thao tác khác | Muốn phóng to trong ứng dụng Mac thì dùng Ctrl và dấu cộng |
| Đang giữ một nút chuột thì nút kia không tính | Phần Mac chỉ nhớ một nút đang giữ | Không có |
| Khóa RSA chỉ nhận đúng một dạng: 2048 bit, số mũ 65537 | Windows Hello dùng dạng này. Nhận ít dạng thì ít chỗ sai | Loại khóa khác thì chọn Chỉ lần này |

## An toàn

| Quyết định | Vì sao | Nếu sai thì mất gì |
| --- | --- | --- |
| Nhốt phần mạng trong hộp cát: chỉ đọc chính nó, không ghi tệp nào, chỉ dùng cổng 8787 và UDP | Nếu phần mạng bị chiếm, nó không được thừa hưởng quyền xem màn hình và gõ phím của ứng dụng | Apple ghi công cụ này là lỗi thời, sau này có thể phải đổi cách |
| Ứng dụng chỉ chạy đúng phần mạng dựng kèm nó, nhận ra bằng mã băm ghi lúc ký | macOS gắn quyền xem màn hình và gõ phím với chương trình chính, không với tệp nằm cạnh. Bản trước chạy cả chương trình lạ đặt vào chỗ đó, và chương trình ấy nhận được hình với chữ gõ | Sửa tay một tệp trong ứng dụng thì nó không chạy nữa, phải dựng lại |
| Phần mạng từ chối chạy nếu cổng của nó mở ra ngoài máy | Không ai vô tình mở nó ra mạng được | Không có |
| Phần mạng không nghe cổng 5353, tức tên máy trong mạng nội bộ | Cổng này nhận gói tin của mọi máy cùng Wi-Fi, mà bản này không cần | Nếu tường lửa của Mac chặn hết gói tin đến thì hai máy khó nối thẳng. Xem lại khi làm Tailscale |
| Yêu cầu lạ hay đã hủy đều nhận cùng một câu trả lời là bị từ chối | Người lạ không dò được gì | Không có |
| Ứng dụng Mac ngừng đọc ống dẫn thì phần mạng tự tắt | Thà dừng còn hơn chạy khi không ai canh | Phải bật lại |
| Chưa giới hạn số kết nối của người lạ | Bản này chỉ mở được ngay trên máy Mac | Bây giờ thì không có. Khi ra Internet phải làm cùng lúc |
| Không đối chiếu bộ đếm trong chữ ký Face ID | Khóa của Apple luôn báo số 0, và chỉ đồng bộ giữa các máy của cùng một người | Khóa bị sao chép thì không nhận ra được. Vẫn còn cookie giữ cửa |
| Người đang điều khiển không tự thêm được thiết bị nếu không biết mật khẩu của Mac | Danh sách nằm ở chỗ chỉ quản trị viên ghi được | Họ vẫn làm được mọi việc khác như chủ máy. Chỉ duyệt máy mình cầm trên tay |

## Sáu cải tiến

Những điều đã có trong [thiết kế](../specs/2026-12-26-six-improvements-design.md) không nhắc lại ở đây.

| Quyết định | Vì sao | Nếu sai thì mất gì |
| --- | --- | --- |
| Gõ sai 6 số thì trong cùng câu hỏi đó không phải nhập lại mật khẩu | Mật khẩu vừa nhập là cho đúng thiết bị đó | Không có |
| Ô mật khẩu trên iPhone gửi phím đã bấm, bỏ phần ghép dấu của bàn phím | Bàn phím Telex của iPhone giả lập biến "vieetj" thành "việt" ngay trong ô mật khẩu | Chữ có dấu chọn bằng cách giữ phím có thể thành chữ gốc |
| Đang ở 60 mà hai giây liền chỉ được 15 đến 39 hình thì về 30 | Mac Intel ảo được 19 đến 26 hình mỗi giây mà bộ nén không báo trễ, còn ở 30 thì được 28 | Xem phim 24 đến 30 hình/giây thì Mac khỏe cũng ở 30 |
| Chờ lâu nhất 2 phút rồi thử lại 60, không phải 5 phút | Xem phim xong thì không phải đợi lâu mới mượt lại | Mac yếu kém mượt khoảng 2 giây mỗi 2 phút |

## Sau lần đọc độc lập, 27/12/2026

Một trợ lý khác đọc lại toàn bộ mã. Những điều dưới đây sửa theo kết quả đó.

| Quyết định | Vì sao | Nếu sai thì mất gì |
| --- | --- | --- |
| Ứng dụng tự ra câu hỏi cho khóa của thiết bị, đổi mỗi phút, và tự kiểm chữ ký. Ba câu gần nhất còn dùng được, mỗi câu một lần | Trước đó ứng dụng tin lời phần mạng rằng ai được vào. Phần mạng bị chiếm thì tự mở được phiên | Quét Face ID hay Windows Hello chậm quá 2 phút thì phải quét lại |
| Thiết bị vừa được nhớ có 10 giây để vào thẳng, thiết bị được duyệt một lần thì vào đúng một lần | Chủ máy vừa duyệt nó xong, chưa có gì để ký | Phần mạng bị chiếm đúng lúc đó thì chiếm được lượt vào này, hoặc đưa khóa của nó vào danh sách dưới tên thiết bị vừa duyệt |
| Người lạ có cookie lấy trộm chỉ dùng hết lượt thử của địa chỉ họ | Trước đó họ làm chủ máy không vào được | Khi có trạm trung chuyển thì phải lấy đúng địa chỉ người gọi, xem bước 2 trong [HANDOFF.md](../../../HANDOFF.md) |
| Chuột hay bàn rê của Mac được ưu tiên: con trỏ từ xa ngừng tới 2 giây sau lần chạm cuối. Chữ và phím vẫn sang | Người ở xa rê chuột liên tục thì chủ máy không đưa được con trỏ tới nút Dừng | Chạm nhầm bàn rê thì cú nhấp từ xa trong 2 giây đó bị bỏ |
| Trước khi xóa, ứng dụng hỏi macOS có bao nhiêu ký tự đang được chọn, không hỏi nội dung. Không ai trả lời thì đoán theo chữ vừa gõ: có chữ cái thì gửi ký tự rỗng trước, chỉ có số thì không | Ô số, ô mã và ô đã đầy không nhận ký tự rỗng, nên mỗi lần xóa mất hai ký tự | Trang web trong Chrome không trả lời, xem giới hạn trong [HANDOFF.md](../../../HANDOFF.md). Sửa chữ ngay sau khi gõ thì chờ tới 1/4 giây |
| Phần mạng giữ cả hai địa chỉ của `localhost`, không giữ được đủ thì không chạy | Chương trình khác giữ một địa chỉ thì đưa được trang giả cho trình duyệt trên máy này | Có chương trình khác dùng cổng 8787 thì phải tắt nó trước |
| Mac dò địa chỉ mạng của mình nhiều nhất 3 giây | Mạng treo thì lần nối sau phải chờ mãi | Mạng rất chậm thì thiếu vài đường nối |

## Bên trong

| Quyết định | Vì sao | Nếu sai thì mất gì |
| --- | --- | --- |
| Tự viết phần đo tốc độ mạng thay cho phần có sẵn của thư viện | Phần có sẵn hạ độ nét xuống đáy khi màn hình đứng yên, mất khoảng 36 giây mới nét lại | Khoảng 150 dòng phải tự trông. Quay lại phần có sẵn được |
| Hạ mức nén thì báo Mac ngay, tăng thì nhiều nhất 2 lần mỗi giây | Hạ chậm là hình trễ | Bộ nén phải chỉnh thêm vài lần |
| Hình không gửi kịp thì bỏ và xin hình đầy đủ. Mức 0 nghĩa là ngừng nén, cả khi iPhone rớt | Không để hình cũ xếp hàng | Không có |
| Tin cho trang đợi tới khi trang nghe được, nhiều nhất 16 tin. Mỗi đoạn chữ nhiều nhất 200 ký tự và 1.900 byte | Không mất cỡ màn hình và vị trí con trỏ lúc vừa nối. Đoạn quá dài bị từ chối | Không có |
| Một bộ đếm lệnh dùng cho cả phiên, kiểm tra và giao lệnh làm một lần. Lệnh rê chuột có số thứ tự | Nối lại mạng không lặp chữ, rê cũ không chen sau cú bấm | Lặp chữ sau khi rớt mạng |
| Trang chờ nhiều nhất 0,3 giây để biết địa chỉ mạng của nó | Có trình duyệt mất tới 10 giây | Khi thêm máy chủ dò địa chỉ, câu trả lời chậm có thể bị lỡ. Xem lại lúc đó |
| Tách thêm một phần lõi không gọi hệ thống, tách trang thành chín tệp nhỏ | Thử được trên Linux, mỗi phần một việc | Nhiều tệp hơn |
| Vài hàm nội bộ và bài thử đổi tên, gộp lại hoặc đổi cách gọi so với kế hoạch | Khi viết bài thử mới thấy cách cũ có kẽ hở | Không có |

## Cách làm và cách thử

| Quyết định | Vì sao | Nếu sai thì mất gì |
| --- | --- | --- |
| Không dừng lại xin duyệt bản kế hoạch | Chủ dự án đã duyệt cả thiết kế và việc làm bản thử trong một câu | Chủ dự án chỉ thấy kế hoạch khi đọc báo cáo |
| Trang và các tình huống trọn luồng làm cùng lúc, máy Mac ảo chạy sớm hơn kế hoạch | Không có trình duyệt thì không thử được trang, không có Mac thì không biên dịch được phần Mac | Không có |
| Khóa Face ID giả chỉ nằm trong phần bài thử | Không bao giờ lọt vào chương trình thật | Không có |
| Bài đo bộ nén lấy trung vị của 30 hình | Mac ảo có lần đứng 15 giây ở một hình, chưa rõ vì sao | Nếu Mac thật cũng thỉnh thoảng đứng hình thì chỉ lúc dùng thật mới thấy |
| Bài thử tự tắt phần mạng để xem ứng dụng có báo mất không | Ứng dụng thật luôn giữ phần mạng tới khi thoát, không nên thêm mã chỉ để thử | Không có |
| Địa chỉ của trang đổi được lúc dựng phần mạng, không đổi được lúc chạy | Safari chỉ giữ cookie của thiết bị đã nhớ khi trang có mã hóa, nên bài thử iPhone cần địa chỉ khác | Không có |
| Không thử nhớ thiết bị bằng Safari của Mac ảo | Safari ở đó không trả lời Face ID giả | Việc nhớ thiết bị chỉ thử trên iPhone giả lập và Chromium |
| Không thử màn hình khóa của macOS | Mac ảo không có màn hình khóa như máy thật | Tới khi chạy trên MacBook thật mới biết có mở khóa từ xa được không |
| Gõ thử cả vào trang web trong Safari và Chrome, vào TextEdit và ô mật khẩu | Người ta gõ nhiều nhất là ở những chỗ đó. Hai lỗi gõ chữ chỉ lộ ra khi thử ở đó | Mỗi lần đẩy mã thêm vài phút máy của GitHub |
| Bài thử chờ ô nhập báo đã trống rồi mới gõ | Mac ảo đang bận thì lệnh xóa ô tới muộn 10 đến 15 giây và xóa luôn chữ vừa gõ đúng. Nhìn vào tưởng ứng dụng làm mất chữ | Không có |
| Bài thử gõ vào trang web chỉ gõ sau khi trang đã nhận một cú bấm | Chrome không đưa phím nào cho trang trước khi trang hiện hình, kể cả phím của bàn phím Mac. Lúc đầu bài thử gõ quá sớm nên thiếu dấu cách và chữ số | Gõ từ iPhone đúng lúc trang vừa mở có thể thiếu dấu cách và chữ số |
| Thử bàn phím iPhone bằng bài thử giao diện của Xcode trên iPhone giả lập. Khung hình có tên "Màn hình MacBook" để bài thử chụm ngón đúng chỗ | Công cụ điều khiển Safari không chạm được vào bàn phím của iOS. Trình đọc màn hình của iPhone cũng đọc được tên đó | Thêm khoảng 15 phút máy của GitHub mỗi lần chạy |
| iPhone giả lập chỉ chạy khi trang hay bài thử của nó đổi, trên Mac ảo chip Apple. Các bài khác chạy mỗi lần đẩy mã, trên Mac ảo Intel | Trên Mac Intel ảo, iPhone giả lập quá chậm. Mac ảo chip Apple đang khan, có lúc chờ mãi không có máy | Lỗi do phần khác gây ra trên iPhone thì tới lần chạy sau mới thấy |

## Chuyện nhỏ để lại, chưa sửa

- Ứng dụng bị tắt ngang giữa phiên thì Mac còn ở bố cục phím Latinh, chủ máy phải tự đổi lại bộ gõ.
- iPhone mất khóa Face ID nhưng còn cookie thì trang chỉ mời quét mặt. Phải xóa thiết bị đó trên Mac rồi thêm lại.
- Mạng đứt đúng lúc iPhone vừa gửi mã 10 số thì mã đó coi như đã dùng, phải lấy mã mới.
- Phiên này nối ngay sau phiên kia thì dải đỏ có thể giữ bề rộng cũ, tên thiết bị dài bị cắt bớt.
