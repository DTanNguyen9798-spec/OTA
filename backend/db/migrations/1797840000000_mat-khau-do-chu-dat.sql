-- Up Migration

-- ---------------------------------------------------------------------------
-- Câu 73 (docs/nghiep-vu-khach-san.md mục 11): mật khẩu tạm gần nhất do Chủ (hoặc lệnh trên
-- máy chủ) đặt hay không. Quản lý tạo tài khoản hay đặt lại thì biết mật khẩu tạm, nên Chủ
-- phải tự đặt lại rồi mới cấp quyền duyệt được. Nhân viên tự đổi mật khẩu không làm đổi cột
-- này: Quản lý có thể đã đăng nhập và đổi trước người đó.
-- Tài khoản có sẵn: không biết ai đặt nên coi như chưa. Quyền đã cấp vẫn giữ.
-- ---------------------------------------------------------------------------
ALTER TABLE staff ADD COLUMN password_by_owner boolean NOT NULL DEFAULT false;

-- Down Migration

ALTER TABLE staff DROP COLUMN password_by_owner;
