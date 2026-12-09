#!/bin/bash
# =============================================================================
#  setup_pc.sh - kiểm tra / cài các tool cần có trên PC Ubuntu cho bộ test MMI
#
#    bash setup_pc.sh              kiểm tra, thiếu thì hỏi rồi cài (apt, cần sudo)
#    bash setup_pc.sh --yes        cài luôn, không hỏi
#    bash setup_pc.sh --check      chỉ kiểm tra (exit 1 nếu thiếu tool BẮT BUỘC)
#    bash setup_pc.sh --check --quiet   chỉ in các tool còn thiếu
#    Biến: TRANSPORT=ssh  => sshpass/ssh cũng là bắt buộc
#          NTP_ALLOW="192.168.1.0/24 10.0.0.0/8"  => mạng LAN được phép hỏi giờ PC (mặc định 192.168.0.0/16)
# =============================================================================
: "${TRANSPORT:=adb}"
: "${NTP_ALLOW:=192.168.0.0/16}"        # PC làm NTP server cho thiết bị (test RTC 5.5, LAN không cần Internet)
: "${CHRONY_CONF:=/etc/chrony/chrony.conf}"
CHECK=0; YES=0; QUIET=0
for a in "$@"; do
  case "$a" in
    --check) CHECK=1 ;; --yes|-y) YES=1 ;; --quiet|-q) QUIET=1 ;;
    -h|--help) sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,2\}//'; exit 0 ;;
  esac
done

if [ -t 1 ]; then G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; B=$'\e[1m'; N=$'\e[0m'; else G=""; R=""; Y=""; B=""; N=""; fi

# lệnh | gói apt (nhiều gói = thử lần lượt) | bắt buộc: 1=luôn, s=chỉ khi ssh, 0=tuỳ chọn | mô tả
TOOLS=(
  "adb|adb android-tools-adb|1|kết nối thiết bị qua adb"
  "python3|python3|1|chạy tool + báo cáo HTML"
  "tkinter|python3-tk|1|giao diện tool.py"
  "iperf3|iperf3|1|test Ethernet"
  "ffmpeg|ffmpeg|1|đo stream RTSP"
  "ffprobe|ffmpeg|1|kiểm tra ảnh/video"
  "ffplay|ffmpeg|1|xem stream RTSP, nghe audio"
  "vlc|vlc|0|xem stream RTSP (cần VLC có live555; Ubuntu 22.04 dùng snap)"
  "timeout|coreutils|1|giới hạn thời gian lệnh"
  "pgrep|procps|1|kiểm tra tiến trình"
  "ip|iproute2|1|dò IP của PC"
  "ssh|openssh-client|s|kết nối ssh"
  "sshpass|sshpass|s|ssh dùng mật khẩu"
  "xdg-open|xdg-utils|0|mở ảnh/thư mục báo cáo"
  "chrony-ntp|chrony|1|NTP server trên PC cho test RTC 5.5 (chrony + allow LAN + local stratum 10)"
)

# VLC có hỗ trợ RTSP không? (VLC apt Ubuntu 22.04 không có --rtsp-tcp; bản snap thì có)
vlc_rtsp_ok() {
  local b
  for b in /snap/bin/vlc "$(command -v vlc)"; do
    [ -x "$b" ] && "$b" -H 2>/dev/null | grep -q -- '--rtsp-tcp' && return 0
  done
  return 1
}

# PC làm NTP server trong LAN (test RTC 5.5): chrony đã cài, đã có cấu hình MMI-NTP và dịch vụ đang chạy
chrony_ok() {
  command -v chronyc >/dev/null 2>&1 && grep -q 'MMI-NTP' "$CHRONY_CONF" 2>/dev/null \
    && { systemctl is-active --quiet chrony 2>/dev/null || systemctl is-active --quiet chronyd 2>/dev/null; }
}

# Cấu hình chrony làm NTP server cho LAN (làm 1 lần, chạy lại không ghi trùng) rồi khởi động lại dịch vụ + mở UDP 123 nếu có ufw
chrony_configure() {
  local n
  [ -f "$CHRONY_CONF" ] || { echo "${Y}Không thấy $CHRONY_CONF: bỏ qua cấu hình NTP server${N}"; return 0; }
  if ! grep -q 'MMI-NTP' "$CHRONY_CONF"; then
    {
      printf '\n# MMI-NTP: PC làm NTP server trong LAN cho test RTC 5.5 (thiết bị không cần Internet)\n'
      for n in $NTP_ALLOW; do printf 'allow %s\n' "$n"; done
      printf 'local stratum 10\n'
    } | $SUDO tee -a "$CHRONY_CONF" >/dev/null
  fi
  $SUDO systemctl enable chrony >/dev/null 2>&1
  $SUDO systemctl restart chrony 2>/dev/null || $SUDO systemctl restart chronyd 2>/dev/null
  if command -v ufw >/dev/null 2>&1 && $SUDO ufw status 2>/dev/null | grep -q 'Status: active'; then
    $SUDO ufw allow 123/udp >/dev/null 2>&1
  fi
  return 0
}

