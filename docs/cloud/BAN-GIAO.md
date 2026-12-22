# Bàn giao cho phiên cloud (22/12/2026)

Chủ dự án muốn Claude tự chạy OTA trên cloud tối 22/12: tự chọn cách làm, không chờ hỏi từng bước.

**Không được dừng:** làm theo mục 0 của `docs/cloud/LUAT.md`.

## Đọc theo thứ tự
1. `CLAUDE.md`.
2. `docs/cloud/LUAT.md`: luật chạy tự động chủ dự án viết cho máy local. Phần cổng giờ, tác vụ Windows, khoá file, đường dẫn `D:\...` không áp dụng trên cloud.
3. `docs/cloud/hang-cho.md`: câu hỏi, câu trả lời (`TL:`), việc "Sẵn sàng" và "Bị chặn". Bản chụp lúc bàn giao.

## Phải giữ
- Câu có dòng `TREO:` (27, 29, 37, 38, 54): không tự trả lời, không làm hay merge phần phụ thuộc.
- Chỉ merge khi lint, build, test, e2e đều đạt và đã review (LUAT mục 5). Cloud không chạy được e2e (thiếu PostgreSQL) thì mở PR và để đó, không merge. CI GitHub đang tắt vì thanh toán.
- Không force push, không xoá nhánh chưa merge, không thanh toán hay đăng ký dịch vụ, không in khoá hoặc mật khẩu.

## Nhánh
- `tudong/*`, `tu-dong/*`: việc đã commit trên máy local. Kiểm đã có trên `main` chưa trước khi dùng.
- `wip/*`: ảnh chụp phần **chưa commit** của các worktree local, chưa test, có thể đã cũ hoặc đã bị hoàn tác. Chỉ tham khảo, không merge nguyên khối.
- `tudong/toado-khuvuc-clean` chờ chạy e2e; `tudong/ack-stats-huy` chờ e2e và sửa câu chữ (xem hàng chờ).

## Không có trên cloud
`backend/.env`, `infra/.env`, database dev, bộ nhớ dự án của Claude, sơ đồ OTA (artifact công khai, câu hỏi cho Richard nằm ở đó).
