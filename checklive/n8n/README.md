# CheckLive bản n8n + Supabase (dùng Postgres node — không cần VPS)

Bạn **không cần VPS** nếu đã có **n8n** (chạy 24/7 ở đâu cũng được — n8n Cloud hoặc n8n tự dựng) và **Supabase**. Bản này dùng đúng **credential Postgres/Supabase bạn đã lưu trong n8n** — không cần nhập Supabase URL hay service_role key ở đâu cả; mọi thứ đi qua node **Postgres → Execute Query**.

| Thành phần | Vai trò |
| --- | --- |
| **n8n** (node Postgres + HTTP Request + Code) | “Máy chủ” chạy theo lịch: **mỗi 1 phút** dò **Facebook / Instagram / TikTok** (chọn endpoint theo cột `platform`), so trạng thái, gửi Telegram. Kiêm luôn bot Telegram cho khách (`/start`, `/add` — dò trạng thái ngay khi thêm link, nhận cả link IG/TikTok) và **webhook cho trang web tĩnh** (`checklive-web-api.json` — trang không giữ khoá Supabase). |
| **Supabase** (qua Postgres node) | Lưu cấu hình (`checklive_settings`), danh sách nick (`checklive_targets`), người nhận khách (`checklive_subscribers`). |
| **Cookie Facebook** | Nằm trong bảng `checklive_settings` (khoá `fb_cookie`) — không nằm trong workflow. |
| **Bot Telegram** | Gửi cảnh báo cho **chủ nick + admin**; khách dùng bot để tự đăng ký UID và thêm link kèm ghi chú; `/list` `/tim` chỉ thấy link của đúng UID người hỏi. |
| **Webhook cho web tĩnh** | `checklive-web-api.json`: trang web gọi 1 địa chỉ webhook n8n (không có khoá Supabase trong trang); node Postgres đã liên kết Supabase chỉ trả dữ liệu theo đúng UID Telegram người xem. |

Trang web tĩnh CheckLive nằm ở [`../site/`](../site/README.md) — **không cần điền Supabase URL/anon key vào trang**. Trang chỉ gọi webhook của workflow `checklive-web-api.json`; nhờ vậy khoá CSDL không bao giờ xuất hiện ở trình duyệt.

```
                 ┌──────────────── n8n (chạy 24/7) ────────────────┐
 Mỗi 1 phút  ──► │ Postgres: đọc settings + subscribers + targets  │
                 │ → dò mbasic.facebook.com (UA app FB + cookie)   │
                 │ → fb://profile/?id=… = LIVE, fb://feed/ = DIE   │
                 │ → Postgres: upsert trạng thái vào targets       │
                 │ → nếu đổi trạng thái: gửi Telegram chủ nick + admin│
                 └─────────────────────────────────────────────────┘
 Trang web tĩnh: POST /webhook/checklive-web (op=targets|action|join)
                 → Postgres (credential đã liên kết) → chỉ trả dữ liệu của đúng UID
 Khách nhắn bot: /start → Postgres upsert chat_id vào checklive_subscribers
                 /add <link> <ghi chú> (cách ra, không cần |) → Postgres insert checklive_targets (owner_uid = người gửi)
                 Bấm nút trên tin cảnh báo / tin /list (mọi người dùng): ⚡ Kiểm tra ngay / ⏸ Tạm dừng / 🔗 Mở link / 🗑 Xóa theo dõi (có xác nhận) / 🌐 Mở trên web
```

## 1. Chuẩn bị (một lần)

1. **Supabase**: chạy [`supabase-n8n-schema.sql`](supabase-n8n-schema.sql) trong **SQL Editor** của **đúng project** mà credential Postgres trong n8n đang trỏ tới. File tạo 3 bảng `checklive_settings`, `checklive_targets`, `checklive_subscribers` (bật RLS, chỉ `service_role` / user `postgres` đọc ghi), trigger `updated_at` và các khoá cấu hình mặc định.
2. **Điền cấu hình** vào bảng `checklive_settings` (Table Editor hoặc SQL Editor):
   ```sql
   update public.checklive_settings set value = 'c_user=1000...; xs=5%3A...; datr=...; ...' where key = 'fb_cookie';
   update public.checklive_settings set value = '8230853142:AA...' where key = 'telegram_bot_token';
   update public.checklive_settings set value = '5947873490' where key = 'telegram_chat_id';
   ```
   - `fb_cookie`: dán nguyên header Cookie của một phiên Facebook đã đăng nhập (phải có `c_user` và `xs`). Nên dùng **tài khoản phụ**.
   - `telegram_bot_token`: token bot lấy từ **@BotFather** (cùng bot với bản web nếu đã dùng).
   - `telegram_chat_id`: chat ID Telegram của **admin** (nhắn `/start` cho bot rồi xem `https://api.telegram.org/bot<TOKEN>/getUpdates` → `message.chat.id`).
   - Các khoá `notify_enabled`, `notify_die`, `notify_recover`, `notify_telegram` (giá trị `'1'`/`'0'`): bật/tắt cảnh báo.
   - (Tuỳ chọn) `onesignal_app_id`, `onesignal_api_key`, `site_url`: bật thông báo đẩy OneSignal cho trang web tĩnh — xem [`../site/README.md`](../site/README.md). Chạy `supabase-n8n-schema.sql` bản mới hoặc tự `insert` 3 khoá này vào `checklive_settings`.
   - **Quan trọng — tách dữ liệu theo UID Telegram:** chạy `site/supabase-public-read.sql` (hoặc ít nhất phần thêm cột `owner_uid` + backfill trong `n8n/supabase-n8n-schema.sql`) để bảng `checklive_targets` có cột `owner_uid`; nick cũ chưa có chủ được gán cho UID admin trong `telegram_chat_id`. Từ bản này mỗi nick thuộc đúng 1 UID Telegram; người dùng chỉ thấy/thao tác được nick của UID mình.
3. **Kiểm tra credential Postgres trong n8n**: credential đó phải kết nối tới **Postgres của Supabase** (host `db.<project-ref>.supabase.co:5432` hoặc pooler `aws-0-...pooler.supabase.com:6543`, user `postgres.<project-ref>` / `postgres`, database `postgres`). Cách kiểm tra nhanh: trong n8n tạo thử node Postgres → Execute Query → `select count(*) from public.checklive_settings;` → chạy được là đúng project.

## 2. Workflow quét & cảnh báo — `checklive-check-alerts.json`

Workflow gồm 18 node: 2 trigger (chạy tay + lịch mỗi 1 phút), **3 node Postgres** (`Lấy cấu hình và người nhận`, `Lấy danh sách nick`, `Lưu trạng thái`), 4 node HTTP (`Dò Facebook`, `Lấy tên FB`, `Gửi Telegram`, `Gửi OneSignal`), 1 node vòng lặp (`Lặp từng nick` — Split in Batches), còn lại là Code. Trong vòng lặp, mỗi nick đi qua `Bắt đầu dò → Dò Facebook → Ghi thời gian → Lấy tên FB → Nhận tên` rồi mới về `Lặp từng nick`; hết vòng lặp mới sang `Phân loại`. Sau `Chuẩn bị gửi` có 2 nhánh: `Tạo tin nhắn → Gửi Telegram` và `Chuẩn bị OneSignal → Gửi OneSignal` (đẩy thông báo về trang web tĩnh, tuỳ chọn).

