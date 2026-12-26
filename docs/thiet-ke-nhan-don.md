# Thiết kế: lễ tân "đã nhận đơn" và báo lại sau 60 giây

Trạng thái: **bản đề xuất ngày 14/12/2026; PR 1–4 ở mục 7 đã làm (PR 3 theo đề xuất Q5, Q8; PR 4 theo đề xuất Q6–Q8), PR 5 chưa làm.** Chủ dự án đã duyệt Q1–Q4 (14/12/2026); Q5–Q11 còn chờ.
Viết dựa trên `main` sau PR 14, cộng PR 13 (WebSocket) và PR 15 (hạn chờ database), cả hai nay đã vào `main`.
Ký hiệu **[Q5]…[Q11]** trỏ tới câu hỏi ở mục 8. Chỗ nào có ký hiệu thì thiết kế đang viết theo phương án đề xuất, chưa phải quyết định.

## 1. "Đã nhận đơn" là gì

Nghĩa: *một nhân viên đã thấy đơn này*. Nó không nói gì về phòng, tiền hay khách.

| | Trả lời câu hỏi | Ai đổi |
|---|---|---|
| `bookings.status` (`held`, `confirmed`, `cancelled`, `expired`) | Đơn có hiệu lực không, có chiếm phòng không? | Khách, lễ tân, hết giờ |
| `booking_rooms.status` (`reserved`, `checked_in`…) | Khách đang ở đâu trong lượt ở? | Lễ tân |
| **Nhận đơn** (`waiting`, `acknowledged`, `closed`) | Quầy đã thấy đơn chưa? | Nhân viên bấm |

Đây là trục riêng, **không thêm trạng thái vào `bookings.status`**: cột đó quyết định tồn phòng, và đơn chưa ai nhận vẫn phải giữ phòng. `POST /bookings/:id/confirm` cũng không phải nhận đơn.

**Đơn nào cần nhận:** chỉ đơn không do nhân viên của khách sạn tạo. Đơn nhân viên tự nhập (kể cả khách tại quầy) thì người nhập đã biết, báo lại chỉ tốn tiền. Đơn từ app Khách (`POST /public/holds`) đặt `needs_ack=true`; đơn nhân viên nhập hoặc khách tại quầy đặt `false`. Không suy ra từ kênh được, vì nhân viên cũng chọn được kênh `direct`; cần cờ riêng (mục 2).

**Bắt đầu tính 60 giây:** lúc đơn chuyển sang `confirmed`.

**Ai được bấm:** người có quyền `operateBookings` (chủ, quản lý, lễ tân), trùng với người được nối kênh WebSocket. Kế toán không được.

**Các tình huống:**

| Tình huống | Kết quả |
|---|---|
| Hai lễ tân bấm cùng lúc | Người tới trước được ghi nhận. Người sau vẫn nhận `200` kèm tên người đã nhận, không báo lỗi. Một dòng nhật ký, một sự kiện |
| Lễ tân xếp phòng hoặc cho nhận phòng khi chưa bấm | Tự tính là đã nhận, ghi trong cùng transaction |
| Đơn bị huỷ hoặc hết hạn khi đang chờ | Chuyển `closed`, dừng hẹn giờ. Bấm nhận thì trả `409` |
| Huỷ và nhận cùng lúc | Xếp hàng theo khoá dòng `bookings`. Nhận trước thì vẫn huỷ được sau đó; huỷ trước thì nhận trả `409` |
| Chuông ở các máy khác | Tắt khi có sự kiện `booking.acknowledged` |
| Không ai nhận dù đã nhắn tin | Đơn vẫn có hiệu lực, không tự huỷ |

Không có "bỏ nhận".

## 2. Thay đổi dữ liệu

Một cột và bốn bảng. Tên theo app Lễ tân, nơi đã dùng `acknowledgedAt`.

**`bookings.needs_ack boolean NOT NULL DEFAULT false`**: code tạo đơn thay khách đặt `true` ngay khi `INSERT`. Nhân viên không gửi được giá trị này. Đơn cũ giữ `false`, nên lúc triển khai không có loạt tin báo nhầm.

**`booking_acks`**: mỗi đơn cần nhận một dòng.

