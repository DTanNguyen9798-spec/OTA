-- Up Migration

-- Quản trị hệ thống mở tay (xoá nợ) máy khách bị chặn vì không đến (câu 62, TL: A,
-- docs/nghiep-vu-khach-san.md mục 8): lượt `no_show` có giờ hẹn từ `reset_at` trở về trước
-- không còn được đếm; tái phạm sau mốc vẫn bị chặn. Không sửa lượt `no_show` nào nên tiền
-- và báo cáo không đổi. Mỗi máy một dòng, xoá nợ lại thì dời mốc. Chỉ có bản băm mã máy;
-- xoá nợ theo đơn nào nằm ở `platform_audit_log`.
CREATE TABLE guest_no_show_resets (
  device_hash bytea PRIMARY KEY
    CONSTRAINT guest_no_show_resets_device_length
    CHECK (octet_length(device_hash) = 32),
  reset_at timestamptz NOT NULL,
  reset_by uuid NOT NULL REFERENCES platform_admins (id)
);

-- Down Migration

DROP TABLE guest_no_show_resets;