is_ok() { case "$1" in tkinter) python3 -c 'import tkinter' >/dev/null 2>&1 ;; vlc) vlc_rtsp_ok ;; chrony-ntp) chrony_ok ;; *) command -v "$1" >/dev/null 2>&1 ;; esac; }

MISSING_REQ=(); MISSING_PKGS=()
scan() {
  MISSING_REQ=(); MISSING_PKGS=()
  local e cmd pkgs req desc need
  [ "$QUIET" = 1 ] || echo "${B}Kiểm tra tool trên PC:${N}"
  for e in "${TOOLS[@]}"; do
    IFS='|' read -r cmd pkgs req desc <<< "$e"
    need=0; [ "$req" = 1 ] && need=1; [ "$req" = s ] && [ "$TRANSPORT" = ssh ] && need=1
    if is_ok "$cmd"; then
      [ "$QUIET" = 1 ] || printf '  %sOK%s       %-10s %s\n' "$G" "$N" "$cmd" "$desc"
    else
      if [ "$need" = 1 ]; then printf '  %sMISSING%s  %-10s %s  (bắt buộc)\n' "$R" "$N" "$cmd" "$desc"; MISSING_REQ+=("$cmd")
      else printf '  %sMISSING%s  %-10s %s  (tuỳ chọn)\n' "$Y" "$N" "$cmd" "$desc"; fi
      MISSING_PKGS+=("$pkgs")
    fi
  done
}

scan
if [ "$CHECK" = 1 ]; then
  [ ${#MISSING_REQ[@]} -eq 0 ]; exit $?
fi

pause_end() { [ "${MMI_PAUSE_END:-0}" = 1 ] && { echo; read -r -p "Nhấn Enter để đóng..." _ </dev/tty; }; return 0; }

if [ ${#MISSING_PKGS[@]} -eq 0 ]; then echo "${G}Đã đủ tool trên PC.${N}"; pause_end; exit 0; fi

command -v apt-get >/dev/null || { echo "${R}Không có apt-get: hãy tự cài các tool còn thiếu.${N}"; pause_end; exit 1; }
if [ "$YES" != 1 ]; then
  read -r -p "Cài các gói còn thiếu bằng apt (cần sudo)? [Y/n] " ans </dev/tty
  case "${ans:-y}" in n|N) echo "Bỏ qua."; pause_end; exit 1 ;; esac
fi

SUDO=""; [ "$(id -u)" -ne 0 ] && SUDO="sudo"
echo "${B}apt-get update ...${N}"
$SUDO apt-get update || echo "${Y}apt-get update lỗi, vẫn thử cài tiếp${N}"

# Với mỗi mục chọn gói đầu tiên mà apt biết; bỏ trùng
PKG_LIST=()
for pk in "${MISSING_PKGS[@]}"; do
  for p in $pk; do
    if apt-cache show "$p" >/dev/null 2>&1; then
      case " ${PKG_LIST[*]} " in *" $p "*) ;; *) PKG_LIST+=("$p") ;; esac
      break
    fi
  done
done
echo "${B}Cài: ${PKG_LIST[*]}${N}"
# iperf3 hay hỏi "chạy như daemon?" -> trả lời trước để không bị treo
echo "iperf3 iperf3/start_daemon boolean false" | $SUDO debconf-set-selections 2>/dev/null
$SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y "${PKG_LIST[@]}"
command -v chronyc >/dev/null 2>&1 && chrony_configure      # PC làm NTP server cho test RTC 5.5
vlc_rtsp_ok || { command -v snap >/dev/null && $SUDO snap install vlc; }
echo
QUIET=0; scan
if [ ${#MISSING_REQ[@]} -eq 0 ]; then echo "${G}Xong: đã đủ tool bắt buộc.${N}"; pause_end; exit 0; fi
echo "${R}Vẫn thiếu: ${MISSING_REQ[*]} - hãy cài thủ công.${N}"; pause_end; exit 1