| Cột | Ghi chú |
|---|---|
| `booking_id` PK, `hotel_id` | Khoá ngoại kép sang `bookings (id, hotel_id)` |
| `status` | `waiting` → `acknowledged` hoặc `closed`, không đi ngược |
| `waiting_since`, `escalate_at` | `clock_timestamp()` và cộng 60 giây, do PostgreSQL tính |
| `acknowledged_at`, `acknowledged_by` | Khoá ngoại kép sang `staff (id, hotel_id)`. CHECK: có đủ khi và chỉ khi `acknowledged` |
| `escalated_at` | Đã lập tin nhắn cho đơn này |

Index một phần: `(escalate_at) WHERE status = 'waiting' AND escalated_at IS NULL`.

**`alert_contacts`**: số nhận tin của khách sạn gồm `label` ("Quầy", "Quản lý"), số điện thoại **mã hoá cấp trường**, 3 số cuối để hiển thị, `is_active`. Xoá là xoá luôn số đã mã hoá, giữ dòng để đối chiếu chi phí. Đã làm ở PR 3:
- Mã hoá: `src/crypto/field-crypto.ts`, AES-256-GCM, bản mã `v<phiên bản>.<base64url>` gắn với khách sạn và id dòng (AAD). Khoá trong `FIELD_ENCRYPTION_KEYS` (`1:<base64 32 byte>,2:...`), số lớn nhất dùng để mã hoá, các khoá còn lại chỉ để giải mã. Thiếu hoặc sai khoá: chỉ không thêm số được (`503`), máy chủ vẫn chạy, xem và xoá vẫn được.
- Chỉ nhận số di động Việt Nam, lưu dạng `+84…`. Tối đa 2 số đang dùng mỗi khách sạn (Q8), kiểm tra khi khoá dòng `hotels`. Chống trùng số trong cùng khách sạn: bản mã ngẫu nhiên nên không so trong SQL được, nhưng vì chỉ có vài số nên dưới cùng khoá đó giải mã các số đang dùng rồi so với số đã chuẩn hoá; trùng thì `409` `alert_contact_duplicate` (báo trước lỗi đủ số), lỗi không nhắc lại số. Số có bản mã không giải mã được thì bỏ qua (worker cũng không gửi được tới số đó). Khách sạn khác dùng cùng số vẫn được.
- Nhãn không được chứa số điện thoại (cùng luật với biệt danh). Số đã xoá không bật lại được, muốn dùng lại thì thêm mới.

**`hotel_alert_settings`**: mỗi khách sạn một dòng gồm `enabled_at` (NULL = tắt, mặc định tắt) và `daily_limit`. Đã làm ở PR 4:
- Không có dòng cũng là tắt. Bật/tắt và sửa hạn mức qua `GET/PATCH /hotel/alert-settings` (chủ, quản lý sửa; lễ tân chỉ xem), ghi nhật ký; chi tiết ở docs/nghiep-vu-khach-san.md mục 8. API chỉ khoá dòng `hotel_alert_settings` (đứng cuối thứ tự khoá của worker), nên không deadlock với worker. Worker kiểm lại `enabled_at IS NOT NULL` trên dòng đã khoá khi đếm hạn mức, nên bấm Tắt đúng lúc worker đang gửi thì tin chưa gọi nhà cung cấp thành `skipped` (`disabled`).
- `daily_limit` NULL thì theo `ALERT_DAILY_LIMIT` (mặc định 20). Ngày tính theo múi giờ khách sạn.
- `booking_acks.escalated_at` nghĩa là worker **đã xét** đơn này, kể cả khi không lập tin nào (tính năng tắt, quá giờ ra, chưa có số). Bật tính năng hay thêm số sau đó không làm nhắn muộn cho đơn đã xét.

**`alert_messages`**: mỗi đơn, mỗi số nhận một dòng. **`UNIQUE (booking_id, contact_id)`** là chốt chặn gửi trùng.

| Cột | Ghi chú |
|---|---|
| `id` uuid | Gửi kèm làm khoá chống trùng nếu nhà cung cấp hỗ trợ |
| `status` | `pending`, `sending`, `accepted`, `failed`, `unknown`, `skipped` |
| `attempts`, `available_at`, `sending_at` | Thử lại và phát hiện worker chết |
| `provider`, `provider_message_id`, `error_code`, `cost_vnd` | Không lưu nội dung tin, số điện thoại hay phản hồi gốc. Mã lỗi lạ hoặc có dãy số dài ghi thành `unrecognized` |

