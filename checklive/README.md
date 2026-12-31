# CheckLive — Trang web tĩnh theo UID Telegram (Vercel / GitHub Pages + n8n webhook + OneSignal + PWA)

Trang web **tĩnh** (chỉ HTML/CSS/JS, không cần server/VPS) **không chứa khoá cơ sở dữ liệu** (không có địa chỉ Supabase, không có anon key, không có service_role key). Mọi thao tác đọc/ghi đều gọi **một địa chỉ webhook của n8n**; n8n dùng **node Postgres đã liên kết sẵn với Supabase** để chạy các hàm SQL và **chỉ trả về dữ liệu theo đúng UID Telegram của người xem**.

Trang tự làm mới mỗi 20 giây qua webhook. Có thể mở nhanh bộ lọc bằng địa chỉ `?filter=live`, `?filter=die`, `?filter=wait`, `?filter=paused` và mở nhanh nick bằng `?nick=…` (đường link thông báo đẩy dùng). Kèm sẵn:

- 🆔 **Đăng nhập bằng link bot Telegram + tách dữ liệu theo UID**: lần đầu mở trang, web tạo mã đăng nhập (hạn 10 phút) và hiện nút **Mở Telegram để đăng nhập** (`https://t.me/Dvfb_live_bot?start=cl_<mã>`). Người dùng bấm Start trong Telegram; bot nhận `/start cl_<mã>` với UID thật (`from.id` do Telegram cung cấp) và xác nhận mã; web tự đổi mã lấy **token phiên** (lưu hash trong DB, hạn 30 ngày). Trình duyệt chỉ gửi token, server tự suy ra UID — **không cho nhập UID tay, không xác minh điện thoại trên trình duyệt**, biết UID người khác cũng không xem được. Trang chỉ tải các nick có `owner_uid` = UID đó.
- 🎨 **Logo + bộ icon cài ứng dụng** (PWA: Android, iPhone/iPad, desktop). Bấm **Cài ứng dụng** trên thanh đầu trang (hoặc menu trình duyệt → **Thêm vào Màn hình chính**).
- 🔔 **Thông báo đẩy OneSignal** (tuỳ chọn): khách bấm nút 🔔 để bật; thiết bị được gắn với UID Telegram (`OneSignal.login(uid)`), n8n chỉ đẩy thông báo của nick thuộc đúng UID đó kèm **link** mở nhanh nick / trang Facebook khi trạng thái đổi.
- ➕ **Thêm link + ghi chú ngay trên web** (không cần mã PIN, chỉ áp dụng cho đúng UID của bạn): dán link hồ sơ / Trang **Facebook**, hồ sơ **Instagram** (`instagram.com/ten.tai.khoan`) hoặc hồ sơ **TikTok** (`tiktok.com/@ten.tai.khoan`), thêm ghi chú — **n8n dò ngay khi thêm (giống hệt bot `/add`) để lấy trạng thái LIVE/DIE, tên, UID và ảnh đại diện** (Facebook: mbasic + trang hồ sơ; Instagram: API web_profile_info; TikTok: oEmbed + trang hồ sơ), nên thẻ hiện đủ thông tin ngay thay vì chỉ “Đang chờ”. Nếu nền tảng không trả kết quả rõ ràng (mạng lỗi/bị chặn) nick tạm ở trạng thái **Đang chờ / Chưa rõ** và workflow quét sẽ tự cập nhật ở lượt tới. Link chia sẻ rút gọn Facebook (`facebook.com/share/…`) **được web tự mở redirect** (mbasic + User-Agent app Facebook, giống bot `/add`) thành link hồ sơ/Trang rồi mới thêm; nếu là bài viết/reel/video hoặc mã hỏng sẽ báo lỗi kèm hướng dẫn.
- 🔔 **Nhận cảnh báo qua Telegram**: sau khi đăng nhập Telegram, bấm **Nhận thông báo Telegram** → **Gửi thử lại** để nhận tin nhắn thử và bắt đầu nhận cảnh báo LIVE / DIE cho đúng UID đang đăng nhập; bấm **Đăng xuất** để đổi tài khoản. Trong cùng cửa sổ có nút **🔕 Tắt thông báo Telegram / 🔔 Bật thông báo Telegram** — tắt chỉ ngừng cảnh báo Telegram của đúng UID đó, thông báo trên ứng dụng (OneSignal) và dữ liệu vẫn giữ nguyên.
- ⏱️ **Thẻ nick giống Telegram**: trạng thái LIVE / DIE / Đang chờ / Tạm dừng, **ảnh đại diện Facebook** (lấy khi n8n tải trang hồ sơ và tự làm mới mỗi 6 giờ vì link ảnh Facebook có hạn; nếu chưa có ảnh thì thử lại sau 5 phút; chưa có ảnh thì lùi về chữ cái đầu), tên FB, UID FB, ghi chú, `🔄 LIVE → DIE / DIE → LIVE: <giờ>` (thời gian đổi trạng thái), `✅ Kiểm tra: <giờ>` (luôn hiện). `⚡ Thời gian xử lý: <dạng 0,42 giây>` = **từ lúc thêm nick (`created_at`) đến lúc chuyển đổi trạng thái (`last_changed_at`)**, KHÔNG phải thời gian webhook dò nick chạy; **chỉ hiện trên thẻ khi nick đã chuyển đổi trạng thái LIVE ↔ DIE**, không hiện trên nick chưa từng đổi trạng thái; không dùng `ms`.
- ⚙️ **Thao tác trên thẻ** (không cần mã PIN, chỉ áp dụng cho nick thuộc đúng UID của bạn): `⏸ Tạm dừng` / `▶️ Theo dõi tiếp`, `✏️ Sửa`, `📤 Gửi link`, `🗑 Xóa`.
- 🔎 **Lọc / tìm kiếm / làm mới** tức thì: **lọc riêng theo nền tảng Facebook / Instagram / TikTok** (nút lọc có logo + đúng màu thương hiệu: Facebook xanh `#1877F2`, Instagram gradient hồng–tím–cam, TikTok đen với note cyan `#25F4EE` / hồng `#FE2C55`) kết hợp lọc trạng thái và tìm kiếm; thẻ nick cũng gắn logo nền tảng tương ứng. Hỗ trợ `?platform=facebook|instagram|tiktok` trên địa chỉ trang. Giao diện tiếng Việt không hiện thuật ngữ kỹ thuật.

