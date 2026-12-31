-- ===========================================================================
-- CheckLive — migration bổ sung tính năng nâng cao (idempotent)
-- Chạy file này nếu file supabase-public-read.sql đầy đủ gặp lỗi giữa chừng.
-- Yêu cầu: DB đã có các bảng cũ (checklive_targets/settings/members/payments...).
-- ===========================================================================

-- Cài đặt cảnh báo riêng từng nick: all (mặc định) | live | die | off
alter table public.checklive_targets add column if not exists alert_mode text not null default 'all';
-- Thống kê thời lượng LIVE: mốc bắt đầu LIVE hiện tại + tổng số giây đã LIVE
alter table public.checklive_targets add column if not exists live_started_at double precision;
alter table public.checklive_targets add column if not exists live_seconds_total bigint not null default 0;
-- Đánh dấu nick cần kiểm tra ưu tiên ngay (nút/nhắc kiểm tra ngay của bot)
alter table public.checklive_targets add column if not exists force_check_at double precision;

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

notify pgrst, 'reload schema';