1. Trong n8n: **Workflows → Create Workflow → ⋯ → Import from File** → chọn `checklive-check-alerts.json`.
2. Mở lần lượt **3 node Postgres** và chọn credential Postgres/Supabase đã lưu của bạn:
   - **Lấy cấu hình và người nhận** — một câu SQL trả về `cfg` (toàn bộ `checklive_settings`) và `subscribers` (UID Telegram của khách đã `/start`).
   - **Lấy danh sách nick** — đọc `checklive_targets` (kèm `md5(url) AS url_key` cho nút inline).
   - **Lưu trạng thái** — upsert từng nick vào `checklive_targets` (Query Parameters `={{ JSON.stringify([$json.updated]) }}`, Query Batching = *Independent* để mỗi nick một lệnh) — lưu cả `display_name`, `fb_uid`, `name_checked_at` vừa lấy trong vòng lặp.
3. Bấm **Execute workflow** để chạy thử ngay (không cần chờ lịch). Xem từng node xanh; bảng `checklive_targets` được cập nhật `status`, `last_outcome`, `last_checked_at`, `fb_uid`, `last_detail`… và Telegram admin nhận cảnh báo nếu trạng thái đổi.
4. Bật công tắc **Active** (góc trên phải). Workflow tự chạy **mỗi 1 phút** (đổi ở node **Mỗi 1 phút** — nếu theo dõi rất nhiều nick hoặc bị Facebook chặn tần suất, tăng lên 2–5 phút; n8n Cloud thường chạy lệch vài giây khi nhiều job).

Chưa có nick nào? Thêm thử bằng SQL hoặc dùng bot ở mục 3:

```sql
insert into public.checklive_targets (url, owner_uid, original_url, handle, kind, created_at)
values ('https://www.facebook.com/phan.thao.huyen.973679', '5947873490', 'https://www.facebook.com/phan.thao.huyen.973679/', 'phan.thao.huyen.973679', 'username', extract(epoch from now()))
on conflict (url) do nothing;
-- owner_uid = UID Telegram của người sở hữu nick (thay 5947873490 bằng UID thật).
```

### Cách workflow quyết định LIVE / DIE / cảnh báo

- Workflow dùng node **Lặp từng nick** (mỗi lần 1 nick) để đo thời gian dò riêng của từng nick (lưu nội bộ ở `last_latency_ms`); tổng thời gian cả lượt tính từ lúc `Chuẩn bị kiểm tra` tới lúc `Phân loại`. **Lưu ý:** `last_latency_ms` chỉ là thời gian webhook dò nick chạy, **không** dùng để hiển thị “Thời gian xử lý”. “Thời gian xử lý” hiển thị trên web và trong tin cảnh báo = **từ lúc thêm nick (`created_at`) đến lúc chuyển đổi trạng thái (`last_changed_at`)**.
- Với mỗi nick **Facebook**: gọi `https://mbasic.facebook.com/<username|profile.php?id=…>` bằng **User-Agent ứng dụng Facebook (iOS)**, **không theo redirect**. Với **Instagram**: gọi trang hồ sơ `https://www.instagram.com/<username>/` bằng UA crawler `facebookexternalhit/1.1` — trang có `og:title` chứa `@username` hoặc JSON `username` khớp → LIVE (lấy `full_name` → tên, `profile_pic_url`/`og:image` → avatar, `pk` → UID); trang rỗng tiêu đề `Instagram`/404 → DIE; còn lại unknown/error. Với **TikTok**: gọi `https://www.tiktok.com/oembed?url=https://www.tiktok.com/@<username>` — 200 + `author_name` khớp → LIVE; 400/404 báo không tồn tại → DIE; còn lại unknown/error; tên/avatar lấy từ trang hồ sơ TikTok (UA crawler, `og:title`/`og:image` 720×720). Nick dạng `profile.php?id=…` dò **không kèm cookie** (vì mbasic + cookie trả trang “Bạn tạm thời bị chặn” HTTP 200); nick username dò kèm cookie:
  - redirect `fb://profile/?id=<UID>` (hoặc `fb://page/…`) → **LIVE**, lưu thêm `fb_uid`.
  - redirect `https://…/profile.php?id=<UID>`, `https://…/people/<tên>/<UID>`, `https://…/<username>` → **LIVE** (Facebook có lúc trả Location https thay vì `fb://`), lưu `fb_uid` nếu có.
  - redirect `fb://feed/…` → **DIE** (không tìm thấy hồ sơ).
  - redirect login → lỗi *cookie hết hạn*; `/checkpoint` → lỗi checkpoint; HTTP 404/410 → DIE; lỗi mạng / HTTP 429 / 5xx → **error** (giữ nguyên trạng thái cũ).
  - trường hợp khác (kể cả HTTP 200) → **unknown** (giữ nguyên trạng thái cũ).
- Chỉ `LIVE`/`DIE` mới đổi trạng thái và mới cảnh báo. `unknown`/`error` không bao giờ làm nick “die” oan.
- **DIE**: cảnh báo khi `last_notified_status` chưa phải `die`. **LIVE trở lại**: cảnh báo khi `last_notified_status` là `die`. Mỗi lần đổi trạng thái chỉ báo **đúng 1 lần**, không lặp ở các lượt quét sau.
- Người nhận khi cảnh báo: **chủ nick** (`owner_uid` của nick) **+ admin** `telegram_chat_id` (nếu `notify_telegram='1'`) — **không** phát cho toàn bộ `checklive_subscribers` nữa, nên người khác không nhận được thông tin nick không thuộc UID mình. Nếu không có người nhận hợp lệ (thiếu token/UID) thì không đánh dấu đã báo DIE (để khi nick sống lại không sinh cảnh báo “LIVE trở lại” rác).
- Tin cảnh báo Telegram **gọn** (đã bỏ `Trước → Nay`, `Chi tiết`, `Link`, `Tổng thời gian xử lý`…); khi đổi trạng thái sẽ có thêm **thời gian LIVE→DIE / DIE→LIVE** (mốc chuyển + thời gian đã ở trạng thái trước) và **Thời gian xử lý** (từ lúc thêm nick `created_at` đến lúc chuyển đổi trạng thái `last_changed_at`, không phải thời gian webhook chạy):
  ```
  🔴 CheckLive FB — NICK ĐÃ DIE
  👤 Tên FB: Ngô Tuyết Kha
  🆔 UID FB: 100010131311711
  📌 Trạng thái: DIE
  🕒 Ngày giờ gửi: 01:45:30 31/12/2026 (giờ VN)
  🔄 LIVE → DIE: 01:45:30 31/12/2026 (giờ VN)
  ⏱️ Thời gian LIVE → DIE: 2 ngày 5 giờ 10 phút (LIVE từ 20:35:12 29/12/2026)
  ⚡ Thời gian xử lý: 2 ngày 5 giờ 10 phút (từ lúc thêm 20:35:12 29/12/2026)
  📝 Ghi chú: khách VIP
  ```
  Khi nick sống lại: `🔄 DIE → LIVE: <giờ>` + `⏱️ Thời gian DIE → LIVE: 2 giờ 5 phút (DIE từ <giờ>)`.
  (dòng `Thời gian LIVE→DIE/DIE→LIVE` chỉ có khi biết mốc trạng thái trước — nick vừa thêm lần đầu chưa có; dòng `Ghi chú` chỉ có khi nick có ghi chú.)
