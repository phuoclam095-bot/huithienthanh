-- ===========================================================================
-- CheckLive — cấu hình cơ sở dữ liệu cho web qua webhook n8n (Supabase Postgres)
--   1) Tách dữ liệu theo UID Telegram: mỗi người chỉ đọc được nick của mình
--      qua hàm checklive_user_targets(p_uid); KHÔNG mở đọc trực tiếp bảng
--   2) Thêm link + ghi chú / Sửa / Tạm dừng / Theo dõi tiếp / Xóa trên web
--      qua hàm checklive_web_action + UID người thao tác (không cần mã PIN)
--   3) Khách tự dán UID Telegram để nhận cảnh báo + gửi tin thử qua bot
--      qua hàm checklive_telegram_join (dùng pg_net gọi Telegram Bot API)
--
-- Các hàm dưới đây được workflow webhook n8n (checklive-web-api.json) gọi qua
-- node Postgres đã liên kết sẵn. Trang web tĩnh KHÔNG chứa khoá Supabase và
-- KHÔNG gọi trực tiếp Supabase.
--
-- Chạy trong Supabase → SQL Editor → New query → dán toàn bộ file → Run.
-- An toàn khi chạy lại nhiều lần (kể cả với dữ liệu cũ).
--
-- BẢO MẬT:
--   * anon / authenticated KHÔNG đọc/ghi trực tiếp được bảng nào và KHÔNG gọi
--     được hàm nào — mọi quyền chỉ cấp cho service_role / chủ bảng (n8n).
--   * checklive_user_targets chỉ trả các dòng có owner_uid = p_uid (lọc theo
--     đúng UID Telegram người xem), không trả cột nhạy cảm.
--   * KHÔNG cấp quyền cho checklive_settings (fb_cookie, bot token, API key…)
--     và checklive_subscribers (chat id khách) — chỉ service_role / hàm
--     security definer đọc ghi.
--   * Web đăng nhập bằng link bot Telegram (?start=cl_<mã>) — không cần xác
--     minh điện thoại trên trình duyệt. Bot nhận /start cl_<mã> với UID thật
--     (from.id) do Telegram cung cấp, xác nhận mã; web đổi mã lấy token phiên
--     ngẫu nhiên (lưu hash, hạn 30 ngày). Web chỉ gửi token phiên; server tự
--     suy ra UID, KHÔNG nhận UID do trình duyệt gửi. Biết UID người khác cũng
--     không xem/sửa được nếu không có token phiên của chính UID đó.
--     (Giữ thêm hàm checklive_telegram_login cho Telegram Login Widget nếu cần.)
--   * Không dùng mã PIN cho thao tác web (đăng nhập Telegram là lớp bảo vệ).
-- ===========================================================================

-- 0) pg_net (gửi tin thử Telegram) + pgcrypto (kiểm tra chữ ký Telegram Login + token phiên)
create extension if not exists pg_net with schema extensions;
create extension if not exists pgcrypto with schema extensions;

-- 1) Khoá đọc trực tiếp + thêm cột chủ sở hữu cho dữ liệu cũ ---------------
alter table public.checklive_targets enable row level security;
alter table public.checklive_targets add column if not exists owner_uid text;
alter table public.checklive_targets add column if not exists avatar_url text;
alter table public.checklive_targets add column if not exists platform text not null default 'facebook';
-- Cài đặt cảnh báo riêng từng nick: all (mặc định) | live | die | off
alter table public.checklive_targets add column if not exists alert_mode text not null default 'all';
-- Thống kê thời lượng LIVE: mốc bắt đầu LIVE hiện tại + tổng số giây đã LIVE
alter table public.checklive_targets add column if not exists live_started_at double precision;
alter table public.checklive_targets add column if not exists live_seconds_total bigint not null default 0;
-- Đánh dấu nick cần kiểm tra ưu tiên ngay (nút/nhắc kiểm tra ngay của bot)
alter table public.checklive_targets add column if not exists force_check_at double precision;
create index if not exists checklive_targets_owner_uid_idx on public.checklive_targets (owner_uid);
create index if not exists checklive_targets_platform_idx on public.checklive_targets (platform);

-- 1b) Lịch sử chuyển trạng thái LIVE/DIE theo từng nick (phục vụ thống kê thời lượng LIVE)
create table if not exists public.checklive_status_history (
  id bigserial primary key,
  url text not null,
  owner_uid text,
  platform text not null default 'facebook',
  status text not null,
  prev_status text,
  changed_at double precision not null,
  duration_sec bigint,
  display_name text,
  note text,
  created_at timestamptz not null default now()
);
create index if not exists checklive_status_history_url_idx on public.checklive_status_history (url, changed_at desc);
alter table public.checklive_status_history enable row level security;
revoke all on table public.checklive_status_history from public, anon, authenticated;
grant select, insert, update, delete on table public.checklive_status_history to service_role;

-- Bỏ quyền đọc công khai của bản cũ (nếu trước đây đã chạy file này)
drop policy if exists "checklive_public_read_targets" on public.checklive_targets;
revoke select, insert, update, delete on table public.checklive_targets from anon, authenticated;

-- Không đẩy bảng qua Realtime công khai nữa (trang tự làm mới qua webhook theo UID)
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'checklive_targets'
     ) then
    execute 'alter publication supabase_realtime drop table public.checklive_targets';
  end if;
end $$;

-- 2) Gán nick cũ (chưa có chủ) cho UID admin trong telegram_chat_id để không mất dữ liệu.
--    Nick thêm mới từ bot/web luôn có owner_uid = UID Telegram người thêm.
update public.checklive_targets
   set owner_uid = btrim(coalesce((select value from public.checklive_settings where key = 'telegram_chat_id'), ''))
 where owner_uid is null
   and btrim(coalesce((select value from public.checklive_settings where key = 'telegram_chat_id'), '')) <> '';

-- 3) Khoá cấu hình (OneSignal, địa chỉ trang, thanh toán) ---------------------
insert into public.checklive_settings (key, value) values
  ('onesignal_app_id', ''),
  ('onesignal_api_key', ''),
  ('site_url', ''),
  -- Username Telegram cá nhân của admin (không có @) để bot /main, /admin tạo nút mở chat admin
  ('admin_username', ''),
  -- Dùng thử miễn phí + thu phí 30.000đ/tháng qua VietQR (SePay xác nhận tự động)
  ('trial_hours', '24'),
  ('price_vnd', '30000'),
  ('paid_days', '30'),
  -- Giá gói nhiều tháng (1 tháng = price_vnd; 3 tháng 80k; 6 tháng 150k; 12 tháng 300k)
  ('price_3m', '80000'),
  ('price_6m', '150000'),
  ('price_12m', '300000'),
  ('bank_code', 'VietinBank'),
  ('bank_account_no', '100884944760'),
  ('bank_account_name', 'LAM NAM PHUOC'),
  ('sepay_webhook_secret', ''),
  -- Admin là UID Telegram trong telegram_chat_id (telegram_chat_id = UID admin vĩnh viễn, miễn phí, thấy toàn bộ).
  -- Không còn đăng nhập quản trị bằng khoá web; admin_lock_until luôn '0' (không tạm khoá admin).
  ('admin_lock_until', '0')
on conflict (key) do nothing;

-- Admin Telegram vĩnh viễn: mở khoá admin (nếu trước đây đã bật tạm khoá) và xoá khoá đăng nhập quản trị web cũ
update public.checklive_settings set value = '0' where key = 'admin_lock_until' and value <> '0';
delete from public.checklive_settings where key = 'admin_web_key';

-- 3b) Khoá chặt bảng cấu hình + người nhận (chứa bot token, cookie, secret SePay, API key OneSignal)
--     Chạy lại an toàn mỗi lần; KHÔNG cấp cho anon/authenticated/public — chỉ service_role / chủ bảng (n8n).
do $$
begin
  if to_regclass('public.checklive_settings') is not null then
    execute 'alter table public.checklive_settings enable row level security';
    execute 'revoke all on table public.checklive_settings from public, anon, authenticated';
    execute 'grant select, insert, update, delete on table public.checklive_settings to service_role';
  end if;
  if to_regclass('public.checklive_subscribers') is not null then
    execute 'alter table public.checklive_subscribers add column if not exists notify_enabled boolean not null default true';
    execute 'alter table public.checklive_subscribers enable row level security';
    execute 'revoke all on table public.checklive_subscribers from public, anon, authenticated';
    execute 'grant select, insert, update, delete on table public.checklive_subscribers to service_role';
  end if;
end $$;
do $$
begin
  if to_regclass('public.checklive_targets') is not null then
    execute 'revoke all on table public.checklive_targets from public';
  end if;
  if to_regclass('public.checklive_web_sessions') is not null then
    execute 'revoke all on table public.checklive_web_sessions from public';
  end if;
  if to_regclass('public.checklive_login_requests') is not null then
    execute 'revoke all on table public.checklive_login_requests from public';
  end if;
  if to_regclass('public.checklive_members') is not null then
    execute 'revoke all on table public.checklive_members from public';
  end if;
  if to_regclass('public.checklive_payments') is not null then
    execute 'revoke all on table public.checklive_payments from public';
  end if;
  if to_regclass('public.checklive_sepay_events') is not null then
    execute 'revoke all on table public.checklive_sepay_events from public';
  end if;
end $$;

-- 4) Chuẩn hoá link Facebook người dùng dán trên web --------------------------
--    Trả về {ok:true, url, handle, kind} hoặc {ok:false, error, message}.
--    Hỗ trợ: link hồ sơ/Trang đầy đủ (facebook.com/ten.nick, profile.php?id=…,
--    /people/…/<id>, /pages/…/<id>, /pg/<username>, fb.com/…), username trần
--    hoặc ID số. Link /share/ rút gọn được workflow web mở redirect (mbasic + UA app
--    Facebook) thành link hồ sơ/Trang trước khi gọi hàm này; nếu không mở được mới báo lỗi.
create or replace function public.checklive_normalize_target(p_raw text)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_raw text := btrim(coalesce(p_raw, ''));
  v_lower text;
  v_rest text;
  v_host text;
  v_path text;
  v_query text;
  v_segs text[];
  v_first text;
  v_username text;
  v_id text;
  v_match text[];
  v_n int;
  v_reserved text[] := array[
    'about','ads','adsmanager','ajax','api','apps','archive','bookmarks','business','campaigns',
    'careers','checkins','checkpoint','community','connect','creator','crisis','developer',
    'developers','dialog','donations','events','fantasy','feeds','friendrequests','friends',
    'fundraisers','games','gaming','groups','hashtag','help','home.php','index.php','instagram',
    'instant','instants','jobs','legal','lite','live','lists','login','login.php','logout',
    'logout.php','l.php','marketplace','memories','messages','messenger','meta','meta-business-suite',
    'mobile','moments','monetization','notes','notifications','oauth','offers','pages','payments',
    'people','permalink.php','photo','photo.php','photos','places','plugins','pokes','policies',
    'privacy','professional','professionals','profile.php','questions','reel','reels','reviews',
    'safety','saved','search','security','settings','share','share.php','sharer','sharer.php',
    'shares','social','sports','stories','story','story.php','terms','threads','tips','trust',
    'universal','usergroups','video','videos','wap','watch','weather','web','whatsapp','workplace',
    'youngpeople','youth'
  ];
