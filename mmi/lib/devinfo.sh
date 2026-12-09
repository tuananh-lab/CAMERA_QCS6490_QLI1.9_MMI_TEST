#!/bin/bash
# =============================================================================
#  devinfo.sh - đọc Chip ID / Serial, ghi Serial, reboot thiết bị
#    run_mmi.sh --read-id              getprop ro.chipid, getprop ro.serialno (+ MAC)
#    run_mmi.sh --write-serial <S>     echo SERIAL=<S> > $DEVINFO_DEV, đọc lại kiểm tra (serial mới chỉ hiện ở
#                                      getprop ro.serialno SAU KHI REBOOT)
#    run_mmi.sh --reboot               reboot, chờ thiết bị tắt rồi lên lại (kiểm tra boot_id đổi), in lại Chip ID / Serial / MAC
#  Mọi thao tác ghi thêm dòng vào reports/log/devinfo_log.csv (tóm tắt) và reports/log/deviceinfo.log (log đầy đủ, gồm output thô
#  của thiết bị: getprop, boot_id, hexdump partition devinfo). Return: 0 = OK, 1 = lỗi.
#  Thiết bị dùng IP tĩnh nên sau reboot IP không đổi (nếu dùng DHCP: tìm IP mới rồi chạy lại --read-id).
# =============================================================================
: "${DEVINFO_DEV:=/dev/disk/by-partlabel/devinfo}"
: "${SERIAL_MAXLEN:=32}"
: "${DEVINFO_REBOOT_AFTER:=0}"      # 1 = tự reboot ngay sau khi ghi Serial (mặc định: dùng nút Reboot riêng)

_di_log() {   # _di_log <hành động> <chip id> <serial cũ> <serial mới> <kết quả>
  mkdir -p "$LOG_DIR" 2>/dev/null
  [ -s "$LOG_DIR/devinfo_log.csv" ] || printf '\xef\xbb\xbf%s\n' 'Thời gian,PC,Kết nối,Hành động,Chip ID,Serial cũ,Serial mới,Kết quả' > "$LOG_DIR/devinfo_log.csv"
  printf '%s,%s,%s,%s,%s,%s,%s,%s\n' "$(date '+%F %T')" "$(hostname)" "$(tp_describe)" "$1" "$2" "$3" "$4" "$5" >> "$LOG_DIR/devinfo_log.csv"
  dilog "KẾT QUẢ: $1  chip=$2  serial cũ='$3'  serial mới='$4'  =>  $5"
  if [ "$1" = WRITE_SERIAL ] && [ -n "${IDR_CLAIMED_SERIAL:-}" ]; then     # đã giữ chỗ trong sổ: ghi trạng thái cuối
    case "$5" in OK*|WRITTEN*) idreg_mark SERIAL "$4" "$2" OK "$5" ;; *) idreg_mark SERIAL "$4" "$2" FAIL "$5" ;; esac
    IDR_CLAIMED_SERIAL=""
  fi
}

_di_banner() {   # _di_banner <OK|FAIL|WARN> <nội dung>
  local bg="" rs=""
  if [ -t 1 ]; then rs=$'\e[0m'; case "$1" in OK) bg=$'\e[42;30;1m' ;; WARN) bg=$'\e[43;30;1m' ;; *) bg=$'\e[41;97;1m' ;; esac; fi
  say ""; say "${bg}                                                          ${rs}"
  say "${bg}   $2   ${rs}"; say "${bg}                                                          ${rs}"
}

_di_prop() { dev_val "getprop $1 2>/dev/null" | head -n 1 | tr -d '\r'; }
_di_mac()  { dev_val "$SERIAL_CMD" | head -n 1 | tr 'a-f' 'A-F' | sed 's/\(..\)\(..\)\(..\)\(..\)\(..\)\(..\)/\1:\2:\3:\4:\5:\6/'; }
_di_boot_id() { dev_val 'cat /proc/sys/kernel/random/boot_id 2>/dev/null' | head -n 1 | tr -d '\r'; }