- **Nick DIE thì không có tên/UID — đúng như Facebook**: nick đã die/bị khoá/xoá thì `mbasic` trả `fb://feed/` (không có UID) và trang cá nhân không còn tên. Bot vẫn thêm vào bảng theo dõi, trả lời `Trạng thái: DIE`, `Tên FB: @username (nick đang DIE — chưa lấy được tên)`, `UID FB: Chưa xác định (nick đang DIE)`; **không tải trang lấy tên khi nick DIE**. Với link share mà Location vẫn kịp cho `profile.php?id=<UID>` thì UID đó vẫn được lưu (dòng UID hiện số thật). Cảnh báo DIE dùng `@handle (chưa lấy được tên)` thay tên và `UID FB: Chưa xác định` nếu chưa biết.
- **Khi nick DIE → LIVE trở lại**: workflow quét (mỗi 1 phút) dò `fb://profile/?id=<UID>` → có UID thật; **ngay trong vòng lặp đó** nó tải trang lấy tên (vì nick đã LIVE) **trước khi soạn cảnh báo** → tin `NICK ĐÃ LIVE TRỞ LẠI` có sẵn **Tên FB thật + UID FB thật** (không còn `@handle`/`Chưa xác định`), kèm `DIE → LIVE` + thời gian đã DIE + thời gian xử lý; `display_name`, `fb_uid`, `name_checked_at` được lưu vào `checklive_targets`.
- **Thông báo đẩy OneSignal cho trang web tĩnh (tuỳ chọn)**: nếu trong `checklive_settings` có `onesignal_app_id` + `onesignal_api_key` (App API Key của OneSignal) thì mỗi cảnh báo còn được gửi 1 push **chỉ tới đúng chủ nick** qua `include_aliases: { external_id: [owner_uid] }` tại `https://api.onesignal.com/notifications` (header `Authorization: Key <App API Key>`); trang web gọi `OneSignal.login(uid)` để gắn thiết bị với UID Telegram. Không còn phát cho tất cả người đăng ký. Tiêu đề `🔴 CheckLive — NICK ĐÃ DIE` / `🟢 CheckLive — NICK ĐÃ LIVE TRỞ LẠI`, nội dung `Tên FB (UID …) · DIE/LIVE · giờ VN · ghi chú`, và **link mở nhanh** `url`: nếu có `site_url` (vd `https://user.github.io/checklive`) thì là `site_url/?nick=<link Facebook>` (mở trang tĩnh, tự tô sáng nick), nếu không có `site_url` thì dùng thẳng link Facebook. Chưa điền 2 khoá OneSignal → node `Chuẩn bị OneSignal` trả rỗng, bỏ qua; lỗi OneSignal không làm ảnh hưởng Telegram (`neverError` + `Continue`). Trang web tĩnh + hướng dẫn OneSignal nằm ở thư mục [`../site/`](../site/README.md).
- **Lấy tên + ảnh đại diện FB (trong vòng lặp)**: node `Ghi thời gian` đặt `name_url` khi kết quả dò là LIVE và (nick chưa có `display_name` / `avatar_url`, hoặc đã quá 6 giờ kể từ lần tải trang trước để **làm mới avatar** vì link ảnh Facebook có hạn; nếu còn thiếu thì thử lại sau 5 phút); node `Lấy tên FB` tải `https://www.facebook.com/<username|profile.php?id=…>` kèm `fb_cookie` + header trình duyệt (không cần thì gọi `robots.txt` cho nhẹ), node `Nhận tên` trích tên theo cùng quy tắc bản web: `<span class="x1lliihq">Tên<!-- -->`, dự phòng `aria-label`, rồi `og:title` / `twitter:title` / `<title>` (cho trang công khai chưa đăng nhập, vd `facebook.com/lamnamphuoc95` → **Lâm Nam Phước**), lọc nhãn giao diện + tiêu đề chặn/đăng nhập; đồng thời trích **ảnh đại diện** từ `profile_picture` (JSON) hoặc `og:image` / `twitter:image`, lưu vào `avatar_url` (dùng cho web, cảnh báo Telegram và bot `/add`). Lỗi tải trang không làm hỏng lượt quét (`neverError` + `Continue`).
- **Nút inline trên tin cảnh báo — đầy đủ cho MỌI người dùng (cả chủ nick thường, không chỉ admin)** — 3 hàng nút:
  - Hàng 1: `⚡ Kiểm tra ngay` · `⏸ Tạm dừng` / `▶️ Tiếp tục`
  - Hàng 2: `🔗 Mở link` (mở thẳng link Facebook/Instagram/TikTok của nick) · `🗑 Xóa theo dõi`
  - Hàng 3: `🌐 Mở trên web` (mở trang CheckLive đúng nick) · `📋 Danh sách` (mở `/list` ngay trong chat)
  - Bản gửi cho admin có thêm hàng `➕ Thêm theo dõi tiếp` để thêm lại/bật lại theo dõi nick.
  - `⚡ Kiểm tra ngay` → đặt `force_check_at` để lượt quét tới ưu tiên kiểm tra nick này (≤ ~1 phút).
  - `⏸ Tạm dừng` / `▶️ Tiếp tục` → đặt `paused = true/false` và đổi nút tương ứng ngay trên tin nhắn.
  - `🔗 Mở link` → nút URL mở trực tiếp link gốc của nick.
  - `🗑 Xóa theo dõi` → hiện bước xác nhận `✅ Xác nhận xóa` / `❌ Hủy` (bấm nhầm không mất nick); xác nhận mới xoá khỏi `checklive_targets`. Sau khi xoá còn nút `➕ Thêm theo dõi tiếp` + `📋 Danh sách`.
  - `🌐 Mở trên web` → mở `https://huithienthanh.vercel.app/checklive/?nick=<link nick>` để xem lịch sử, giờ yên tĩnh, cảnh báo riêng từng nick…
  - `📋 Danh sách` → gửi lại `/list` (kèm nút cho từng nick).
  - `➕ Thêm theo dõi tiếp` → **thêm lại nick vào bảng theo dõi / bật lại theo dõi**: nếu nick còn trong bảng (đang tạm dừng) thì `paused = false`; nếu đã bị xoá thì bot dựng lại thông tin từ chính tin cảnh báo / bảng điều khiển (`🔗 Link`, `Tên FB|Instagram|TikTok`, `UID …`, `Ghi chú`) rồi `INSERT` lại đúng nền tảng (trạng thái `pending`, lượt quét kế tiếp ≤1 phút sẽ kiểm tra và cảnh báo lại nếu cần). Nếu không đủ thông tin, bot trả lời “Không đủ thông tin để thêm lại — hãy gửi /add <link>”.
  - Nút dùng `md5(url)` (do `Lấy danh sách nick` tính bằng `md5(url) AS url_key`) nên không cần đổi cấu trúc bảng; bot xử lý `callback_query` (Telegram Trigger bật nhận `callback_query`), kiểm tra quyền chủ nick/admin ở cả code lẫn SQL (`owner_uid = actor_uid OR is_admin`) rồi trả lời `answerCallbackQuery` + sửa nút bằng `editMessageReplyMarkup`.
  - Tin `/add` cũng có đủ bộ nút trên (⚡ Kiểm tra ngay / ⏸ Tạm dừng / 🔗 Mở link / 🗑 Xóa theo dõi / 🌐 Mở trên web / 📋 Danh sách). Tin cảnh báo cũ gửi trước khi import bản này sẽ không tự có nút; tin mới mới có.