begin
  -- bỏ khoảng trắng đầu/cuối và cặp ngoặc <> " ' quanh link
  v_raw := btrim(v_raw, E' \t\n\r<>"''');
  if v_raw = '' then
    return jsonb_build_object('ok', false, 'error', 'empty', 'message', 'Hãy dán link Facebook hoặc username.');
  end if;
  if v_raw ~ '\s' then
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Link không được chứa khoảng trắng.');
  end if;
  v_lower := lower(v_raw);

  -- username hoặc ID số dán trần (không có facebook.com)
  if v_raw !~* '^https?://'
     and v_raw !~* '^(www\.|m\.|mbasic\.|web\.|free\.)?(facebook\.com|fb\.com)(/|$)' then
    if v_lower ~ '^[a-z0-9][a-z0-9._-]{1,79}$' then
      if v_lower ~ '^[0-9]{5,30}$' then
        return jsonb_build_object(
          'ok', true,
          'url', 'https://www.facebook.com/profile.php?id=' || v_lower,
          'handle', v_lower,
          'kind', 'profile'
        );
      end if;
      if v_lower = any(v_reserved) then
        return jsonb_build_object('ok', false, 'error', 'reserved', 'message', 'Chỉ nhận link hồ sơ cá nhân hoặc Trang (Page).');
      end if;
      return jsonb_build_object(
        'ok', true,
        'url', 'https://www.facebook.com/' || v_lower,
        'handle', v_lower,
        'kind', 'username'
      );
    end if;
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Link Facebook không hợp lệ. Ví dụ: https://www.facebook.com/ten.nick');
  end if;

  if v_raw ~* '^https?://' then
    v_rest := regexp_replace(v_raw, '^https?://', '', 'i');
  else
    v_rest := v_raw;
  end if;
  v_match := regexp_match(v_rest, '^([^/?#]+)([^?#]*)(?:\?([^#]*))?(?:#.*)?$');
  if v_match is null then
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Link Facebook không hợp lệ.');
  end if;
  v_host := lower(regexp_replace(v_match[1], ':[0-9]+$', ''));
  v_path := coalesce(v_match[2], '');
  v_query := coalesce(v_match[3], '');
  if v_host not in (
    'facebook.com', 'www.facebook.com', 'm.facebook.com', 'web.facebook.com',
    'mbasic.facebook.com', 'free.facebook.com', 'fb.com', 'www.fb.com', 'm.fb.com'
  ) then
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Không phải link Facebook. Ví dụ đúng: https://www.facebook.com/ten.nick');
  end if;

  v_segs := array_remove(regexp_split_to_array(v_path, '/'), '');
  v_n := coalesce(array_length(v_segs, 1), 0);
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Link không trỏ tới hồ sơ hoặc Trang cụ thể.');
  end if;
  v_first := lower(v_segs[1]);

  -- /profile.php?id=123456789
  if v_first = 'profile.php' then
    v_match := regexp_match(v_query, '(?:^|&)id=([0-9]{1,30})(?:&|$)');
    v_id := coalesce(v_match[1], '');
    if v_id = '' then
      return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Link profile.php thiếu hoặc sai tham số id.');
    end if;
    return jsonb_build_object(
      'ok', true,
      'url', 'https://www.facebook.com/profile.php?id=' || v_id,
      'handle', v_id,
      'kind', 'profile'
    );
  end if;

  -- /people/Ten-Hien-Thi/123456789
  if v_first = 'people' then
    if v_n >= 3 and v_segs[v_n] ~ '^[0-9]{1,30}$' then
      v_id := v_segs[v_n];
      return jsonb_build_object(
        'ok', true,
        'url', 'https://www.facebook.com/profile.php?id=' || v_id,
        'handle', v_id,
        'kind', 'profile'
      );
    end if;
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Link /people/ phải có dạng facebook.com/people/Ten/ID-so.');
  end if;

  -- /pages/Ten-Trang/123456789
  if v_first = 'pages' then
    if v_n >= 3 and v_segs[v_n] ~ '^[0-9]{1,30}$' then
      v_id := v_segs[v_n];
      return jsonb_build_object(
        'ok', true,
        'url', 'https://www.facebook.com/' || v_id,
        'handle', v_id,
        'kind', 'page'
      );
    end if;
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Link /pages/ phải có dạng facebook.com/pages/Ten-Trang/ID-so.');
  end if;

  -- /pg/username (link Trang kiểu cũ)
  if v_first = 'pg' and v_n = 2 then
    v_username := lower(v_segs[2]);
    if v_username ~ '^[a-z0-9][a-z0-9._-]{0,78}[a-z0-9]$' then
      return jsonb_build_object(
        'ok', true,
        'url', 'https://www.facebook.com/' || v_username,
        'handle', v_username,
        'kind', 'username'
      );
    end if;
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Username Facebook không hợp lệ.');
  end if;

  if v_first in ('share', 'share.php') then
    return jsonb_build_object(
      'ok', false, 'error', 'share',
      'message', 'Không mở được link chia sẻ rút gọn (/share/) thành hồ sơ/Trang (mã không hợp lệ/hết hạn, hoặc link là bài viết/reel/video). Hãy mở link trên Facebook, bấm vào trang cá nhân rồi sao chép link dạng facebook.com/ten.nick hoặc facebook.com/profile.php?id=... rồi dán lại.'
    );
  end if;
  if v_first = any(v_reserved) then
    return jsonb_build_object('ok', false, 'error', 'reserved', 'message', 'Chỉ nhận link hồ sơ cá nhân hoặc Trang (Page), không nhận link bài viết, ảnh, video, nhóm…');
  end if;
  if v_n <> 1 then
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Link không phải hồ sơ/Trang trực tiếp (có thể là bài viết, ảnh hoặc video).');
  end if;

  v_username := lower(v_segs[1]);
  if left(v_username, 1) = '@' then
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Hãy dán link đầy đủ trên facebook.com, không dán @username.');
  end if;
  if v_username ~ '^[0-9]{5,30}$' then
    return jsonb_build_object(
      'ok', true,
      'url', 'https://www.facebook.com/profile.php?id=' || v_username,
      'handle', v_username,
      'kind', 'profile'
    );
  end if;
  if v_username !~ '^[a-z0-9][a-z0-9._-]{0,78}[a-z0-9]$' then
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Username Facebook không hợp lệ.');
  end if;
  return jsonb_build_object(
    'ok', true,
    'url', 'https://www.facebook.com/' || v_username,
    'handle', v_username,
    'kind', 'username'
  );
end;
$$;

-- Hàm chuẩn hoá chỉ được gọi nội bộ từ checklive_web_action (không cấp cho client)
revoke all on function public.checklive_normalize_target(text) from public, anon, authenticated;

-- 4a-bis) Chuẩn hoá link Instagram / TikTok (web + bot dùng chung qua SQL web; bot tự parse riêng)
--    Trả về {ok:true, platform:'instagram'|'tiktok', url, handle, kind}
--    hoặc {ok:false, error:'not_social'} nếu không phải IG/TikTok (để fallback sang Facebook),
--    hoặc {ok:false, error, message} nếu là link IG/TikTok không hợp lệ.
create or replace function public.checklive_normalize_social(p_raw text)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v text := btrim(coalesce(p_raw, ''), E' \t\n\r<>"''');
  v_low text;
  v_rest text;
  v_path text;
  v_segs text[];
  v_user text;
  v_n int;
begin
  if v = '' then
    return jsonb_build_object('ok', false, 'error', 'not_social');
  end if;
  v_low := lower(v);
  if v_low !~ '^(https?://)?(www\.|m\.)?(instagram\.com|tiktok\.com)(/|$)' then
    return jsonb_build_object('ok', false, 'error', 'not_social');
  end if;
  if v ~ '\s' then
    return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Link không được chứa khoảng trắng.');
  end if;
  v_rest := regexp_replace(v, '^https?://', '', 'i');
  v_path := regexp_replace(v_rest, '^[^/]+/?', '');
  v_path := split_part(split_part(v_path, '?', 1), '#', 1);
  v_segs := array_remove(regexp_split_to_array(v_path, '/'), '');
  v_n := coalesce(array_length(v_segs, 1), 0);

  if v_low ~ '^(https?://)?(www\.|m\.)?instagram\.com(/|$)' then
    if v_n <> 1 then
      return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Chỉ nhận link hồ sơ Instagram (instagram.com/ten.tai.khoan), không nhận link bài viết/reel/story.');
    end if;
    v_user := lower(v_segs[1]);
    if v_user in ('p', 'reel', 'reels', 'tv', 'stories', 'explore', 'accounts', 'direct', 'about', 'developer', 'legal', 'privacy', 'terms')
       or v_user !~ '^[a-z0-9._]{1,30}$'
       or left(v_user, 1) = '.' or right(v_user, 1) = '.' or position('..' in v_user) > 0 then
      return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Username Instagram không hợp lệ.');
    end if;
    return jsonb_build_object(
      'ok', true, 'platform', 'instagram',
      'url', 'https://www.instagram.com/' || v_user || '/',
      'handle', v_user, 'kind', 'username'
    );
  end if;

  if v_low ~ '^(https?://)?(www\.|m\.)?tiktok\.com(/|$)' then
    if v_n < 1 or left(v_segs[1], 1) <> '@' then
      return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Chỉ nhận link hồ sơ TikTok (tiktok.com/@ten.tai.khoan).');
    end if;
    if v_n > 1 and lower(v_segs[2]) <> 'video' then
      return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Chỉ nhận link hồ sơ TikTok (tiktok.com/@ten.tai.khoan), không nhận link video/âm thanh.');
    end if;
    v_user := lower(substr(v_segs[1], 2));
    if v_user !~ '^[a-z0-9._]{2,24}$' or left(v_user, 1) = '.' or right(v_user, 1) = '.' or position('..' in v_user) > 0 then
      return jsonb_build_object('ok', false, 'error', 'url', 'message', 'Username TikTok không hợp lệ.');
    end if;
    return jsonb_build_object(
      'ok', true, 'platform', 'tiktok',
      'url', 'https://www.tiktok.com/@' || v_user,
      'handle', v_user, 'kind', 'username'
    );
  end if;

  return jsonb_build_object('ok', false, 'error', 'not_social');
end;
$$;
revoke all on function public.checklive_normalize_social(text) from public, anon, authenticated;

-- 4b) Đọc danh sách nick THEO ĐÚNG UID Telegram của người xem ------------------
--     Trả về mảng JSON các dòng có owner_uid = p_uid; UID sai/không có → mảng rỗng.
--     Chỉ workflow webhook n8n (node Postgres) gọi hàm này; anon không gọi được.
create or replace function public.checklive_user_targets(p_uid text)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at asc, x.url asc), '[]'::jsonb)
  from (
    select
      url, original_url, handle, kind, display_name, fb_uid, avatar_url, note, status, paused, platform,
      alert_mode, last_checked_at, last_changed_at, last_latency_ms, last_outcome,
      live_count, die_count, check_count, created_at, live_started_at, live_seconds_total
    from public.checklive_targets
    where btrim(coalesce(p_uid, '')) ~ '^-?[0-9]{3,30}$'
      and (
        owner_uid = btrim(coalesce(p_uid, ''))
        or (
          btrim(coalesce(p_uid, '')) = btrim(coalesce((select value from public.checklive_settings where key = 'telegram_chat_id'), ''))
          and not coalesce((
            select case when btrim(coalesce(value, '0')) ~ '^[0-9]+$'
                        then btrim(value)::bigint > floor(extract(epoch from now()))
                        else false end
              from public.checklive_settings where key = 'admin_lock_until'
          ), false)
        )
      )
    order by created_at asc, url asc
    limit 1000
  ) x;
$$;

revoke all on function public.checklive_user_targets(text) from public, anon, authenticated;
grant execute on function public.checklive_user_targets(text) to service_role;