## 1. Cấu trúc thư mục

```
site/
├── index.html                  # Giao diện (cổng đăng nhập Telegram, danh sách, các hộp thoại)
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
- **Đăng nhập bằng link bot Telegram**: web gọi `op=login_start` → `checklive_login_start()` tạo mã 32 ký tự (bảng `checklive_login_requests`, hạn 10 phút) → hiện nút **Mở Telegram để đăng nhập** trỏ `https://t.me/Dvfb_live_bot?start=cl_<mã>`. Người dùng bấm Start trong Telegram; workflow bot nhận `/start cl_<mã>` và ở node `Lưu người nhận` cập nhật `uid = from.id` (UID thật Telegram cung cấp, không phải người dùng nhập), `status='confirmed'`. Web hỏi `op=login_check` mỗi 2 giây → `checklive_login_poll(code)` chuyển `confirmed → used` nguyên tử và cấp **token phiên** ngẫu nhiên (lưu **hash** trong `checklive_web_sessions`, hạn 30 ngày). Web lưu token phiên trong `localStorage` (`checklive-web-session`) — **không lưu UID làm khoá truy cập**; `op=logout` xoá phiên. (Hàm `checklive_telegram_login` cho Telegram Login Widget vẫn giữ trong SQL nhưng không dùng — tránh bước xác minh điện thoại trên trình duyệt.)
- **Web** không đọc bảng trực tiếp, không giữ khoá Supabase. Mọi yêu cầu gửi kèm **token phiên**; node Postgres gọi `checklive_session_uid(token)` để tự suy ra UID (token sai/hết hạn → `{ok:false,error:'auth'}`), **không nhận `uid` từ trình duyệt**. Với `op=targets` gọi `checklive_user_targets(uid)` — hàm **chỉ trả các dòng có `owner_uid = uid`**, không trả cột nhạy cảm.
- **Thêm / Sửa / Tạm dừng / Theo dõi tiếp / Xóa trên web**: gửi `op=action` kèm token phiên + `action`, `url`, `note`, `name` (không cần mật khẩu/PIN); node Postgres gọi `checklive_web_action(p_action, p_url, p_note, p_name, p_owner_uid)` với UID suy ra từ token. Hàm **chỉ cập nhật/xóa nick có `owner_uid` = đúng UID đó** — không xem/sửa/xóa được nick của UID khác.
- **Nhận cảnh báo Telegram**: gửi `op=join` kèm token phiên + `name`, `test`; node Postgres gọi `checklive_telegram_join(p_uid, p_name, p_test)` với UID suy ra từ token — lưu UID vào `checklive_subscribers` và gửi tin nhắn thử qua bot (dùng `pg_net`, tối đa 1 tin thử / 15 giây cho mỗi UID; bot token đọc từ `checklive_settings.telegram_bot_token`, **không bao giờ trả về trình duyệt**).
- **Tắt/bật cảnh báo Telegram**: gửi `op=notify_pref` kèm token phiên (không cần `enabled` để đọc trạng thái; gửi `enabled=0` để tắt, `enabled=1` để bật); node Postgres gọi `checklive_telegram_pref(uid, notify_enabled)` — lưu cột `checklive_subscribers.notify_enabled` (mặc định `true`). Workflow quét đọc danh sách UID có `notify_enabled = false` và bỏ qua họ khi gửi Telegram (vẫn gửi OneSignal bình thường).
- **Quyền trong Supabase**: `anon` / `authenticated` **không** đọc/ghi trực tiếp được bảng nào và **không gọi được hàm nào**; quyền chỉ cấp cho `service_role` / chủ bảng (n8n dùng node Postgres đã liên kết). Bảng `checklive_targets` bị gỡ khỏi Realtime công khai.
- **Bot Telegram**: `/add` gán `owner_uid` = UID người gửi và nhận link Facebook / Instagram / TikTok (lưu `platform`); `/list`, `/ds`, `/links`, `/all`, `/danhsach`, `/tim` chỉ trả các nick có `owner_uid` = đúng UID người hỏi (có nhãn nền tảng Facebook/Instagram/TikTok).
- **Kiểm tra đa nền tảng**: workflow quét dò Facebook (`mbasic.facebook.com`, UA app FB, không redirect), Instagram (trang hồ sơ `www.instagram.com/<username>/` với UA crawler `facebookexternalhit/1.1` — đọc `og:title`/`og:image` + JSON `full_name`/`profile_pic_url`/`pk` để có trạng thái, tên, UID, avatar), TikTok (`www.tiktok.com/oembed?url=…/@username` + trang hồ sơ UA crawler lấy nickname/avatar từ `og:title`/`og:image`). Cookie Facebook (`fb_cookie`) **chỉ gửi cho Facebook**, không gửi sang Instagram/TikTok. Chỉ kết luận LIVE/DIE khi nền tảng trả bằng chứng rõ ràng; phản hồi bị chặn/không đủ dữ liệu giữ nguyên trạng thái cũ (unknown/error).
- **Cảnh báo**: workflow quét chỉ gửi Telegram cho **chủ nick** (`owner_uid`) + **admin** (`telegram_chat_id`, nếu bật), không phát cho toàn bộ người đăng ký; tin cảnh báo Telegram gửi kèm **ảnh đại diện** (`sendPhoto` + caption, tự lùi về tin chữ nếu chưa có ảnh); bot `/add` cũng gửi kèm ảnh đại diện và lưu `avatar_url` vào bảng; khi trích ảnh, n8n chọn URL **kích thước lớn nhất** trong `og:image` / `profile_picture` (ưu tiên ảnh lớn thay vì thumbnail 200×200) để ảnh gửi Telegram không bị mờ; OneSignal chỉ đẩy theo `include_aliases: { external_id: [owner_uid] }`.

