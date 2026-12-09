#!/bin/bash
# Transport adb qua IP. Giao diện chung: tp_init tp_ready tp_wait tp_exec tp_exec_live tp_pull tp_push tp_close
REMOTE_ENV='export PATH=$PATH:/sbin:/usr/sbin:/usr/local/bin'

tp_init() {
  ADB_BIN="${ADB_BIN:-$(command -v adb)}"
  [ -n "$ADB_BIN" ] || die "Không tìm thấy adb (sudo apt install adb)"
  ADB_SERIAL="$DEVICE_IP:$ADB_PORT"
  ADB_CMD=("$ADB_BIN" -s "$ADB_SERIAL")
}

# Mọi thao tác kết nối đều bị chặn bởi timeout (mặc định CONNECT_TIMEOUT=10s)
tp_connect() { timeout "${1:-$CONNECT_TIMEOUT}" "$ADB_BIN" connect "$ADB_SERIAL" >/dev/null 2>&1; }

# tp_ready [timeout_s]: shell trên thiết bị có trả lời không
tp_ready() {
  local o
  o="$(timeout "${1:-8}" "${ADB_CMD[@]}" shell 'echo __ok__' 2>/dev/null | tr -d '\r')"
  [ "$o" = "__ok__" ]
}

# tp_wait [timeout_s]: kết nối (lại) cho tới khi shell trả lời. Giới hạn theo ĐỒNG HỒ THẬT: không bao giờ chạy quá timeout_s giây.
# Chia thành các lượt $CONNECT_TIMEOUT giây (mặc định 10s): trong mỗi lượt cứ adb connect + kiểm tra shell; hết lượt mà chưa được
# thì "adb disconnect" rồi connect lại ở lượt kế tiếp. Lần mở tool / giữa các mục test gọi với 2 x CONNECT_TIMEOUT: không được sau
# 10s thì ngắt-kết nối lại, thêm 10s nữa vẫn không được thì timeout (chờ reboot dùng timeout dài, lặp ngắt-nối lại mỗi lượt).
tp_wait() {
  local to="${1:-60}" win="${CONNECT_TIMEOUT:-10}" end wend left
  end=$((SECONDS + to))
  while [ "$SECONDS" -lt "$end" ]; do
    wend=$((SECONDS + win)); [ "$wend" -gt "$end" ] && wend=$end
    while [ "$SECONDS" -lt "$wend" ]; do
      left=$((wend - SECONDS)); tp_connect "$left"
      left=$((wend - SECONDS)); [ "$left" -gt 0 ] || break
      tp_ready $((left > 8 ? 8 : left)) && return 0
      [ "$SECONDS" -lt "$wend" ] && sleep 1
    done
    [ "$SECONDS" -lt "$end" ] || break
    timeout 3 "$ADB_BIN" disconnect "$ADB_SERIAL" >/dev/null 2>&1      # hết lượt: ngắt kết nối cũ (offline), lượt sau connect lại
  done
  return 1
}

# adbd bản cũ không trả exit code -> thêm marker __MMI_RC=
_adb_wrap() { printf '( %s; %s\n); printf '"'"'\n__MMI_RC=%%s\n'"'"' $?' "$REMOTE_ENV" "$1"; }

# tp_exec <timeout> <lệnh>: in output (đã bỏ \r), trả về exit code (124 = timeout)
tp_exec() {
  local t="$1" f trc rc
  f="$(mktemp -p "$MMI_TMP")"
  timeout "$t" "${ADB_CMD[@]}" shell "$(_adb_wrap "$2")" > "$f" 2>&1
  trc=$?
  sed -i 's/\r//g' "$f"
  rc="$(sed -n 's/^__MMI_RC=//p' "$f" | tail -n 1)"
  sed '/^__MMI_RC=/d' "$f"
  rm -f "$f"
  [ "$trc" -eq 124 ] && return 124
  return "${rc:-255}"
}

# tp_exec_live <timeout> <lệnh>: stream output ra ngay; exit code ghi vào $MMI_TMP/last_rc
tp_exec_live() {
  local t="$1" f trc rc
  f="$(mktemp -p "$MMI_TMP")"
  timeout "$t" "${ADB_CMD[@]}" shell "$(_adb_wrap "$2")" 2>&1 | sed -u 's/\r//g' | tee "$f" | grep --line-buffered -v '^__MMI_RC='
  trc="${PIPESTATUS[0]}"
  rc="$(sed -n 's/^__MMI_RC=//p' "$f" | tail -n 1)"
  [ "$trc" -eq 124 ] && rc=124
  printf '%s' "${rc:-255}" > "$MMI_TMP/last_rc"
  rm -f "$f"
}

tp_pull() { timeout "${3:-120}" "${ADB_CMD[@]}" pull "$1" "$2" >/dev/null 2>&1 && [ -s "$2" ]; }
tp_push() { timeout "${3:-120}" "${ADB_CMD[@]}" push "$1" "$2" >/dev/null 2>&1; }
# tp_reboot <A|B>: reboot bằng cách mô phỏng đúng thao tác gõ tay: "adb shell" (shell TƯƠNG TÁC, có pty) rồi gõ lệnh.
# Máy này chạy "reboot -f" được khi gõ trong shell tương tác nhưng không được khi truyền lệnh thẳng "adb shell <lệnh>"
# (và "adb reboot" cũng không hỗ trợ), nên lệnh được đưa vào shell tương tác qua stdin với "shell -tt" (ép cấp pty).
# Thử lần lượt: 1) sync; reboot -f  2) reboot  3) sysrq 'b'; mức sau chỉ chạy khi thiết bị VẪN trả lời adb sau ~12s.
_adb_tty() { { printf '%s\n' "$1"; sleep 5; } | timeout 15 "${ADB_CMD[@]}" shell -tt 2>&1 | tr -d '\r'; }
tp_reboot() {
  local step i
  for step in 'sync; reboot -f' 'reboot' 'sync; echo 1 > /proc/sys/kernel/sysrq; echo b > /proc/sysrq-trigger'; do
    echo "[adb shell -tt] $step"
    _adb_tty "$step" | tail -n 4
    for ((i = 0; i < ${ADB_REBOOT_STEP_S:-12}; i++)); do
      tp_ready 2 || break 2                 # adb không trả lời nữa => thiết bị đã tắt, dừng
      sleep 1
    done
  done
  "$ADB_BIN" disconnect "$ADB_SERIAL" >/dev/null 2>&1
  return 0
}
tp_close() { :; }   # giữ kết nối adb để lần chạy sau nhanh hơn
tp_describe() { echo "adb $ADB_SERIAL"; }