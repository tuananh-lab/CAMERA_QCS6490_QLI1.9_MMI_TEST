#!/bin/bash
# =============================================================================
#  idregistry.sh - sổ đăng ký MAC / Serial đã gán, chống ghi trùng cho thiết bị khác
#
#  Sổ là file CSV chỉ-thêm-dòng (append-only), mặc định registry/id_registry.csv (ID_REGISTRY_FILE trong config.sh).
#  Nhiều trạm/PC dùng chung: đặt ID_REGISTRY_FILE trỏ vào thư mục chia sẻ (NFS/Samba); mỗi lần kiểm tra + đăng ký
#  chạy trong khóa flock nên 2 trạm không thể cùng nhận một giá trị.
#
#  Cột: Thời gian, PC, Loại (MAC|SERIAL), Giá trị, Chip ID, Trạng thái, Ghi chú
#  Trạng thái: RESERVED (đã giữ chỗ trước khi ghi) -> OK (ghi + đọc lại đạt) | FAIL (ghi lỗi, vẫn giữ chỗ cho an toàn)
#              SUPERSEDED (thiết bị đó đã được ghi giá trị khác thay thế, giá trị cũ được nhả ra)
#  Quy tắc: một giá trị đang "active" chỉ thuộc về MỘT Chip ID. Thiết bị khác xin cùng giá trị => TỪ CHỐI.
#  Nếu chắc chắn giá trị chưa từng ghi vào máy nào (vd dòng FAIL do lỗi push): quản lý sửa/xóa dòng đó trong file sổ.
#  Tắt toàn bộ: ID_REGISTRY_ENFORCE=0.
# =============================================================================
: "${ID_REGISTRY_FILE:=${CFG_DIR:-.}/registry/id_registry.csv}"
: "${ID_REGISTRY_ENFORCE:=1}"
: "${MAC_OUI_ALLOWED:=}"          # vd "742584" (cách nhau bằng dấu cách nếu nhiều OUI). Rỗng = không kiểm OUI
: "${MAC_ALLOWLIST_FILE:=}"       # (tuỳ chọn) file danh sách MAC sản xuất cấp: chỉ cho ghi MAC có trong file
: "${SERIAL_ALLOWLIST_FILE:=}"    # (tuỳ chọn) file danh sách Serial sản xuất cấp: chỉ cho ghi Serial có trong file
IDR_MSG=""

_idr_norm() {   # <MAC|SERIAL> <giá trị> -> dạng so sánh (MAC: 12 hex hoa; SERIAL: chữ hoa)
  case "$1" in
    MAC) printf '%s' "$2" | tr -d ': \r-' | tr 'a-f' 'A-F' ;;
    *)   printf '%s' "$2" | tr -d ' \r' | tr 'a-z' 'A-Z' ;;
  esac
}
_idr_clean() { printf '%s' "$1" | tr -dc 'A-Za-z0-9._:-'; }

# Chủ sở hữu đang active của (loại, giá trị chuẩn hóa): in "chip|trạng thái|thời gian" hoặc rỗng
_idr_owner() {
  [ -s "$ID_REGISTRY_FILE" ] || return 0
  awk -F, -v k="$1" -v v="$2" 'NR>1 && $3==k && toupper($4)==v {
      if ($6=="SUPERSEDED") a=0; else { a=1; c=$5; s=$6; t=$1 } }
    END { if (a) print c "|" s "|" t }' "$ID_REGISTRY_FILE"
}
# Các giá trị đang active của một Chip ID theo loại (chuẩn hóa chữ hoa)
_idr_values_of_chip() {
  [ -n "$2" ] && [ -s "$ID_REGISTRY_FILE" ] || return 0
  awk -F, -v k="$1" -v c="$2" 'NR>1 && $3==k { u=toupper($4); if ($6=="SUPERSEDED") delete own[u]; else own[u]=$5 }
    END { for (u in own) if (own[u]==c) print u }' "$ID_REGISTRY_FILE"
}
_idr_append() {   # <loại> <giá trị> <chip> <trạng thái> <ghi chú>   (MAC luôn lưu 12 hex hoa, không dấu)
  local val="$2"; [ "$1" = MAC ] && val="$(_idr_norm MAC "$2")"
  printf '%s,%s,%s,%s,%s,%s,%s\n' "$(date '+%F %T')" "$(hostname | tr -d ',')" "$1" "$val" "$(_idr_clean "$3")" "$4" \
    "$(printf '%s' "$5" | tr -d ',\r\n' | cut -c1-120)" >> "$ID_REGISTRY_FILE"
}
_idr_header() { [ -s "$ID_REGISTRY_FILE" ] || printf '\xef\xbb\xbf%s\n' 'Thời gian,PC,Loại,Giá trị,Chip ID,Trạng thái,Ghi chú' > "$ID_REGISTRY_FILE"; }