> 🔐 **Bảo mật:** muốn xem/sửa danh sách của UID nào phải có **token phiên** do chính tài khoản Telegram đó đăng nhập mà có — biết UID của người khác không đủ để xem (web không còn ô nhập UID). Đăng nhập đi qua bot `@Dvfb_live_bot` bằng link `?start=cl_<mã>` nên **không cần `/setdomain` BotFather** và không bị xác minh điện thoại trên trình duyệt. Token phiên lưu trong trình duyệt; máy dùng chung nên bấm **Đăng xuất** sau khi dùng. Trang không lộ UID của người khác khi thêm trùng link.

## 3. Cài đặt lần đầu (Supabase + n8n + web)

### Bước 1 — Chạy SQL trong Supabase

Mở **Supabase → SQL Editor → New query**, dán toàn bộ nội dung file `site/supabase-public-read.sql` rồi bấm **Run** (chạy lại nhiều lần vẫn an toàn).

File này:
- Thêm cột `owner_uid`, `avatar_url`, `platform` (`facebook` | `instagram` | `tiktok`, mặc định `facebook` cho dữ liệu cũ) + chỉ mục; gán nick cũ chưa có chủ cho UID admin trong `telegram_chat_id` để không mất dữ liệu.
- Thu hồi quyền đọc/ghi trực tiếp bảng `checklive_targets` của `anon`/`authenticated` và gỡ bảng khỏi Realtime công khai.
- Tạo `public.checklive_normalize_target(p_raw)` (chuẩn hoá link Facebook: `facebook.com/ten.nick`, `profile.php?id=…`, `/people/…/<id>`, `/pages/…/<id>`, `/pg/<username>`, `fb.com/…`, username hoặc ID số dán trần; từ chối link bài viết / ảnh / video / nhóm; link `/share/…` được workflow web mở redirect trước, nếu không mở được mới báo lỗi kèm hướng dẫn) và `public.checklive_normalize_social(p_raw)` (chuẩn hoá link **Instagram** `instagram.com/<username>` → `https://www.instagram.com/<username>/`, **TikTok** `tiktok.com/@<username>` → `https://www.tiktok.com/@<username>`, từ chối link bài viết/reel/story/video).
- Tạo `public.checklive_user_targets(p_uid)` — chỉ trả nick có `owner_uid` = đúng UID truyền vào.
- Tạo `public.checklive_web_action(p_action, p_url, p_note, p_name, p_owner_uid)` — **không cần mã PIN**, chỉ đúng UID sở hữu; thêm link lưu trạng thái `pending` (Đang chờ) kèm ghi chú tối đa 300 ký tự. Vì mỗi link Facebook chỉ theo dõi 1 lần trong bảng, nếu nick đã được UID khác theo dõi thì web báo “Nick này đã có trong danh sách theo dõi.” (không lộ nick thuộc ai).
- Tạo `public.checklive_telegram_join(p_uid, p_name, p_test)` — lưu UID vào `checklive_subscribers` và gửi tin thử qua `pg_net` (`net.http_post` gọi `api.telegram.org/bot<token>/sendMessage`).
- Bật `pgcrypto`, tạo các bảng `checklive_web_sessions`, `checklive_login_requests` và các hàm đăng nhập: `checklive_login_start()` (tạo mã `?start=cl_<mã>` hạn 10 phút), `checklive_login_poll(p_code text)` (đổi mã đã được bot xác nhận → token phiên 30 ngày), `checklive_session_uid(p_token text)` (đổi token phiên → UID, token sai/hết hạn trả `null`), `checklive_logout(p_token text)`; hàm `checklive_telegram_login(p_user jsonb)` cho Telegram Login Widget vẫn giữ nhưng không dùng.
- Thêm các khoá cấu hình mặc định `onesignal_app_id`, `onesignal_api_key`, `site_url` (nếu chưa có).

**Đăng nhập web hoạt động thế nào:** web hiện nút **Mở Telegram để đăng nhập** (`https://t.me/Dvfb_live_bot?start=cl_<mã>`). Bấm nút, trong Telegram bấm **Start** (hoặc gửi `/start`) — bot xác nhận mã bằng UID thật của tài khoản Telegram; quay lại trang, web tự đăng nhập trong vài giây. Không cần cấu hình domain trong BotFather, không bị xác minh điện thoại trên trình duyệt.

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

Kiểm tra webhook bằng curl (không có token phiên phải bị từ chối):

```bash
curl -s -X POST "https://<n8n-cua-ban>/webhook/checklive-web" -d "op=targets"
```

Kết quả đúng: `{"ok":false,"error":"auth"}` — không có token phiên thì không trả dữ liệu. Muốn xem dữ liệu thật hãy mở web và đăng nhập bằng Telegram.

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

