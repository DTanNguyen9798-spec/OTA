#!/usr/bin/env bash
# Báo phiên cloud đang làm gì cho app theo dõi của chủ dự án (LUAT.md mục 7).
#   bash docs/cloud/trang-thai.sh <ten-phien> <dang-lam|xong|dung> "<việc>"
# Ghi <ten-phien>.json lên nhánh claude/trang-thai. Không đụng thư mục đang làm, không force push.
set -u
NHANH=claude/trang-thai
export GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME=Claude GIT_AUTHOR_EMAIL=noreply@anthropic.com
export GIT_COMMITTER_NAME=Claude GIT_COMMITTER_EMAIL=noreply@anthropic.com

phien=$(printf '%s' "${1:-}" | tr -cd 'A-Za-z0-9_-' | cut -c1-40)
tinh_trang="${2:-}"
viec=$(printf '%s' "${3:-}" | tr '\r\n\t' '   ' | tr -d '"\\' | tr -d '\000-\037')
case "$tinh_trang" in dang-lam | xong | dung) ;; *) tinh_trang= ;; esac
if [ -z "$phien" ] || [ -z "$tinh_trang" ] || [ -z "$viec" ]; then
  echo 'Cách dùng: trang-thai.sh <ten-phien> <dang-lam|xong|dung> "<việc>"' >&2
  exit 2
fi
# Nhánh này không xoá lịch sử được: chặn dãy số giống số điện thoại, và giữ câu ngắn.
if printf '%s' "$viec" | grep -Eq '([0-9][ .-]?){9,}' || [ "$(printf '%s' "$viec" | wc -c)" -gt 400 ]; then
  echo 'trang-thai: việc quá dài hoặc có dãy số giống số điện thoại, không ghi' >&2
  exit 2
fi

tam=$(mktemp -d) || exit 0
trap 'rm -rf "$tam"' EXIT

ghi() { # trả khác 0 nếu bước nào hỏng; không bao giờ đẩy khi chưa có commit
  local goc= blob cay commit
  if timeout 30 git fetch --quiet origin "$NHANH" 2>"$tam/loi"; then
    goc=$(git rev-parse --verify --quiet FETCH_HEAD) || return 1
  fi
  rm -f "$tam/index"
  if [ -n "$goc" ]; then GIT_INDEX_FILE="$tam/index" git read-tree "$goc" || return 1; fi
  blob=$(printf '{"phien":"%s","tinh_trang":"%s","viec":"%s","luc":"%s"}\n' \
    "$phien" "$tinh_trang" "$viec" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" | git hash-object -w --stdin) || return 1
  GIT_INDEX_FILE="$tam/index" git update-index --add --cacheinfo "100644,$blob,$phien.json" || return 1
  cay=$(GIT_INDEX_FILE="$tam/index" git write-tree) || return 1
  commit=$(git commit-tree "$cay" ${goc:+-p "$goc"} -m "Trang thai: $phien $tinh_trang") || return 1
  [ -n "$commit" ] || return 1
  timeout 30 git push --quiet origin "$commit:refs/heads/$NHANH" 2>"$tam/loi"
}

for _ in 1 2 3; do # phiên khác có thể đẩy chen ngang: lấy bản mới rồi ghi lại
  ghi && exit 0
done
# Không làm phiên cloud dừng vì việc phụ này.
echo "trang-thai: không ghi được, bỏ qua. $(tail -n 2 "$tam/loi" 2>/dev/null)" >&2
exit 0