-- 5) Hàm quản lý trên web (không cần PIN, chỉ đúng UID sở hữu; anon không gọi được)
--    p_action: 'add' (p_url = link dán thô, p_note = ghi chú) | 'edit' | 'pause' | 'resume' | 'delete'
--    p_owner_uid = UID Telegram của người thao tác; chỉ sửa/xóa nick thuộc UID này.
drop function if exists public.checklive_web_action(text, text, text, text, text, text);
drop function if exists public.checklive_web_action(text, text, text, text, text);
create or replace function public.checklive_web_action(
  p_action text,
  p_url text,
  p_note text default null,
  p_name text default null,
  p_owner_uid text default null,
  p_alert_mode text default null
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_owner text := btrim(coalesce(p_owner_uid, ''));
  v_url text := btrim(coalesce(p_url, ''));
  v_action text := lower(btrim(coalesce(p_action, '')));
  v_ok boolean := false;
  v_norm jsonb;
  v_nurl text;
  v_note text;
  v_platform text;
  v_alert_mode text := lower(btrim(coalesce(p_alert_mode, '')));
  v_t record;
  v_count int := 0;
  v_admin text := btrim(coalesce((select value from public.checklive_settings where key = 'telegram_chat_id'), ''));
begin
  if v_owner !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object(
      'ok', false, 'error', 'uid',
      'message', 'Cần UID Telegram hợp lệ để xem và thao tác trên danh sách của bạn.'
    );
  end if;
  if v_action not in ('pause_all', 'resume_all') and v_url = '' then
    return jsonb_build_object('ok', false, 'error', 'url');
  end if;

  if v_action = 'add' then
    -- Nhận link Instagram / TikTok trước; còn lại chuẩn hoá theo Facebook
    v_norm := public.checklive_normalize_social(p_url);
    if coalesce(v_norm ->> 'error', '') = 'not_social' then
      v_norm := public.checklive_normalize_target(p_url);
    end if;
    if coalesce((v_norm ->> 'ok')::boolean, false) is not true then
      return jsonb_build_object(
        'ok', false,
        'error', coalesce(v_norm ->> 'error', 'url'),
        'message', coalesce(v_norm ->> 'message', 'Link không hợp lệ.')
      );
    end if;
    v_platform := coalesce(nullif(v_norm ->> 'platform', ''), 'facebook');
    v_nurl := v_norm ->> 'url';
    if exists (select 1 from public.checklive_targets where url = v_nurl) then
      -- Không tiết lộ nick đang thuộc UID nào; chỉ báo đã có trong hệ thống.
      return jsonb_build_object(
        'ok', false, 'error', 'exists',
        'message', 'Nick này đã có trong danh sách theo dõi.',
        'url', v_nurl
      );
    end if;
    -- Ghi chú: tối đa 300 ký tự, gộp xuống dòng/khoảng trắng để không chèn dòng giả vào cảnh báo Telegram
    v_note := left(btrim(regexp_replace(coalesce(p_note, ''), '\s+', ' ', 'g')), 300);
    insert into public.checklive_targets
      (url, original_url, handle, kind, note, status, paused, created_at, fb_uid, owner_uid, platform)
    values (
      v_nurl,
      left(btrim(p_url), 500),
      v_norm ->> 'handle',
      v_norm ->> 'kind',
      nullif(v_note, ''),
      'pending',
      false,
      floor(extract(epoch from now()))::double precision,
      case when v_platform = 'facebook' and (v_norm ->> 'kind') in ('profile', 'page') then v_norm ->> 'handle' else null end,
      v_owner,
      v_platform
    )
    on conflict (url) do nothing;
    if not found then
      return jsonb_build_object(
        'ok', false, 'error', 'exists',
        'message', 'Nick này đã có trong danh sách theo dõi.',
        'url', v_nurl
      );
    end if;
    return jsonb_build_object(
      'ok', true,
      'url', v_nurl,
      'handle', v_norm ->> 'handle',
      'kind', v_norm ->> 'kind',
      'platform', v_platform
    );
  end if;

  -- Tạm khoá admin (admin_lock_until > now) → admin chỉ thao tác được nick của chính mình như người dùng thường
  if v_admin <> '' and coalesce((
    select case when btrim(coalesce(value, '0')) ~ '^[0-9]+$'
                then btrim(value)::bigint > floor(extract(epoch from now()))
                else false end
      from public.checklive_settings where key = 'admin_lock_until'
  ), false) then
    v_admin := '';
  end if;

  if v_action = 'pause_all' then
    update public.checklive_targets set paused = true where owner_uid = v_owner or (v_admin <> '' and owner_uid = v_admin);
    get diagnostics v_count = row_count;
    return jsonb_build_object('ok', true, 'updated', v_count);
  elsif v_action = 'resume_all' then
    update public.checklive_targets set paused = false where owner_uid = v_owner or (v_admin <> '' and owner_uid = v_admin);
    get diagnostics v_count = row_count;
    return jsonb_build_object('ok', true, 'updated', v_count);
  elsif v_action = 'check' then
    -- Trả thông tin nick để workflow web dò ngay (không đổi dữ liệu ở đây); giới hạn 15 giây/lần/nick
    select url, handle, kind, platform, last_checked_at into v_t
      from public.checklive_targets
     where url = v_url and (owner_uid = v_owner or (v_admin <> '' and v_owner = v_admin));
    if not found then
      return jsonb_build_object('ok', false, 'error', 'not_found');
    end if;
    if v_t.last_checked_at is not null and v_t.last_checked_at > (extract(epoch from now()) - 15) then
      return jsonb_build_object('ok', false, 'error', 'rate', 'message', 'Nick vừa được kiểm tra ít giây trước — thử lại sau 15 giây.');
    end if;
    return jsonb_build_object('ok', true, 'url', v_t.url, 'handle', v_t.handle, 'kind', v_t.kind,
      'platform', coalesce(nullif(v_t.platform, ''), 'facebook'));
  elsif v_action = 'pause' then
    update public.checklive_targets set paused = true where url = v_url and (owner_uid = v_owner or (v_admin <> '' and v_owner = v_admin));
    v_ok := found;
  elsif v_action = 'resume' then
    update public.checklive_targets set paused = false where url = v_url and (owner_uid = v_owner or (v_admin <> '' and v_owner = v_admin));
    v_ok := found;
  elsif v_action = 'delete' then
    delete from public.checklive_targets where url = v_url and (owner_uid = v_owner or (v_admin <> '' and v_owner = v_admin));
    v_ok := found;
  elsif v_action = 'edit' then
    -- Tên hiển thị + ghi chú do người dùng nhập: cắt ngắn, bỏ ký tự điều khiển/xuống dòng
    -- (tránh chèn dòng giả vào tin cảnh báo Telegram; web vẫn escape HTML khi hiển thị).
    update public.checklive_targets
       set note = nullif(left(btrim(regexp_replace(coalesce(p_note, ''), '\s+', ' ', 'g')), 300), ''),
           display_name = coalesce(nullif(left(btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')), 120), ''), display_name),
           alert_mode = case when v_alert_mode in ('all', 'live', 'die', 'off') then v_alert_mode else alert_mode end
     where url = v_url and (owner_uid = v_owner or (v_admin <> '' and v_owner = v_admin));
    v_ok := found;
  else
    return jsonb_build_object('ok', false, 'error', 'action');
  end if;

  if v_ok then
    return jsonb_build_object('ok', true);
  end if;
  return jsonb_build_object('ok', false, 'error', 'not_found');
end;
$$;

revoke all on function public.checklive_web_action(text, text, text, text, text, text) from public, anon, authenticated;
grant execute on function public.checklive_web_action(text, text, text, text, text, text) to service_role;

-- 6) Khách tự đăng ký UID Telegram để nhận cảnh báo + gửi tin thử ------------
--    - Lưu UID vào checklive_subscribers (channel 'telegram', verified = true).
--    - Gửi tin thử qua bot Telegram (token trong checklive_settings) bằng pg_net.
--    - Trả về {ok, uid, test: 'sent'|'rate_limited'|'no_bot'|'skipped'|'failed'}
--      hoặc {ok:false, error:'uid', message}.
create or replace function public.checklive_telegram_join(
  p_uid text,
  p_name text default null,
  p_test boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid text := btrim(coalesce(p_uid, ''));
  v_name text;
  v_token text;
  v_row_id bigint;
  v_recent timestamptz;
  v_test text := 'skipped';
  v_text text;
begin
  if v_uid !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object(
      'ok', false, 'error', 'uid',
      'message', 'UID Telegram phải là dãy số (chat ID), ví dụ 5947873490.'
    );
  end if;
  v_name := left(btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')), 60);

  select id, last_test_at into v_row_id, v_recent
    from public.checklive_subscribers
   where channel = 'telegram' and uid = v_uid;

  insert into public.checklive_subscribers (channel, uid, name, verified)
  values ('telegram', v_uid, nullif(v_name, ''), true)
  on conflict (channel, uid) do update
    set name = coalesce(nullif(excluded.name, ''), public.checklive_subscribers.name),
        verified = true
  returning id into v_row_id;

  if coalesce(p_test, true) then
    select btrim(coalesce(value, '')) into v_token
      from public.checklive_settings where key = 'telegram_bot_token';
    if coalesce(v_token, '') = '' then
      v_test := 'no_bot';
    elsif v_recent is not null and v_recent > now() - interval '15 seconds' then
      v_test := 'rate_limited';
    else
      v_text := '✅ CheckLive — đã kết nối nhận cảnh báo' || E'\n'
        || '🆔 UID Telegram của bạn: ' || v_uid || E'\n'
        || 'Khi nick bạn theo dõi đổi LIVE / DIE, bạn sẽ nhận tin nhắn tại đây.';
      begin
        perform net.http_post(
          url := 'https://api.telegram.org/bot' || v_token || '/sendMessage',
          body := jsonb_build_object(
            'chat_id', v_uid,
            'text', v_text,
            'disable_web_page_preview', true
          ),
          headers := jsonb_build_object('Content-Type', 'application/json'),
          timeout_milliseconds := 5000
        );
        v_test := 'sent';
        update public.checklive_subscribers set last_test_at = now() where id = v_row_id;
      exception when others then
        v_test := 'failed';
      end;
    end if;
  end if;

  return jsonb_build_object('ok', true, 'uid', v_uid, 'test', v_test);
end;
$$;

revoke all on function public.checklive_telegram_join(text, text, boolean) from public, anon, authenticated;
grant execute on function public.checklive_telegram_join(text, text, boolean) to service_role;

-- 6b) Bật/tắt thông báo Telegram theo từng UID (mặc định bật; tắt chỉ ảnh hưởng cảnh báo Telegram,
--     không ảnh hưởng thông báo ứng dụng, bot /list hay dữ liệu).
create or replace function public.checklive_telegram_pref(p_uid text, p_enabled boolean default null)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid text := btrim(coalesce(p_uid, ''));
  v_enabled boolean;
begin
  if v_uid !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object('ok', false, 'error', 'uid');
  end if;
  if p_enabled is null then
    select notify_enabled into v_enabled
      from public.checklive_subscribers
     where channel = 'telegram' and uid = v_uid;
    return jsonb_build_object('ok', true, 'uid', v_uid, 'enabled', coalesce(v_enabled, true));
  end if;
  insert into public.checklive_subscribers (channel, uid, verified, notify_enabled)
  values ('telegram', v_uid, true, p_enabled)
  on conflict (channel, uid) do update
    set notify_enabled = excluded.notify_enabled;
  return jsonb_build_object('ok', true, 'uid', v_uid, 'enabled', p_enabled);
end;
$$;
revoke all on function public.checklive_telegram_pref(text, boolean) from public, anon, authenticated;
grant execute on function public.checklive_telegram_pref(text, boolean) to service_role;

-- 7) Đăng nhập web bằng Telegram Login Widget + phiên (session token) -------
--    Web KHÔNG tự nhập UID nữa: bấm "Đăng nhập bằng Telegram", Telegram trả về
--    {id, first_name, username, auth_date, hash...}. Hàm kiểm tra chữ ký bằng
--    bot token (telegram_bot_token) rồi cấp token phiên ngẫu nhiên; token được
--    lưu dạng hash trong checklive_web_sessions. Mọi thao tác đọc/ghi của web
--    đều gửi token này, server tự suy ra UID — biết UID người khác cũng không
--    xem/sửa được nếu không có token phiên hợp lệ.
create table if not exists public.checklive_web_sessions (
  token_hash text primary key,
  uid text not null,
  name text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  last_seen_at timestamptz
);
create index if not exists checklive_web_sessions_uid_idx on public.checklive_web_sessions (uid);
create index if not exists checklive_web_sessions_expires_idx on public.checklive_web_sessions (expires_at);
alter table public.checklive_web_sessions enable row level security;
revoke all on table public.checklive_web_sessions from anon, authenticated;
grant all on table public.checklive_web_sessions to service_role;

create or replace function public.checklive_telegram_login(p_user jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_hash text := lower(btrim(coalesce(p_user ->> 'hash', '')));
  v_secret text;
  v_data text;
  v_calc text;
  v_auth bigint := 0;
  v_uid text;
  v_name text;
  v_session text;
  v_expires timestamptz;
begin
  if v_hash = '' or v_hash !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('ok', false, 'error', 'hash');
  end if;
  select btrim(coalesce(value, '')) into v_secret
    from public.checklive_settings where key = 'telegram_bot_token';
  if coalesce(v_secret, '') = '' then
    return jsonb_build_object('ok', false, 'error', 'no_bot');
  end if;
  begin
    v_auth := coalesce((p_user ->> 'auth_date')::bigint, 0);
  exception when others then
    v_auth := 0;
  end;
  if v_auth = 0 or v_auth < floor(extract(epoch from now())) - 86400 then
    return jsonb_build_object('ok', false, 'error', 'expired');
  end if;
  v_uid := btrim(coalesce(p_user ->> 'id', ''));
  if v_uid !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object('ok', false, 'error', 'uid');
  end if;
  -- Chuỗi kiểm tra: mọi trường trừ hash, sắp xếp theo tên khoá, mỗi dòng key=value
  select string_agg(key || '=' || value, E'\n' ORDER BY key) into v_data
    from jsonb_each_text(p_user - 'hash')
   where key <> 'hash';
  v_data := coalesce(v_data, '');
  v_calc := encode(hmac(convert_to(v_data, 'UTF8'), digest(v_secret, 'sha256'), 'sha256'), 'hex');
  if v_calc <> v_hash then
    return jsonb_build_object('ok', false, 'error', 'hash');
  end if;
  v_name := left(btrim(concat_ws(' ', p_user ->> 'first_name', p_user ->> 'last_name')), 100);
  v_session := encode(gen_random_bytes(32), 'hex');
  v_expires := now() + interval '30 days';
  insert into public.checklive_web_sessions (token_hash, uid, name, expires_at, last_seen_at)
  values (encode(digest(v_session, 'sha256'), 'hex'), v_uid, nullif(v_name, ''), v_expires, now());
  delete from public.checklive_web_sessions where expires_at < now();
  return jsonb_build_object(
    'ok', true,
    'token', v_session,
    'uid', v_uid,
    'name', coalesce(v_name, ''),
    'expires_at', floor(extract(epoch from v_expires))
  );
end;
$$;

-- Trả về UID nếu token phiên còn hạn; token sai/hết hạn → null
create or replace function public.checklive_session_uid(p_token text)
returns text
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_uid text;
  v_hash text;
begin
  if coalesce(btrim(p_token), '') = '' then
    return null;
  end if;
  v_hash := encode(digest(btrim(p_token), 'sha256'), 'hex');
  select uid into v_uid
    from public.checklive_web_sessions
   where token_hash = v_hash and expires_at > now();
  if v_uid is null then
    return null;
  end if;
  update public.checklive_web_sessions
     set last_seen_at = now()
   where token_hash = v_hash;
  return v_uid;
end;
$$;

create or replace function public.checklive_logout(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
begin
  if coalesce(btrim(p_token), '') <> '' then
    delete from public.checklive_web_sessions
     where token_hash = encode(digest(btrim(p_token), 'sha256'), 'hex');
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.checklive_telegram_login(jsonb) from public, anon, authenticated;
grant execute on function public.checklive_telegram_login(jsonb) to service_role;
revoke all on function public.checklive_session_uid(text) from public, anon, authenticated;
grant execute on function public.checklive_session_uid(text) to service_role;
revoke all on function public.checklive_logout(text) from public, anon, authenticated;
grant execute on function public.checklive_logout(text) to service_role;

-- Đăng xuất tất cả thiết bị khác (giữ phiên hiện tại); cần token phiên hợp lệ
create or replace function public.checklive_logout_others(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_hash text;
  v_uid text;
  v_count int := 0;
begin
  if coalesce(btrim(p_token), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'auth');
  end if;
  v_hash := encode(digest(btrim(p_token), 'sha256'), 'hex');
  select uid into v_uid
    from public.checklive_web_sessions
   where token_hash = v_hash and expires_at > now();
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'auth');
  end if;
  delete from public.checklive_web_sessions
   where uid = v_uid and token_hash <> v_hash;
  get diagnostics v_count = row_count;
  return jsonb_build_object('ok', true, 'revoked', v_count);
end;
$$;
revoke all on function public.checklive_logout_others(text) from public, anon, authenticated;
grant execute on function public.checklive_logout_others(text) to service_role;

-- Bỏ hẳn đăng nhập quản trị bằng khoá web (không còn cửa hậu admin_web_key).
-- Admin chỉ đăng nhập bằng Telegram; UID admin lấy từ telegram_chat_id (mặc định 5947873490), là admin vĩnh viễn.
-- Giữ stub luôn báo 'disabled' (không đọc khoá, không tạo phiên) để workflow bản cũ chưa import lại không bị lỗi SQL.
create or replace function public.checklive_admin_login(p_key text)
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select jsonb_build_object('ok', false, 'error', 'disabled', 'message', 'Đăng nhập quản trị bằng khoá web đã bị tắt. Hãy đăng nhập bằng Telegram.');
$$;
revoke all on function public.checklive_admin_login(text) from public, anon, authenticated;
grant execute on function public.checklive_admin_login(text) to service_role;

-- Huỷ mọi phiên admin cũ (kể cả phiên từng tạo bằng khoá web) → admin đăng nhập lại bằng Telegram
delete from public.checklive_web_sessions
 where uid = btrim(coalesce((select value from public.checklive_settings where key = 'telegram_chat_id'), ''))
   and uid <> '';

-- 7b) Đăng nhập bằng link bot Telegram (không cần xác minh điện thoại trên trình duyệt) ---
--    Web gọi checklive_login_start() → nhận mã code (hạn 10 phút) và mở
--    https://t.me/Dvfb_live_bot?start=cl_<code>. Người dùng bấm Start trong Telegram;
--    bot nhận /start cl_<code> (from.id là UID thật do Telegram cung cấp) và ghi
--    uid vào checklive_login_requests (qua node Lưu người nhận của workflow bot).
--    Web hỏi checklive_login_poll(code) vài giây/lần; khi confirmed → nhận token phiên.
create table if not exists public.checklive_login_requests (
  code text primary key,
  uid text,
  name text,
  status text not null default 'pending',
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  confirmed_at timestamptz
);
create index if not exists checklive_login_requests_expires_idx on public.checklive_login_requests (expires_at);
alter table public.checklive_login_requests enable row level security;
revoke all on table public.checklive_login_requests from anon, authenticated;
grant all on table public.checklive_login_requests to service_role;

create or replace function public.checklive_login_start()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_code text;
  v_expires timestamptz := now() + interval '10 minutes';
begin
  delete from public.checklive_login_requests where expires_at < now() - interval '1 day';
  v_code := encode(gen_random_bytes(16), 'hex');
  insert into public.checklive_login_requests (code, status, expires_at)
  values (v_code, 'pending', v_expires);
  return jsonb_build_object('ok', true, 'code', v_code, 'expires_at', floor(extract(epoch from v_expires)));
end;
$$;

create or replace function public.checklive_login_poll(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_code text := lower(btrim(coalesce(p_code, '')));
  v_uid text;
  v_name text;
  v_status text;
  v_session text;
  v_expires timestamptz;
begin
  if v_code !~ '^[0-9a-f]{32}$' then
    return jsonb_build_object('ok', false, 'error', 'code');
  end if;
  -- Chuyển confirmed → used nguyên tử để chỉ cấp đúng 1 token phiên
  update public.checklive_login_requests
     set status = 'used'
   where code = v_code and status = 'confirmed' and expires_at > now()
  returning uid, name into v_uid, v_name;
  if v_uid is not null and v_uid ~ '^-?[0-9]{3,30}$' then
    v_session := encode(gen_random_bytes(32), 'hex');
    v_expires := now() + interval '30 days';
    insert into public.checklive_web_sessions (token_hash, uid, name, expires_at, last_seen_at)
    values (encode(digest(v_session, 'sha256'), 'hex'), v_uid, nullif(btrim(coalesce(v_name, '')), ''), v_expires, now());
    delete from public.checklive_web_sessions where expires_at < now();
    return jsonb_build_object(
      'ok', true, 'status', 'confirmed', 'token', v_session, 'uid', v_uid,
      'name', coalesce(v_name, ''), 'expires_at', floor(extract(epoch from v_expires))
    );
  end if;
  select status, expires_at into v_status, v_expires
    from public.checklive_login_requests where code = v_code;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'code');
  end if;
  if v_status = 'pending' then
    if v_expires <= now() then
      return jsonb_build_object('ok', false, 'error', 'expired');
    end if;
    return jsonb_build_object('ok', true, 'status', 'pending');
  end if;
  return jsonb_build_object('ok', false, 'error', 'used');
end;
$$;

revoke all on function public.checklive_login_start() from public, anon, authenticated;
grant execute on function public.checklive_login_start() to service_role;
revoke all on function public.checklive_login_poll(text) from public, anon, authenticated;
grant execute on function public.checklive_login_poll(text) to service_role;

-- 8) Dùng thử miễn phí + thu phí 30.000đ/tháng bằng VietQR (SePay tự xác nhận) ----
create table if not exists public.checklive_members (
  uid text primary key,
  name text,
  trial_started_at timestamptz,
  trial_ends_at timestamptz,
  paid_until timestamptz,
  referral_code text,
  wallet_balance bigint not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
-- Nâng cấp an toàn cho DB đã có bảng cũ: thêm cột mã giới thiệu + ví hoa hồng
alter table public.checklive_members add column if not exists referral_code text;
alter table public.checklive_members add column if not exists wallet_balance bigint not null default 0;
-- Giờ yên tĩnh: không gửi cảnh báo Telegram cho chủ nick trong khoảng quiet_start..quiet_end (giờ VN)
alter table public.checklive_members add column if not exists quiet_enabled boolean not null default false;
alter table public.checklive_members add column if not exists quiet_start smallint not null default 22;
alter table public.checklive_members add column if not exists quiet_end smallint not null default 6;
-- Tài khoản bị admin khoá thủ công: không dùng được web/bot cho tới khi mở khoá
alter table public.checklive_members add column if not exists locked boolean not null default false;

-- 6c) Giờ yên tĩnh theo UID: tắt cảnh báo Telegram cho chủ nick trong khoảng giờ đã chọn (giờ VN).
--     Thông báo ứng dụng (OneSignal) vẫn gửi bình thường.
create or replace function public.checklive_quiet_pref(p_uid text, p_enabled boolean default null, p_start integer default null, p_end integer default null)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid text := btrim(coalesce(p_uid, ''));
  v_enabled boolean;
  v_start int;
  v_end int;
begin
  if v_uid !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object('ok', false, 'error', 'uid');
  end if;
  insert into public.checklive_members (uid) values (v_uid) on conflict (uid) do nothing;
  if p_enabled is null and p_start is null and p_end is null then
    select quiet_enabled, quiet_start, quiet_end into v_enabled, v_start, v_end
      from public.checklive_members where uid = v_uid;
    return jsonb_build_object('ok', true, 'enabled', coalesce(v_enabled, false), 'start', coalesce(v_start, 22), 'end', coalesce(v_end, 6));
  end if;
  select quiet_enabled, quiet_start, quiet_end into v_enabled, v_start, v_end
    from public.checklive_members where uid = v_uid;
  v_enabled := coalesce(p_enabled, coalesce(v_enabled, false));
  if p_start is not null then
    v_start := greatest(0, least(coalesce(p_start, 22), 23));
  else
    v_start := coalesce(v_start, 22);
  end if;
  if p_end is not null then
    v_end := greatest(0, least(coalesce(p_end, 6), 23));
  else
    v_end := coalesce(v_end, 6);
  end if;
  update public.checklive_members
     set quiet_enabled = v_enabled, quiet_start = v_start, quiet_end = v_end, updated_at = now()
   where uid = v_uid;
  return jsonb_build_object('ok', true, 'enabled', v_enabled, 'start', v_start, 'end', v_end);
end;
$$;
revoke all on function public.checklive_quiet_pref(text, boolean, integer, integer) from public, anon, authenticated;
grant execute on function public.checklive_quiet_pref(text, boolean, integer, integer) to service_role;

create unique index if not exists checklive_members_referral_code_idx
  on public.checklive_members (upper(referral_code)) where referral_code is not null;
create table if not exists public.checklive_wallet_tx (
  id bigserial primary key,
  uid text not null,
  amount bigint not null,
  kind text not null default 'referral',
  payment_code text,
  from_uid text,
  created_at timestamptz not null default now()
);
create index if not exists checklive_wallet_tx_uid_idx on public.checklive_wallet_tx (uid);
create table if not exists public.checklive_payments (
  code text primary key,
  uid text not null,
  amount integer not null,
  days integer not null default 30,
  status text not null default 'pending',
  qr_url text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  paid_at timestamptz,
  transaction_id text,
  reference_code text,
  raw jsonb,
  referral_code text,
  referrer_uid text,
  referral_reward bigint not null default 0
);
alter table public.checklive_payments add column if not exists referral_code text;
alter table public.checklive_payments add column if not exists referrer_uid text;
alter table public.checklive_payments add column if not exists referral_reward bigint not null default 0;
create index if not exists checklive_payments_uid_idx on public.checklive_payments (uid);
create index if not exists checklive_payments_status_idx on public.checklive_payments (status);
create table if not exists public.checklive_sepay_events (
  transaction_id text primary key,
  payment_code text,
  amount integer,
  content text,
  raw jsonb,
  received_at timestamptz not null default now()
);
alter table public.checklive_members enable row level security;
alter table public.checklive_payments enable row level security;
alter table public.checklive_sepay_events enable row level security;
alter table public.checklive_wallet_tx enable row level security;
revoke all on table public.checklive_members from anon, authenticated;
revoke all on table public.checklive_payments from anon, authenticated;
revoke all on table public.checklive_sepay_events from anon, authenticated;
revoke all on table public.checklive_wallet_tx from public, anon, authenticated;
grant all on table public.checklive_members to service_role;
grant all on table public.checklive_payments to service_role;
grant all on table public.checklive_sepay_events to service_role;
grant select, insert, update, delete on table public.checklive_wallet_tx to service_role;

-- Kiểm tra quyền dùng: admin miễn phí; UID mới tự bắt đầu dùng thử miễn phí;
-- còn hạn dùng thử hoặc paid_until > now() → ok; hết hạn → payment_required.
create or replace function public.checklive_member_access(p_uid text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_uid text := btrim(coalesce(p_uid, ''));
  v_admin text;
  v_trial_hours int := 24;
  v_price int := 30000;
  v_price3 int := 80000;
  v_price6 int := 150000;
  v_price12 int := 300000;
  v_days int := 30;
  v_trial_end timestamptz;
  v_paid_until timestamptz;
  v_referral text;
  v_wallet bigint := 0;
  v_quiet_enabled boolean := false;
  v_quiet_start int := 22;
  v_quiet_end int := 6;
  v_locked boolean := false;
begin
  if v_uid !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object('ok', false, 'error', 'uid');
  end if;
  select btrim(coalesce((select value from public.checklive_settings where key = 'telegram_chat_id'), '')) into v_admin;
  if v_admin <> '' and v_uid = v_admin
     and not coalesce((
       select case when btrim(coalesce(value, '0')) ~ '^[0-9]+$'
                   then btrim(value)::bigint > floor(extract(epoch from now()))
                   else false end
         from public.checklive_settings where key = 'admin_lock_until'
     ), false) then
    return jsonb_build_object('ok', true, 'reason', 'admin', 'admin', true);
  end if;
  select greatest(1, least(coalesce(nullif(btrim(value), '')::int, 24), 720)) into v_trial_hours
    from public.checklive_settings where key = 'trial_hours';
  v_trial_hours := coalesce(v_trial_hours, 24);
  select greatest(1000, coalesce(nullif(btrim(value), '')::int, 30000)) into v_price
    from public.checklive_settings where key = 'price_vnd';
  v_price := coalesce(v_price, 30000);
  select greatest(1, least(coalesce(nullif(btrim(value), '')::int, 30), 3650)) into v_days
    from public.checklive_settings where key = 'paid_days';
  v_days := coalesce(v_days, 30);
  select greatest(1000, coalesce(nullif(btrim(value), '')::int, 80000)) into v_price3
    from public.checklive_settings where key = 'price_3m';
  v_price3 := coalesce(v_price3, 80000);
  select greatest(1000, coalesce(nullif(btrim(value), '')::int, 150000)) into v_price6
    from public.checklive_settings where key = 'price_6m';
  v_price6 := coalesce(v_price6, 150000);
  select greatest(1000, coalesce(nullif(btrim(value), '')::int, 300000)) into v_price12
    from public.checklive_settings where key = 'price_12m';
  v_price12 := coalesce(v_price12, 300000);
  insert into public.checklive_members (uid, trial_started_at, trial_ends_at)
  values (v_uid, now(), now() + make_interval(hours => v_trial_hours))
  on conflict (uid) do nothing;
  -- Mỗi tài khoản có mã giới thiệu cố định (CL + 8 ký tự) để người khác nhập khi thanh toán
  update public.checklive_members
     set referral_code = 'CL' || upper(substr(encode(digest(uid, 'sha256'), 'hex'), 1, 8))
   where uid = v_uid and coalesce(referral_code, '') = '';
  select trial_ends_at, paid_until, referral_code, wallet_balance, quiet_enabled, quiet_start, quiet_end, locked
    into v_trial_end, v_paid_until, v_referral, v_wallet, v_quiet_enabled, v_quiet_start, v_quiet_end, v_locked
    from public.checklive_members where uid = v_uid;
  if coalesce(v_locked, false) then
    return jsonb_build_object('ok', false, 'error', 'locked', 'reason', 'locked',
      'message', 'Tài khoản CheckLive của bạn đã bị khoá. Vui lòng liên hệ quản trị viên để được hỗ trợ.');
  end if;
  if v_paid_until is not null and v_paid_until > now() then
    return jsonb_build_object('ok', true, 'reason', 'paid', 'trial_ends_at', floor(extract(epoch from v_trial_end)), 'paid_until', floor(extract(epoch from v_paid_until)), 'price', v_price, 'days', v_days,
      'packages', jsonb_build_object('1', v_price, '3', v_price3, '6', v_price6, '12', v_price12),
      'referral_code', coalesce(v_referral, ''), 'wallet_balance', coalesce(v_wallet, 0)::bigint,
      'quiet_enabled', coalesce(v_quiet_enabled, false), 'quiet_start', coalesce(v_quiet_start, 22), 'quiet_end', coalesce(v_quiet_end, 6));
  end if;
  if v_trial_end is not null and v_trial_end > now() then
    return jsonb_build_object('ok', true, 'reason', 'trial', 'trial_ends_at', floor(extract(epoch from v_trial_end)), 'paid_until', null, 'price', v_price, 'days', v_days,
      'packages', jsonb_build_object('1', v_price, '3', v_price3, '6', v_price6, '12', v_price12),
      'referral_code', coalesce(v_referral, ''), 'wallet_balance', coalesce(v_wallet, 0)::bigint,
      'quiet_enabled', coalesce(v_quiet_enabled, false), 'quiet_start', coalesce(v_quiet_start, 22), 'quiet_end', coalesce(v_quiet_end, 6));
  end if;
  return jsonb_build_object('ok', false, 'error', 'payment_required', 'trial_ends_at', floor(extract(epoch from v_trial_end)), 'paid_until', floor(extract(epoch from v_paid_until)), 'price', v_price, 'days', v_days,
    'packages', jsonb_build_object('1', v_price, '3', v_price3, '6', v_price6, '12', v_price12),
    'referral_code', coalesce(v_referral, ''), 'wallet_balance', coalesce(v_wallet, 0)::bigint,
    'quiet_enabled', coalesce(v_quiet_enabled, false), 'quiet_start', coalesce(v_quiet_start, 22), 'quiet_end', coalesce(v_quiet_end, 6));
end;
$$;

-- Tạo (hoặc dùng lại) mã thanh toán VietQR 30.000đ/tháng cho UID
drop function if exists public.checklive_payment_start(text, integer);
create or replace function public.checklive_payment_start(p_uid text, p_months integer default 1, p_ref_code text default null)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_uid text := btrim(coalesce(p_uid, ''));
  v_months int := greatest(1, least(coalesce(p_months, 1), 12));
  v_price int := 30000;
  v_price3 int := 80000;
  v_price6 int := 150000;
  v_price12 int := 300000;
  v_days int := 30;
  v_amount int;
  v_total_days int;
  v_ref_input text := upper(btrim(coalesce(p_ref_code, '')));
  v_referrer text;
  v_bank text;
  v_acc text;
  v_holder text;
  v_code text;
  v_expires timestamptz;
  v_qr text;
  r record;
begin
  if v_uid !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object('ok', false, 'error', 'uid');
  end if;
  if coalesce((public.checklive_member_access(v_uid) ->> 'reason'), '') = 'admin' then
    return jsonb_build_object('ok', false, 'error', 'admin');
  end if;
  select coalesce(nullif(btrim(value), '')::int, 30000) into v_price from public.checklive_settings where key = 'price_vnd';
  select coalesce(nullif(btrim(value), '')::int, 30) into v_days from public.checklive_settings where key = 'paid_days';
  select coalesce(nullif(btrim(value), '')::int, 80000) into v_price3 from public.checklive_settings where key = 'price_3m';
  select coalesce(nullif(btrim(value), '')::int, 150000) into v_price6 from public.checklive_settings where key = 'price_6m';
  select coalesce(nullif(btrim(value), '')::int, 300000) into v_price12 from public.checklive_settings where key = 'price_12m';
  v_price := coalesce(greatest(v_price, 1000), 30000);
  v_price3 := coalesce(greatest(v_price3, 1000), 80000);
  v_price6 := coalesce(greatest(v_price6, 1000), 150000);
  v_price12 := coalesce(greatest(v_price12, 1000), 300000);
  v_days := coalesce(greatest(v_days, 1), 30);
  -- Giá gói cước: 1 tháng 30k, 3 tháng 80k, 6 tháng 150k, 12 tháng 300k (cấu hình trong checklive_settings)
  if v_months = 3 then
    v_amount := v_price3;
    v_total_days := v_days * 3;
  elsif v_months = 6 then
    v_amount := v_price6;
    v_total_days := v_days * 6;
  elsif v_months = 12 then
    v_amount := v_price12;
    v_total_days := v_days * 12;
  else
    v_amount := v_price * v_months;
    v_total_days := v_days * v_months;
  end if;
  -- Mã giới thiệu: hợp lệ, không phải của chính mình → ghi nhận người giới thiệu để cộng 10% khi thanh toán thành công
  if v_ref_input <> '' then
    select uid into v_referrer
      from public.checklive_members
     where upper(coalesce(referral_code, '')) = v_ref_input
     limit 1;
    if v_referrer is null then
      return jsonb_build_object('ok', false, 'error', 'ref_code', 'message', 'Mã giới thiệu không hợp lệ. Vui lòng kiểm tra lại hoặc để trống.');
    end if;
    if v_referrer = v_uid then
      return jsonb_build_object('ok', false, 'error', 'ref_self', 'message', 'Không thể dùng mã giới thiệu của chính mình.');
    end if;
  end if;
  select btrim(coalesce((select value from public.checklive_settings where key = 'bank_code'), '')) into v_bank;
  select btrim(coalesce((select value from public.checklive_settings where key = 'bank_account_no'), '')) into v_acc;
  select btrim(coalesce((select value from public.checklive_settings where key = 'bank_account_name'), '')) into v_holder;
  if v_bank = '' or v_acc = '' or v_holder = '' then
    return jsonb_build_object('ok', false, 'error', 'bank', 'message', 'Chưa cấu hình tài khoản ngân hàng nhận tiền.');
  end if;
  -- Dùng lại mã đang chờ còn hạn CÙNG số tiền/số ngày/mã giới thiệu; khác thì tạo mã mới
  select * into r from public.checklive_payments
   where uid = v_uid and status = 'pending' and expires_at > now()
     and amount = v_amount and days = v_total_days
     and coalesce(referrer_uid, '') = coalesce(v_referrer, '')
   order by created_at desc limit 1;
  if found then
    return jsonb_build_object('ok', true, 'code', r.code, 'amount', r.amount, 'days', r.days,
      'qr_url', r.qr_url, 'expires_at', floor(extract(epoch from r.expires_at)),
      'bank_code', v_bank, 'bank_account_no', v_acc, 'bank_account_name', v_holder,
      'referral_code', coalesce(r.referral_code, ''), 'referrer_uid', coalesce(r.referrer_uid, ''));
  end if;
  v_expires := now() + interval '15 minutes';
  loop
    v_code := 'SEVQR' || lpad((floor(random() * 900000) + 100000)::int::text, 6, '0');
    exit when not exists (select 1 from public.checklive_payments where code = v_code);
  end loop;
  v_qr := 'https://qr.sepay.vn/img?acc=' || v_acc || '&bank=' || v_bank || '&amount=' || v_amount || '&des=' || v_code || '&template=compact';
  insert into public.checklive_payments (code, uid, amount, days, status, qr_url, expires_at, referral_code, referrer_uid)
  values (v_code, v_uid, v_amount, v_total_days, 'pending', v_qr, v_expires, nullif(v_ref_input, ''), v_referrer);
  return jsonb_build_object('ok', true, 'code', v_code, 'amount', v_amount, 'days', v_total_days,
    'qr_url', v_qr, 'expires_at', floor(extract(epoch from v_expires)),
    'bank_code', v_bank, 'bank_account_no', v_acc, 'bank_account_name', v_holder,
    'referral_code', coalesce(v_ref_input, ''), 'referrer_uid', coalesce(v_referrer, ''));
end;
$$;

create or replace function public.checklive_payment_status(p_uid text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_uid text := btrim(coalesce(p_uid, ''));
  v_code text := upper(btrim(coalesce(p_code, '')));
  r record;
  v_paid_until timestamptz;
begin
  if v_uid !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object('ok', false, 'error', 'uid');
  end if;
  select * into r from public.checklive_payments where code = v_code and uid = v_uid;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'code');
  end if;
  if r.status = 'pending' and r.expires_at <= now() then
    update public.checklive_payments set status = 'expired' where code = v_code and status = 'pending';
    r.status := 'expired';
  end if;
  select paid_until into v_paid_until from public.checklive_members where uid = v_uid;
  return jsonb_build_object('ok', true, 'status', r.status, 'code', r.code, 'amount', r.amount, 'days', r.days,
    'paid_at', floor(extract(epoch from r.paid_at)), 'paid_until', floor(extract(epoch from v_paid_until)));
end;
$$;

-- SePay gọi webhook → xác nhận giao dịch (chống trùng theo transaction_id)
create or replace function public.checklive_payment_confirm(
  p_transaction_id text,
  p_content text,
  p_amount integer,
  p_ref text default null,
  p_raw jsonb default null
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_txn text := left(coalesce(nullif(btrim(coalesce(p_transaction_id, '')), ''), md5(coalesce(p_raw::text, p_content, ''))), 200);
  v_content text := coalesce(p_content, '');
  v_code text;
  v_amount int := coalesce(p_amount, 0);
  r record;
  v_paid timestamptz;
  v_token text;
  v_text text;
  v_reward bigint := 0;
  v_app_id text;
  v_api_key text;
  v_site text;
  v_push_title text;
  v_push_body text;
begin
  -- Chỉ nhận tiền vào; tiền ra / bản ghi lạ bị bỏ qua (defense-in-depth cùng kiểm tra ở workflow)
  if coalesce(p_raw ->> 'transferType', 'in') <> 'in' then
    return jsonb_build_object('ok', true, 'ignored', true);
  end if;
  insert into public.checklive_sepay_events (transaction_id, content, amount, raw)
  values (v_txn, v_content, v_amount, p_raw)
  on conflict (transaction_id) do nothing;
  if not found then
    return jsonb_build_object('ok', true, 'duplicate', true);
  end if;
  v_code := upper(substring(v_content from 'SEVQR[0-9]{6}'));
  if coalesce(v_code, '') = '' then
    return jsonb_build_object('ok', true, 'matched', false);
  end if;
  update public.checklive_sepay_events set payment_code = v_code where transaction_id = v_txn;
  -- Khoá dòng thanh toán (FOR UPDATE) để 2 webhook đến đồng thời không thể cùng cộng ngày cho 1 mã QR
  select * into r from public.checklive_payments
   where code = v_code and status = 'pending' and expires_at > now() and amount <= v_amount
   for update;
  if not found then
    return jsonb_build_object('ok', true, 'matched', false, 'code', v_code);
  end if;
  update public.checklive_payments
     set status = 'paid', paid_at = now(), transaction_id = v_txn,
         reference_code = coalesce(p_ref, ''), raw = p_raw
   where code = v_code and status = 'pending';
  update public.checklive_members
     set paid_until = greatest(now(), coalesce(paid_until, trial_ends_at, now())) + make_interval(days => r.days),
         updated_at = now()
   where uid = r.uid
  returning paid_until into v_paid;
  -- Mã giới thiệu: cộng 10% số tiền khách nạp vào ví người giới thiệu (chỉ 1 lần cho mỗi giao dịch đã khoá)
  if coalesce(r.referrer_uid, '') ~ '^-?[0-9]{3,30}$' and r.referrer_uid <> r.uid and r.amount > 0 then
    v_reward := floor(r.amount * 10 / 100)::bigint;
    if v_reward > 0 then
      insert into public.checklive_members (uid, wallet_balance)
      values (r.referrer_uid, v_reward)
      on conflict (uid) do update
        set wallet_balance = coalesce(public.checklive_members.wallet_balance, 0) + v_reward,
            updated_at = now();
      insert into public.checklive_wallet_tx (uid, amount, kind, payment_code, from_uid)
      values (r.referrer_uid, v_reward, 'referral', v_code, r.uid);
      update public.checklive_payments set referral_reward = v_reward where code = v_code;
    end if;
  end if;
  -- Báo ngay cho khách qua Telegram bot rằng đã nhận thanh toán và gia hạn bao lâu
  begin
    select btrim(coalesce((select value from public.checklive_settings where key = 'telegram_bot_token'), '')) into v_token;
    if v_token <> '' and r.uid ~ '^-?[0-9]{3,30}$' then
      v_text := '✅ CheckLive đã nhận thanh toán ' || replace(to_char(r.amount, 'FM999,999,999'), ',', '.') || 'đ' || E'\n'
        || '💳 Gói sử dụng: ' || r.days || ' ngày' || E'\n'
        || '📅 Hạn sử dụng đến: ' || to_char(v_paid at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI:SS DD/MM/YYYY') || ' (giờ VN)' || E'\n'
        || 'Cảm ơn bạn đã gia hạn CheckLive!';
      perform net.http_post(
        url := 'https://api.telegram.org/bot' || v_token || '/sendMessage',
        body := jsonb_build_object('chat_id', r.uid, 'text', v_text, 'disable_web_page_preview', true),
        headers := jsonb_build_object('Content-Type', 'application/json'),
        timeout_milliseconds := 5000
      );
      -- Báo cho người giới thiệu biết vừa được cộng hoa hồng vào ví
      if v_reward > 0 and r.referrer_uid ~ '^-?[0-9]{3,30}$' then
        perform net.http_post(
          url := 'https://api.telegram.org/bot' || v_token || '/sendMessage',
          body := jsonb_build_object(
            'chat_id', r.referrer_uid,
            'text', '💰 CheckLive — Bạn nhận ' || replace(to_char(v_reward, 'FM999,999,999'), ',', '.') || 'đ hoa hồng giới thiệu' || E'\n'
              || '👤 Từ UID ' || r.uid || ' thanh toán ' || replace(to_char(r.amount, 'FM999,999,999'), ',', '.') || 'đ' || E'\n'
              || '💼 Số dư ví: xem trên trang CheckLive',
            'disable_web_page_preview', true
          ),
          headers := jsonb_build_object('Content-Type', 'application/json'),
          timeout_milliseconds := 5000
        );
      end if;
    end if;
  exception when others then null;
  end;
  -- Báo trên ứng dụng (OneSignal) tới đúng thiết bị đã đăng nhập UID này — cùng nội dung với Telegram
  begin
    select btrim(coalesce((select value from public.checklive_settings where key = 'onesignal_app_id'), '')) into v_app_id;
    select btrim(coalesce((select value from public.checklive_settings where key = 'onesignal_api_key'), '')) into v_api_key;
    if v_app_id <> '' and v_api_key <> '' and v_paid is not null and r.uid ~ '^-?[0-9]{3,30}$' then
      select btrim(coalesce((select value from public.checklive_settings where key = 'site_url'), '')) into v_site;
      if v_site = '' or v_site ~* 'chonanhnhanh[.]vn' then
        v_site := 'https://huithienthanh.vercel.app/checklive';
      end if;
      v_push_title := '✅ CheckLive — Thanh toán thành công';
      v_push_body := 'Đã cộng ' || r.days || ' ngày · Hạn sử dụng đến '
        || to_char(v_paid at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI:ss DD/MM/YYYY') || ' (giờ VN)';
      perform net.http_post(
        url := 'https://api.onesignal.com/notifications',
        body := jsonb_build_object(
          'app_id', v_app_id,
          'target_channel', 'push',
          'include_aliases', jsonb_build_object('external_id', jsonb_build_array(r.uid)),
          'headings', jsonb_build_object('en', v_push_title),
          'contents', jsonb_build_object('en', v_push_body),
          'url', rtrim(v_site, '/') || '/?paid=1'
        ),
        headers := jsonb_build_object('Content-Type', 'application/json; charset=utf-8', 'Authorization', 'Key ' || v_api_key),
        timeout_milliseconds := 5000
      );
    end if;
  exception when others then null;
  end;
  return jsonb_build_object('ok', true, 'matched', true, 'uid', r.uid, 'code', v_code, 'amount', r.amount, 'days', r.days, 'paid_until', floor(extract(epoch from v_paid)),
    'referral_reward', v_reward, 'referrer_uid', coalesce(r.referrer_uid, ''));
end;
$$;

revoke all on function public.checklive_member_access(text) from public, anon, authenticated;
grant execute on function public.checklive_member_access(text) to service_role;
revoke all on function public.checklive_payment_start(text, integer, text) from public, anon, authenticated;
grant execute on function public.checklive_payment_start(text, integer, text) to service_role;
revoke all on function public.checklive_payment_status(text, text) from public, anon, authenticated;
grant execute on function public.checklive_payment_status(text, text) to service_role;
revoke all on function public.checklive_payment_confirm(text, text, integer, text, jsonb) from public, anon, authenticated;
grant execute on function public.checklive_payment_confirm(text, text, integer, text, jsonb) to service_role;

-- 9) Ví hoa hồng dùng để gia hạn + lịch sử LIVE/DIE + báo cáo quản trị ----------

-- Gia hạn gói bằng số dư ví hoa hồng (trừ ví, cộng dồn ngày như thanh toán VietQR; không phát sinh hoa hồng mới).
create or replace function public.checklive_wallet_pay(p_uid text, p_months integer default 1)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_uid text := btrim(coalesce(p_uid, ''));
  v_months int := greatest(1, least(coalesce(p_months, 1), 12));
  v_price int := 30000;
  v_price3 int := 80000;
  v_price6 int := 150000;
  v_price12 int := 300000;
  v_days int := 30;
  v_amount int;
  v_total_days int;
  v_bal bigint := 0;
  v_paid timestamptz;
  v_paid_until timestamptz;
  v_trial_ends timestamptz;
begin
  if v_uid !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object('ok', false, 'error', 'uid');
  end if;
  if coalesce((public.checklive_member_access(v_uid) ->> 'reason'), '') = 'admin' then
    return jsonb_build_object('ok', false, 'error', 'admin');
  end if;
  select greatest(1000, coalesce(nullif(btrim(value), '')::int, 30000)) into v_price from public.checklive_settings where key = 'price_vnd';
  select greatest(1, coalesce(nullif(btrim(value), '')::int, 30)) into v_days from public.checklive_settings where key = 'paid_days';
  select greatest(1000, coalesce(nullif(btrim(value), '')::int, 80000)) into v_price3 from public.checklive_settings where key = 'price_3m';
  select greatest(1000, coalesce(nullif(btrim(value), '')::int, 150000)) into v_price6 from public.checklive_settings where key = 'price_6m';
  select greatest(1000, coalesce(nullif(btrim(value), '')::int, 300000)) into v_price12 from public.checklive_settings where key = 'price_12m';
  v_price := coalesce(v_price, 30000);
  v_price3 := coalesce(v_price3, 80000);
  v_price6 := coalesce(v_price6, 150000);
  v_price12 := coalesce(v_price12, 300000);
  v_days := coalesce(v_days, 30);
  if v_months = 3 then
    v_amount := v_price3; v_total_days := v_days * 3;
  elsif v_months = 6 then
    v_amount := v_price6; v_total_days := v_days * 6;
  elsif v_months = 12 then
    v_amount := v_price12; v_total_days := v_days * 12;
  else
    v_amount := v_price * v_months; v_total_days := v_days * v_months;
  end if;
  insert into public.checklive_members (uid) values (v_uid) on conflict (uid) do nothing;
  select coalesce(wallet_balance, 0), paid_until, trial_ends_at into v_bal, v_paid_until, v_trial_ends
    from public.checklive_members where uid = v_uid for update;
  if v_bal < v_amount then
    return jsonb_build_object('ok', false, 'error', 'insufficient_wallet', 'need', v_amount, 'wallet_balance', v_bal);
  end if;
  update public.checklive_members
     set wallet_balance = v_bal - v_amount,
         paid_until = greatest(now(), coalesce(v_paid_until, v_trial_ends, now())) + make_interval(days => v_total_days),
         updated_at = now()
   where uid = v_uid
   returning wallet_balance, paid_until into v_bal, v_paid;
  insert into public.checklive_wallet_tx (uid, amount, kind, from_uid)
  values (v_uid, -v_amount, 'renewal', null);
  return jsonb_build_object('ok', true, 'amount', v_amount, 'days', v_total_days, 'months', v_months,
    'wallet_balance', v_bal, 'paid_until', floor(extract(epoch from v_paid)));
end;
$$;
revoke all on function public.checklive_wallet_pay(text, integer) from public, anon, authenticated;
grant execute on function public.checklive_wallet_pay(text, integer) to service_role;

-- Lịch sử chuyển trạng thái + thống kê thời lượng LIVE của một nick (chỉ chủ nick hoặc admin).
create or replace function public.checklive_target_history(p_uid text, p_url text, p_limit integer default 30)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid text := btrim(coalesce(p_uid, ''));
  v_url text := btrim(coalesce(p_url, ''));
  v_limit int := greatest(1, least(coalesce(p_limit, 30), 100));
  v_admin text;
  v_owner text;
  v_t record;
  v_events jsonb := '[]'::jsonb;
begin
  if v_uid !~ '^-?[0-9]{3,30}$' or v_url = '' then
    return jsonb_build_object('ok', false, 'error', 'uid');
  end if;
  select btrim(coalesce((select value from public.checklive_settings where key = 'telegram_chat_id'), '')) into v_admin;
  select * into v_t from public.checklive_targets where url = v_url;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  v_owner := btrim(coalesce(v_t.owner_uid, ''));
  if v_owner <> v_uid and not (v_admin <> '' and v_uid = v_admin and not coalesce((
    select case when btrim(coalesce(value, '0')) ~ '^[0-9]+$'
                then btrim(value)::bigint > floor(extract(epoch from now()))
                else false end
      from public.checklive_settings where key = 'admin_lock_until'
  ), false)) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select coalesce(jsonb_agg(to_jsonb(h) order by h.changed_at desc), '[]'::jsonb) into v_events
    from (
      select status, prev_status, changed_at, duration_sec, display_name, note
      from public.checklive_status_history
      where url = v_url
      order by changed_at desc
      limit v_limit
    ) h;
  return jsonb_build_object('ok', true, 'url', v_url,
    'status', v_t.status, 'live_started_at', v_t.live_started_at,
    'live_seconds_total', coalesce(v_t.live_seconds_total, 0),
    'event_count', (select count(*) from public.checklive_status_history where url = v_url),
    'events', v_events);
end;
$$;
revoke all on function public.checklive_target_history(text, text, integer) from public, anon, authenticated;
grant execute on function public.checklive_target_history(text, text, integer) to service_role;

-- Báo cáo doanh thu + trạng thái dịch vụ cho admin (chỉ đúng UID admin trong telegram_chat_id).
create or replace function public.checklive_admin_stats(p_uid text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid text := btrim(coalesce(p_uid, ''));
  v_admin text;
  v_locked boolean := false;
  v_rev_today bigint := 0;
  v_rev_month bigint := 0;
  v_rev_total bigint := 0;
  v_orders_today int := 0;
  v_orders_month int := 0;
  v_orders_total int := 0;
  v_days jsonb := '[]'::jsonb;
  v_recent jsonb := '[]'::jsonb;
  v_refs jsonb := '[]'::jsonb;
  v_status jsonb := '{}'::jsonb;
  v_users jsonb := '[]'::jsonb;
begin
  if v_uid !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object('ok', false, 'error', 'uid');
  end if;
  select btrim(coalesce((select value from public.checklive_settings where key = 'telegram_chat_id'), '')) into v_admin;
  select coalesce((
    select case when btrim(coalesce(value, '0')) ~ '^[0-9]+$'
                then btrim(value)::bigint > floor(extract(epoch from now()))
                else false end
      from public.checklive_settings where key = 'admin_lock_until'
  ), false) into v_locked;
  if v_admin = '' or v_uid <> v_admin or v_locked then
    return jsonb_build_object('ok', false, 'error', 'admin');
  end if;
  select coalesce(sum(amount), 0)::bigint,
         count(*) filter (where (paid_at at time zone 'Asia/Ho_Chi_Minh')::date = (now() at time zone 'Asia/Ho_Chi_Minh')::date),
         count(*) filter (where date_trunc('month', paid_at at time zone 'Asia/Ho_Chi_Minh') = date_trunc('month', now() at time zone 'Asia/Ho_Chi_Minh')),
         count(*),
         coalesce(sum(amount) filter (where (paid_at at time zone 'Asia/Ho_Chi_Minh')::date = (now() at time zone 'Asia/Ho_Chi_Minh')::date), 0)::bigint,
         coalesce(sum(amount) filter (where date_trunc('month', paid_at at time zone 'Asia/Ho_Chi_Minh') = date_trunc('month', now() at time zone 'Asia/Ho_Chi_Minh')), 0)::bigint
    into v_rev_total, v_orders_today, v_orders_month, v_orders_total, v_rev_today, v_rev_month
    from public.checklive_payments
   where status = 'paid' and paid_at is not null;
  select coalesce(jsonb_agg(jsonb_build_object('day', to_char(d.day, 'DD/MM'), 'date', to_char(d.day, 'YYYY-MM-DD'), 'amount', coalesce(p.amount, 0), 'orders', coalesce(p.orders, 0)) order by d.day), '[]'::jsonb)
    into v_days
    from generate_series((current_date - 13)::timestamp, current_date::timestamp, interval '1 day') d(day)
    left join (
      select (paid_at at time zone 'Asia/Ho_Chi_Minh')::date as day, sum(amount)::bigint as amount, count(*)::int as orders
      from public.checklive_payments where status = 'paid' and paid_at is not null
      group by 1
    ) p on p.day = d.day::date;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.paid_at desc), '[]'::jsonb) into v_recent
    from (
      select code, uid, amount, days, floor(extract(epoch from paid_at)) as paid_at, coalesce(referral_code, '') as referral_code, coalesce(referral_reward, 0) as referral_reward
      from public.checklive_payments where status = 'paid' and paid_at is not null
      order by paid_at desc limit 20
    ) x;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.reward desc), '[]'::jsonb) into v_refs
    from (
      select uid, sum(amount)::bigint as reward, count(*)::int as tx_count, count(distinct from_uid)::int as referred_count
      from public.checklive_wallet_tx where kind = 'referral'
      group by uid order by reward desc limit 10
    ) x;
  select jsonb_build_object(
    'targets_total', (select count(*) from public.checklive_targets),
    'targets_live', (select count(*) from public.checklive_targets where status = 'live' and not paused),
    'targets_die', (select count(*) from public.checklive_targets where status = 'die' and not paused),
    'targets_pending', (select count(*) from public.checklive_targets where status not in ('live', 'die') and not paused),
    'targets_paused', (select count(*) from public.checklive_targets where paused),
    'targets_error', (select count(*) from public.checklive_targets where last_outcome = 'error' or consecutive_errors > 0),
    'members_total', (select count(*) from public.checklive_members),
    'members_paid', (select count(*) from public.checklive_members where paid_until > now()),
    'members_trial', (select count(*) from public.checklive_members where trial_ends_at > now() and coalesce(paid_until, now() - interval '1 second') <= now()),
    'wallet_total', coalesce((select sum(wallet_balance) from public.checklive_members), 0),
    'recent_errors', coalesce((
      select jsonb_agg(to_jsonb(e) order by e.checked_at desc)
      from (
        select url, display_name, last_detail, last_checked_at as checked_at
        from public.checklive_targets
        where last_outcome = 'error' or consecutive_errors > 0
        order by last_checked_at desc nulls last limit 10
      ) e
    ), '[]'::jsonb)
  ) into v_status;
  -- Danh sách từng tài khoản Telegram (tên + UID Telegram), số nick/UID đang theo dõi và chi tiết từng UID
  select coalesce(jsonb_agg(to_jsonb(u) order by u.target_count desc, u.telegram_uid), '[]'::jsonb) into v_users
    from (
      with all_uids as (
        select distinct btrim(coalesce(owner_uid, '')) as uid
          from public.checklive_targets
         where btrim(coalesce(owner_uid, '')) ~ '^-?[0-9]{3,30}$'
        union
        select uid from public.checklive_members where uid ~ '^-?[0-9]{3,30}$'
        union
        select uid from public.checklive_subscribers where channel = 'telegram' and uid ~ '^-?[0-9]{3,30}$'
      )
      select a.uid as telegram_uid,
        coalesce(nullif(btrim(s.name), ''), nullif(btrim(m.name), ''), case when a.uid = v_admin then 'Admin' else '' end) as name,
        (a.uid = v_admin) as is_admin,
        coalesce(m.locked, false) as locked,
        case
          when coalesce(m.locked, false) then 'locked'
          when m.paid_until is not null and m.paid_until > now() then 'paid'
          when m.trial_ends_at is not null and m.trial_ends_at > now()
               and coalesce(m.paid_until, now() - interval '1 second') <= now() then 'trial'
          else 'expired'
        end as access,
        case when m.paid_until is not null then floor(extract(epoch from m.paid_until)) else null end as paid_until,
        count(t.url)::int as target_count,
        count(distinct coalesce(nullif(btrim(t.fb_uid), ''), nullif(btrim(t.handle), '')))::int as uid_count,
        coalesce(jsonb_agg(jsonb_build_object(
          'uid', coalesce(nullif(btrim(t.fb_uid), ''), t.handle),
          'handle', t.handle,
          'name', t.display_name,
          'platform', coalesce(nullif(t.platform, ''), 'facebook'),
          'status', t.status,
          'url', t.url,
          'paused', t.paused,
          'note', t.note
        ) order by t.created_at nulls last, t.url) filter (where t.url is not null), '[]'::jsonb) as targets
      from all_uids a
      left join public.checklive_members m on m.uid = a.uid
      left join lateral (
        select s.name from public.checklive_subscribers s
         where s.channel = 'telegram' and s.uid = a.uid
         order by s.id desc nulls last limit 1
      ) s on true
      left join public.checklive_targets t on btrim(coalesce(t.owner_uid, '')) = a.uid
      group by a.uid, s.name, m.name, m.paid_until, m.trial_ends_at, m.locked
    ) u;
  return jsonb_build_object('ok', true,
    'revenue', jsonb_build_object('today', v_rev_today, 'month', v_rev_month, 'total', v_rev_total,
      'orders_today', v_orders_today, 'orders_month', v_orders_month, 'orders_total', v_orders_total),
    'daily', v_days, 'recent', v_recent, 'top_refs', v_refs, 'status', v_status, 'users', v_users);
end;
$$;
revoke all on function public.checklive_admin_stats(text) from public, anon, authenticated;
grant execute on function public.checklive_admin_stats(text) to service_role;

-- Thao tác quản trị thủ công cho admin: gia hạn ngày, khoá/mở khoá tài khoản, xoá link của người dùng.
create or replace function public.checklive_admin_user_action(
  p_admin_uid text,
  p_action text,
  p_target_uid text default null,
  p_days integer default 30,
  p_url text default null
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_uid text := btrim(coalesce(p_admin_uid, ''));
  v_action text := lower(btrim(coalesce(p_action, '')));
  v_target text := btrim(coalesce(p_target_uid, ''));
  v_days int := greatest(1, least(coalesce(p_days, 30), 3650));
  v_url text := btrim(coalesce(p_url, ''));
  v_admin text;
  v_locked boolean := false;
  v_paid timestamptz;
begin
  if v_uid !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object('ok', false, 'error', 'uid');
  end if;
  select btrim(coalesce((select value from public.checklive_settings where key = 'telegram_chat_id'), '')) into v_admin;
  select coalesce((
    select case when btrim(coalesce(value, '0')) ~ '^[0-9]+$'
                then btrim(value)::bigint > floor(extract(epoch from now()))
                else false end
      from public.checklive_settings where key = 'admin_lock_until'
  ), false) into v_locked;
  if v_admin = '' or v_uid <> v_admin or v_locked then
    return jsonb_build_object('ok', false, 'error', 'admin');
  end if;
  if v_action = 'extend' then
    if v_target !~ '^-?[0-9]{3,30}$' then
      return jsonb_build_object('ok', false, 'error', 'uid');
    end if;
    if v_target = v_admin then
      return jsonb_build_object('ok', false, 'error', 'admin');
    end if;
    insert into public.checklive_members (uid) values (v_target) on conflict (uid) do nothing;
    update public.checklive_members
       set paid_until = greatest(now(), coalesce(paid_until, trial_ends_at, now())) + make_interval(days => v_days),
           updated_at = now()
     where uid = v_target
     returning paid_until into v_paid;
    return jsonb_build_object('ok', true, 'action', 'extend', 'uid', v_target, 'days', v_days,
      'paid_until', floor(extract(epoch from v_paid)));
  elsif v_action = 'lock' then
    if v_target !~ '^-?[0-9]{3,30}$' then
      return jsonb_build_object('ok', false, 'error', 'uid');
    end if;
    if v_target = v_admin then
      return jsonb_build_object('ok', false, 'error', 'admin_self');
    end if;
    insert into public.checklive_members (uid) values (v_target) on conflict (uid) do nothing;
    update public.checklive_members set locked = true, updated_at = now() where uid = v_target;
    return jsonb_build_object('ok', true, 'action', 'lock', 'uid', v_target, 'locked', true);
  elsif v_action = 'unlock' then
    if v_target !~ '^-?[0-9]{3,30}$' then
      return jsonb_build_object('ok', false, 'error', 'uid');
    end if;
    if v_target = v_admin then
      return jsonb_build_object('ok', false, 'error', 'admin_self');
    end if;
    update public.checklive_members set locked = false, updated_at = now() where uid = v_target;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'not_found');
    end if;
    return jsonb_build_object('ok', true, 'action', 'unlock', 'uid', v_target, 'locked', false);
  elsif v_action = 'delete_target' then
    if v_url = '' then
      return jsonb_build_object('ok', false, 'error', 'url');
    end if;
    delete from public.checklive_targets where url = v_url;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'not_found');
    end if;
    return jsonb_build_object('ok', true, 'action', 'delete_target', 'url', v_url, 'deleted', 1);
  end if;
  return jsonb_build_object('ok', false, 'error', 'action');
end;
$$;
revoke all on function public.checklive_admin_user_action(text, text, text, integer, text) from public, anon, authenticated;
grant execute on function public.checklive_admin_user_action(text, text, text, integer, text) to service_role;

-- Gửi thông báo Telegram thủ công từ admin tới nhiều UID (dán danh sách hoặc chọn UID đã từng sử dụng).
create or replace function public.checklive_admin_broadcast(p_admin_uid text, p_uids text, p_message text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_uid text := btrim(coalesce(p_admin_uid, ''));
  v_admin text;
  v_token text;
  v_locked boolean := false;
  v_msg text := left(btrim(coalesce(p_message, '')), 3500);
  v_item text;
  v_seen text[] := '{}';
  v_invalid text[] := '{}';
  v_sent int := 0;
begin
  if v_uid !~ '^-?[0-9]{3,30}$' then
    return jsonb_build_object('ok', false, 'error', 'uid');
  end if;
  select btrim(coalesce((select value from public.checklive_settings where key = 'telegram_chat_id'), '')) into v_admin;
  select coalesce((
    select case when btrim(coalesce(value, '0')) ~ '^[0-9]+$'
                then btrim(value)::bigint > floor(extract(epoch from now()))
                else false end
      from public.checklive_settings where key = 'admin_lock_until'
  ), false) into v_locked;
  if v_admin = '' or v_uid <> v_admin or v_locked then
    return jsonb_build_object('ok', false, 'error', 'admin');
  end if;
  if v_msg = '' then
    return jsonb_build_object('ok', false, 'error', 'message');
  end if;
  select btrim(coalesce((select value from public.checklive_settings where key = 'telegram_bot_token'), '')) into v_token;
  if v_token = '' then
    return jsonb_build_object('ok', false, 'error', 'no_bot');
  end if;
  for v_item in
    select x from regexp_split_to_table(regexp_replace(coalesce(p_uids, ''), '[^0-9-]+', ' ', 'g'), '\s+') as x
  loop
    v_item := btrim(v_item);
    if v_item = '' then
      continue;
    end if;
    if v_item !~ '^-?[0-9]{3,30}$' then
      if array_length(v_invalid, 1) is null or not (v_item = any(v_invalid)) then
        v_invalid := array_append(v_invalid, v_item);
      end if;
      continue;
    end if;
    if v_item = any(v_seen) then
      continue;
    end if;
    if array_length(v_seen, 1) >= 500 then
      return jsonb_build_object('ok', false, 'error', 'too_many', 'sent', v_sent, 'invalid', to_jsonb(v_invalid));
    end if;
    v_seen := array_append(v_seen, v_item);
    perform net.http_post(
      url := 'https://api.telegram.org/bot' || v_token || '/sendMessage',
      body := jsonb_build_object('chat_id', v_item, 'text', v_msg, 'disable_web_page_preview', true),
      headers := jsonb_build_object('Content-Type', 'application/json'),
      timeout_milliseconds := 5000
    );
    v_sent := v_sent + 1;
  end loop;
  return jsonb_build_object('ok', true, 'sent', v_sent, 'total', array_length(v_seen, 1),
    'uids', to_jsonb(v_seen), 'invalid', to_jsonb(v_invalid));
end;
$$;
revoke all on function public.checklive_admin_broadcast(text, text, text) from public, anon, authenticated;
grant execute on function public.checklive_admin_broadcast(text, text, text) to service_role;

-- 10) Nhắc sắp hết hạn dùng thử / gói trả phí (chống gửi trùng bằng checklive_reminder_log) ----
create table if not exists public.checklive_reminder_log (
  uid text not null,
  kind text not null,               -- trial_3h | trial_1h | paid_3d | paid_1d
  period_end timestamptz not null,  -- mốc hết hạn tương ứng
  sent_at timestamptz not null default now(),
  primary key (uid, kind, period_end)
);
alter table public.checklive_reminder_log enable row level security;
revoke all on table public.checklive_reminder_log from public, anon, authenticated;
grant select, insert, update, delete on table public.checklive_reminder_log to service_role;

create or replace function public.checklive_due_reminders()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_admin text;
  v_site text;
  v_rows jsonb := '[]'::jsonb;
  v_kind text;
  v_title text;
  v_body text;
  v_period timestamptz;
  r record;
begin
  select btrim(coalesce((select value from public.checklive_settings where key = 'telegram_chat_id'), '')) into v_admin;
  select btrim(coalesce((select value from public.checklive_settings where key = 'site_url'), '')) into v_site;
  if v_site = '' or v_site ~* 'chonanhnhanh[.]vn' then
    v_site := 'https://huithienthanh.vercel.app/checklive';
  end if;
  for r in
    select uid, trial_ends_at, paid_until
      from public.checklive_members
     where (paid_until is not null and paid_until > now() and paid_until <= now() + interval '3 days')
        or (coalesce(paid_until, now() - interval '1 second') <= now()
            and trial_ends_at is not null and trial_ends_at > now() and trial_ends_at <= now() + interval '3 hours')
  loop
    if r.uid !~ '^-?[0-9]{3,30}$' or r.uid = v_admin then
      continue;
    end if;
    v_kind := null;
    v_title := '';
    v_body := '';
    v_period := null;
    if r.paid_until is not null and r.paid_until > now() then
      if r.paid_until <= now() + interval '1 day' then
        v_kind := 'paid_1d';
        v_title := '⏳ Gói CheckLive còn dưới 1 ngày';
        v_body := 'Gói sử dụng của bạn hết hạn lúc ' || to_char(r.paid_until at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI:SS DD/MM/YYYY') || ' (giờ VN). Gia hạn 30.000đ/tháng để không gián đoạn theo dõi.';
        v_period := r.paid_until;
      elsif r.paid_until <= now() + interval '3 days' then
        v_kind := 'paid_3d';
        v_title := '⏳ Gói CheckLive còn dưới 3 ngày';
        v_body := 'Gói sử dụng của bạn hết hạn lúc ' || to_char(r.paid_until at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI:SS DD/MM/YYYY') || ' (giờ VN). Gia hạn sớm 30.000đ/tháng — ngày được cộng dồn tiếp.';
        v_period := r.paid_until;
      end if;
    elsif r.trial_ends_at is not null and r.trial_ends_at > now() then
      if r.trial_ends_at <= now() + interval '1 hour' then
        v_kind := 'trial_1h';
        v_title := '🎁 Dùng thử CheckLive còn dưới 1 giờ';
        v_body := 'Thời gian dùng thử miễn phí của bạn kết thúc lúc ' || to_char(r.trial_ends_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI:SS DD/MM/YYYY') || ' (giờ VN). Gia hạn 30.000đ/tháng để tiếp tục xem và nhận cảnh báo.';
        v_period := r.trial_ends_at;
      elsif r.trial_ends_at <= now() + interval '3 hours' then
        v_kind := 'trial_3h';
        v_title := '🎁 Dùng thử CheckLive còn dưới 3 giờ';
        v_body := 'Thời gian dùng thử miễn phí của bạn kết thúc lúc ' || to_char(r.trial_ends_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI:SS DD/MM/YYYY') || ' (giờ VN). Gia hạn 30.000đ/tháng để tiếp tục sử dụng.';
        v_period := r.trial_ends_at;
      end if;
    end if;
    if v_kind is null or v_period is null then
      continue;
    end if;
    insert into public.checklive_reminder_log (uid, kind, period_end)
    values (r.uid, v_kind, v_period)
    on conflict (uid, kind, period_end) do nothing;
    if found then
      v_rows := v_rows || jsonb_build_array(jsonb_build_object(
        'uid', r.uid,
        'kind', v_kind,
        'title', v_title,
        'body', v_body,
        'url', rtrim(v_site, '/') || '/?paid=1',
        'telegram_enabled', coalesce((select notify_enabled from public.checklive_subscribers where channel = 'telegram' and uid = r.uid), true)
      ));
    end if;
  end loop;
  return v_rows;
end;
$$;
revoke all on function public.checklive_due_reminders() from public, anon, authenticated;
grant execute on function public.checklive_due_reminders() to service_role;

-- Yêu cầu PostgREST tải lại schema cache (tuỳ chọn, thường tự động)
notify pgrst, 'reload schema';