# Chỉ ghi log: OS đang lấy serial/chip từ đâu (getprop, cmdline), boot_id, uptime
_di_diag() {   # _di_diag <nhãn>
  dilog "--- $1: nguồn serial/chip của OS ---"
  dilog "$(dev_script -t 20 <<'EOF2'
echo "[getprop]"; getprop 2>/dev/null | grep -iE 'serial|chip'
echo "[cmdline]"; tr ' ' '\n' < /proc/cmdline 2>/dev/null | grep -iE 'serial'
echo "[boot_id] $(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
echo "[uptime ] $(cut -d' ' -f1 /proc/uptime 2>/dev/null)s"
EOF2
)"
}

# Chỉ ghi log: file nào trên OS nhắc tới serial/devinfo (để biết ro.serialno được dựng từ đâu)
_di_src() {
  dilog "--- file trên OS nhắc tới serialno/devinfo ---"
  dilog "$(dev_script -t 25 <<'EOF2'
grep -rIlE 'ro\.serialno|by-partlabel/devinfo|SERIAL=' /etc /usr/bin /usr/sbin /usr/lib/systemd /lib/systemd 2>/dev/null | head -n 15
echo "[getprop ro.serialno] $(getprop ro.serialno 2>&1)"
EOF2
)"
}

# Chỉ ghi log: dump 64 byte đầu của partition devinfo
_di_part() {   # _di_part <nhãn>
  dilog "--- partition devinfo ($1) ---"
  dilog "$(dev_script -t 20 DEV="$DEVINFO_DEV" <<'EOF2'
echo "dev: $DEV -> $(readlink -f "$DEV" 2>/dev/null)"
dd if="$DEV" bs=64 count=1 2>/dev/null | od -An -c | head -n 6
EOF2
)"
}

# Serial đang NẰM TRONG partition devinfo (ro.serialno chỉ đổi sau reboot, nên so cả giá trị này để biết đã ghi chưa). In giá trị, rỗng nếu chưa có.
_di_part_serial() {
  dev_script -t 20 DEV="$DEVINFO_DEV" <<'EOF2' | tr -d '\r' | head -n 1 | sed 's/^SERIAL=//'
dd if="$DEV" bs=64 count=1 2>/dev/null | tr -d '\000' | grep -a -o 'SERIAL=[^[:space:]]*' | head -n 1
EOF2
}

# Đọc và in Chip ID / Serial / MAC. Gán DI_CHIP, DI_SERIAL, DI_MAC. Return 1 nếu không đọc được Chip ID.
devinfo_show() {
  if ! dev_has getprop; then _di_banner FAIL "THIẾT BỊ KHÔNG CÓ LỆNH getprop"; return 1; fi
  DI_CHIP="$(_di_prop ro.chipid)"; DI_SERIAL="$(_di_prop ro.serialno)"; DI_MAC="$(_di_mac)"
  say ""
  say "  Chip ID (ro.chipid)    : ${C_B}${DI_CHIP:-<chưa có>}${C_0}"
  say "  Serial  (ro.serialno)  : ${C_B}${DI_SERIAL:-<trống>}${C_0}"
  say "  MAC     ($MAC_IFACE)  : ${C_B}${DI_MAC:-<không đọc được>}${C_0}"
  # tool.py (MMI_MACHINE=1) đọc 3 dòng này để hiển thị trong cửa sổ, không cần terminal
  if [ "${MMI_MACHINE:-0}" = 1 ]; then printf '@@CHIPID=%s\n@@SERIAL=%s\n@@MAC=%s\n' "$DI_CHIP" "$DI_SERIAL" "$DI_MAC"; fi
  # Chip ID / Serial chưa ghi thì để trống, KHÔNG coi là lỗi (đã kết nối adb và có getprop là đọc được)
  return 0
}

devinfo_read_flow() {
  devinfo_show || return 1
  _di_diag "ĐỌC"; _di_log READ "$DI_CHIP" "$DI_SERIAL" "" "OK"; return 0
}