# Kiểm tra danh sách cấp phát / OUI. Return 0 = đạt; 1 = vi phạm (IDR_MSG)
_idr_policy() {   # <loại> <giá trị chuẩn hóa> <giá trị gốc>
  local kind="$1" norm="$2" raw="$3" o ok=0
  if [ "$kind" = MAC ] && [ -n "$MAC_OUI_ALLOWED" ]; then
    for o in $MAC_OUI_ALLOWED; do [ "${norm:0:6}" = "$(_idr_norm MAC "$o")" ] && ok=1; done
    if [ $ok -ne 1 ]; then IDR_MSG="MAC $norm có OUI ${norm:0:6}, không thuộc OUI cho phép ($MAC_OUI_ALLOWED). Kiểm tra lại MAC đã nhập (MAC_OUI_ALLOWED trong config.sh)."; return 1; fi
  fi
  if [ "$kind" = MAC ] && [ -n "$MAC_ALLOWLIST_FILE" ]; then
    [ -r "$MAC_ALLOWLIST_FILE" ] || { IDR_MSG="Không đọc được MAC_ALLOWLIST_FILE=$MAC_ALLOWLIST_FILE"; return 1; }
    sed 's/[:-]//g' "$MAC_ALLOWLIST_FILE" | tr 'a-f' 'A-F' | grep -qw -- "$norm" \
      || { IDR_MSG="MAC $norm KHÔNG có trong danh sách cấp phát ($MAC_ALLOWLIST_FILE)"; return 1; }
  fi
  if [ "$kind" = SERIAL ] && [ -n "$SERIAL_ALLOWLIST_FILE" ]; then
    [ -r "$SERIAL_ALLOWLIST_FILE" ] || { IDR_MSG="Không đọc được SERIAL_ALLOWLIST_FILE=$SERIAL_ALLOWLIST_FILE"; return 1; }
    tr ',;\t\r' '\n\n\n\n' < "$SERIAL_ALLOWLIST_FILE" | sed 's/^ *//;s/ *$//' | grep -qxF -- "$raw" \
      || { IDR_MSG="Serial $raw KHÔNG có trong danh sách cấp phát ($SERIAL_ALLOWLIST_FILE)"; return 1; }
  fi
  return 0
}

# Phần chạy TRONG khóa: in "<mã>\t<thông báo>" (0 = ok, 1 = từ chối, 2 = thiết bị này đã có giá trị khác, cần xác nhận ghi đè)
_idr_claim_locked() {   # kind norm raw chip cur force mode
  local kind="$1" norm="$2" raw="$3" chip="$4" cur="$5" force="$6" mode="$7" own oc os ot others v same=0
  _idr_header
  own="$(_idr_owner "$kind" "$norm")"
  if [ -n "$own" ]; then
    IFS='|' read -r oc os ot <<< "$own"
    [ -n "$chip" ] && [ "$oc" = "$chip" ] && same=1
    [ -z "$chip" ] && [ -z "$oc" ] && [ "$(_idr_norm "$kind" "$cur")" = "$norm" ] && same=1
    if [ $same -ne 1 ]; then
      printf '1\t%s %s ĐÃ ĐƯỢC GÁN cho thiết bị khác (Chip ID: %s, trạng thái %s, lúc %s). Thiết bị này: Chip ID %s. Có thể bạn nhập trùng/nhầm; kiểm tra lại file cấp phát. Nếu chắc chắn giá trị chưa ghi vào máy nào, sửa dòng trong %s\n' \
        "$kind" "$raw" "${oc:-?}" "$os" "$ot" "${chip:-?}" "$ID_REGISTRY_FILE"
      return 0
    fi
  fi
  others="$(_idr_values_of_chip "$kind" "$chip" | grep -vxF -- "$norm")"
  if [ -n "$others" ] && [ "$force" != 1 ]; then
    printf '2\tThiết bị này (Chip ID %s) đã được ghi %s khác trước đó: %s\n' "${chip:-?}" "$kind" "$(printf '%s' "$others" | tr '\n' ' ')"
    return 0
  fi
  if [ "$mode" = claim ]; then
    _idr_append "$kind" "$raw" "$chip" RESERVED "giữ chỗ trước khi ghi"
    for v in $others; do _idr_append "$kind" "$v" "$chip" SUPERSEDED "thay bằng $raw"; done
  fi
  printf '0\tOK\n'
}