## 3. Workflow bot Telegram cho khách — `checklive-telegram-bot.json`

Workflow 23 node. Nhánh chính: **Telegram Trigger** (nhận `message` + `callback_query`) → Code `Phân tích lệnh` → HTTP `Dò link share` → Code `Áp dụng kết quả share` → Code `Chuẩn bị dò UID` → HTTP `Dò UID & trạng thái` → Code `Điền UID & trạng thái` → Postgres `Lấy bot token` (lấy `telegram_bot_token`, `fb_cookie`, `telegram_chat_id`, `site_url` + `checklive_targets` tối đa 2000 dòng vào `targets`, **có `owner_uid`**; lệnh `/list`/`/tim` lọc đúng `owner_uid = chat_id` người gửi) → Code `Chuẩn bị lấy tên` (dựng bàn phím inline cho `/start`, `/list`, `/add`, bảng điều khiển nick `view:<key>` và menu) → HTTP `Lấy tên FB` → Code `Ghép tên và trả lời` → Code `Chuẩn bị gửi trả lời` → HTTP `Gửi trả lời` → Code `Chuẩn bị ghi Supabase` → Postgres `Lưu người nhận` → Code `Chỉ lệnh thêm link` → Postgres `Lưu link mới`. Nhánh phụ từ `Ghép tên và trả lời` (chỉ chạy khi bấm nút inline): Code `Chuẩn bị thao tác nút` → Postgres `Thực hiện thao tác nút` → Code `Chốt thao tác nút` (dựng bàn phím mới + câu xác nhận) → HTTP `Báo nhận nút` (`answerCallbackQuery`) → IF `Cần sửa nút?` → HTTP `Cập nhật nút` (`editMessageReplyMarkup`).

| Lệnh trong Telegram | Tác dụng |
| --- | --- |
| `/start` | Đăng ký chat này vào `checklive_subscribers` (verified = true) → UID (chat id) của bạn dùng để xem danh sách theo dõi riêng, nhận cảnh báo cho nick thuộc UID mình và nhận thông báo trên trang web; bot trả lời kèm UID và menu nút `📋 Danh sách` / `🌐 Mở web` / `📖 Hướng dẫn` / `💬 Admin` |
| `/add <link> <ghi chú>` | Trả lời kèm **ảnh đại diện** (gửi dạng ảnh `sendPhoto` kèm nội dung, lưu `avatar_url` vào bảng) nếu lấy được. Ghi chú **viết cách ra sau link** (dấu cách, không cần `|`); vẫn chấp nhận dạng cũ `/add <link> \| <ghi chú>` nếu lỡ gõ `|` ở đầu ghi chú. Thêm link vào `checklive_targets` (trạng thái `pending`, ghi chú tuỳ chọn tối đa 300 ký tự); hỗ trợ `facebook.com/username`, `profile.php?id=…`, `/people/…/<id>`, `/pages/…/<id>`, `fb.com/…`, username trần hoặc ID số; **hỗ trợ cả link chia sẻ rút gọn `facebook.com/share/<mã>`** (kể cả `?mibextid=…`): bot gọi `mbasic.facebook.com/share/<mã>` bằng User-Agent app Facebook, không theo redirect — nhận `fb://profile/?id=<UID>` **hoặc** Location `https://…/profile.php?id=<UID>` / `https://…/<username>` thì thêm hồ sơ/username tương ứng kèm ghi chú, nếu là bài viết/reel/video hoặc mã hỏng thì báo không mở được kèm hướng dẫn; link đã có thì giữ nguyên (không ghi đè trạng thái). **Dò UID + trạng thái ngay:** bot gọi `mbasic.facebook.com/<username|profile.php?id=…>` (User-Agent app Facebook, **không cookie**, không theo redirect): `fb://profile/?id=<UID>` → điền `fb_uid` + trả lời **LIVE**; `fb://feed/` → **DIE**; Location `https://…/profile.php?id=<UID>` hoặc `https://…/<username>` → **LIVE** (+ UID nếu có). Bot cũng tải trang cá nhân (cookie + header trình duyệt) để lấy **tên FB**, rồi trả lời dạng: `✅ Đã thêm vào danh sách theo dõi` / `Tên FB: …` / `UID FB: …` / `Trạng thái: LIVE` (hoặc `DIE`, `Đang chờ kiểm tra` nếu không dò được) / `Ghi chú: …` (nếu có) / `Ngày giờ gửi: HH:MM:SS dd/mm/yyyy (giờ VN)` |
| `/list` (hoặc `/ds`, `/links`, `/all`, `/danhsach`) | Trả lời ngay trong chat Telegram của **người gửi**: chỉ các link **thuộc đúng UID người gửi** (`owner_uid`) kèm trạng thái `LIVE` / `DIE` / `ĐANG CHỜ` / `TẠM DỪNG (LIVE)`…, tên FB, UID, link, ghi chú, giờ đổi trạng thái; cuối tin có tổng số theo từng trạng thái. Danh sách dài tự chia thành nhiều tin ≤ 3500 ký tự. Kèm **nút inline đánh số từng nick** (tối đa 20 nick đầu, mỗi hàng 2 nút) — bấm vào mở **bảng điều khiển nick** với đủ nút ⚡ Kiểm tra ngay / ⏸ Tạm dừng / 🔗 Mở link / 🗑 Xóa theo dõi / 🌐 Mở trên web / 📋 Danh sách; thêm nút `📖 Hướng dẫn thêm link`. |
| `/list <từ khoá>` hoặc `/tim <từ khoá>` | Tìm trong các link **của chính UID người gửi** theo tên FB, username, UID, link, ghi chú, trạng thái (không phân biệt hoa thường) và trả lời trong chat người gửi. Ví dụ: `/list khách VIP`, `/tim 100003243936400`, `/tim die`. |
| `/help` hoặc tin khác | Gửi hướng dẫn sử dụng |

Ví dụ `/list` (gửi trong chat Telegram, bot trả lời riêng cho người gửi):

```
📋 Danh sách theo dõi — 4 link
━━━━━━━━━━━━━━━
1️⃣ 🟢 LIVE — Lâm Nam Phước (@lamnamphuoc95)
🆔 UID: 100003243936400
🔗 https://www.facebook.com/lamnamphuoc95
📝 Ghi chú: khách VIP
🕒 Đổi trạng thái: 00:00 31/12/2026

2️⃣ 🔴 DIE — Huy Phương
🆔 UID: 61591197876338
🔗 https://www.facebook.com/profile.php?id=61591197876338
🕒 Đổi trạng thái: 21:13 30/12/2026

3️⃣ ⏸ TẠM DỪNG (🟢 LIVE) — Ngô Tuyết Kha (@tuyet.kha.54738)
🆔 UID: 100010131311711
🔗 https://www.facebook.com/tuyet.kha.54738
📝 Ghi chú: tạm dừng tháng 1

4️⃣ ⏳ ĐANG CHỜ — @abc.user
🔗 https://www.facebook.com/abc.user
━━━━━━━━━━━━━━━
📊 Tổng: 4 link · 🟢 1 LIVE · 🔴 1 DIE · ⏳ 1 đang chờ · ⏸ 1 tạm dừng
```

