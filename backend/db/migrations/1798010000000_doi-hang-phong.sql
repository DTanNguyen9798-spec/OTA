-- Up Migration

-- ---------------------------------------------------------------------------
-- Đổi hạng của phòng (PATCH /hotel/rooms/:roomId { roomTypeId }) chỉ được khi phòng chưa từng
-- có lượt ở nào và không đang khoá bán app. Lý do:
--   - Phòng vừa trả, đang dọn: room_block_usage còn ghi hạng cũ nên hạng cũ giữ đúng tổng
--     (retired_busy_rooms), nhưng rooms_refresh_totals cộng phòng vào hạng mới ngay, nên hạng mới
--     bán được chỗ của phòng đang dọn (bán vượt).
--   - Lượt cũ sửa giờ sau khi đổi hạng: booking_rooms_apply_inventory đọc lại hạng hiện tại của
--     phòng, block mới của lượt cũ bị tính vào hạng mới; overstay, số mở bán, danh sách đơn cũng
--     theo hạng hiện tại của phòng. Số liệu lịch sử của hai hạng bị lệch.
--   - Phòng đang khoá: số mở bán (locked_free_rooms, sale_cap_left) trừ khoá theo hạng hiện tại
--     và mốc lúc nhập, chuyển khoá sang hạng khác thì số mở bán của cả hai hạng bị đổi ngầm.
-- Code (RoomSetupService) kiểm trước để báo lỗi rõ; trigger này là chốt chặn cuối.
-- rooms_check_in_use (chạy trước, theo thứ tự tên) vẫn chặn phòng có lượt chưa kết thúc.
-- ---------------------------------------------------------------------------

-- Phép kiểm "phòng đã có lượt" (service và trigger) chạy khi đang giữ khoá hai hạng.
CREATE INDEX booking_rooms_room_idx ON booking_rooms (room_id) WHERE room_id IS NOT NULL;

CREATE FUNCTION rooms_check_type_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM booking_rooms WHERE room_id = NEW.id) THEN
    RAISE EXCEPTION 'phong da co luot o, khong doi hang duoc'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'rooms_type_has_stays';
  END IF;
  IF EXISTS (SELECT 1 FROM room_locks WHERE room_id = NEW.id) THEN
    RAISE EXCEPTION 'phong dang khoa ban app, mo khoa truoc khi doi hang'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'rooms_type_locked';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER rooms_check_type_change BEFORE UPDATE OF room_type_id ON rooms
  FOR EACH ROW WHEN (OLD.room_type_id <> NEW.room_type_id)
  EXECUTE FUNCTION rooms_check_type_change();

-- Down Migration

DROP TRIGGER rooms_check_type_change ON rooms;
DROP FUNCTION rooms_check_type_change();
DROP INDEX booking_rooms_room_idx;