Trigger chặn đi lùi: tin đã kết thúc (`accepted`, `failed`, `unknown`, `skipped`) không đổi được nữa; `pending` chỉ sang `sending` hoặc `skipped`. Lý do `skipped` nằm ở `error_code`: `acknowledged`, `closed`, `booking_inactive`, `stay_ended`, `disabled`, `contact_removed`, `daily_limit`, `hotel_code_missing`.

**Trigger** (cùng kiểu với outbox, code không tự ghi):
- `bookings` sang `confirmed` và `needs_ack`: mở dòng `waiting`.
- `bookings` sang `cancelled` hoặc `expired`: dòng đang `waiting` thành `closed`.
- `booking_acks` sang `acknowledged`: ghi `booking.acknowledged` vào `outbox_events`.

**Thứ tự khoá:** `bookings` → `booking_rooms` → `room_types` → tồn phòng → `booking_acks`. Worker báo lại: `bookings` → `booking_acks` → `alert_messages` → `hotel_alert_settings`. Nhận đơn và worker **phải khoá `bookings` trước**, không được chỉ khoá `booking_acks`: ghi outbox cần khoá dòng `bookings` (khoá ngoại), nên làm ngược sẽ deadlock với huỷ đơn. Khoá trước cũng giữ đúng thứ tự sự kiện của outbox.

## 3. API và sự kiện

| API | Nội dung |
|---|---|
| `POST /bookings/:id/acknowledge` | Quyền `operateBookings`, không có body. Trả `{ bookingId, acknowledgedAt, acknowledgedBy }`, bấm lại trả kết quả cũ. `404` nếu khác khách sạn; `409` nếu đơn đã huỷ, hết hạn hoặc không thuộc loại cần nhận |
| `GET /bookings`, `GET /bookings/:id` | Thêm `ack: null` hoặc `{ status, waitingSince, acknowledgedAt, acknowledgedBy }` |
| `GET /bookings?awaitingAck=true` | Đơn đang chờ nhận. App gọi sau mỗi lần nhận `ready`, để đơn tới lúc mất mạng vẫn reo |
| `GET`, `POST`, `DELETE /alert-contacts` | Chủ và quản lý **[Q5]**. Chỉ trả 3 số cuối. `GET` trả `{ contacts, maxContacts, encryptionAvailable }`; `POST { label, phone }` trả `201`, `409` khi đủ 2 số, `503` khi chưa có khoá; `DELETE /:id` trả `204`, xoá lại vẫn `204`, khác khách sạn `404` |

- Nhật ký: `booking.acknowledged` (số giây đã chờ, cách nhận), `alert_contact.created`, `alert_contact.removed` (không ghi số).
- **`booking.acknowledged`** đi qua `outbox_events` và WebSocket sẵn có, chỉ chứa ID như các sự kiện khác. App bỏ qua loại sự kiện không biết.
- `booking.confirmed` giữ nguyên. App chỉ reo khi `ack.status = 'waiting'`, nên đơn quầy tự tạo không làm reo chuông.

## 4. Bộ hẹn 60 giây

**Nguồn sự thật là `booking_acks.escalate_at` trong PostgreSQL.** Không dùng `setTimeout`, không dùng Redis.

**Không dùng lại outbox để hẹn giờ**, vì hai lý do:
- Outbox gửi lần lượt theo từng đơn. Sự kiện hẹn 60 giây sẽ chặn luôn `booking.cancelled` và `booking.acknowledged` đứng sau nó.
- Outbox gửi lại mãi khi lỗi, tức là *ít nhất một lần*. SMS tốn tiền và làm phiền, cần *nhiều nhất một lần*.

`EscalationWorker` nằm trong `NotificationModule`, chỉ máy chủ chạy. Cứ 5 giây quét một lần, nên tin đi sau 60–65 giây khi hệ thống bình thường.