Mỗi mục một hàng riêng, có icon (🟢 LIVE, 🔴 DIE, ⏳ ĐANG CHỜ, ⏸ TẠM DỪNG, 👤/🆔/🔗/📝/🕒), mục nào không có ghi chú/giờ đổi trạng thái/UID thì bỏ dòng đó cho gọn. **Bot chỉ trả lời đúng Telegram của người gửi lệnh** (lấy `from.id` — kể cả khi bot được nhắn trong nhóm thì vẫn trả lời riêng cho người đó), không gửi cho subscriber khác.

Ví dụ: `/add https://www.facebook.com/share/1AYyUJ7SUP/?mibextid=wwXIfr` (link share → `lamnamphuoc95`, UID `100003243936400`) — bot trả lời ngay:

```
✅ Đã thêm vào danh sách theo dõi
👤 Tên FB: Lâm Nam Phước
🆔 UID FB: 100003243936400
📌 Trạng thái: LIVE
🕒 Ngày giờ gửi: 14:50:12 31/12/2026 (giờ VN)
```

- **Ghi chú**: `/add https://www.facebook.com/ten.nick khách VIP tháng 1` → mọi chữ sau link (cách ra) là ghi chú (tối đa 300 ký tự), hiện thành dòng `Ghi chú: khách VIP tháng 1`. Không cần dấu `|`.
- **Nút inline trên tin `/add` (mọi người dùng, không chỉ admin)**: `⚡ Kiểm tra ngay`, `⏸ Tạm dừng`, `🔗 Mở link`, `🗑 Xóa theo dõi` (có bước xác nhận), `🌐 Mở trên web`, `📋 Danh sách` — bấm là bot kiểm tra ngay / tạm dừng / mở link / xoá nick khỏi `checklive_targets` ngay, rồi trả lời xác nhận + đổi nút tại chỗ. Tin **cảnh báo đổi trạng thái** cũng có đủ bộ nút này cho cả chủ nick thường; bản admin có thêm `➕ Thêm theo dõi tiếp` (thêm lại nick nếu đã xoá / bật lại theo dõi nếu đang tạm dừng).
- **Xem danh sách / tìm link**: gõ `/list` để xem **các link thuộc đúng UID Telegram của bạn** + trạng thái, hoặc `/list <từ khoá>` / `/tim <từ khoá>` để tìm theo tên, UID, link, ghi chú, trạng thái. Bot trả lời trong chat của người gửi kèm nút đánh số từng nick để mở bảng điều khiển; dữ liệu lấy từ `checklive_targets` qua node `Lấy bot token` (đã kèm `owner_uid`) và lọc `owner_uid = chat_id` — người khác không thấy link của bạn. `/add` cũng gán `owner_uid` = UID người gửi. Bấm `📖 Hướng dẫn thêm link` trên tin `/list` để xem hướng dẫn / quay lại menu.
Ví dụ nick đang **DIE** (`/add https://facebook.com/khong.ton.tai.999`):

```
✅ Đã thêm vào danh sách theo dõi
👤 Tên FB: @khong.ton.tai.999 (nick đang DIE — chưa lấy được tên)
🆔 UID FB: Chưa xác định (nick đang DIE)
📌 Trạng thái: DIE
🕒 Ngày giờ gửi: 14:50:12 31/12/2026 (giờ VN)
```

- **Nick DIE**: Facebook không trả tên/UID cho nick đã die/bị khoá → bot ghi rõ “nick đang DIE — chưa lấy được tên” + “Chưa xác định (nick đang DIE)”, **không tải trang lấy tên** (vô ích). Link share mà vẫn kịp có `profile.php?id=<UID>` thì UID vẫn được giữ và hiện số thật. Khi nick **LIVE trở lại**, workflow quét (mỗi 1 phút) tự lấy UID + tên và gửi cảnh báo `🟢 NICK ĐÃ LIVE TRỞ LẠI` kèm Tên FB + UID thật + `DIE → LIVE` + thời gian đã DIE.
- **UID**: nick dạng username được dò UID ngay khi `/add` (kể cả sau khi link share phân giải ra username) → dòng `UID FB` có số thật, không còn “Chưa xác định” với nick còn sống. Chỉ khi Facebook không trả `fb://profile/?id=…` (nick không tồn tại/đã khoá, hoặc bị chặn tạm) mới ghi `Chưa xác định`.
- **Trạng thái ngay**: bot dò LIVE/DIE ngay lúc `/add`; DB vẫn ghi `pending` để workflow quét (mỗi 1 phút) chốt trạng thái chính thức và gửi cảnh báo DIE (nếu có) — cảnh báo tới sau tối đa ~1 phút.
- **Tên FB**: như mục 2 (đọc `<span class="x1lliihq">`, dự phòng `og:title` / `twitter:title` / `<title>`), nên nick công khai vẫn có tên ngay cả khi cookie trống/hết hạn; nếu nick đang LIVE mà chưa lấy được tên, workflow quét sẽ tự lấy bù trong vòng lặp (thử lại tối đa 6 giờ/lần) trước khi gửi cảnh báo.

Cài đặt:

1. Trong n8n: **Credentials → Add credential → Telegram → Telegram API** → dán **Bot Token** → Save (ví dụ đặt tên `Telegram Bot CheckLive`).
2. **Import from File** → `checklive-telegram-bot.json`.
3. Mở node **Telegram Trigger** → chọn credential Telegram vừa tạo.
4. Mở lần lượt **4 node Postgres** và chọn credential Postgres/Supabase của bạn: **Lấy bot token** (đọc `telegram_bot_token` + `fb_cookie` + `telegram_chat_id` + `site_url` + `checklive_targets` kèm `owner_uid`, `platform` cho `/list`, `/tim`, bảng điều khiển nick), **Lưu người nhận**, **Lưu link mới** (lưu kèm `owner_uid` = UID người gửi + `display_name`, `fb_uid`, `name_checked_at`), **Thực hiện thao tác nút** (chỉ chủ nick hoặc admin được kiểm tra / tạm dừng / tiếp tục / xoá nick; readd gán `owner_uid` người bấm và lưu đúng `platform`). Các node HTTP (`Dò link share`, `Dò UID & trạng thái`, `Lấy tên FB`, `Gửi trả lời`, `Báo nhận nút`, `Cập nhật nút`) không cần credential.
5. **Save** → bật **Active**. n8n tự đăng ký webhook cho bot (nhớ chọn **Updates = message + callback_query** nếu n8n không tự giữ sau khi import).
6. Thử: nhắn `/start` cho bot → nhận tin trả lời kèm menu nút + thấy dòng mới ở `checklive_subscribers`; nhắn `/add https://www.facebook.com/… ghi chú cách ra` → thấy dòng mới ở `checklive_targets` và đủ bộ nút inline (với mọi tài khoản, không riêng admin); gõ `/list` → thấy nút đánh số từng nick, bấm vào mở bảng điều khiển; bấm thử `⏸ Tạm dừng` / `🗑 Xóa theo dõi` để kiểm tra callback.

