# CheckLive — Trang web tĩnh realtime (GitHub Pages + Supabase + OneSignal + PWA)

Trang web **tĩnh** (chỉ HTML/CSS/JS, không cần server/VPS) tải dữ liệu từ **Supabase** (bảng `checklive_targets` do **n8n** ghi mỗi phút) **theo đúng UID Telegram của người xem**: mỗi người chỉ thấy danh sách nick của mình, không thấy dữ liệu của người khác. Trang tự làm mới mỗi 20 giây qua hàm `checklive_user_targets(p_uid)`; bảng `checklive_targets` **không** mở đọc trực tiếp cho `anon`. Kèm sẵn:

- 🎨 **Logo + bộ icon** cài ứng dụng (PWA: Android, iPhone/iPad, desktop).
- 🔔 **Thông báo đẩy OneSignal** (tuỳ chọn): khách bấm nút 🔔 để bật; thiết bị được gắn với UID Telegram (`OneSignal.login(uid)`), n8n chỉ đẩy thông báo của nick thuộc đúng UID đó kèm **link** mở nhanh nick / trang Facebook khi trạng thái đổi; cũng có thể gửi tay từ OneSignal Dashboard với bất kỳ link nào.
- ➕ **Thêm link + ghi chú ngay trên web** (bảo vệ bằng **mã PIN**): dán link hồ sơ / Trang Facebook (hoặc username, ID số), thêm ghi chú — nick vào danh sách ở trạng thái **Đang chờ**, thuộc UID của bạn và được kiểm tra ở lượt quét tới. Link chia sẻ rút gọn `/share/…` vẫn gửi qua bot Telegram bằng `/add`.
- 🔔 **Nhận cảnh báo qua Telegram**: bấm **Nhận thông báo Telegram** → mở bot [@Dvfb_live_bot](https://t.me/Dvfb_live_bot) lấy UID (dãy số) → dán UID → **Lưu UID & gửi thử** để nhận tin nhắn thử, bắt đầu nhận cảnh báo LIVE / DIE **và** mở đúng danh sách theo dõi của UID đó.
- 🛠 **Quản lý ngay trên web** (bảo vệ bằng **mã PIN**): ✏️ **Sửa** tên/ghi chú, ⏸ **Tạm dừng** / ▶️ **Theo dõi tiếp**, 📤 **Gửi link**, 🗑 **Xóa** — tất cả ghi thẳng vào Supabase để n8n áp dụng ngay.
- 🕒 Mỗi nick hiển thị **thời gian đổi trạng thái** (`🔄 LIVE → DIE: …` / `DIE → LIVE: …`), **lần kiểm tra gần nhất** và **thời gian xử lý** (`⚡ Thời gian xử lý: 420 ms`) giống tin Telegram; khi nick vừa đổi trạng thái, thông báo nổi trên trang cũng ghi rõ thời gian đổi + thời gian xử lý. **Thời gian** luôn ghi theo ngày / giờ / phút / giây và bỏ các đơn vị 0 ở đầu: `59 giây`, `1 phút 5 giây`, `2 giờ 0 phút 7 giây`, `1 ngày 2 giờ 3 phút 4 giây`.
- 🔎 Tìm kiếm, lọc LIVE / DIE / Đang chờ / Tạm dừng, thống kê, deep link `?nick=…` (bấm thông báo mở trang sẽ tự tô sáng nick).
- 🌗 Giao diện sáng / tối, tối ưu điện thoại. **Mọi chữ trên giao diện đều là tiếng Việt đơn giản** — không hiện thuật ngữ kỹ thuật (Supabase, js, n8n, OneSignal, SQL…) cho người xem.

```
site/
├─ index.html                 ← trang chính
├─ css/style.css
├─ js/config.js               ← SỬA FILE NÀY: Supabase URL + anon key, OneSignal App ID, username bot Telegram
├─ js/app.js
├─ manifest.webmanifest       ← PWA (cài ứng dụng)
├─ sw.js                      ← service worker (offline + cập nhật)
├─ push/onesignal/OneSignalSDKWorker.js
├─ favicon.svg
├─ icons/                     ← logo + icon 192/512, maskable, apple-touch, favicon, notification 256
├─ supabase-public-read.sql   ← CHẠY trong Supabase SQL Editor (1 lần, chạy lại để nâng cấp)
└─ README.md
```

---

## 1. Chuẩn bị Supabase (1 lần — hoặc chạy lại file để nâng cấp)

Mở **Supabase → SQL Editor → New query** → dán toàn bộ [`supabase-public-read.sql`](supabase-public-read.sql) → **Run**.

File này:
- **Thu hồi quyền đọc trực tiếp** bảng `checklive_targets` của `anon`/`authenticated` (bỏ policy đọc công khai + bỏ bảng khỏi Realtime công khai).
- Thêm cột `owner_uid` (UID Telegram chủ nick) + chỉ mục; gán nick cũ chưa có chủ cho UID admin trong `telegram_chat_id` để không mất dữ liệu.
- Tạo hàm `public.checklive_user_targets(p_uid)` (`security definer`) — **chỉ trả các nick có `owner_uid` = đúng UID truyền vào**; UID sai/không có trả về danh sách rỗng. Trang tĩnh gọi hàm này theo UID đã lưu trên thiết bị.
- Tạo hàm `public.checklive_normalize_target(p_raw)` (chỉ gọi nội bộ) để chuẩn hoá link Facebook: `facebook.com/ten.nick`, `profile.php?id=…`, `/people/…/<id>`, `/pages/…/<id>`, `/pg/<username>`, `fb.com/…`, username hoặc ID số dán trần; từ chối link bài viết / ảnh / video / nhóm và báo rõ link `/share/…` cần gửi qua bot.
- Tạo hàm `public.checklive_web_action(p_pin, p_action, p_url, p_note, p_name, p_owner_uid)` để **Thêm link + ghi chú / Sửa / Tạm dừng / Theo dõi tiếp / Xóa** từ web — **chỉ chạy khi đúng mã PIN** và **chỉ thao tác trên nick thuộc đúng `p_owner_uid`**; `anon` không được cấp quyền ghi trực tiếp lên bảng. Thêm link sẽ gán `owner_uid`, chặn trùng và lưu nick ở trạng thái `pending` (Đang chờ) kèm ghi chú (tối đa 300 ký tự). Vì mỗi link Facebook chỉ theo dõi 1 lần trong bảng, nếu nick đã được UID khác theo dõi thì web báo “Nick này đã có trong danh sách theo dõi.” (không lộ nick thuộc ai).
- Tạo hàm `public.checklive_telegram_join(p_uid, p_name, p_test)` để khách **dán UID Telegram** (dãy số) → lưu vào `checklive_subscribers` (`channel = 'telegram'`, `verified = true`) và **gửi tin thử** qua bot Telegram bằng extension `pg_net` (`net.http_post` gọi `api.telegram.org/bot<token>/sendMessage`). Hàm này **không cần PIN** (không ai đoán được UID người khác), mỗi UID chỉ gửi thử tối đa 1 lần / 15 giây; bot token đọc từ `checklive_settings.telegram_bot_token` và **không bao giờ trả về trình duyệt**.
- Thêm các khoá cấu hình: `onesignal_app_id`, `onesignal_api_key`, `site_url`, `web_action_pin`. Bot token dùng khoá `telegram_bot_token` đã có sẵn từ schema n8n (`n8n/supabase-n8n-schema.sql`).
- **Không** cấp quyền cho `checklive_settings` (chứa `fb_cookie`, bot token, API key) và `checklive_subscribers` (chat id khách) — hai bảng này vẫn chỉ `service_role` đọc ghi.

> 📌 **Cần cho tin thử Telegram:** Supabase phải bật extension **`pg_net`** (file SQL tự chạy `create extension if not exists pg_net with schema extensions;`; nếu báo lỗi quyền, vào **Database → Extensions** bật `pg_net` rồi chạy lại file SQL) và đã điền `telegram_bot_token` (Bot Token của `@Dvfb_live_bot`). Chưa có token thì UID vẫn được lưu nhưng tin thử không gửi được (giao diện báo “chưa gửi được tin thử”). Lưu ý `pg_net` gửi **bất đồng bộ**: trang báo “đã gửi tin thử” khi yêu cầu đã được xếp hàng; nếu Telegram từ chối (UID chưa bấm Start, token sai…) thì không có tin — kiểm tra `select id, status_code, content, error_msg from net._http_response order by id desc limit 5;` trong SQL Editor.

**Bật mã PIN quản lý web** (nếu để trống, các nút Sửa / Tạm dừng / Xóa sẽ báo “Chưa bật quản lý trên trang” — trang vẫn xem được bình thường):

```sql
update public.checklive_settings set value = 'PIN-CUA-BAN' where key = 'web_action_pin';
```

Nên dùng PIN dài (≥ 8 ký tự). Ai nhập đúng PIN trên trình duyệt sẽ được phép sửa/tạm dừng/xóa các nick (trình duyệt ghi nhớ PIN trên thiết bị đó). Muốn tắt quản lý web: đặt lại `web_action_pin = ''`.

> ⚠️ **UID Telegram là khoá tách dữ liệu:** trang chỉ gọi `checklive_user_targets(p_uid)` theo UID đã nhập/lưu trên thiết bị, nên người dùng thường chỉ thấy danh sách của mình. Tuy nhiên ai **biết đúng UID Telegram** của người khác vẫn có thể nhập UID đó để xem danh sách — hãy giữ UID riêng tư, không chia sẻ UID kèm link trang. Không ghi thông tin nhạy cảm vào ghi chú.

## 2. Cấu hình `js/config.js`

```js
window.CHECKLIVE_CONFIG = {
  SUPABASE_URL: "https://xxxxxxxxxxxx.supabase.co",   // Settings → API → Project URL
  SUPABASE_ANON_KEY: "eyJhbGciOi...",                  // Settings → API → anon / public key
  ONESIGNAL_APP_ID: "",                                // điền sau ở bước 4 (tuỳ chọn)
  TELEGRAM_BOT_USERNAME: "Dvfb_live_bot",              // username bot (không có dấu @) để khách mở bot lấy UID
  ...
};
```

- `SUPABASE_ANON_KEY` là **anon public key** (an toàn để công khai — Supabase bảo vệ bằng RLS). **Tuyệt đối không** dán `service_role` key vào đây.
- Để trống `ONESIGNAL_APP_ID` thì trang vẫn chạy bình thường, chỉ ẩn nút 🔔.
- `TELEGRAM_BOT_USERNAME` đổi được mà không cần sửa code — nút **Mở bot Telegram để lấy UID** sẽ trỏ tới `https://t.me/<username>?start=checklive`.

## 3. Đưa lên GitHub Pages

> 🚀 **Bản đang chạy (Vercel):** <https://huithienthanh.vercel.app/checklive/>
>
> Trang nằm ở **thư mục con `checklive/`** trong repo `phuoclam095-bot/huithienthanh` — Vercel tự triển khai lại khi repo cập nhật. **Không** ghi đè các file ở thư mục gốc (trang Hụi Thiên Thanh đang chạy ở `https://huithienthanh.vercel.app/`). Khi cập nhật, chỉ thay các file trong `checklive/` (giữ nguyên đường dẫn tương đối và các file gốc). Địa chỉ chạy chính thức là đường dẫn Vercel ở trên — **không** dùng `chonanhnhanh.vn` hay `github.io` cho CheckLive.

**Tự triển khai lại (thủ công):** upload **toàn bộ nội dung bên trong `site/`** vào thư mục `checklive/` của repo (không upload `data/`, cookie, token hay `.env`). Ví dụ với repo `phuoclam095-bot/huithienthanh`: tạo/đổi các file trong `checklive/index.html`, `checklive/css/…`, `checklive/js/…`… rồi Commit; Pages tự build lại sau 1–2 phút.

**Repo mới (nếu muốn tách riêng):**

Chỉ upload **nội dung bên trong `site/`** lên repo (không upload `data/`, cookie, token hay `.env`).

**Cách A — GitHub web (không cần cài gì):**
1. Vào <https://github.com/new> → tên repo (vd `checklive`) → chọn **Public** (GitHub Pages miễn phí cho repo public) → **Create repository**.
2. Ở repo mới → **uploading an existing file** → kéo thả **toàn bộ nội dung** thư mục `site/` (index.html, css, js, icons, push, manifest.webmanifest, sw.js, favicon.svg, …) → **Commit changes**.
3. Vào **Settings → Pages** → **Build and deployment → Source: Deploy from a branch** → Branch: `main` / folder `/ (root)` → **Save**.
4. Đợi 1–2 phút → mở `https://<tai-khoan>.github.io/<ten-repo>/`.

**Cách B — Git (nếu bạn có Git):**
```bash
cd "C:/Users/phuoc/Documents/Default Project/checklive/site"
git init
git add .
git commit -m "CheckLive static realtime dashboard"
git branch -M main
git remote add origin https://github.com/<tai-khoan>/<ten-repo>.git
git push -u origin main
```
Rồi bật Pages như bước 3.

> 💡 **Muốn link đẹp & OneSignal dễ cấu hình:** đặt tên repo là `<tai-khoan>.github.io` (user site → link `https://<tai-khoan>.github.io/`) hoặc gắn **custom domain** trong Settings → Pages. Với repo dạng project (`https://<tai-khoan>.github.io/<ten-repo>/`), trang vẫn chạy được (service worker của PWA và OneSignal đặt theo đường dẫn tương đối) nhưng khi khai báo **OneSignal Site URL** nên dùng custom domain hoặc user site để tránh lệch origin/scope.

## 4. OneSignal Web Push (tuỳ chọn)

1. Tạo tài khoản <https://onesignal.com> → **New App / Create App** → chọn **Web**.
2. Nhập **Site Name** (CheckLive) và **Site URL** = đúng origin trang của bạn:
   - Bản đang chạy: `https://huithienthanh.vercel.app` (trang CheckLive ở `/checklive/`).
   - Hoặc `https://<tai-khoan>.github.io` (nếu dùng user site) / `https://checklive.tenmien.com` (custom domain).
   - Khi test local có thể thêm app riêng với Site URL `http://localhost:8790` (bật tuỳ chọn *Treat HTTP localhost as HTTPS*).
3. Chọn kiểu tích hợp **Custom Code** (trang tự khai báo service worker trong code) — không cần dán snippet của OneSignal, trang đã có sẵn:
   - SDK: `https://cdn.onesignal.com/sdks/web/v16/OneSignalSDK.page.js`
   - `OneSignal.init({ appId, serviceWorkerPath: 'push/onesignal/OneSignalSDKWorker.js', serviceWorkerParam: { scope: '…/push/onesignal/' } })` (tự tính theo đường dẫn trang).
   - File `push/onesignal/OneSignalSDKWorker.js` đã có trong repo.
   - Trong **Settings → Push & In-app setup → Web → Advanced Push Settings**: **không** bật “Customize service worker paths” (để code tự điều khiển).
4. Lấy **App ID** ở **Settings → Keys & IDs** → dán vào `ONESIGNAL_APP_ID` trong `js/config.js` (commit lại lên GitHub).
5. Tải lên **Default Icon URL** (Settings → Web): dùng file `icons/notification-icon-256.png` (256×256) trong repo.
6. Mở trang trên điện thoại/desktop (HTTPS, **không** dùng cửa sổ ẩn danh) → bấm nút **🔔** trên đầu trang (hoặc nút **🔔 Nhận thông báo trên ứng dụng** trong thanh thao tác) → trong hộp thoại **Cài đặt thông báo trên ứng dụng** bấm **🔔 Bật thông báo** → **Cho phép**. Kiểm tra **Audience → Subscriptions** trong OneSignal thấy thiết bị *Subscribed*.

**Cài đặt thông báo trên ứng dụng (nút 🔔 trên đầu trang / nút “🔔 Nhận thông báo trên ứng dụng”):**
- Bấm nút 🔔 hoặc nút **🔔 Nhận thông báo trên ứng dụng** trong thanh thao tác → mở hộp thoại **Cài đặt thông báo trên ứng dụng**.
- Hộp thoại hiển thị rõ trạng thái: **Đã bật thông báo trên thiết bị này** / **Chưa bật thông báo** / **Thông báo đang tắt trên thiết bị này** / **Thông báo đang bị chặn** / **Cần cài ứng dụng vào Màn hình chính** (iPhone/iPad).
- Bấm **🔔 Bật thông báo** → trình duyệt hỏi quyền → chọn **Cho phép** → nút đổi thành **🔕 Tắt thông báo** (icon 🔔 trên đầu trang sáng màu; nút ngoài thanh thao tác ghi “🔔 Thông báo ứng dụng: Đang bật”). Bấm **🔕 Tắt thông báo** để ngừng nhận tin trên thiết bị đó — vẫn bật lại được bất cứ lúc nào.
- Nếu lỡ chọn “Chặn”: mở phần cài đặt của trình duyệt cho trang này, cho phép Thông báo rồi quay lại bật.
- Không hiện nút nếu `ONESIGNAL_APP_ID` trống, trang chạy HTTP thường (không phải HTTPS/localhost) hoặc trình duyệt không hỗ trợ.
- iPhone/iPad: cần **iOS 16.4+**, thêm trang vào Màn hình chính trước, **mở app từ icon ngoài màn hình chính** rồi mở **Cài đặt thông báo** và bấm **Bật thông báo**.

### 4.1. Gửi thông báo kèm link

**Cách 1 — Gửi tay từ OneSignal Dashboard (link bất kỳ):**
**Messages → New Push** → chọn audience *Subscribed Users* → nhập tiêu đề / nội dung → mở **Launch URL** và dán link muốn mở khi khách bấm (link Facebook, bài viết, hoặc link trang tĩnh):
- `https://<trang>/?nick=https%3A%2F%2Fwww.facebook.com%2Flamnamphuoc95` → mở trang, tự tô sáng & cuộn tới nick đó.
- `https://<trang>/?filter=die` → mở trang đã lọc sẵn nick DIE (`live`, `wait`, `paused` tương tự).
- `https://<trang>/?uid=100003243936400` → tìm theo UID.
- Hoặc dán thẳng link Facebook `https://www.facebook.com/...` nếu muốn mở Facebook.

**Cách 2 — Tự động từ n8n khi nick đổi trạng thái (khuyên dùng):**
1. Import lại `n8n/checklive-check-alerts.json` (bản **18 node**, có nhánh `Chuẩn bị OneSignal → Gửi OneSignal`) và chọn lại credential Postgres ở 3 node như cũ.
2. Trong **Supabase → SQL Editor** (hoặc Table Editor → `checklive_settings`), điền:
   ```sql
   insert into public.checklive_settings (key, value) values
     ('onesignal_app_id',  'xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx'),
     ('onesignal_api_key', 'os_v2_app_...'),                 -- App API Key: OneSignal → Settings → Keys & IDs
     ('site_url',          'https://huithienthanh.vercel.app/checklive')  -- không có dấu / ở cuối
   on conflict (key) do update set value = excluded.value;
   ```
   - `site_url` để trống cũng được: khi đó thông báo đẩy dùng thẳng link Facebook làm URL.
   - `onesignal_app_id` hoặc `onesignal_api_key` trống → workflow tự bỏ qua OneSignal (không ảnh hưởng cảnh báo Telegram).
3. Khi nick đổi trạng thái, ngoài tin Telegram cho **chủ nick** (và admin), workflow gửi 1 push OneSignal **chỉ tới thiết bị của chủ nick** qua `include_aliases: { external_id: [owner_uid] }` (trang gọi `OneSignal.login(uid)` khi đã có UID Telegram):
   - Tiêu đề: `🔴 CheckLive — NICK ĐÃ DIE` / `🟢 CheckLive — NICK ĐÃ LIVE TRỞ LẠI`
   - Nội dung: `Tên FB (UID …) · DIE/LIVE · giờ VN · ghi chú`
   - URL khi bấm: `<site_url>/?nick=<link Facebook>` (hoặc link Facebook nếu chưa có `site_url`).
   - Muốn nhận push, thiết bị phải **nhập UID Telegram trên trang** rồi bấm 🔔 **Bật thông báo** (OneSignal gắn `external_id` = UID đó). Không còn phát cho tất cả người đăng ký.
4. Thử gửi tới đúng 1 UID (thay key/app id/owner uid/site):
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

> ⚠️ `onesignal_api_key` (App API Key) là **bí mật** — chỉ lưu trong `checklive_settings` (Supabase) cho n8n dùng; **không** dán vào `site/js/config.js` hay commit lên GitHub. Trên trang tĩnh chỉ có `ONESIGNAL_APP_ID` (công khai).

## 5. Quản lý trên web (Sửa / Tạm dừng / Theo dõi tiếp / Gửi link / Xóa)

Trên mỗi thẻ nick có các nút:

| Nút | Tác dụng | Cần PIN? |
| --- | --- | --- |
| `➕ Thêm link theo dõi` | Thêm link Facebook / username / ID số + ghi chú vào `checklive_targets` (trạng thái `pending`, kiểm tra ở lượt quét tới; báo nếu link sai, link `/share/…` hoặc nick đã có) | Có |
| `⏸ Tạm dừng` / `▶️ Theo dõi tiếp` | Đặt `paused = true/false` trong `checklive_targets` — n8n sẽ bỏ qua / quét lại nick này ở lượt kế tiếp | Có |
| `✏️ Sửa` | Đổi **tên hiển thị** và **ghi chú** (lưu vào `display_name`, `note`) | Có |
| `📤 Gửi link` | Mở bảng chia sẻ của điện thoại (Web Share API) hoặc sao chép link Facebook của nick vào bộ nhớ tạm | Không |
| `🗑 Xóa` | Xóa nick khỏi `checklive_targets` (có hộp xác nhận) | Có |

- **Mở trang lần đầu:** trang hiện ô **Xem danh sách theo UID Telegram của bạn** — bấm mở bot Telegram lấy UID, dán UID và bấm **Lưu UID & gửi thử**; danh sách nick của đúng UID đó sẽ hiện ra. UID được ghi nhớ trên thiết bị (`localStorage`) cho các lần sau; muốn xem/đổi sang UID khác bấm **Nhận thông báo Telegram** → **Đổi UID**.
- Lần đầu bấm một thao tác cần PIN, trang hỏi **mã PIN quản lý** (giá trị `web_action_pin` trong `checklive_settings`, xem bước 1). Nhập đúng → thực hiện và ghi nhớ PIN trên thiết bị đó (`localStorage`) cho các lần sau. Nhập sai → báo “Mã PIN không đúng”.
- Thao tác đi qua hàm `checklive_web_action` (Supabase RPC, `security definer`) — **anon không có quyền ghi trực tiếp** lên bảng; chỉ gọi được hàm khi đúng PIN **và đúng UID sở hữu nick** (`p_owner_uid`); không sửa/xóa được nick của UID khác. Kết quả ghi vào `checklive_targets` ngay lập tức; trang tự tải lại danh sách theo UID và n8n dùng bảng này ở lượt quét kế tiếp.
- Sau khi thao tác thành công, trang tự làm mới danh sách và hiện thông báo xác nhận (ví dụ “⏸ Đã tạm dừng theo dõi”).
- **Không có chế độ tự đổi trạng thái / dữ liệu mẫu**: trạng thái trên web **chỉ** thay đổi khi dữ liệu trong Supabase thay đổi (do n8n quét hoặc do thao tác Thêm / Sửa / Tạm dừng / Xóa ở trên).
- Trang chưa kết nối được dữ liệu sẽ hiện thông báo đơn giản “Trang chưa được kết nối dữ liệu — vui lòng liên hệ quản trị viên” (không hiện thuật ngữ kỹ thuật).

### 5.1. Thêm link + ghi chú trên web

1. Bấm **➕ Thêm link theo dõi** (trên thanh thao tác hoặc trong màn hình danh sách trống).
2. Dán link Facebook (hoặc username / ID số) và ghi chú nếu muốn → **➕ Thêm vào theo dõi** → nhập **mã PIN quản lý** (lần đầu; sau đó trình duyệt ghi nhớ PIN).
3. Nếu hợp lệ, nick xuất hiện ngay ở trạng thái **ĐANG CHỜ**, gắn với **UID Telegram của bạn** (`owner_uid`) và được n8n kiểm tra ở lượt quét tới (khoảng 1 phút). Nếu link sai, link bài viết/ảnh/nhóm, nick đã có hoặc là link `/share/…`, biểu mẫu hiện lỗi tiếng Việt rõ ràng.
4. Link `/share/…` (link chia sẻ rút gọn) **không thêm trực tiếp trên trang được** vì cần mở redirect để biết hồ sơ đích — hãy gửi qua bot Telegram bằng `/add <link> <ghi chú>` hoặc mở link trên Facebook rồi sao chép link hồ sơ.

### 5.2. Nhận cảnh báo qua Telegram (lấy UID – dán UID – gửi thử)

1. Bấm **🔔 Nhận thông báo Telegram**.
2. Bấm **📲 Mở bot Telegram để lấy UID** → trong Telegram bấm **Start** (hoặc gửi `/start`). Bot [`@Dvfb_live_bot`](https://t.me/Dvfb_live_bot) trả lời kèm **UID** (dãy số, ví dụ `5947873490`). Nếu bot chưa trả lời, kiểm tra workflow bot n8n đang bật.
3. Dán **UID** vào ô, điền **Tên gọi** (không bắt buộc) → bấm **💾 Lưu UID & gửi thử**.
4. Trang gọi `checklive_telegram_join` để lưu UID vào danh sách người nhận và gửi **tin nhắn thử** qua bot tới Telegram của bạn; đồng thời trang dùng UID đó để tải **danh sách theo dõi riêng của bạn** (nick do bạn thêm trên web hoặc bằng `/add` từ chính Telegram đó). Thấy tin thử là thành công; UID được ghi nhớ trên thiết bị và có thể bấm **📨 Gửi thử lại** hoặc **✏️ Đổi UID**.
5. Nếu chưa nhận được tin thử: bấm **Start** trong bot một lần (Telegram chỉ cho bot nhắn trước khi người dùng mở bot), đợi vài giây rồi bấm **📨 Gửi thử lại**. Các thông báo: đã gửi thử, vừa gửi thử ít phút trước (chờ 15 giây), hoặc chưa gửi được vì bot chưa được cấu hình (`telegram_bot_token` trống / `pg_net` chưa bật).
6. Muốn ngừng nhận: xóa UID khỏi bảng `checklive_subscribers` trong Supabase (Table Editor) hoặc chặn bot trong Telegram.

## 6. Cài ứng dụng (PWA)

- **Android (Chrome/Edge/Cốc Cốc…):** mở trang bằng HTTPS → bấm nút **⬇** trên đầu trang (hoặc menu ⋮ → **Cài ứng dụng** / **Thêm vào màn hình chính**).
- **iPhone/iPad (Safari):** bấm **Chia sẻ** → **Thêm vào Màn hình chính** → **Thêm**; mở ứng dụng **CheckLive** từ màn hình chính; iOS 16.4+ bấm 🔔 để bật thông báo (phải mở từ icon ngoài màn hình chính).
- **Máy tính (Chrome/Edge):** biểu tượng cài đặt trên thanh địa chỉ hoặc nút ⬇ trên trang.
- Nút ⬇ tự ẩn khi trang đã chạy ở dạng ứng dụng (standalone) hoặc trình duyệt chưa hỗ trợ (khi đó bấm ⬇ sẽ hiện hướng dẫn).

Logo/icon đã có sẵn trong `icons/`: `icon-192.png`, `icon-512.png` (any), `icon-maskable-192.png`, `icon-maskable-512.png` (maskable), `apple-touch-icon.png` (180), `notification-icon-256.png` (OneSignal), `favicon-16.png`, `favicon-32.png`, `favicon.ico`, `logo-1024.png`; favicon vector `favicon.svg`. Muốn vẽ lại: `python tools/generate_site_icons.py` (cần Pillow, chỉ dùng lúc tạo icon — website không cần Python).

## 7. Deep link / tham số URL

| URL | Tác dụng |
| --- | --- |
| `?filter=live` / `die` / `wait` / `paused` | Mở sẵn bộ lọc trạng thái |
| `?nick=<link Facebook / username / UID>` | Tô sáng & cuộn tới nick đó (dùng trong thông báo OneSignal) |
| `?uid=<UID>` | Tìm theo UID |

## 8. Cách trang hoạt động & xử lý lỗi

- **Nguồn dữ liệu:** gọi RPC `checklive_user_targets(p_uid)` với UID Telegram đã lưu trên thiết bị — **chỉ nhận các nick có `owner_uid` = UID đó**; trang không đọc trực tiếp bảng và không dùng Realtime công khai. Trang tự làm mới mỗi **20 giây** (đổi `POLL_SECONDS` trong `config.js`) và khi quay lại tab / có mạng lại / bấm ↻.
- **Sửa / Tạm dừng / Xóa / Thêm:** gọi RPC `checklive_web_action` (PIN + `p_owner_uid`). **Gửi link:** thuần trình duyệt, không ghi dữ liệu.
- **Chưa thấy danh sách:** kiểm tra đã nhập UID Telegram (nút **Nhập UID để xem danh sách**) và đã chạy `supabase-public-read.sql` bản mới (có `checklive_user_targets`, `owner_uid`, `checklive_web_action` 6 tham số), đúng `SUPABASE_URL` / `SUPABASE_ANON_KEY`. Nếu tài khoản của bạn là admin và dữ liệu cũ chưa có chủ, chạy lại file SQL để gán nick cũ cho UID admin trong `telegram_chat_id`.
- **Không thấy nick vừa thêm bằng bot:** nick do `/add` trong Telegram thuộc đúng UID người gửi; trang phải nhập đúng UID đó mới thấy. Nick thêm trên web thì thuộc UID đang dùng trên trang.
- **Chờ cập nhật trạng thái:** tối đa 20 giây (trang tự làm mới), hoặc bấm nút làm mới ↻ ở đầu trang.
- **Bấm Thêm / Sửa / Tạm dừng / Xóa báo “Chưa bật quản lý trên trang”:** chưa đặt `web_action_pin` (hoặc chưa chạy lại file SQL mới để tạo/cập nhật hàm `checklive_web_action`).
- **Bấm nút báo “Mã PIN không đúng”:** nhập lại đúng `web_action_pin`; nếu quên, chạy `update public.checklive_settings set value='PIN-MOI' where key='web_action_pin';` (các thiết bị đã lưu PIN cũ sẽ được hỏi lại khi thao tác).
- **Thêm link báo “Link chưa hợp lệ” / “Nick đã có trong danh sách”:** kiểm tra link là hồ sơ/Trang cụ thể (không phải bài viết, ảnh, video, nhóm); nick trùng link chuẩn hoá thì xóa bớt hoặc sửa nick cũ. Link `/share/…` gửi qua bot bằng `/add`.
- **Nhập UID Telegram báo “UID Telegram phải là dãy số”:** chỉ dán phần số bot trả lời (không dán `@username` hay chữ). Nếu UID đúng mà không nhận được tin thử: kiểm tra `telegram_bot_token` trong `checklive_settings`, đã bật extension `pg_net` và đã chạy lại `supabase-public-read.sql`; sau đó bấm Start trong bot và **Gửi thử lại**.
- **OneSignal không hiện nút 🔔 / không nhận push:** phải chạy HTTPS (hoặc localhost), `ONESIGNAL_APP_ID` đúng, Site URL trong OneSignal đúng origin, `push/onesignal/OneSignalSDKWorker.js` truy cập được, không ở chế độ ẩn danh, đã bấm Allow; trên iOS phải cài vào Màn hình chính và mở từ icon.
- **Cập nhật giao diện:** service worker dùng network-first nên online là tự lấy bản mới; nếu trình duyệt còn cache, tăng số `?v=3` ở `index.html` (CSS/JS) hoặc `CACHE = 'checklive-static-v3'` trong `sw.js`.
- **Mất mạng:** vẫn mở được vỏ trang (cache) và hiển thị dữ liệu lần cuối nếu file đã được cache; dữ liệu mới cần mạng.

## 9. Giới hạn bảo mật (đọc kỹ)

- `SUPABASE_ANON_KEY` và `ONESIGNAL_APP_ID` là công khai — bình thường với web tĩnh.
- **Không** để `service_role` key, `fb_cookie`, `telegram_bot_token`, `onesignal_api_key`, `web_action_pin` trong repo/`config.js`.
- `anon` **không** đọc/ghi trực tiếp được bảng nào; chỉ gọi được 3 hàm `security definer`: `checklive_user_targets(p_uid)` (chỉ trả nick của đúng UID đó), `checklive_web_action(...)` (yêu cầu PIN + đúng UID sở hữu) và `checklive_telegram_join(...)` (không cần PIN, chỉ nhận UID dạng số, lưu người nhận và gửi thử có giới hạn tần suất). `checklive_settings` và `checklive_subscribers` vẫn bị khoá với anon — chỉ hàm `security definer` đọc ghi.
- **UID Telegram là khoá tách dữ liệu, không phải mật khẩu:** ai biết đúng UID của người khác có thể nhập UID đó để xem danh sách của người đó. Trang không trả danh sách tất cả mọi người và không lộ UID của người khác khi thêm trùng link; hãy giữ UID riêng tư.
- Hàm `checklive_web_action` so sánh PIN bằng `md5` và không giới hạn số lần thử — hãy dùng PIN dài (≥ 8 ký tự), không chia sẻ link kèm PIN; đổi PIN định kỳ nếu nghi lộ.
- `checklive_telegram_join` không trả về bot token hay dữ liệu người nhận khác; chỉ trả `{ok, uid, test}`. Ai biết UID Telegram của người khác vẫn có thể đăng ký/gửi thử cho UID đó (tối đa 1 tin thử / 15 giây) — nếu cần chặt hơn, hãy tắt hàm này hoặc thêm xác thực.
- Dữ liệu trong `checklive_targets` là công khai với ai có link web (kể cả ghi chú) — cân nhắc trước khi ghi giá khách, thông tin nội bộ… vào `note`.
- Trang tĩnh chỉ ghi qua các hàm trên; **thêm link mới** có thể làm ngay trên web (cần PIN), qua bot Telegram (`/add`) hoặc web Python / n8n.