devinfo_write_serial_flow() {
  local s="$1" old chip out chk rc
  if ! [[ "$s" =~ ^[A-Za-z0-9_-]+$ ]] || [ "${#s}" -gt "$SERIAL_MAXLEN" ]; then
    _di_banner FAIL "SERIAL KHÔNG HỢP LỆ (chỉ A-Z a-z 0-9 _ -, tối đa $SERIAL_MAXLEN ký tự)"; return 1
  fi
  dev_has getprop && { old="$(_di_prop ro.serialno)"; chip="$(_di_prop ro.chipid)"; }
  say "Chip ID: ${chip:-?}   Serial hiện tại: ${old:-<trống>}   ->   Serial mới: ${C_B}$s${C_0}"
  # (1) Thiết bị ĐÃ CÓ đúng serial này (ro.serialno hoặc trong partition; không phân biệt hoa/thường) => KHÔNG ghi lại.
  #     Đồng thời kiểm tra serial đó có đang gán cho Chip ID KHÁC trong sổ (2 máy trùng serial) => báo lỗi.
  local part; part="$(_di_part_serial)"
  if [ "${s^^}" = "${old^^}" ] || [ "${s^^}" = "${part^^}" ]; then
    idreg_claim SERIAL "$s" "$chip" "$old" 0 check; rc=$?
    if [ $rc -eq 1 ]; then
      _di_banner FAIL "SERIAL $s CỦA MÁY NÀY TRÙNG VỚI THIẾT BỊ KHÁC: $IDR_MSG"
      _di_log WRITE_SERIAL "$chip" "$old" "$s" "BLOCKED(duplicate on other device)"; return 1
    fi
    if [ "${s^^}" = "${old^^}" ]; then
      _di_banner WARN "THIẾT BỊ ĐÃ CÓ SERIAL $old - KHÔNG GHI LẠI"
      _di_log WRITE_SERIAL "$chip" "$old" "$s" "SKIPPED(same serial)"
    else
      _di_banner WARN "SERIAL $part ĐÃ GHI VÀO PARTITION RỒI (ro.serialno hiện: ${old:-trống}) - CHỈ CẦN REBOOT"
      _di_log WRITE_SERIAL "$chip" "$old" "$s" "SKIPPED(already written, reboot needed)"
    fi
    return 1
  fi
  # (2) Chống trùng: Serial đã gán cho Chip ID khác => từ chối; máy này đã có Serial khác => bắt gõ GHIDE
  local force=0 haveold=0
  [[ "$old" =~ ^[A-Za-z0-9_-]{1,32}$ ]] && [ "$old" != unknown ] && [ "$old" != "$s" ] && haveold=1
  idreg_claim SERIAL "$s" "$chip" "$old" 0 check; rc=$?
  if [ $rc -eq 1 ]; then _di_banner FAIL "TỪ CHỐI GHI SERIAL: $IDR_MSG"; _di_log WRITE_SERIAL "$chip" "$old" "$s" "BLOCKED(duplicate/policy)"; return 1; fi
  if [ $rc -eq 2 ] || [ $haveold -eq 1 ]; then
    idreg_confirm_override "Thiết bị (Chip ID ${chip:-?}) đã có Serial '${old:-?}'${IDR_MSG:+ ($IDR_MSG)}. Ghi đè bằng '$s'?" \
      || { _di_banner WARN "ĐÃ HỦY: không ghi đè Serial đang có"; _di_log WRITE_SERIAL "$chip" "$old" "$s" "CANCELLED(override)"; return 1; }
    force=1
  fi
  idreg_claim SERIAL "$s" "$chip" "$old" "$force" claim; rc=$?
  if [ $rc -ne 0 ]; then _di_banner FAIL "TỪ CHỐI GHI SERIAL: $IDR_MSG"; _di_log WRITE_SERIAL "$chip" "$old" "$s" "BLOCKED(duplicate/policy)"; return 1; fi
  IDR_CLAIMED_SERIAL=1
  # Sao lưu 256 byte đầu partition devinfo vào log trước khi ghi (để khôi phục nếu cần)
  dilog "devinfo BACKUP trước khi ghi (256 byte hex): $(dev_script -t 20 DEV="$DEVINFO_DEV" <<'EOF2'
dd if="$DEV" bs=256 count=1 2>/dev/null | od -An -tx1 | tr -s ' \n' ' '
EOF2
)"
#   _di_diag "TRƯỚC khi ghi serial"
#   _di_src
#   _di_part "TRƯỚC khi ghi"
  out="$(dev_script -t 30 DEV="$DEVINFO_DEV" SER="$s" <<'EOF2'