# idreg_claim <MAC|SERIAL> <giá trị> <chip id> <giá trị đang có trên máy> <force 0|1> <check|claim>
#   Return 0 = được phép (mode claim: đã giữ chỗ); 1 = TỪ CHỐI (IDR_MSG); 2 = máy này đã có giá trị khác, cần xác nhận ghi đè.
idreg_claim() {
  local kind="$1" val="$2" chip="$(_idr_clean "$3")" cur="$4" force="${5:-0}" mode="${6:-claim}" norm out lock dir
  IDR_MSG=""
  [ "${ID_REGISTRY_ENFORCE:-1}" = 1 ] || return 0
  norm="$(_idr_norm "$kind" "$val")"
  _idr_policy "$kind" "$norm" "$val" || return 1
  dir="$(dirname "$ID_REGISTRY_FILE")"; lock="$ID_REGISTRY_FILE.lock"
  mkdir -p "$dir" 2>/dev/null
  if ! [ -d "$dir" ] || ! [ -w "$dir" ] || { [ -e "$ID_REGISTRY_FILE" ] && ! [ -w "$ID_REGISTRY_FILE" ]; }; then
    IDR_MSG="Không ghi được sổ đăng ký $ID_REGISTRY_FILE (quyền/ổ chia sẻ?) nên không đảm bảo chống trùng. Sửa ID_REGISTRY_FILE hoặc quyền thư mục."; return 1
  fi
  if command -v flock >/dev/null; then
    out="$( ( flock -w 20 9 || { printf '1\tKhông khóa được sổ đăng ký (đang có trạm khác ghi?), thử lại\n'; exit 0; }
              _idr_claim_locked "$kind" "$norm" "$val" "$chip" "$cur" "$force" "$mode" ) 9>>"$lock" )"
  else
    out="$(_idr_claim_locked "$kind" "$norm" "$val" "$chip" "$cur" "$force" "$mode")"
  fi
  IDR_MSG="${out#*$'\t'}"
  case "${out%%$'\t'*}" in 0) return 0 ;; 2) return 2 ;; *) return 1 ;; esac
}

# idreg_mark <MAC|SERIAL> <giá trị> <chip id> <OK|FAIL> <ghi chú>: cập nhật trạng thái sau khi ghi
idreg_mark() {
  local kind="$1" val="$2" chip="$(_idr_clean "$3")" st="$4" note="${5:-}" lock="$ID_REGISTRY_FILE.lock"
  [ "${ID_REGISTRY_ENFORCE:-1}" = 1 ] || return 0
  [ -w "$(dirname "$ID_REGISTRY_FILE")" ] || return 0
  if command -v flock >/dev/null; then
    ( flock -w 20 9; _idr_header; _idr_append "$kind" "$val" "$chip" "$st" "$note" ) 9>>"$lock"
  else
    _idr_header; _idr_append "$kind" "$val" "$chip" "$st" "$note"
  fi
  return 0
}

# Hỏi xác nhận ghi đè (phải gõ GHIDE trên bàn phím). Return 0 = đồng ý.
idreg_confirm_override() {   # <thông báo>
  local a
  if [ "${MMI_NONINTERACTIVE:-0}" = 1 ] || ! (exec </dev/tty) 2>/dev/null; then say "${C_R}$1 - cần xác nhận trên bàn phím, không có terminal: từ chối.${C_0}"; return 1; fi
  say "${C_Y}$1${C_0}"
  read -r -p "Ghi đè giá trị đang có? (y/n): " a </dev/tty || return 1
  case "$a" in y|Y) return 0 ;; *) return 1 ;; esac
}