**Bước A, lập tin.** Tìm dòng tới hạn (không khoá), rồi xử lý từng đơn trong một transaction ngắn:
1. Khoá `bookings` bằng `FOR UPDATE SKIP LOCKED`. Không lấy được thì để vòng sau.
2. Khoá `booking_acks`, kiểm tra lại: còn `waiting`, chưa `escalated_at`, đơn còn hiệu lực và chưa quá giờ ra **[Q6]**, khách sạn đã bật và đơn mở sau `enabled_at`.
3. Thêm một dòng `pending` cho mỗi số đang dùng (`ON CONFLICT DO NOTHING`), đặt `escalated_at`.

**Bước B, gửi.** Với từng tin `pending` tới giờ:
1. Transaction: khoá `bookings` rồi `booking_acks`, **kiểm tra lại đơn còn chờ**, kiểm tra hạn mức. Không đạt thì ghi `skipped`. Đạt thì ghi `sending`, tăng `attempts`, commit.
2. Gọi nhà cung cấp **ngoài transaction**, hạn 5 giây.
3. Ghi kết quả, chỉ khi dòng còn `sending` và đúng `attempts`.

| Kết quả gọi | Xử lý |
|---|---|
| Nhà cung cấp nhận | `accepted` |
| Từ chối rõ ràng, tạm thời (chắc chắn chưa gửi) | Về `pending`, thử lại tối đa 3 lần (tổng cộng 4 lần gọi, cách nhau 5 giây), lần nào cũng kiểm tra lại đơn và hạn mức |
| Từ chối rõ ràng, vĩnh viễn (sai số, hết tiền) | `failed`, ghi log cảnh báo |
| Hết giờ chờ, đứt mạng, hoặc `sending` quá 30 giây vì worker chết | `unknown`, **không tự gửi lại** |

**Các tình huống phải đúng:**

| Tình huống | Vì sao vẫn đúng |
|---|---|
| Server khởi động lại | Giờ hẹn nằm trong bảng; worker mới quét thấy dòng quá hạn và xử lý tiếp |
| Redis mất dữ liệu | Không dùng Redis ở bước nào |
| Nhiều worker | Khoá dòng `bookings` và `UNIQUE (booking_id, contact_id)`; chỉ một worker chuyển được `pending` → `sending` |
| Đồng hồ các máy lệch nhau | Mọi phép so giờ dùng đồng hồ PostgreSQL |
| Hệ thống ngừng lâu rồi chạy lại | Đơn chưa nhận vẫn được nhắn, nếu chưa quá giờ ra **[Q6]** |

**Giới hạn cần biết:**
- Không hệ thống nào bảo đảm "đúng một lần" khi gọi dịch vụ ngoài. Thiết kế chọn **thà sót một tin còn hơn gửi trùng**; chuông ở quầy vẫn reo. Nếu nhà cung cấp chống trùng theo mã tin thì `unknown` được gửi lại an toàn.
- Nhận đơn **trước** khi tin chuyển sang `sending` thì chắc chắn không gửi. Nhận trong lúc đang gọi nhà cung cấp (thường dưới vài giây) thì tin vẫn có thể tới, không thu hồi được.
- Bộ hẹn chạy được nhiều tiến trình, nhưng WebSocket ở PR 13 vẫn chỉ cho phép **một tiến trình**. Tin `alert.daily_limit_reached` cũng chỉ tới quầy nối cùng tiến trình với worker; app vẫn thấy qua lần tải định kỳ.

## 5. Nội dung tin và riêng tư

Mẫu đề xuất, không dấu, vừa một tin SMS 160 ký tự **[Q7]**:

```
[MAU] Don K7M2QX cho nhan tu 14:05. Mo app Le tan de nhan don.
```

- Chỉ có mã khách sạn, mã đơn, giờ bắt đầu chờ (theo múi giờ khách sạn). **Không có** tên, số điện thoại, biệt danh, hạng phòng, giờ khách đến. Không kèm đường dẫn.
- Hàm soạn tin chỉ nhận đúng ba giá trị trên, không nhận cả đối tượng booking, nên không thể lỡ tay đưa biệt danh vào.
- Số người nhận chỉ được giải mã ngay trước khi gọi nhà cung cấp. Log chỉ ghi ID tin, mã lỗi, số lần thử; không ghi số điện thoại, nội dung, hay phản hồi gốc.

## 6. Nhà cung cấp, chi phí, test

