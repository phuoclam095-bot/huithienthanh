/* ============================================================================
 * CheckLive — cấu hình trang web tĩnh (Vercel / GitHub Pages)
 * ----------------------------------------------------------------------------
 * KHÔNG đặt khoá Supabase / mật khẩu / token trong file này.
 * Trang chỉ gọi 1 địa chỉ webhook của n8n; n8n dùng node Postgres đã liên kết
 * sẵn để đọc/ghi và chỉ trả dữ liệu của đúng UID Telegram người xem.
 *
 * 1) WEBHOOK_URL : địa chỉ webhook của workflow "CheckLive — Web cho trang tĩnh"
 *                  (n8n → Webhook CheckLive → copy Production URL,
 *                   ví dụ https://n8n.example.com/webhook/checklive-web)
 *                  Đây chỉ là địa chỉ công khai, không phải khoá bí mật.
 * 2) ONESIGNAL_APP_ID : OneSignal → Settings → Keys & IDs → App ID
 *                  (để trống nếu chưa dùng thông báo đẩy)
 * 3) TELEGRAM_BOT_USERNAME : username bot Telegram (không có @) để mở bot lấy UID
 * 4) SITE_NAME   : tên hiển thị trên đầu trang / khi cài ứng dụng
 * ========================================================================== */
window.CHECKLIVE_CONFIG = {
  // Địa chỉ webhook n8n (Production URL của node Webhook CheckLive)
  WEBHOOK_URL: "https://wsm.congtubaclieu.com.vn/webhook/checklive-web",

  // OneSignal Web Push — App ID của app tạo cho tên miền Vercel (công khai; KHÔNG dán App API Key vào đây)
  ONESIGNAL_APP_ID: "fce30e02-b2b9-46ec-b764-57344c3a7b4c",

  // Bot Telegram dùng để khách lấy UID và nhận cảnh báo (không có dấu @)
  TELEGRAM_BOT_USERNAME: "Dvfb_live_bot",

  SITE_NAME: "CheckLive",
  SITE_TAGLINE: "Cập nhật trạng thái tự động",

  // Kênh liên hệ hỗ trợ hiển thị ở nút "Hỗ trợ": mở bot → /start admin → bot gửi nút Telegram cá nhân của admin
  SUPPORT_URL: "https://t.me/Dvfb_live_bot?start=admin",

  // Tự làm mới danh sách theo UID mỗi POLL_SECONDS giây
  POLL_SECONDS: 20,

  // Hiển thị ghi chú / nick đang tạm dừng trên thẻ
  SHOW_NOTES: true,
  SHOW_PAUSED: true,
};