> **Lưu ý webhook:** khi workflow bot đang **Active**, bot dùng webhook của n8n nên **không** dùng được nút “Lấy UID qua Telegram” của bản web trên cùng bot (bản web đọc tin bằng `getUpdates`). Khách chỉ cần nhắn `/start` cho bot là xong — không cần mã liên kết. Nếu muốn dùng lại bản web với bot đó, hãy tắt workflow bot (hoặc xoá webhook).
>
> Ai nhắn `/start` cho bot sẽ được lưu UID vào `checklive_subscribers`; UID này dùng để xem danh sách theo dõi riêng, nhận cảnh báo cho nick thuộc UID mình và nhận thông báo trên trang web. Người khác **không** nhận cảnh báo của nick không thuộc UID họ. UID Telegram là khoá tách dữ liệu (không phải mật khẩu) — không chia sẻ UID của bạn cho người khác.

## 4. Workflow webhook cho trang tĩnh — `checklive-web-api.json`

Trang web tĩnh ở [`../site/`](../site/README.md) **không chứa khoá Supabase** (không có URL, anon key, service_role key) và cũng không gọi trực tiếp Supabase. Trang chỉ gọi 1 webhook n8n; n8n dùng node Postgres đã liên kết sẵn để chạy hàm SQL và trả dữ liệu theo đúng UID Telegram.

Workflow gồm 17 node: **Webhook CheckLive** (`POST /checklive-web`, CORS `*`) → **Chuẩn hoá yêu cầu** → **Có phải link share?** (IF). Nếu là link chia sẻ rút gọn Facebook (`facebook.com/share/<mã>[/]`, kể cả `?mibextid=…`): nhánh true → **Dò link share** (gọi `https://mbasic.facebook.com/share/<mã>` bằng User-Agent app Facebook, không theo redirect) → **Phân giải link share** (đọc `Location: fb://profile/?id=<UID>` hoặc `https://…/profile.php?id=<UID>` / `https://…/<username>`, bỏ link bài viết/reel/video) → **Postgres xử lý** với link hồ sơ đã phân giải; nếu không mở được, giữ nguyên link `/share/` để SQL trả lỗi `share` kèm hướng dẫn. Nhánh false → **Postgres xử lý** trực tiếp. Sau **Postgres xử lý** → **Chuẩn bị dò nick** → **Có cần dò ngay?** (IF). Khi chỉ đọc danh sách / thao tác khác: nhánh false → **Trả lời** → **Trả về web**. Khi vừa thêm link thành công: nhánh true → **Dò trạng thái ngay** (mbasic, UA app Facebook) → **Đọc kết quả dò** → **Lấy tên & avatar ngay** (trang hồ sơ + cookie) → **Ghép kết quả nick** → **Cập nhật nick mới** (Postgres) → **Trả lời sau cập nhật** → **Trả về web (sau cập nhật)** — nhờ vậy nick thêm trên web có ngay trạng thái LIVE/DIE + tên FB + UID + ảnh đại diện như bot `/add`, không phải chờ lượt quét sau. Node **Postgres xử lý** và **Cập nhật nick mới** đều cần chọn credential Postgres/Supabase đã liên kết.

**Đăng nhập web bằng link bot Telegram + token phiên:** web KHÔNG còn ô nhập UID tay và KHÔNG dùng Telegram Login Widget (tránh xác minh điện thoại trên trình duyệt). Web gọi `op=login_start` → `checklive_login_start()` tạo mã 32 ký tự (bảng `checklive_login_requests`, hạn 10 phút) → hiện nút **Mở Telegram để đăng nhập** (`https://t.me/Dvfb_live_bot?start=cl_<mã>`). Người dùng bấm Start trong Telegram; **workflow bot** nhận `/start cl_<mã>` và ở node `Lưu người nhận` ghi `uid = from.id` (UID thật Telegram cung cấp), `status='confirmed'`. Web hỏi `op=login_check` mỗi 2 giây → `checklive_login_poll(code)` chuyển `confirmed → used` nguyên tử và cấp token phiên 30 ngày (DB chỉ lưu hash trong `checklive_web_sessions`). Mọi op dữ liệu gửi kèm **token phiên**; node Postgres gọi `checklive_session_uid(token)` để tự suy ra UID — **không nhận `uid` từ trình duyệt**; thiếu/sai/hết hạn token trả `{"ok":false,"error":"auth"}`. Không cần `/setdomain` BotFather.

Các `op` trang gửi lên (dạng form `application/x-www-form-urlencoded`):

| `op` | Trường gửi kèm | Hàm SQL trong Postgres | Kết quả |
| --- | --- | --- | --- |
| `login_start` | (không) | `checklive_login_start()` | `{ok:true, code, expires_at}` — mã 32 ký tự hạn 10 phút |
| `login_check` | `code` | `checklive_login_poll(code)` | `{ok:true, status:'pending'}` hoặc `{ok:true, status:'confirmed', token, uid, name, expires_at}` / `{ok:false, error:'expired'|'used'|'code'}` |
| `logout` | `token` | `checklive_logout(token)` | `{ok:true}` — xoá phiên |
| `targets` | `token` | `checklive_session_uid(token)` → `checklive_user_targets(uid)` | `{ok:true, targets:[...]}` — chỉ nick có `owner_uid` = UID của phiên |
| `action` | `token`, `action` (`add`/`edit`/`pause`/`resume`/`delete`), `url`, `note`, `name` | `checklive_session_uid(token)` → `checklive_web_action(action, url, note, name, uid)` | `{ok:true}` hoặc `{ok:false, error:'exists'|'not_found'|...}` (không cần PIN, chỉ đúng UID sở hữu) |
| `join` | `token`, `name`, `test` | `checklive_session_uid(token)` → `checklive_telegram_join(uid, name, test)` | `{ok:true, uid, test:'sent'|...}` |

Cài đặt:

1. Chạy `site/supabase-public-read.sql` trong Supabase SQL Editor (thêm `owner_uid`, `avatar_url`, gán nick cũ cho admin, tạo các hàm SQL + bảng `checklive_web_sessions`, `checklive_login_requests`, bật `pgcrypto`; thu hồi quyền `anon`).
2. Trong n8n: **Import from File** → `checklive-web-api.json` và `checklive-telegram-bot.json` (bản mới có xác nhận `login_code` ở `Lưu người nhận`).
3. Workflow web: mở **2 node Postgres** (**Postgres xử lý** và **Cập nhật nick mới**) → chọn **credential Postgres/Supabase đã liên kết sẵn**. Workflow bot: chọn credential Postgres ở 4 node + Telegram Trigger → **Save → Active** cả hai.
4. Mở node **Webhook CheckLive** (workflow web) → copy **Production URL** (`https://<n8n>/webhook/checklive-web`); `WEBHOOK_URL` trong `site/js/config.js` đã điền sẵn URL này, nếu đổi n8n thì cập nhật lại rồi deploy `site/`.

Thử nhanh bằng curl (không token phải bị từ chối):

```bash
curl -s -X POST "https://<n8n>/webhook/checklive-web" -d "op=targets"
```

Kết quả đúng: `{"ok":false,"error":"auth"}`. Muốn xem dữ liệu thật hãy mở web và bấm **Đăng nhập bằng Telegram**. Nếu ra `{"ok":false,"error":"server"}`: kiểm tra tab **Executions**, credential Postgres của node **Postgres xử lý**, và đã chạy `site/supabase-public-read.sql` bản mới chưa.

## 5. So sánh với bản web CheckLive