### Giao diện chung

```ts
export interface AlertProvider {
  readonly name: string;
  /** true: gửi lại cùng messageId thì nhà cung cấp tự bỏ tin trùng. */
  readonly deduplicates: boolean;
  send(message: AlertMessage, signal: AbortSignal): Promise<SendResult>;
}

export interface AlertMessage {
  messageId: string;
  to: string;
  /** Không truyền câu chữ: có nơi bắt gửi theo mẫu đã duyệt. */
  template: 'booking_waiting';
  params: { hotelCode: string; bookingCode: string; waitingSince: string };
}

export type SendResult =
  | { outcome: 'accepted'; providerMessageId?: string; costVnd?: number }
  // Chỉ dùng khi CHẮC CHẮN tin chưa được gửi.
  | { outcome: 'rejected'; code: string; retryable: boolean }
  | { outcome: 'unknown'; code: string };
```

- Ném lỗi được tính là `unknown`.
- Chọn bằng biến môi trường `ALERT_PROVIDER`, mặc định `none`: worker không chạy, đơn và nút nhận vẫn hoạt động. `fake` dùng cho dev và test, không gọi ra ngoài. Tên lạ thì coi như `none` và ghi cảnh báo.
- Số liệu chỉnh được: `ALERT_MAX_CONTACTS` (mặc định 2), `ALERT_DAILY_LIMIT` (mặc định 20, ghi đè từng khách sạn bằng `hotel_alert_settings.daily_limit`). Các hằng kỹ thuật (quét 5 giây, hạn chờ 5 giây, thử lại 3 lần, mất worker sau 30 giây, gửi song song tối đa 4 tin, chuẩn bị lỗi 5 lần thì `failed`) nằm trong `src/alert/alert.config.ts`. `fake` bị từ chối khi `NODE_ENV=production`.
- Một đơn hay một tin lỗi cố định không chặn worker: lập tin lỗi thì bỏ qua đơn đó (vòng sau xét lại), bước gửi vẫn chạy; chuẩn bị tin lỗi thì lùi `available_at`, tăng `prepare_failures`, quá ngưỡng thì `failed` với `prepare_failed` (chưa gọi nhà cung cấp). Đang tắt máy chủ thì không bắt đầu gửi tin mới.
- Code: `src/notification/escalation.worker.ts`, `src/alert/alert-provider.ts` (giao diện, mẫu tin), `src/alert/fake-alert.provider.ts`. Test: `test/escalation.e2e-spec.ts`.
- Nếu dùng cả Zalo và SMS: chỉ chuyển sang kênh thứ hai khi kênh đầu `rejected`, trên cùng một dòng tin. `unknown` thì không chuyển, để tránh nhận hai tin.

### Kiểm soát chi phí

- Chỉ nhắn cho đơn cần nhận và quá 60 giây chưa ai nhận. Mỗi đơn mỗi số tối đa một tin.
- Giới hạn số người nhận mỗi khách sạn và số tin mỗi ngày **[Q8]**. Khoá dòng `hotel_alert_settings` khi đếm, nên nhiều worker không vượt hạn mức. `accepted`, `sending` và `unknown` đều tính vào hạn mức.
- Chạm hạn mức thì ghi `skipped` (`error_code = 'daily_limit'`), và app báo cho quầy biết tin nhắn dự phòng đang tắt. Chuông vẫn reo. **Đã làm:** sau khi commit, worker gửi `alert.daily_limit_reached` qua kênh `/front-desk` cho khách sạn đó (chỉ là gõ cửa, không qua outbox); app Lễ tân tải lại và đọc `limitReached` của `GET /hotel/alert-settings` (cũng đọc ở mỗi lần tải lại, nên tin lỡ lúc mất kết nối vẫn hiện). Dòng báo tự tắt khi sang ngày mới hoặc nâng hạn mức. Mỗi tin bị bỏ gửi một tin báo; chưa gộp.
- Đo từ `booking_acks`: tỷ lệ đơn nhận trong 60 giây và số tin mỗi ngày. Tỷ lệ thấp thì sửa chuông hoặc FCM trước, không tăng hạn mức. **Đã làm:** `GET /hotel/ack-stats` (chủ, quản lý; tự chọn vì tài liệu chưa ghi), hiện ở màn Cài đặt app Lễ tân. Chi tiết ở docs/nghiep-vu-khach-san.md mục 8.