[ -e "$DEV" ] || { echo "NODEV"; exit 2; }
# Ghi như "echo SERIAL=... > partition" (không truncate, không đụng byte nào ngoài dòng serial cũ). Nếu serial mới NGẮN hơn
# serial cũ thì xóa (NUL) phần đuôi của chính dòng serial cũ, để không còn ký tự thừa của serial cũ.
line="SERIAL=$SER"
newlen=$(( ${#line} + 1 ))
head64="$(dd if="$DEV" bs=64 count=1 2>/dev/null | tr '\000' '\n')"
case "$head64" in
  SERIAL=*) oldlen=$(( $(printf '%s\n' "$head64" | head -n 1 | wc -c) )) ;;
  *)        oldlen=0 ;;
esac
pad=$(( oldlen - newlen )); [ "$pad" -gt 0 ] || pad=0
# Giữ lại thông báo lỗi của dd (trước đây 2>/dev/null nên ghi hỏng mà không biết lý do).
# KHÔNG dùng conv=notrunc: dd của BusyBox trên QLI 1.9 chỉ nhận if/of/bs/count/skip/seek (conv= => in Usage, rc=1). Ghi vào block device vốn không bị cắt nên không cần.
err="$( { printf '%s\n' "$line"; [ "$pad" -gt 0 ] && dd if=/dev/zero bs=1 count="$pad" 2>/dev/null; true; } | dd of="$DEV" bs=1 2>&1 >/dev/null )"
rc=$?
if [ "$rc" -eq 0 ] && sync; then
  echo "WRITE_OK"
else
  # Ghi thất bại: in lý do + trạng thái partition để biết nguyên nhân (đọc trong banner và deviceinfo.log)
  real="$(readlink -f "$DEV" 2>/dev/null)"; bn="${real##*/}"
  pd="$(readlink -f "/sys/class/block/$bn" 2>/dev/null)"; pd="${pd%/*}"; pd="${pd##*/}"
  echo "DD_ERR(rc=$rc): $(printf '%s' "$err" | tr '\n' ' ')"
  echo "NODE: $(ls -l "$real" 2>&1)"
  echo "RO: partition=$(cat "/sys/class/block/$bn/ro" 2>&1) disk($pd)=$(cat "/sys/class/block/$pd/ro" 2>&1)"
  echo "MOUNT: $(grep "$bn" /proc/mounts 2>/dev/null | head -n 1)"
  echo "DMESG: $(dmesg 2>/dev/null | grep -iE "$bn|$pd|ufs|I/O error|write protect" | tail -n 3 | tr '\n' '|')"
  exit 1
fi
EOF2
)"
  dilog "lệnh ghi (echo SERIAL=$s > $DEVINFO_DEV) trả về: '$out'"
  if printf '%s' "$out" | grep -q NODEV; then
    _di_banner FAIL "KHÔNG THẤY $DEVINFO_DEV TRÊN THIẾT BỊ"; _di_log WRITE_SERIAL "$chip" "$old" "$s" "FAIL(no devinfo)"; return 1
  fi
  if ! printf '%s' "$out" | grep -q WRITE_OK; then
    _di_banner FAIL "GHI SERIAL THẤT BẠI: $(printf '%s' "${out:-không có thông báo lỗi}" | tr '\n' ' ' | head -c 200)"; _di_log WRITE_SERIAL "$chip" "$old" "$s" "FAIL(write)"; return 1
  fi
  # Đọc lại thẳng từ partition (ro.serialno chưa đổi cho tới khi reboot)
  chk="$(dev_script -t 30 DEV="$DEVINFO_DEV" <<'EOF2'
dd if="$DEV" bs=64 count=1 2>/dev/null | tr -d '\000' | grep -a -o 'SERIAL=[^[:space:]]*' | head -n 1
EOF2
)"
  chk="$(printf '%s' "$chk" | tr -d '\r' | head -n 1)"
#   _di_part "SAU khi ghi"
  if [ "$chk" != "SERIAL=$s" ]; then
    _di_banner FAIL "ĐỌC LẠI KHÔNG KHỚP (đọc được: '${chk:-trống}', cần SERIAL=$s)"; _di_log WRITE_SERIAL "$chip" "$old" "$s" "FAIL(readback)"; return 1
  fi
  say "${C_G}Đọc lại partition: KHỚP (SERIAL=$s)${C_0}"
  if [ "$DEVINFO_REBOOT_AFTER" = 1 ]; then
    _di_log WRITE_SERIAL "$chip" "$old" "$s" "OK(reboot)"
    devinfo_reboot_flow; return $?
  fi
  _di_banner WARN "ĐÃ GHI SERIAL $s - BẤM REBOOT ĐỂ ÁP DỤNG"
  _di_log WRITE_SERIAL "$chip" "$old" "$s" "WRITTEN(no reboot)"
  return 0
}