| Tính năng | Bản web (chạy máy bạn / VPS) | Bản n8n + Supabase (Postgres node) |
| --- | --- | --- |
| Dò LIVE/DIE bằng cookie, báo Telegram chủ nick + admin | ✅ | ✅ (cùng thuật toán, cùng endpoint) |
| Khách tự đăng ký UID + thêm link/ghi chú | ✅ giao diện web | ✅ qua bot Telegram |
| Giao diện web để xem bảng, lọc, thao tác… | ✅ | ✅ trang tĩnh [`../site/`](../site/README.md) gọi webhook `checklive-web-api.json` (không giữ khoá Supabase) |
| Lấy tên hiển thị | ✅ (tải trang desktop) | ✅ (bot lấy khi `/add`; workflow quét lấy bù trong vòng lặp khi nick LIVE mà còn thiếu, trước khi gửi cảnh báo) |
| Lịch sử từng lần kiểm tra | ✅ | ❌ (chỉ trạng thái mới nhất + đếm `check_count/live_count/die_count`) |
| Cần bật máy/VPS | Có (hoặc Tunnel) | Không — chỉ cần n8n + Supabase chạy |

Muốn có **cả hai**: chạy web CheckLive trên máy (hoặc Tunnel) → Cài đặt → mục 4 nhập cùng `supabase_url` + `service_role key` → bật đồng bộ; bảng `checklive_targets`/`checklive_settings` dùng chung với n8n.

## 6. Khắc phục sự cố

- **n8n báo `relation "public.checklive_settings" does not exist`**: credential Postgres đang trỏ tới database/project khác chưa chạy file SQL — chạy `supabase-n8n-schema.sql` trên đúng project đó, hoặc chọn lại credential.
- **Gửi `/start`, `/add` mà n8n không có execution nào; `getWebhookInfo` báo `last_error_message: "Wrong response from the webhook: 403 Forbidden"` + `pending_update_count` tăng**: webhook trên Telegram còn giữ `secret_token` của workflow cũ (secret = `workflowId_nodeId`), trong khi URL webhook trùng nên n8n bỏ qua bước `setWebhook` khi workflow mới Active. Cách sửa: trong n8n **tắt Active rồi bật lại** workflow bot (n8n gọi `deleteWebhook` + `setWebhook` với secret mới), hoặc mở `https://api.telegram.org/bot<TOKEN>/deleteWebhook` trên trình duyệt rồi bật lại Active; chỉ để **một** workflow bot Active. Bản `checklive-telegram-bot.json` hiện tại đã bỏ `webhookId` cố định nên lần import sau sẽ tự tạo webhook URL mới, không gặp lại lỗi này.
- **Bot trả lời “Không nhận diện được link Facebook” với mọi link `/add` (kể cả link thường)**: bạn đang chạy bản `Phân tích lệnh` cũ dùng `new URL(...)` — Code node của n8n **không có** `URL`/`URLSearchParams` nên lệnh luôn thất bại. Import lại `checklive-telegram-bot.json` bản mới (dùng `parseUrlParts` tách URL bằng regex), chọn lại credential rồi Save + Active.
- **Node `Gửi trả lời` / `Gửi Telegram` báo `ok: false, error_code: 404, description: "Not Found"`**: `telegram_bot_token` trong `checklive_settings` đang trống hoặc sai. Kiểm tra `select key, length(value) from public.checklive_settings where key in ('telegram_bot_token','telegram_chat_id','notify_enabled');` (token thật dài ~46 ký tự, dạng `1234567890:AAE...`), cập nhật lại `telegram_bot_token`, rồi thử mở `https://api.telegram.org/bot<TOKEN>/getMe` trên trình duyệt — phải thấy `"ok":true` và đúng `username` của bot.
- **Node Postgres báo lỗi phiên bản / không có `Execute Query`**: workflow dùng Postgres node v2.5 (Execute Query). Nếu n8n của bạn quá cũ, cập nhật n8n hoặc mở node chọn lại Operation = **Execute Query** rồi dán lại câu SQL (SQL nằm sẵn trong ô Query của node, bấm mở rộng để xem/sao chép).
- **Lỗi `could not determine data type of parameter $1` / JSON**: kiểm tra ô **Options → Query Parameters** của node còn đúng biểu thức `={{ JSON.stringify([$json.updated]) }}` (node Lưu trạng thái), `={{ $json.subscriber_json }}` (Lưu người nhận), `={{ $json.add_json }}` (Lưu link mới), `={{ $json.btn_json }}` (Thực hiện thao tác nút) và **Query Batching = Independent**.
- **Kiểm tra ngay không cần chờ lịch**: mở workflow quét → bấm **Execute workflow** (chạy tay toàn bộ danh sách) — hoặc chờ tối đa 1 phút. Nếu chỉ muốn xem 1 nick, có thể tạm xoá/ẩn các nick khác hoặc lọc ở bảng `checklive_targets`.
- **Nick nào cũng ra lỗi “Cookie Facebook không hợp lệ hoặc đã hết hạn”**: cookie hết hạn → đăng nhập lại Facebook, chép cookie mới, `update checklive_settings set value='…' where key='fb_cookie'`.
- **“Tài khoản dùng cookie đang bị Facebook checkpoint”**: tài khoản của cookie bị Facebook bắt xác minh — mở Facebook bằng trình duyệt, xử lý checkpoint (hoặc dùng tài khoản phụ khác).
- **Không có cảnh báo dù trạng thái đổi**: kiểm tra `notify_enabled='1'`, `notify_die`/`notify_recover`, `telegram_bot_token` + `telegram_chat_id` (hoặc có khách trong `checklive_subscribers`); xem tab **Executions** của n8n để đọc phản hồi Telegram (`ok:false` + `description`).
- **Bot không trả lời**: workflow bot chưa **Active**, node Telegram Trigger chưa chọn credential, hoặc thiếu dòng `telegram_bot_token` trong `checklive_settings`.
- **Bot báo `UID FB: Chưa xác định (sẽ cập nhật sau lần kiểm tra đầu)` dù nick còn sống**: bạn đang dùng bản bot cũ (chưa có `Chuẩn bị dò UID` / `Dò UID & trạng thái` / `Điền UID & trạng thái`). Import lại `checklive-telegram-bot.json` bản **23 node**, chọn lại credential (Telegram Trigger + **4 node Postgres**) → Save + Active. Với nick còn sống, bản mới dò `mbasic.facebook.com/<username>` không cookie → `fb://profile/?id=<UID>` ngay lúc `/add` (vd `facebook.com/share/1AYyUJ7SUP` → `lamnamphuoc95` → UID `100003243936400`, trạng thái LIVE). Nếu nick đã DIE/không tồn tại thì Facebook trả `fb://feed/` → không có UID, bot ghi `DIE` + `UID FB: Chưa xác định` là đúng.
- **Không thấy nút trên tin cảnh báo / `/add` / `/list` (người dùng thường chỉ thấy ⚡ Kiểm tra ngay, không có đủ nút)**: bạn đang chạy bản cũ. Import lại **cả 2 file** (`checklive-check-alerts.json` 18 node và `checklive-telegram-bot.json` bản **23 node**), chọn lại credential Postgres (quét: 3 node; bot: **4 node** gồm `Thực hiện thao tác nút`), Save + Active. Kiểm tra thêm: Telegram Trigger của bot phải nhận **`callback_query`** (mặc định file đã bật `['message', 'callback_query']`), và tin nhắn có nút là tin **mới** sau khi import — tin cũ không tự có nút. Nếu bấm nút mà nút không đổi: xem tab Executions, node `Chốt thao tác nút` / `Cần sửa nút?` phải chạy; lỗi `Bad Request: message to edit not found` thường do tin quá cũ (>48 giờ, Telegram không cho sửa nút) — thao tác kiểm tra/tạm dừng/xoá vẫn đã được thực hiện.
- **Không thấy nút `➕ Thêm theo dõi tiếp` hoặc `/list` không có nút mở bảng điều khiển**: bạn đang chạy bản cũ. Import lại `checklive-check-alerts.json` (18 node, nút đầy đủ nằm ở `Tạo tin nhắn`) và `checklive-telegram-bot.json` (23 node, `Chuẩn bị lấy tên` dựng bàn phím cho `/start`, `/list`, bảng điều khiển nick `view:<key>`, `Chốt thao tác nút` xử lý xác nhận xoá / đổi nút), chọn lại credential Postgres (quét: 3 node; bot: 4 node) → Save + Active. Nút chỉ có trên tin **mới** gửi sau khi import; `/list` chỉ trả lời khi bot nhận được tin nhắn (Telegram Trigger nhận `message`). Nếu bấm `🗑 Xóa theo dõi` trên tin cảnh báo cũ, bot báo “Không tìm thấy nick hoặc bạn không có quyền thao tác.” vì UID không sở hữu nick đó hoặc nick đã bị xoá.
- **Bấm `➕ Thêm theo dõi tiếp` báo “Không đủ thông tin để thêm lại”**: tin cảnh báo đó không có dòng `Tên FB`/`UID FB` hợp lệ (bị xoá/sửa nội dung) — gửi lại `/add <link> <ghi chú>` để thêm.
- **Bấm nút mà không thấy đổi gì / bot không phản hồi**: xem tab **Executions** của workflow bot — node `Thực hiện thao tác nút` phải chọn credential Postgres; nếu Telegram Trigger chưa nhận `callback_query` thì n8n không có execution nào khi bấm nút (mở node ra kiểm tra Trigger On / Updates, lưu lại và bật lại Active).
- **Muốn kiểm tra ngay sau khi thêm link / cảnh báo chậm**: workflow quét bản mới chạy **mỗi 1 phút** (node `Mỗi 1 phút`). Bot đã dò LIVE/DIE + UID ngay lúc `/add` để trả lời; cảnh báo DIE chính thức do workflow quét gửi ở lượt kế tiếp (≤ ~1 phút). Nếu theo dõi nhiều nick mà Facebook bắt đầu trả HTTP 429/chặn, tăng `minutesInterval` ở node `Mỗi 1 phút` lên 2–5.
- **Bot trả lời “Không mở được link /share/…” dù link đúng**: bản cũ chỉ nhận `Location: fb://profile/?id=…`; Facebook hiện có lúc trả `Location: https://mbasic.facebook.com/profile.php?id=<UID>…` hoặc `https://mbasic.facebook.com/<username>…`. Import lại `checklive-telegram-bot.json` bản mới (node `Áp dụng kết quả share` có `targetFromLocation` xử lý cả hai dạng), chọn lại credential rồi Save + Active.
- **Cảnh báo hiện `Tên FB: @handle (chưa lấy được tên)` với link công khai (vd `https://facebook.com/lamnamphuoc95`)**: bản cũ chỉ đọc `<span class="x1lliihq">…` — thẻ này chỉ có khi trang tải ở trạng thái đã đăng nhập (cookie hợp lệ). Trang công khai khi thiếu/hết cookie trả tên ở `<title>Lâm Nam Phước</title>` + `og:title`. Bản mới đọc thêm `og:title` / `twitter:title` / `<title>` (bỏ qua tiêu đề chặn/đăng nhập/nhãn giao diện) nên link công khai lấy được tên ngay cả khi chưa có cookie; bước `Lấy tên FB` trong vòng lặp của workflow quét cũng chạy không cần cookie. **Import lại cả `checklive-telegram-bot.json` và `checklive-check-alerts.json`**, chọn lại credential (workflow quét: 3 node Postgres) → Save + Active. Đồng thời kiểm tra `fb_cookie` trong `checklive_settings` còn sống để lấy được tên cả nick không công khai (khi cookie hợp lệ, tên lấy từ `<span class="x1lliihq">`). Nick đã có trong bảng mà chưa có tên sẽ được lấy bù ngay trong vòng lặp ở lượt quét kế tiếp khi nick LIVE (hoặc bấm **Execute workflow**). Lưu ý: nếu thông báo là `@handle (chưa lấy được tên)` trên cảnh báo **DIE** thì đó là bình thường — nick đang DIE thì Facebook không có tên/UID để lấy; tên + UID sẽ có khi nick LIVE trở lại.
- **Nick dạng `profile.php?id=…` luôn ra `unknown` / không cảnh báo**: bản cũ gửi kèm cookie khi dò `mbasic.facebook.com/profile.php?id=…` → Facebook trả HTTP 200 “Bạn tạm thời bị chặn”. Bản mới dò nick profile **không kèm cookie** (và nhận cả Location https); import lại `checklive-check-alerts.json`, chọn credential Postgres ở cả **4 node** rồi Save + Active.
- **Telegram báo `chat not found`**: chat id sai hoặc người nhận chưa nhắn `/start` cho bot.
- **n8n Cloud IP bị Facebook chặn/checkpoint nhiều hơn IP nhà**: thử lại sau, dùng tài khoản phụ, hoặc chuyển bước quét về máy nhà (bản web + Cloudflare Tunnel).