1. Tạo ứng dụng **Web Push** trên [OneSignal](https://onesignal.com) cho đúng tên miền (origin) `https://huithienthanh.vercel.app` — **không dùng lại app của tên miền cũ** (vd `chonanhnhanh.vn`): mỗi app Web Push OneSignal gắn với 1 origin, app cũ sẽ làm SDK không khởi tạo được trên Vercel (nút bị kẹt “Đang chuẩn bị thông báo…”).
   - Site URL nhập `https://huithienthanh.vercel.app` (không kèm `/checklive/`).
   - Chọn **Custom Code** (hoặc Typical Site → Advanced Push Settings → Customize service worker paths: path/scope `/checklive/push/onesignal/`, filename `OneSignalSDKWorker.js`) để khớp với `serviceWorkerPath` trong `js/app.js`.
2. Điền **App ID** mới vào `ONESIGNAL_APP_ID` trong `js/config.js` (chỉ App ID công khai — **không** đặt App API Key vào web).
3. Điền `onesignal_app_id` + `onesignal_api_key` (App API Key của app mới) trong `checklive_settings` + `site_url` (link mở khi bấm thông báo):

```sql
insert into public.checklive_settings (key, value) values
  ('onesignal_app_id', '<ONESIGNAL_APP_ID>'),
  ('onesignal_api_key', '<ONESIGNAL_APP_API_KEY>'),
  ('site_url', 'https://huithienthanh.vercel.app/checklive/')
on conflict (key) do update set value = excluded.value;
```

4. Workflow n8n **không cần node Set cấu hình** và **không nhúng App API Key vào JSON workflow** (repo công khai): node `Lấy cấu hình và người nhận` đọc `onesignal_app_id`, `onesignal_api_key`, `site_url` từ bảng `checklive_settings`; nếu `site_url` trống hoặc còn là `chonanhnhanh.vn` thì workflow tự dùng `https://huithienthanh.vercel.app/checklive` khi tạo link thông báo.
5. Khi nick đổi trạng thái, ngoài tin Telegram cho **chủ nick** (và admin), workflow gửi 1 push OneSignal **chỉ tới thiết bị của chủ nick** qua `include_aliases: { external_id: [owner_uid] }` (trang gọi `OneSignal.login(uid)` khi đã có UID Telegram):
   - Tiêu đề: `🔴 CheckLive — NICK ĐÃ DIE` / `🟢 CheckLive — NICK ĐÃ LIVE TRỞ LẠI`
   - Nội dung: `Tên FB (UID …) · DIE/LIVE · giờ VN · ghi chú`
   - URL khi bấm: `<site_url>/?nick=<link Facebook>` (hoặc link Facebook nếu chưa có `site_url`).
   - Muốn nhận push, thiết bị phải **đăng nhập bằng Telegram trên trang** rồi bấm 🔔 **Bật thông báo** (OneSignal gắn `external_id` = UID của phiên đăng nhập). Không còn phát cho tất cả người đăng ký.
6. Thử gửi tới đúng 1 UID (thay key/app id/owner uid/site):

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

Kết quả trả về `{"id":"...","recipients":...}`; thiết bị đã đăng nhập đúng UID đó + bấm 🔔 sẽ nhận thông báo, bấm vào mở đúng link.

> Lưu ý: OneSignal Web Push cần trang chạy **HTTPS** (Vercel/GitHub Pages đều có sẵn). Nếu sau 12 giây SDK không khởi tạo được, trang báo **Chưa bật được thông báo** kèm hướng dẫn thay vì kẹt ở “Đang chuẩn bị thông báo…”. Trên iPhone/iPad cần **cài ứng dụng vào Màn hình chính** rồi mở từ biểu tượng CheckLive; trang hiện hướng dẫn khi vào **Cài đặt thông báo trên ứng dụng** (nút 🔔) → **Bật thông báo**. Bấm lại để **Tắt thông báo**; trạng thái hiển thị rõ: `Đã bật thông báo trên ứng dụng` / `Đã tắt thông báo trên thiết bị này` / `Thông báo đang bị chặn` / `Cần cài ứng dụng vào Màn hình chính`.

Các file service worker không đụng nhau: `sw.js` (giao diện, cache) và `push/onesignal/OneSignalSDKWorker.js` (OneSignal).

## 5. Đăng nhập Telegram và dùng trang

- **Mở trang lần đầu:** trang hiện nút **Mở Telegram để đăng nhập**. Bấm nút → Telegram mở bot `@Dvfb_live_bot` với `/start cl_<mã>` → bấm **Start** → quay lại trang, web tự nhận token phiên và hiện ngay danh sách nick của đúng tài khoản Telegram đó. Phiên được ghi nhớ trên thiết bị (`localStorage` khoá `checklive-web-session`, hạn 30 ngày). Mã có hiệu lực 10 phút; hết hạn bấm **Tạo mã mới** rồi mở Telegram lại. Muốn đổi tài khoản bấm **Nhận thông báo Telegram** → **🚪 Đăng xuất** rồi đăng nhập lại.
- **Ai đã từng `/add` bằng bot:** nick thuộc đúng UID Telegram đã gửi `/add`; đăng nhập bằng đúng tài khoản Telegram đó để thấy.
- **Không nhập được UID người khác:** web không có ô nhập UID; token phiên chỉ được cấp sau khi chính tài khoản Telegram bấm Start xác nhận mã, nên biết UID người khác cũng không xem/sửa được.
- **Thao tác trên thẻ:** `⏸ Tạm dừng` / `▶️ Theo dõi tiếp`, `✏️ Sửa` (tên hiển thị + ghi chú), `📤 Gửi link` (chia sẻ / sao chép link), `🗑 Xóa` — **không cần mã PIN**, bấm là thực hiện ngay.
- **Thao tác đi qua webhook n8n** và **chỉ áp dụng cho nick thuộc đúng UID sở hữu**; không xem/sửa/xóa được nick của UID khác, không cần và không lộ khoá Supabase. Kết quả ghi vào `checklive_targets` ngay lập tức; trang tự tải lại danh sách theo UID và n8n dùng bảng này ở lượt quét kế tiếp.
- **Thêm link + ghi chú trên web:** bấm **➕ Thêm link theo dõi** → dán link Facebook / Instagram / TikTok + ghi chú (tuỳ chọn, tối đa 300 ký tự) → **Thêm vào theo dõi**. Link chia sẻ rút gọn Facebook (`facebook.com/share/…`) được web tự mở redirect thành hồ sơ/Trang rồi thêm như link thường; nếu là bài viết/reel/video hoặc mã hỏng, biểu mẫu báo lỗi kèm hướng dẫn sao chép link hồ sơ.

   Nếu hợp lệ, n8n **dò ngay** `mbasic.facebook.com` + tải trang hồ sơ (khi LIVE) để lấy **trạng thái LIVE/DIE, tên FB, UID FB và ảnh đại diện** rồi trả về web — thẻ hiện đủ thông tin ngay, giống tin bot `/add` trả lời trong Telegram. Nick vẫn gắn với **UID Telegram của bạn** (`owner_uid`); nếu Facebook không trả kết quả, nick tạm ở **ĐANG CHỜ** và lượt quét kế tiếp (khoảng 1 phút) sẽ tự cập nhật. Nếu link sai, link bài viết/ảnh/nhóm, nick đã có hoặc link `/share/…` không mở được thành hồ sơ/Trang, biểu mẫu hiện lỗi tiếng Việt rõ ràng.

- **Nhận cảnh báo Telegram:** bấm **🔔 Nhận thông báo Telegram**:
  1. Cửa sổ hiện UID Telegram đang đăng nhập (lấy từ phiên, không phải nhập tay) và trạng thái **Đang bật / Đã tắt thông báo Telegram**.
  2. Bấm **📨 Gửi thử lại** — trang gọi webhook (`op=join`) kèm token phiên để lưu UID vào danh sách người nhận và gửi **tin nhắn thử** qua bot tới Telegram của bạn.
  3. Muốn tắt cảnh báo Telegram: bấm **🔕 Tắt thông báo Telegram** (đổi thành **🔔 Bật thông báo Telegram** để bật lại). Tắt Telegram **không** tắt thông báo trên ứng dụng; vẫn có thể bấm **Gửi thử lại** để kiểm tra bot.
  4. Thấy tin thử là thành công; cần đổi tài khoản thì bấm **🚪 Đăng xuất** rồi đăng nhập lại bằng Telegram.

## 6. Kiểm thử & xử lý sự cố

- **Trang báo “Trang chưa được kết nối dữ liệu”:** chưa điền `WEBHOOK_URL` thật trong `js/config.js` (đang còn `YOUR-N8N-DOMAIN`), hoặc file `config.js` chưa được deploy lại.
- **Trang báo “Không tải được dữ liệu” / “Mất kết nối”:** kiểm tra workflow `checklive-web-api.json` đã **Active**, đúng Production URL, node **Postgres xử lý** đã chọn credential Supabase và chạy được; đã chạy `supabase-public-read.sql` bản mới (có hàm `checklive_user_targets`, `checklive_web_action` 5 tham số, `checklive_telegram_join`). Thử curl ở Bước 2 để tách lỗi webhook/CSDL; bấm **↻** hoặc **Thử lại**.
- **Webhook trả `{"ok":false,"error":"server"}`:** xem tab **Executions** của workflow web: thường do chưa chạy SQL hoặc node Postgres chưa chọn credential / lỗi kết nối DB.
- **Lỗi CORS trên trình duyệt:** kiểm tra node **Trả về web** còn header `Access-Control-Allow-Origin: *` và node **Webhook CheckLive** có `Allowed Origins (CORS) = *`; trang gửi dạng form (`application/x-www-form-urlencoded`) nên không cần preflight.
- **Chưa thấy danh sách:** kiểm tra đã bấm **Đăng nhập bằng Telegram** và đăng nhập đúng tài khoản; nick cũ chưa có chủ phải chạy lại SQL để gán cho UID admin trong `telegram_chat_id`. Nếu báo “Phiên đăng nhập hết hạn” hãy đăng nhập lại.
- **Bấm “Mở Telegram để đăng nhập” không tự đăng nhập:** kiểm tra đã bấm **Start** trong bot (đúng bot `@Dvfb_live_bot`), workflow bot Telegram đang **Active** với bản mới nhất (có xác nhận `login_code` ở node `Lưu người nhận`), và đã chạy SQL bản mới (có bảng `checklive_login_requests`). Mã hết hạn sau 10 phút → bấm **Tạo mã mới**.
- **Webhook trả `{"ok":false,"error":"auth"}`:** chưa có token phiên hoặc token hết hạn/không hợp lệ — đăng nhập lại trên web. Kiểm tra đã chạy SQL bản mới (có bảng `checklive_web_sessions`, `checklive_login_requests` + các hàm `checklive_login_start/poll`) và import `checklive-web-api.json` + `checklive-telegram-bot.json` bản mới.
- **Không thấy nick vừa thêm bằng bot:** nick do `/add` trong Telegram thuộc đúng UID người gửi; đăng nhập bằng đúng tài khoản Telegram đó để thấy. Nick thêm trên web thì thuộc UID đang đăng nhập.
- **Chờ cập nhật trạng thái:** tối đa 20 giây (trang tự làm mới qua webhook), hoặc bấm nút làm mới ↻ ở đầu trang.
- **Không nhận được tin thử / đăng nhập báo “Chưa cấu hình bot”:** kiểm tra `telegram_bot_token` trong `checklive_settings`, đã bật extension `pg_net` + `pgcrypto` và chạy lại `supabase-public-read.sql`; sau đó bấm Start trong bot và **Gửi thử lại**.
- **“Nick này đã có trong danh sách theo dõi.”:** mỗi link Facebook chỉ theo dõi 1 lần trong bảng; nếu nick đã thuộc UID khác thì web không tiết lộ nick thuộc ai và không cho thêm trùng.

## 7. Ghi chú kỹ thuật & bảo mật

- `js/app.js` dùng `fetch` gửi `application/x-www-form-urlencoded` tới `WEBHOOK_URL` với `cache: 'no-store'`; không có thư viện Supabase, không có anon key, không có service_role key, không có Realtime.
- Các hàm SQL trong `supabase-public-read.sql` là `security definer`, `set search_path = public, pg_temp`; quyền thực thi chỉ cấp cho `service_role` (và chủ bảng là user Postgres mà n8n dùng). `anon` / `authenticated` bị thu hồi toàn bộ quyền bảng và hàm.
- `checklive_user_targets` chỉ chọn đúng các cột cần hiển thị (không trả `last_notified_status`, `consecutive_errors`, `last_source`…), lọc `owner_uid = btrim(p_uid)` và giới hạn 1000 dòng.
- `checklive_web_action` **không dùng mã PIN**; chỉ yêu cầu UID hợp lệ (suy ra từ token phiên) và mọi câu `select/update/delete` đều có điều kiện `owner_uid = v_owner`. Chỉ chủ nick (đúng UID Telegram) thao tác được trên nick của mình.
- **Token phiên** do `checklive_login_poll` cấp sau khi bot Telegram xác nhận mã `?start=cl_<mã>` bằng UID thật `from.id`; DB chỉ lưu `encode(digest(token,'sha256'),'hex')`, token hết hạn sau 30 ngày; mã đăng nhập chỉ dùng 1 lần và hết hạn sau 10 phút. Webhook **không nhận `uid` từ trình duyệt** — mọi op dữ liệu (`targets`, `action`, `join`) đều phải có token phiên hợp lệ; thiếu/sai token trả `{"ok":false,"error":"auth"}`.
- Hook n8n là endpoint công khai (giống mọi webhook) nhưng dữ liệu và thao tác ghi đều yêu cầu token phiên hợp lệ. **Không** đặt khoá bí mật trong `config.js` hoặc trong mã nguồn trang; không chia sẻ token phiên/UID của mình cho người khác.
- `checklive_telegram_join` không trả về bot token hay dữ liệu người nhận khác; chỉ trả `{ok, uid, test}` và chỉ chạy cho UID của token phiên.
- **Chống sửa F12 / localStorage / gia hạn ảo:** trình duyệt không giữ khoá Supabase và không gọi trực tiếp DB; sửa `localStorage` (uid, token, tên…) chỉ đổi phần hiển thị, còn server luôn suy ra UID từ token đã hash trong `checklive_web_sessions` và tự kiểm tra `checklive_member_access` + `checklive_web_action` trong DB. Không có op nào cho phép trình duyệt ghi `status`, `paid_until`, `trial_ends_at` hay `owner_uid`.
- **Khoá bảng bí mật:** `supabase-public-read.sql` khẳng định lại `enable row level security` + `revoke all ... from public, anon, authenticated` cho `checklive_settings` (bot token, cookie, secret SePay, API key OneSignal, khoá admin) và `checklive_subscribers`; chỉ `service_role`/chủ bảng (n8n) được đọc ghi. Mọi hàm `security definer` đều `revoke ... from public, anon, authenticated` và chỉ `grant execute ... to service_role`.
- **Chống đầu độc giao diện/cảnh báo:** web escape toàn bộ tên, ghi chú, URL, avatar trước khi render; SQL cắt ngắn và gộp xuống dòng/ký tự điều khiển trong `display_name` (≤120) và `note` (≤300) để không chèn dòng giả vào tin cảnh báo Telegram. Khoá admin so sánh bằng SHA-256 (không còn MD5).
- Định dạng thời gian: `ngày/giờ/phút/giây`, bỏ đơn vị 0 ở đầu, giữ các đơn vị nhỏ hơn khi đã bắt đầu; dưới 1 giây hiện `0,42 giây` (không dùng `ms`). Thời gian đổi trạng thái lấy từ `last_changed_at`; **thời gian xử lý = `last_changed_at` − `created_at`** (từ lúc thêm nick đến lúc chuyển đổi trạng thái), không dùng `last_latency_ms` (thời gian webhook dò nick chạy) để hiển thị.

## 8. Dùng thử miễn phí & thu phí 30.000đ/tháng (VietQR + SePay)

- **Dùng thử miễn phí** cho mỗi UID Telegram, tính từ lần đầu dùng (web hoặc bot) — hàm `checklive_member_access` tự tạo bản ghi dùng thử và kiểm tra hạn. Admin UID trong `telegram_chat_id` (`5947873490`) được dùng miễn phí không giới hạn. Web hiện banner 🎁 báo trạng thái dùng thử; bot `/start` trả lời kèm trạng thái gói đang hoạt động hoặc đã hết hạn.
- **Chỗ thanh toán trên web:** khách đang dùng thử hoặc đã trả phí luôn thấy nút **💳 Thanh toán / Gia hạn** (trong banner đầu trang và thanh thao tác). Bấm nút → hệ thống **tạo mã QR ngay** (chỉ tạo khi khách bấm, không tự tạo khi vừa mở trang). Khi hết hạn dùng thử, web hiện hộp thoại buộc gia hạn nhưng **không tự tạo mã** — khách bấm nút **“💳 Tạo mã QR thanh toán 30.000đ”** mới tạo; khách có thể đóng hộp thoại thanh toán chủ động để quay lại danh sách.
- **Mã QR:** VietQR `30.000đ/tháng` (mã `SEVQRxxxxxx`, ảnh QR tạo từ `qr.sepay.vn`, hiệu lực 15 phút); web tự kiểm tra mỗi 5 giây và **tự mở khoá** khi SePay xác nhận đúng mã + đủ tiền. Nếu khách đóng hộp thoại sau khi đã tạo mã, web vẫn tiếp tục kiểm tra ngầm và tự cập nhật khi nhận tiền.
- **Khi thanh toán thành công:** web tự hiện thông báo **Thanh toán thành công** + banner `✅ Gói sử dụng còn hạn đến …` (không cần tải lại trang); bot Telegram tự gửi tin `✅ CheckLive đã nhận thanh toán 30.000đ · Gói sử dụng: 30 ngày · Hạn sử dụng đến: … (giờ VN)` tới đúng UID đã trả tiền; **ứng dụng cũng nhận thông báo OneSignal** `✅ CheckLive — Thanh toán thành công` / `Đã cộng 30 ngày · Hạn sử dụng đến … (giờ VN)` tới đúng thiết bị đã bật thông báo của UID đó (nếu đã cấu hình `onesignal_app_id` + `onesignal_api_key` và khách đã bật thông báo trên ứng dụng). Bot Telegram cũng báo hết hạn kèm link web; khoá `/add`, `/list` và nút thao tác cho đến khi gia hạn.
- Gói **30.000đ = 30 ngày**, **cộng dồn** mỗi lần thanh toán: nếu đang còn hạn trả phí thì cộng tiếp vào `paid_until`; nếu còn dùng thử thì cộng tiếp sau khi hết dùng thử; hết hạn thì tính từ lúc thanh toán. Dữ liệu nick không bị xoá khi hết hạn.
- **Quản trị viên = UID Telegram trong `telegram_chat_id` (`5947873490`) — admin vĩnh viễn, miễn phí:** admin đăng nhập bằng Telegram như người dùng thường (bấm **Mở Telegram để đăng nhập** → bot → Start), không còn nút hay khoá đăng nhập quản trị trên web. Admin **thấy toàn bộ nick của tất cả người dùng** trên web (và sửa/xoá/tạm dừng được tất cả), bot `/list` admin cũng thấy tất cả, không bị giới hạn dùng thử/thanh toán. Người dùng thường chỉ thấy nick của UID mình.
- **Đã bỏ cửa hậu đăng nhập quản trị web:** xoá `admin_web_key` khỏi `checklive_settings`, vô hiệu hoá hàm `checklive_admin_login` (chỉ còn stub luôn trả `disabled`, không đọc khoá, không tạo phiên), bỏ op `admin_login` khỏi workflow web và huỷ mọi phiên admin cũ để admin đăng nhập lại bằng Telegram; SQL luôn đặt `admin_lock_until = '0'` để admin không bị tạm khoá. Nếu cần khôi phục admin sau này, chỉ cần đặt `telegram_chat_id` = UID Telegram của admin.
- Cấu hình trong `checklive_settings`: `telegram_chat_id=<UID admin>`, `trial_hours=24`, `price_vnd=30000`, `paid_days=30`, `bank_code=VietinBank`, `bank_account_no=100884944760`, `bank_account_name=LAM NAM PHUOC`, `sepay_webhook_secret=<secret SePay>` (secret chỉ lưu trong DB, **không** đưa vào repo/web).
- Workflow n8n `n8n/checklive-payment.json`: Webhook **`POST https://wsm.congtubaclieu.com.vn/webhook/checklivepay`** nhận webhook SePay (xác thực HMAC-SHA256 bằng `X-SePay-Signature` + `X-SePay-Timestamp`, đọc `sepay_webhook_secret` từ DB). Node `Chuẩn hoá SePay` lấy **raw body từ binary (base64) của Webhook Raw Body** — không parse rồi `JSON.stringify` lại vì sẽ làm lệch chữ ký; SQL dùng `extensions.hmac` (pgcrypto trên Supabase) và kiểm tra timestamp ±5 phút → gọi `checklive_payment_confirm` (chống trùng theo `id` giao dịch, tìm mã `SEVQR…` trong `content`, kiểm tra `transferAmount`, gia hạn `paid_until`) → trả đúng `{"success":true}` khi hợp lệ (HTTP 200). Nếu sai, trả `{"success":false,"message":"missing secret" | "invalid timestamp" | "invalid signature", ...}` để dễ chẩn đoán. Trong SePay → Webhooks: URL phải có `/webhook/checklivepay`, chọn bảo mật **HMAC-SHA256** với đúng secret đã lưu trong DB, định dạng dữ liệu **JSON** (mặc định).
- Kiểm tra nhanh secret trong Supabase SQL Editor: `select key, length(value) as len from public.checklive_settings where key = 'sepay_webhook_secret';` — `len` phải lớn hơn 20 và giá trị phải trùng khớp với Secret Key đang cấu hình ở SePay (nhập lại cả 2 nơi nếu nghi ngờ).
- **Chống gian lận thanh toán:** webhook SePay chỉ chấp nhận đúng chữ ký HMAC-SHA256 trên raw body gốc + timestamp trong ±5 phút; chống trùng theo `transaction_id`; chỉ xử lý `transferType = 'in'`; mã QR phải đang `pending`, còn hạn 15 phút, đúng UID và `transferAmount >= amount`; `checklive_payment_confirm` khoá dòng thanh toán (`FOR UPDATE`) để hai webhook đồng thời không cộng ngày hai lần. Không có đường nào từ trình duyệt gọi trực tiếp hàm xác nhận thanh toán (chỉ `service_role`/n8n).

## 9. Trang giới thiệu dịch vụ (PR / landing page)

- `pr.html` + `css/pr.css`: trang giới thiệu và bán gói CheckLive (hero, tính năng, cách hoạt động 3 bước, 3 nền tảng Facebook/Instagram/TikTok, bảng giá gói 30.000đ/30 ngày, FAQ, kêu gọi dùng thử). Trang tĩnh 100%, không cần ảnh/font ngoài, tự co giãn điện thoại/máy tính.
- Link **✨ Tìm hiểu dịch vụ CheckLive** ở cổng đăng nhập, footer app và các nút CTA đều trỏ về app `./` (đăng nhập Telegram / dùng thử). Có thể tách `pr.html` + `css/pr.css` lên tên miền riêng khi mua tên miền mới; chỉ cần sửa các link `href="./"` thành địa chỉ app CheckLive.
- Trang PR chỉ là nội dung giới thiệu tĩnh, **không** chứa khoá hay dữ liệu người dùng; mọi thao tác thật vẫn diễn ra ở app và được kiểm tra phía máy chủ.
- `policy.html`: Điều khoản sử dụng, Chính sách bảo mật, Thanh toán & hoàn tiền, Liên hệ hỗ trợ (link ở footer app, footer PR và trang PR). `og-pr.png` là ảnh chia sẻ Facebook 1200×630 cho trang PR.

## 10. Tiện ích vận hành & kinh doanh (đã tích hợp)

- **Nhắc sắp hết hạn:** workflow `n8n/checklive-reminders.json` chạy mỗi 10 phút, gọi `checklive_due_reminders()` (bảng `checklive_reminder_log` chống gửi trùng) để nhắc trước **3 giờ / 1 giờ** khi hết dùng thử và **3 ngày / 1 ngày** khi gói trả phí sắp hết hạn — gửi Telegram (nếu chưa tắt) + thông báo ứng dụng (OneSignal). Admin được miễn nhắc.
- **Kiểm tra ngay trên từng thẻ:** nút **⚡ Kiểm tra ngay** gọi `action=check` → workflow web dò ngay FB/IG/TikTok và cập nhật thẻ; giới hạn 15 giây/lần/nick để tránh lạm dụng.
- **Thao tác hàng loạt & sắp xếp:** thêm nhiều link cùng lúc (mỗi dòng một link, tối đa 20 dòng/lần); sắp xếp **Mới thêm trước / Vừa đổi trạng thái / Tên A–Z**; lọc **📝 Có ghi chú**; nút **⏸ Tạm dừng tất cả / ▶️ Theo dõi tiếp tất cả** (`action=pause_all|resume_all`); nút **⬇️ Xuất CSV** danh sách nick.
- **Gói cước & thanh toán nhiều tháng:** trong hộp thoại thanh toán chọn **1 tháng 30.000đ / 3 tháng 80.000đ / 6 tháng 150.000đ / 1 năm 300.000đ** (tiết kiệm so với trả từng tháng; cấu hình `price_vnd`, `price_3m`, `price_6m`, `price_12m` trong `checklive_settings`). `op=payment_start` gửi `months`, `ref_code`; SQL `checklive_payment_start(uid, months, ref_code)` tính đúng số tiền/số ngày và ghi nhận người giới thiệu.
- **Mã giới thiệu & ví hoa hồng 10%:** mỗi tài khoản có mã riêng dạng `CL…` (tạo tự động khi dùng lần đầu, hiển thị ở banner đầu trang kèm số dư ví). Khách nhập mã người giới thiệu khi tạo mã QR; nếu hợp lệ (không phải mã của chính mình), khi giao dịch được xác nhận, người giới thiệu được cộng **10% số tiền đã nạp** vào `checklive_members.wallet_balance`, ghi log `checklive_wallet_tx` và nhận tin Telegram báo hoa hồng. Mã sai sẽ báo lỗi và không tạo QR.
- **Hỗ trợ khách hàng:** nút nổi **💬 Hỗ trợ** mở hướng dẫn gửi mã giao dịch `SEVQR…` cho admin + link `SUPPORT_URL` trong `js/config.js` (mặc định `https://t.me/Dvfb_live_bot?start=admin`); hộp thoại thanh toán cũng nhắc “Sau 5 phút chưa kích hoạt? Liên hệ hỗ trợ”.
- **Lệnh bot Telegram cho khách:** `/main` (hoặc `/help`, `/huongdan`) trả lời **đầy đủ hướng dẫn** tất cả lệnh, cách đăng nhập web, cảnh báo, dùng thử và bảng giá; `/admin` (hoặc link `/start admin`, `/start hotro`) gửi nút **💬 Nhắn admin** mở Telegram cá nhân của admin. Đặt `admin_username` (không có `@`) trong `checklive_settings` để nút dùng `https://t.me/<username>`; nếu để trống sẽ dùng `tg://user?id=<telegram_chat_id>`. Hai lệnh này vẫn trả lời được kể cả khi khách hết hạn dùng thử/gói.
- **Quản lý phiên:** nút **🛡️ Đăng xuất thiết bị khác** trong modal Telegram gọi `op=logout_all` → `checklive_logout_others(token)` xoá mọi phiên khác của cùng UID, giữ phiên hiện tại.
- **Cảnh báo lỗi workflow:** workflow `n8n/checklive-error-alerts.json` dùng **Error Trigger** gửi Telegram cho admin khi workflow lỗi (workflow, node, thông báo lỗi, link execution). Sau khi import, mở **Settings** của từng workflow (quét, web, bot, payment, nhắc hạn) → chọn **Error Workflow = CheckLive — Cảnh báo lỗi workflow (Telegram admin)**; hoặc đặt làm Error Workflow mặc định của n8n.
- **Dự phòng admin:** admin là UID trong `checklive_settings.telegram_chat_id` (`5947873490`), không còn khoá web. Nếu đổi admin, chạy: `update public.checklive_settings set value = '<UID_admin_moi>' where key = 'telegram_chat_id';` rồi đăng nhập Telegram bằng UID đó. Nên bật 2FA cho tài khoản Telegram admin.
- **Sao lưu:** bật **Supabase → Database → Backups** (gói có hỗ trợ) hoặc định kỳ chạy `pg_dump` cho các bảng `checklive_targets`, `checklive_members`, `checklive_payments`, `checklive_sepay_events`, `checklive_web_sessions`, `checklive_subscribers`, `checklive_settings` và giữ bản sao ngoài máy chủ.


## 11. Tính năng nâng cao (bản mới)

- **Chia sẻ link vào CheckLive (PWA Share Target):** `manifest.webmanifest` có `share_target` (`./?share=1`) — trên điện thoại bấm Chia sẻ link Facebook/Instagram/TikTok → chọn CheckLive để điền sẵn link vào form thêm nick. Có shortcut `./?add=1` mở thẳng form thêm link.
- **Mã giới thiệu tự động:** link `https://huithienthanh.vercel.app/checklive/?ref=CLxxxxxxxx` hoặc bot `/start ref_CLxxxxxxxx` — web lưu mã vào `localStorage`, tự điền vào ô mã giới thiệu khi thanh toán; nút **Sao chép link** trong banner ví tạo link giới thiệu sẵn.
- **Ví hoa hồng dùng để gia hạn:** nút **Dùng số dư ví thanh toán** trong hộp thoại thanh toán gọi `op=wallet_pay` → SQL `checklive_wallet_pay(uid, months)` trừ `wallet_balance`, cộng dồn `paid_until`, ghi `checklive_wallet_tx` kind `renewal` (không phát sinh hoa hồng mới). Nếu ví chưa đủ, web báo số dư còn thiếu.
- **Cảnh báo riêng từng nick:** cột `checklive_targets.alert_mode` (`all` mặc định, `live`, `die`, `off`) chọn trong modal Sửa; workflow quét tôn trọng cài đặt này (lịch sử vẫn ghi bình thường).
- **Giờ yên tĩnh:** `checklive_members.quiet_enabled/quiet_start/quiet_end` (giờ VN) chỉnh trong modal Telegram, gọi `op=quiet_pref` → SQL `checklive_quiet_pref`; workflow quét bỏ gửi Telegram cho chủ nick trong khoảng giờ này, thông báo ứng dụng vẫn gửi.
- **Lịch sử LIVE/DIE & thời lượng LIVE:** bảng `checklive_status_history` ghi mỗi lần chuyển trạng thái (kèm `duration_sec` của phiên LIVE vừa kết thúc); `checklive_targets.live_started_at`, `live_seconds_total`; thẻ web hiện **Đang LIVE**, **Tổng LIVE** và nút **Lịch sử** (`op=history` → SQL `checklive_target_history`).
- **Bot kiểm tra ngay:** nút inline **⚡ Kiểm tra ngay** trên tin cảnh báo và lệnh `/check <link hoặc tên nick>` đánh dấu `force_check_at` để workflow quét ưu tiên nick đó ở lượt kế tiếp; `/main` hướng dẫn thêm các tính năng mới.
- **Báo cáo quản trị (chỉ admin Telegram):** nút **📊 Quản trị** trên web gọi `op=admin_stats` → SQL `checklive_admin_stats(uid)`: doanh thu hôm nay/tháng/tổng, 14 ngày gần nhất, đơn gần đây, top người giới thiệu, trạng thái dịch vụ (số nick, nick lỗi quét, thành viên, tổng ví) kèm xuất CSV.
- **Gợi ý iPhone/iPad:** modal thông báo hướng dẫn rõ Safari → Chia sẻ → Thêm vào Màn hình chính → mở CheckLive → Bật thông báo; Telegram vẫn là kênh chính.
