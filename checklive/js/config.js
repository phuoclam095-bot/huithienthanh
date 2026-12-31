/* ============================================================================
 * CheckLive — cấu hình trang web tĩnh (GitHub Pages)
 * ----------------------------------------------------------------------------
 * 1) SUPABASE_URL      : Settings → API → Project URL (https://xxxx.supabase.co)
 * 2) SUPABASE_ANON_KEY : Settings → API → anon / public key  (KHÔNG dùng service_role!)
 * 3) ONESIGNAL_APP_ID  : OneSignal → Settings → Keys & IDs → App ID (để trống nếu chưa dùng)
 * 4) TELEGRAM_BOT_USERNAME : username bot Telegram (không có @) để khách bấm mở bot lấy UID
 * 5) SITE_NAME         : tên hiển thị trên đầu trang / khi cài ứng dụng
 *
 * Lưu ý: anon key là khoá công khai, an toàn khi để trong file này vì Supabase
 * dùng RLS. Nhớ chạy file supabase-public-read.sql: bảng checklive_targets
 * KHÔNG mở đọc trực tiếp; trang chỉ tải danh sách theo UID Telegram của người
 * xem qua hàm checklive_user_targets. TUYỆT ĐỐI không dán service_role key.
 * ========================================================================== */
window.CHECKLIVE_CONFIG = {
  SUPABASE_URL: "https://YOUR-PROJECT.supabase.co",
  SUPABASE_ANON_KEY: "YOUR_SUPABASE_ANON_KEY",

  // Tên bảng nguồn (chỉ để tham khảo; trang đọc qua hàm theo UID, không đọc trực tiếp)
  TABLE: "checklive_targets",

  // OneSignal Web Push (tuỳ chọn — để trống nếu chưa muốn bật thông báo đẩy)
  ONESIGNAL_APP_ID: "",

  // Bot Telegram dùng để khách lấy UID và nhận cảnh báo (không có dấu @)
  TELEGRAM_BOT_USERNAME: "Dvfb_live_bot",

  SITE_NAME: "CheckLive",
  SITE_TAGLINE: "Cập nhật trạng thái tự động",

  // Tự làm mới danh sách theo UID mỗi POLL_SECONDS giây
  POLL_SECONDS: 20,

  // Hiển thị ghi chú / nick đang tạm dừng trên thẻ
  SHOW_NOTES: true,
  SHOW_PAUSED: true,
};