### Test

E2e với PostgreSQL thật và `FakeAlertProvider`. Không chờ 60 giây thật: test lùi `escalate_at` rồi gọi trực tiếp một vòng worker.

1. Hai người nhận cùng lúc: một người được ghi, một nhật ký, một sự kiện.
2. Nhận và huỷ cùng lúc, lặp nhiều lần: không deadlock, kết quả hợp lệ.
3. Chưa tới 60 giây, đã nhận, đã huỷ, đã hết hạn, đơn quầy tự tạo: không gửi.
4. Nhận sau khi lập tin nhưng trước khi gửi: `skipped`.
5. Hai worker chạy song song trên nhiều đơn: mỗi số nhận đúng một tin cho mỗi đơn.
6. Worker chết khi tin còn `pending`: worker khác gửi tiếp. Chết sau khi đã sang `sending`: thành `unknown`, không gửi lại.
7. Hết giờ chờ: `unknown`, không gọi lần hai. Từ chối tạm thời: thử lại đúng số lần.
8. Hai worker tranh tin cuối cùng của hạn mức: chỉ một tin đi.
9. Bật tính năng khi đang có đơn cũ: không gửi cho đơn cũ.
10. Đặt biệt danh lạ, gửi lỗi, rồi quét tin và log: không có biệt danh, không có số điện thoại.
11. Khách sạn khác và kế toán không nhận được đơn.

Nhà cung cấp thật: một bộ test chung chạy với máy chủ giả, cộng một lần gửi tay tới số của chủ dự án. CI không bao giờ gửi tin thật.

## 7. Chia PR

Số PR trong bảng là thứ tự của thiết kế; số GitHub ghi trong ngoặc.