## 7. Bảo mật

- Workflow **không chứa** URL/key Supabase — chỉ dùng credential Postgres đã lưu trong n8n (n8n mã hoá credential bằng `N8N_ENCRYPTION_KEY`). Bảo vệ tài khoản n8n (bật 2FA, không chia sẻ workflow/credential). Trang web tĩnh cũng **không chứa** khoá Supabase: chỉ gọi webhook `checklive-web-api.json`, node Postgres phía n8n mới đọc/ghi Supabase.
- Webhook `POST /webhook/checklive-web` là endpoint công khai (giống mọi webhook n8n) nhưng **mọi op dữ liệu đều cần token phiên hợp lệ** (trừ `login_start`/`login_check`/`logout`): token phiên chỉ được cấp sau khi chính tài khoản Telegram bấm Start xác nhận mã `?start=cl_<mã>` trong bot (UID thật `from.id`); server tự suy ra UID từ token, **không nhận `uid` từ trình duyệt**. Thao tác ghi (thêm/sửa/tạm dừng/xóa) **không cần mã PIN** nhưng chỉ thực hiện được trên nick có `owner_uid` = đúng UID của phiên; trang không trả về UID của người khác khi thêm trùng link.
- `checklive_settings` chứa `fb_cookie` + bot token dạng văn bản; các bảng đã bật RLS, chỉ `service_role`/user `postgres` đọc ghi. Không đưa service_role key vào trình duyệt hay repo.
- Cookie Facebook là phiên đăng nhập — dùng tài khoản phụ, không chia sẻ file SQL đã điền giá trị thật.