devinfo_reboot_flow() {
  local t0 dt b0 b1 i ok=0 shown=0 rb
  b0="$(_di_boot_id)"
  say "Reboot thiết bị (ép buộc -f) ... (boot_id hiện tại: ${b0:-không đọc được})"
  t0=$SECONDS

  # Gửi lệnh ép reboot cứng qua adb
  rb="$(tp_reboot A 2>&1)"
  dilog "tp_reboot: ${rb:-<không có output>}"
  [ -n "$rb" ] && say "$(printf '%s\n' "$rb" | sed 's/^/  /' | head -n 8)"
  say "  Đã gửi lệnh reboot, chờ thiết bị ngắt kết nối..."

  # Chờ thiết bị THẬT SỰ tắt (ping mất, tối đa 60s) rồi mới chờ nó lên lại. Nếu bỏ bước này, tool có thể kết nối lại
  # nhầm vào thiết bị cũ chưa kịp tắt (adb đã bị ngắt từ trước nên tp_ready luôn báo "đã ngắt").
  for ((i = 0; i < 60; i++)); do
    ping -c 1 -W 1 "$DEVICE_IP" >/dev/null 2>&1 || { ok=1; break; }
    sleep 1
  done
  [ "$ok" = 1 ] || say "  ${C_Y}Thiết bị vẫn trả lời ping sau 60s: lệnh reboot có thể không có tác dụng${C_0}"

  # Chờ thiết bị khởi động lại (tối đa REBOOT_WAIT giây, trả về ngay khi thiết bị lên)
  say "  Chờ thiết bị khởi động lại..."
  if ! wait_device "$REBOOT_WAIT"; then
    _di_banner FAIL "KHÔNG KẾT NỐI LẠI SAU REBOOT"; _di_log REBOOT "" "" "" "FAIL(no reconnect)"; return 1
  fi
  dt=$((SECONDS - t0)); sleep 2  # Dừng 2s ổn định ban đầu

  # Xác thực boot_id đã thay đổi thành công
  b1="$(_di_boot_id)"
  dilog "boot_id trước='$b0'  sau='$b1'"
  if [ -n "$b0" ] && [ -n "$b1" ] && [ "$b0" = "$b1" ]; then
    _di_banner FAIL "LỆNH REBOOT KHÔNG CÓ TÁC DỤNG - boot_id không đổi"
    _di_log REBOOT "" "" "" "FAIL(no reboot)"; return 1
  fi

  # Đọc lại thông tin với vòng lặp retry (thử tối đa 5 lần, mỗi lần cách nhau 2s để chờ services init xong hẳn)
  ok=0
  for ((i = 1; i <= 5; i++)); do
    if devinfo_show; then
      shown=1
      # Chip ID (hoặc Serial) đã có thì dừng chờ ngay; máy chưa ghi thì đọc đủ số lần rồi vẫn coi là OK
      if [ -n "$DI_CHIP" ] || [ -n "$DI_SERIAL" ]; then
        ok=1
        break
      fi
    fi
    say "  Đang đợi dịch vụ hệ thống nạp thông tin (lần $i/5)..."
    sleep 2
  done

  [ "$ok" = 1 ] || [ "$shown" = 1 ] && ok=1      # getprop trả lời được = đọc thành công (Chip ID/Serial trống là chưa ghi, không phải lỗi)
  if [ "$ok" != 1 ]; then
    _di_banner FAIL "KHÔNG ĐỌC ĐƯỢC CHIP ID SAU REBOOT"; _di_log REBOOT "" "" "" "FAIL(read after reboot)"; return 1
  fi

  _di_banner OK "THIẾT BỊ ĐÃ KHỞI ĐỘNG LẠI SAU ${dt}s"
  _di_log REBOOT "${DI_CHIP:-}" "${DI_SERIAL:-}" "" "OK(${dt}s)"
  return 0
}