#!/usr/bin/env bash
# Báo phiên cloud đang làm gì cho app theo dõi của chủ dự án (LUAT.md mục 7).
#   bash docs/cloud/trang-thai.sh <ten-phien> <dang-lam|xong|dung> "<việc>"
# Ghi <ten-phien>.json lên nhánh claude/trang-thai. Không đụng thư mục đang làm, không force push.
set -u
NHANH=claude/trang-thai

phien=$(printf '%s' "${1:-}" | tr -cd 'A-Za-z0-9_-' | cut -c1-40)
tinh_trang="${2:-}"
viec=$(printf '%s' "${3:-}" | tr '\r\n\t' '   ' | tr -d '"\\' | tr -d '\000-\037')
case "$tinh_trang" in dang-lam | xong | dung) ;; *) tinh_trang= ;; esac
if [ -z "$phien" ] || [ -z "$tinh_trang" ] || [ -z "$viec" ]; then
  echo 'Cách dùng: trang-thai.sh <ten-phien> <dang-lam|xong|dung> "<việc>"' >&2
  exit 2
fi

tam=$(mktemp -d) || exit 1
trap 'rm -rf "$tam"' EXIT

for _ in 1 2 3; do # phiên khác có thể đẩy chen ngang: lấy bản mới rồi ghi lại
  goc=
  if git fetch --quiet origin "$NHANH" 2>/dev/null; then goc=$(git rev-parse FETCH_HEAD); fi
  rm -f "$tam/index"
  [ -n "$goc" ] && GIT_INDEX_FILE="$tam/index" git read-tree "$goc"
  blob=$(printf '{"phien":"%s","tinh_trang":"%s","viec":"%s","luc":"%s"}\n' \
    "$phien" "$tinh_trang" "$viec" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" | git hash-object -w --stdin)
  GIT_INDEX_FILE="$tam/index" git update-index --add --cacheinfo "100644,$blob,$phien.json"
  cay=$(GIT_INDEX_FILE="$tam/index" git write-tree)
  commit=$(git commit-tree "$cay" ${goc:+-p "$goc"} -m "Trang thai: $phien $tinh_trang")
  if git push --quiet origin "$commit:refs/heads/$NHANH" 2>/dev/null; then exit 0; fi
done
# Không làm phiên cloud dừng vì việc phụ này.
echo "trang-thai: không đẩy được, bỏ qua" >&2
exit 0