| PR | Nội dung | Phụ thuộc | Model |
|---|---|---|---|
| 1 (**đã xong**, GitHub #18) | `needs_ack`, `booking_acks`, trigger, `POST /acknowledge`, trường `ack`, sự kiện, test 1–3, 11 | PR 13, PR 15 (Q1–Q4 đã chốt) | Opus |
| 2 (**đã xong**, GitHub #22; kênh WebSocket ở #21) | App Lễ tân: nối nút "Nhận đơn", tắt chuông máy khác, tải lại đơn đang chờ | PR 1 | Sonnet |
| 3 (**đã làm**, chờ chốt Q5) | Mã hoá cấp trường, `alert_contacts`, API quản lý số nhận tin | Q5 | Opus |
| 4 (**đã làm**, chờ chốt Q6–Q8) | `EscalationWorker`, `alert_messages`, hạn mức, `fake`; mặc định tắt. Test 4–10 | PR 1, PR 3, Q6–Q8 | Opus |
| 5 | Cắm nhà cung cấp thật, bật thử ở một khách sạn | PR 4, Q9, Q10 | Opus |

- API đặt phòng của app Khách phải đặt `needs_ack = true`: **đã xong** (GitHub #19, `POST /public/holds`).
- Xoay khoá (**đã làm**): thêm khoá mới với số lớn hơn vào `FIELD_ENCRYPTION_KEYS`, giữ khoá cũ, khởi động lại máy chủ, chạy `npm run alert:rekey` (`npm run alert:rekey -- --dry-run` để đếm trước, nhớ có `--`) tới khi báo xong, rồi mới bỏ khoá cũ. Lệnh chạy lại được nhiều lần; mỗi dòng ghi bằng một câu UPDATE riêng, chỉ ghi khi bản mã chưa bị đổi, dừng giữa chừng thì dòng chưa tới lượt vẫn đọc bằng khoá cũ. Không in số, bản mã hay khoá; dòng không giải mã được thì in id và trả mã lỗi.
- FCM là việc riêng, nên xong **trước PR 5**: thiếu FCM thì SMS phải gánh thay và tốn tiền. **Đã làm** (nhánh `tu-dong/fcm-bao-don`), chờ chủ dự án tạo Firebase project (docs/huong-dan-firebase.md):
  - Bảng `device_tokens` gắn token với **phiên đăng nhập**; `PUT /device-tokens/current` `{ token, platform }` và `DELETE /device-tokens/current`, quyền `operateBookings`, trả `204`.
  - Gửi qua FCM HTTP v1 (tự ký JWT, không thêm thư viện) ngay sau WebSocket, chỉ cho `booking.confirmed` có `booking_acks.status = 'waiting'` và mới hơn 10 phút. Không chờ; lỗi tạm (mạng, 5xx, access token vừa hết hiệu lực) thì thử lại tối đa 2 lần trong hạn 10 giây, vẫn lỗi thì bỏ qua (không làm outbox gửi lại). Tin chỉ có `type = booking.new` và `bookingId`.
  - Token FCM báo hỏng (`UNREGISTERED`) thì xoá; `SENDER_ID_MISMATCH` thì giữ, vì thường do máy chủ đặt nhầm khoá của dự án Firebase khác; token của phiên đã thu hồi hoặc hết hạn bị dọn mỗi lần gửi.
  - Thiếu `FCM_SERVICE_ACCOUNT_FILE` (máy chủ) hoặc `google-services.json` (app) thì tắt êm.
  - Code: `backend/src/push/`, `apps/partner_app/lib/push/`. Test: `backend/test/push.e2e-spec.ts`, `src/push/fcm.client.spec.ts`, `apps/partner_app/test/push_service_test.dart`.

## 8. Câu hỏi cho chủ dự án

| # | Câu hỏi | Đề xuất hoặc quyết định |
|---|---|---|
| Q1 | 60 giây tính từ lúc khách giữ chỗ hay lúc đơn được xác nhận? | **Đã chốt 14/12/2026.** **Lúc xác nhận.** Giữ chỗ có thể bỏ giữa chừng trong 10 phút, báo lúc đó dễ tốn tin vô ích |
| Q2 | Ai được bấm "Nhận đơn"? | **Đã chốt 14/12/2026.** **Chủ, quản lý, lễ tân.** Giống quyền thao tác booking đã chốt |
| Q3 | Lễ tân xếp phòng hoặc cho khách nhận phòng mà chưa bấm, có tính là đã nhận không? | **Đã chốt 14/12/2026.** **Có**, vì họ đang xử lý đơn đó |
| Q4 | Nhắn tin rồi vẫn không ai nhận thì sao? Khách có thấy "khách sạn đã nhận đơn" không? | **Đã chốt 14/12/2026.** **Đơn vẫn có hiệu lực, không tự huỷ, không nhắn thêm.** Ở bản đầu chưa hiện cho khách, để khách không lo khi quầy bận |
| Q5 | Ai được thêm, xoá số nhận tin? | **Chủ và quản lý**, có ghi nhật ký |
| Q6 | Hệ thống ngừng lâu rồi chạy lại, có nhắn cho đơn cũ chưa nhận không? | **Có, nếu chưa quá giờ ra của đơn.** Vẫn theo hạn mức ngày |
| Q7 | Nội dung tin như mục 5 được không? Có muốn bỏ mã khách sạn không? | **Dùng mẫu ở mục 5.** Giữ mã khách sạn để chủ có nhiều khách sạn biết đơn ở đâu |
| Q8 | Mỗi khách sạn mấy số nhận tin, tối đa bao nhiêu tin một ngày? | **2 số** (điện thoại quầy và một quản lý), **20 tin/ngày**, chỉnh được theo khách sạn. 20 là số khởi điểm, xem lại sau 2 tuần chạy thật |
| Q9 | Dùng SMS, Zalo hay cả hai? Nhà cung cấp nào? | **Chọn một kênh cho bản đầu**, sau khi có báo giá. Hỏi từng nơi: giá mỗi tin, phí duy trì, thời gian duyệt mẫu tin và tên người gửi, tốc độ tới máy, có chống trùng theo mã tin và báo đã nhận không |
| Q10 | Ai trả tiền tin nhắn, nền tảng hay khách sạn? | **Nền tảng trả trong giai đoạn chạy thử**, có ghi chi phí từng khách sạn để quyết sau |
| Q11 | Đơn từ G2J, EZ… sau này tự đổ về thì có cần nhận đơn không? | **Có**, vì không phải nhân viên nhập. Nhân viên gõ tay như hiện nay thì không. Chưa chặn PR nào |
