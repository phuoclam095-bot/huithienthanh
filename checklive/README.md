# CheckLive — Trang web tĩnh theo UID Telegram (Vercel / GitHub Pages + n8n webhook + OneSignal + PWA)

Trang web **tĩnh** (chỉ HTML/CSS/JS, không cần server/VPS) **không chứa khoá cơ sở dữ liệu** (không có địa chỉ Supabase, không có anon key, không có service_role key). Mọi thao tác đọc/ghi đều gọi **một địa chỉ webhook của n8n**; n8n dùng **node Postgres đã liên kết sẵn với Supabase** để chạy các hàm SQL và **chỉ trả về dữ liệu theo đúng UID Telegram của người xem**.

Trang tự làm mới mỗi 20 giây qua webhook. Có thể mở nhanh bộ lọc bằng địa chỉ `?filter=live`, `?filter=die`, `?filter=wait`, `?filter=paused` và mở nhanh nick bằng `?nick=…` (đường link thông báo đẩy dùng). Kèm sẵn:

- 🆔 **Tách dữ liệu theo UID Telegram**: lần đầu mở trang, người dùng nhập UID Telegram (lấy từ bot [@Dvfb_live_bot](https://t.me/Dvfb_live_bot)); trang chỉ tải các nick có `owner_uid` = UID đó. Người khác không thấy danh sách của nhau, kể cả khi xem dữ liệu mạng của trình duyệt.
- 🎨 **Logo + bộ icon cài ứng dụng** (PWA: Android, iPhone/iPad, desktop). Bấm **Cài ứng dụng** trên thanh đầu trang (hoặc menu trình duyệt → **Thêm vào Màn hình chính**).
- 🔔 **Thông báo đẩy OneSignal** (tuỳ chọn): khách bấm nút 🔔 để bật; thiết bị được gắn với UID Telegram (`OneSignal.login(uid)`), n8n chỉ đẩy thông báo của nick thuộc đúng UID đó kèm **link** mở nhanh nick / trang Facebook khi trạng thái đổi.
- ➕ **Thêm link + ghi chú ngay trên web** (không cần mã PIN, chỉ áp dụng cho đúng UID của bạn): dán link hồ sơ / Trang Facebook (hoặc username, ID số), thêm ghi chú — **n8n dò Facebook ngay khi thêm (giống hệt bot `/add`) để lấy trạng thái LIVE/DIE, tên FB, UID FB và ảnh đại diện**, nên thẻ hiện đủ thông tin ngay thay vì chỉ “Đang chờ”. Nếu Facebook không trả kết quả (mạng lỗi/bị chặn) nick tạm ở trạng thái **Đang chờ** và workflow quét sẽ tự cập nhật ở lượt tới. Link chia sẻ rút gọn `/share/…` vẫn gửi qua bot Telegram bằng `/add`.
- 🔔 **Nhận cảnh báo qua Telegram**: bấm **Nhận thông báo Telegram** → mở bot lấy UID (dãy số) → dán UID → **Lưu UID & gửi thử** để nhận tin nhắn thử, bắt đầu nhận cảnh báo LIVE / DIE **và** mở đúng danh sách theo dõi của UID đó.
- ⏱️ **Thẻ nick giống Telegram**: trạng thái LIVE / DIE / Đang chờ / Tạm dừng, **ảnh đại diện Facebook** (lấy khi n8n tải trang hồ sơ và tự làm mới mỗi 6 giờ vì link ảnh Facebook có hạn; nếu chưa có ảnh thì thử lại sau 5 phút; chưa có ảnh thì lùi về chữ cái đầu), tên FB, UID FB, ghi chú, `🔄 LIVE → DIE / DIE → LIVE: <giờ>` (thời gian đổi trạng thái), `✅ Kiểm tra: <giờ>` (luôn hiện). `⚡ Thời gian xử lý: <dạng 0,42 giây>` **chỉ hiện trên thẻ khi nick đã chuyển đổi trạng thái LIVE ↔ DIE**, không hiện trên nick chưa từng đổi trạng thái; không dùng `ms`.
- ⚙️ **Thao tác trên thẻ** (không cần mã PIN, chỉ áp dụng cho nick thuộc đúng UID của bạn): `⏸ Tạm dừng` / `▶️ Theo dõi tiếp`, `✏️ Sửa`, `📤 Gửi link`, `🗑 Xóa`.
- 🔎 **Lọc / tìm kiếm / làm mới** tức thì, giao diện tiếng Việt không hiện thuật ngữ kỹ thuật.

## 1. Cấu trúc thư mục

```
site/
├── index.html                  # Giao diện (cổng nhập UID, danh sách, các hộp thoại)
├── css/style.css
├── js/config.js                # WEBHOOK_URL (địa chỉ webhook n8n) + OneSignal App ID
├── js/app.js                   # Gọi webhook n8n, không chứa khoá CSDL
├── sw.js                       # Service worker (cache giao diện, network-first)
├── manifest.webmanifest + icons + favicon.svg + push/onesignal/
├── supabase-public-read.sql    # Hàm SQL + cột owner_uid + khoá quyền anon
└── README.md
```

Workflow webhook nằm ở [`../n8n/checklive-web-api.json`](../n8n/checklive-web-api.json) (cùng 2 workflow quét cảnh báo + bot trong thư mục `n8n/`).

## 2. Cách tách dữ liệu theo UID Telegram

- Mỗi dòng trong `checklive_targets` có cột **`owner_uid`** = UID Telegram (chat id dạng số) của người sở hữu nick.
- **Web** không đọc bảng trực tiếp, không giữ khoá Supabase. Trang gửi `op=targets&uid=<UID>` tới webhook n8n; node Postgres gọi hàm `checklive_user_targets(p_uid)` — hàm **chỉ trả các dòng có `owner_uid = p_uid`**, không trả cột nhạy cảm, UID sai/không có trả về danh sách rỗng.
- **Thêm / Sửa / Tạm dừng / Theo dõi tiếp / Xóa trên web**: gửi `op=action` kèm `action`, `url`, `note`, `name`, `uid` (không cần mật khẩu/PIN); node Postgres gọi `checklive_web_action(p_action, p_url, p_note, p_name, p_owner_uid)`. Hàm **chỉ cập nhật/xóa nick có `owner_uid` = đúng UID gửi lên** — không xem/sửa/xóa được nick của UID khác. Thêm link mới sẽ gán `owner_uid` = UID người thêm.
- **Nhận cảnh báo Telegram**: gửi `op=join` kèm `uid`, `name`, `test`; node Postgres gọi `checklive_telegram_join(p_uid, p_name, p_test)` — lưu UID vào `checklive_subscribers` và gửi tin nhắn thử qua bot (dùng `pg_net`, tối đa 1 tin thử / 15 giây cho mỗi UID; bot token đọc từ `checklive_settings.telegram_bot_token`, **không bao giờ trả về trình duyệt**).
- **Quyền trong Supabase**: `anon` / `authenticated` **không** đọc/ghi trực tiếp được bảng nào và **không gọi được hàm nào**; quyền chỉ cấp cho `service_role` / chủ bảng (n8n dùng node Postgres đã liên kết). Bảng `checklive_targets` bị gỡ khỏi Realtime công khai.
- **Bot Telegram**: `/add` gán `owner_uid` = UID người gửi; `/list`, `/ds`, `/links`, `/all`, `/danhsach`, `/tim` chỉ trả các nick có `owner_uid` = đúng UID người hỏi.
- **Cảnh báo**: workflow quét chỉ gửi Telegram cho **chủ nick** (`owner_uid`) + **admin** (`telegram_chat_id`, nếu bật), không phát cho toàn bộ người đăng ký; tin cảnh báo Telegram gửi kèm **ảnh đại diện** (`sendPhoto` + caption, tự lùi về tin chữ nếu chưa có ảnh); bot `/add` cũng gửi kèm ảnh đại diện và lưu `avatar_url` vào bảng; khi trích ảnh, n8n chọn URL **kích thước lớn nhất** trong `og:image` / `profile_picture` (ưu tiên ảnh lớn thay vì thumbnail 200×200) để ảnh gửi Telegram không bị mờ; OneSignal chỉ đẩy theo `include_aliases: { external_id: [owner_uid] }`.

> ⚠️ **UID Telegram là khoá tách dữ liệu, không phải mật khẩu:** ai **biết đúng UID Telegram** của người khác vẫn có thể nhập UID đó để xem danh sách của người đó. Trang không trả danh sách tất cả mọi người và không lộ UID của người khác khi thêm trùng link; hãy giữ UID riêng tư, không chia sẻ UID kèm link trang. Không ghi thông tin nhạy cảm vào ghi chú.

## 3. Cài đặt lần đầu (Supabase + n8n + web)

### Bước 1 — Chạy SQL trong Supabase

Mở **Supabase → SQL Editor → New query**, dán toàn bộ nội dung file `site/supabase-public-read.sql` rồi bấm **Run** (chạy lại nhiều lần vẫn an toàn).

File này:
- Thêm cột `owner_uid` + chỉ mục; gán nick cũ chưa có chủ cho UID admin trong `telegram_chat_id` để không mất dữ liệu.
- Thu hồi quyền đọc/ghi trực tiếp bảng `checklive_targets` của `anon`/`authenticated` và gỡ bảng khỏi Realtime công khai.
- Tạo `public.checklive_normalize_target(p_raw)` (chuẩn hoá link Facebook: `facebook.com/ten.nick`, `profile.php?id=…`, `/people/…/<id>`, `/pages/…/<id>`, `/pg/<username>`, `fb.com/…`, username hoặc ID số dán trần; từ chối link bài viết / ảnh / video / nhóm và báo rõ link `/share/…` cần gửi qua bot).
- Tạo `public.checklive_user_targets(p_uid)` — chỉ trả nick có `owner_uid` = đúng UID truyền vào.
- Tạo `public.checklive_web_action(p_action, p_url, p_note, p_name, p_owner_uid)` — **không cần mã PIN**, chỉ đúng UID sở hữu; thêm link lưu trạng thái `pending` (Đang chờ) kèm ghi chú tối đa 300 ký tự. Vì mỗi link Facebook chỉ theo dõi 1 lần trong bảng, nếu nick đã được UID khác theo dõi thì web báo “Nick này đã có trong danh sách theo dõi.” (không lộ nick thuộc ai).
- Tạo `public.checklive_telegram_join(p_uid, p_name, p_test)` — lưu UID vào `checklive_subscribers` và gửi tin thử qua `pg_net` (`net.http_post` gọi `api.telegram.org/bot<token>/sendMessage`).
- Thêm các khoá cấu hình mặc định `onesignal_app_id`, `onesignal_api_key`, `site_url` (nếu chưa có).

Đặt UID admin (người nhận cảnh báo + thấy nút điều khiển trên Telegram; nick cũ chưa có chủ cũng được gán cho UID này):

```sql
insert into public.checklive_settings (key, value) values ('telegram_chat_id', '5947873490')
on conflict (key) do update set value = excluded.value;
```

Đặt bot token (dùng cho tin nhắn thử trên web — workflow bot dùng credential Telegram riêng):

```sql
insert into public.checklive_settings (key, value) values ('telegram_bot_token', 'TOKEN-BOT')
on conflict (key) do update set value = excluded.value;
```

> Nếu database còn thiếu bảng/cột cơ bản, chạy `n8n/supabase-n8n-schema.sql` trước rồi chạy `site/supabase-public-read.sql`.

### Bước 2 — Import workflow webhook n8n

1. Trong n8n: **Workflows → Create Workflow → ⋯ → Import from File** → chọn `n8n/checklive-web-api.json`.
2. Mở node **Postgres xử lý** → chọn credential **Postgres/Supabase đã liên kết sẵn** của bạn (cùng credential với các workflow quét/bot).
3. **Save → Active**.
4. Mở node **Webhook CheckLive** → copy **Production URL** (dạng `https://<n8n-cua-ban>/webhook/checklive-web`).

Workflow chỉ gồm 5 node: `Webhook CheckLive (POST /checklive-web, CORS *)` → `Chuẩn hoá yêu cầu` → `Postgres xử lý` (gọi hàm SQL theo `op`) → `Trả lời` → `Trả về web` (JSON + header CORS). Không cần thêm credential nào khác.

Kiểm tra webhook bằng curl (thay URL và UID):

```bash
curl -s -X POST "https://<n8n-cua-ban>/webhook/checklive-web" \
  -d "op=targets" -d "uid=5947873490"
```

Kết quả đúng: `{"ok":true,"targets":[...]}` — chỉ các nick có `owner_uid = 5947873490`.

### Bước 3 — Điền `site/js/config.js`

```js
window.CHECKLIVE_CONFIG = {
  WEBHOOK_URL: "https://<n8n-cua-ban>/webhook/checklive-web",
  ONESIGNAL_APP_ID: "",              // tuỳ chọn
  TELEGRAM_BOT_USERNAME: "Dvfb_live_bot",
  SITE_NAME: "CheckLive",
  SITE_TAGLINE: "Cập nhật trạng thái tự động",
  POLL_SECONDS: 20,
  SHOW_NOTES: true,
  SHOW_PAUSED: true,
};
```

- **Không** điền Supabase URL / anon key / service_role key vào đây — trang không cần và không dùng.
- `WEBHOOK_URL` chỉ là địa chỉ công khai của webhook n8n, không phải khoá bí mật.
- Nếu chưa điền `WEBHOOK_URL` (còn `YOUR-N8N-DOMAIN`), trang hiện thông báo **Trang chưa được kết nối dữ liệu** và hướng dẫn liên hệ quản trị viên.

### Bước 4 — Đưa thư mục `site/` lên Vercel / GitHub Pages

- **Vercel (khuyến nghị):** đưa thư mục `site/` lên repo (ví dụ nhánh `main`, thư mục `checklive/`); địa chỉ chính thức `https://huithienthanh.vercel.app/checklive/`.
- **GitHub Pages:** bật Pages cho repo, đặt thư mục gốc là nơi chứa `site/`.
- Trang dùng đường dẫn tương đối nên chạy được cả ở `/checklive/` lẫn tên miền riêng.
- Sau khi cập nhật file, bump số `?v=` trong `index.html` và `CACHE` trong `sw.js` (đang là `checklive-static-v6`) để người dùng nhận bản mới.

### Bước 5 — Workflow quét + bot Telegram (bắt buộc để có dữ liệu)

Import và chọn credential theo hướng dẫn trong [`../n8n/README.md`](../n8n/README.md):
- `n8n/checklive-check-alerts.json` — quét Facebook mỗi phút, cập nhật `checklive_targets`, gửi cảnh báo Telegram (chủ nick + admin) và OneSignal (theo `external_id`).
- `n8n/checklive-telegram-bot.json` — bot `/start`, `/add`, `/list`, `/tim` và nút inline (đã lọc theo `owner_uid`).

## 4. OneSignal (thông báo đẩy trên web — tuỳ chọn)

1. Tạo ứng dụng **Web Push** trên [OneSignal](https://onesignal.com) với site URL (ví dụ `https://huithienthanh.vercel.app/checklive/`).
2. Điền **App ID** vào `ONESIGNAL_APP_ID` trong `js/config.js`.
3. Điền `onesignal_app_id` + `onesignal_api_key` (App API Key) trong `checklive_settings` (hoặc chạy lại `supabase-public-read.sql` rồi update) + `site_url`:

```sql
insert into public.checklive_settings (key, value) values
  ('onesignal_app_id', '<ONESIGNAL_APP_ID>'),
  ('onesignal_api_key', '<ONESIGNAL_APP_API_KEY>'),
  ('site_url', 'https://huithienthanh.vercel.app/checklive/')
on conflict (key) do update set value = excluded.value;
```

4. Khi nick đổi trạng thái, ngoài tin Telegram cho **chủ nick** (và admin), workflow gửi 1 push OneSignal **chỉ tới thiết bị của chủ nick** qua `include_aliases: { external_id: [owner_uid] }` (trang gọi `OneSignal.login(uid)` khi đã có UID Telegram):
   - Tiêu đề: `🔴 CheckLive — NICK ĐÃ DIE` / `🟢 CheckLive — NICK ĐÃ LIVE TRỞ LẠI`
   - Nội dung: `Tên FB (UID …) · DIE/LIVE · giờ VN · ghi chú`
   - URL khi bấm: `<site_url>/?nick=<link Facebook>` (hoặc link Facebook nếu chưa có `site_url`).
   - Muốn nhận push, thiết bị phải **nhập UID Telegram trên trang** rồi bấm 🔔 **Bật thông báo** (OneSignal gắn `external_id` = UID đó). Không còn phát cho tất cả người đăng ký.
5. Thử gửi tới đúng 1 UID (thay key/app id/owner uid/site):

```bash
curl -X POST https://api.onesignal.com/notifications \
  -H "Authorization: Key <ONESIGNAL_APP_API_KEY>" \
  -H "Content-Type: application/json; charset=utf-8" \
  -d '{
    "app_id": "<ONESIGNAL_APP_ID>",
    "target_channel": "push",
    "include_aliases": { "external_id": ["5947873490"] },
    "headings": { "en": "🟢 CheckLive — thử thông báo" },
    "contents": { "en": "Bấm để mở nick Lâm Nam Phước" },
    "url": "https://<trang>/?nick=https%3A%2F%2Fwww.facebook.com%2Flamnamphuoc95"
  }'
```

Kết quả trả về `{"id":"...","recipients":...}`; thiết bị của UID đó đã nhập UID + bấm 🔔 sẽ nhận thông báo, bấm vào mở đúng link.

> Lưu ý: OneSignal Web Push cần trang chạy **HTTPS** (Vercel/GitHub Pages đều có sẵn). Trên iPhone/iPad cần **cài ứng dụng vào Màn hình chính** rồi mở từ biểu tượng CheckLive; trang hiện hướng dẫn khi vào **Cài đặt thông báo trên ứng dụng** (nút 🔔) → **Bật thông báo**. Bấm lại để **Tắt thông báo**; trạng thái hiển thị rõ: `Đã bật thông báo trên ứng dụng` / `Đã tắt thông báo trên thiết bị này` / `Thông báo đang bị chặn` / `Cần cài ứng dụng vào Màn hình chính`.

Các file service worker không đụng nhau: `sw.js` (giao diện, cache) và `push/onesignal/OneSignalSDKWorker.js` (OneSignal).

## 5. Nhập UID Telegram và dùng trang

- **Mở trang lần đầu:** trang hiện ô **Xem danh sách theo UID Telegram của bạn** — bấm **Mở bot Telegram lấy UID**, bấm **Start** trong bot để nhận UID (dãy số), quay lại trang bấm **Nhập UID để xem danh sách** → dán UID → **Lưu UID & gửi thử**. Danh sách nick của đúng UID đó hiện ra ngay. UID được ghi nhớ trên thiết bị (`localStorage`) cho các lần sau; muốn xem/đổi sang UID khác bấm **Nhận thông báo Telegram** → **✏️ Đổi UID**.
- **Ai đã từng `/add` bằng bot:** nick thuộc đúng UID Telegram đã gửi `/add`; nhập đúng UID đó trên trang để thấy.
- **Thao tác trên thẻ:** `⏸ Tạm dừng` / `▶️ Theo dõi tiếp`, `✏️ Sửa` (tên hiển thị + ghi chú), `📤 Gửi link` (chia sẻ / sao chép link), `🗑 Xóa` — **không cần mã PIN**, bấm là thực hiện ngay.
- **Thao tác đi qua webhook n8n** và **chỉ áp dụng cho nick thuộc đúng UID sở hữu**; không xem/sửa/xóa được nick của UID khác, không cần và không lộ khoá Supabase. Kết quả ghi vào `checklive_targets` ngay lập tức; trang tự tải lại danh sách theo UID và n8n dùng bảng này ở lượt quét kế tiếp.
- **Thêm link + ghi chú trên web:** bấm **➕ Thêm link theo dõi** → dán link Facebook / username / ID số + ghi chú (tuỳ chọn, tối đa 300 ký tự) → **Thêm vào theo dõi**. Link chia sẻ rút gọn `/share/…` cần gửi qua bot Telegram bằng `/add`.

   Nếu hợp lệ, n8n **dò ngay** `mbasic.facebook.com` + tải trang hồ sơ (khi LIVE) để lấy **trạng thái LIVE/DIE, tên FB, UID FB và ảnh đại diện** rồi trả về web — thẻ hiện đủ thông tin ngay, giống tin bot `/add` trả lời trong Telegram. Nick vẫn gắn với **UID Telegram của bạn** (`owner_uid`); nếu Facebook không trả kết quả, nick tạm ở **ĐANG CHỜ** và lượt quét kế tiếp (khoảng 1 phút) sẽ tự cập nhật. Nếu link sai, link bài viết/ảnh/nhóm, nick đã có hoặc là link `/share/…`, biểu mẫu hiện lỗi tiếng Việt rõ ràng.

- **Nhận cảnh báo Telegram:** bấm **🔔 Nhận thông báo Telegram**:
  1. Mở bot Telegram (nút **Mở bot Telegram**).
  2. Bấm **Start** (hoặc gõ `/start`) trong bot để nhận UID (dãy số).
  3. Quay lại trang, dán UID vào ô **UID Telegram** (có thể nhập thêm tên gọi tuỳ chọn) → bấm **💾 Lưu UID & gửi thử**.
  4. Trang gọi webhook (`op=join`) để lưu UID vào danh sách người nhận và gửi **tin nhắn thử** qua bot tới Telegram của bạn; đồng thời trang dùng UID đó để tải **danh sách theo dõi riêng của bạn**. Thấy tin thử là thành công; UID được ghi nhớ trên thiết bị và có thể bấm **📨 Gửi thử lại** hoặc **✏️ Đổi UID**.

## 6. Kiểm thử & xử lý sự cố

- **Trang báo “Trang chưa được kết nối dữ liệu”:** chưa điền `WEBHOOK_URL` thật trong `js/config.js` (đang còn `YOUR-N8N-DOMAIN`), hoặc file `config.js` chưa được deploy lại.
- **Trang báo “Không tải được dữ liệu” / “Mất kết nối”:** kiểm tra workflow `checklive-web-api.json` đã **Active**, đúng Production URL, node **Postgres xử lý** đã chọn credential Supabase và chạy được; đã chạy `supabase-public-read.sql` bản mới (có hàm `checklive_user_targets`, `checklive_web_action` 6 tham số, `checklive_telegram_join`). Thử curl ở Bước 2 để tách lỗi webhook/CSDL; bấm **↻** hoặc **Thử lại**.
- **Webhook trả `{"ok":false,"error":"server"}`:** xem tab **Executions** của workflow web: thường do chưa chạy SQL hoặc node Postgres chưa chọn credential / lỗi kết nối DB.
- **Lỗi CORS trên trình duyệt:** kiểm tra node **Trả về web** còn header `Access-Control-Allow-Origin: *` và node **Webhook CheckLive** có `Allowed Origins (CORS) = *`; trang gửi dạng form (`application/x-www-form-urlencoded`) nên không cần preflight.
- **Chưa thấy danh sách:** kiểm tra đã nhập UID Telegram (nút **Nhập UID để xem danh sách**); nick cũ chưa có chủ phải chạy lại SQL để gán cho UID admin trong `telegram_chat_id`; nếu tài khoản của bạn là admin, hãy dùng đúng UID đó.
- **Không thấy nick vừa thêm bằng bot:** nick do `/add` trong Telegram thuộc đúng UID người gửi; trang phải nhập đúng UID đó mới thấy. Nick thêm trên web thì thuộc UID đang dùng trên trang.
- **Chờ cập nhật trạng thái:** tối đa 20 giây (trang tự làm mới qua webhook), hoặc bấm nút làm mới ↻ ở đầu trang.
- **Nhập UID Telegram báo “UID Telegram phải là dãy số”:** chỉ dán phần số bot trả lời (không dán `@username` hay chữ). Nếu UID đúng mà không nhận được tin thử: kiểm tra `telegram_bot_token` trong `checklive_settings`, đã bật extension `pg_net` và đã chạy lại `supabase-public-read.sql`; sau đó bấm Start trong bot và **Gửi thử lại**.
- **“Nick này đã có trong danh sách theo dõi.”:** mỗi link Facebook chỉ theo dõi 1 lần trong bảng; nếu nick đã thuộc UID khác thì web không tiết lộ nick thuộc ai và không cho thêm trùng.

## 7. Ghi chú kỹ thuật & bảo mật

- `js/app.js` dùng `fetch` gửi `application/x-www-form-urlencoded` tới `WEBHOOK_URL` với `cache: 'no-store'`; không có thư viện Supabase, không có anon key, không có service_role key, không có Realtime.
- Các hàm SQL trong `supabase-public-read.sql` là `security definer`, `set search_path = public, pg_temp`; quyền thực thi chỉ cấp cho `service_role` (và chủ bảng là user Postgres mà n8n dùng). `anon` / `authenticated` bị thu hồi toàn bộ quyền bảng và hàm.
- `checklive_user_targets` chỉ chọn đúng các cột cần hiển thị (không trả `last_notified_status`, `consecutive_errors`, `last_source`…), lọc `owner_uid = btrim(p_uid)` và giới hạn 1000 dòng.
- `checklive_web_action` **không dùng mã PIN**; chỉ yêu cầu UID hợp lệ và mọi câu `select/update/delete` đều có điều kiện `owner_uid = v_owner`. Chỉ chủ nick (đúng UID Telegram) thao tác được trên nick của mình.
- Hook n8n là endpoint công khai (giống mọi webhook); dữ liệu và thao tác ghi đều giới hạn theo UID sở hữu. **Không** đặt khoá bí mật trong `config.js` hoặc trong mã nguồn trang; không chia sẻ UID Telegram của mình cho người khác.
- `checklive_telegram_join` không trả về bot token hay dữ liệu người nhận khác; chỉ trả `{ok, uid, test}`. Ai biết UID Telegram của người khác vẫn có thể đăng ký/gửi thử cho UID đó (tối đa 1 tin thử / 15 giây) — nếu cần chặt hơn, hãy bỏ qua `op=join` hoặc thêm xác thực.
- Định dạng thời gian: `ngày/giờ/phút/giây`, bỏ đơn vị 0 ở đầu, giữ các đơn vị nhỏ hơn khi đã bắt đầu; dưới 1 giây hiện `N ms`. Thời gian đổi trạng thái + thời gian xử lý lấy từ `last_changed_at`, `last_latency_ms` do workflow quét ghi.
