#!/bin/bash
# 15. Watchdog (trên Carrier). KHUNG BÀI TEST: đã hiện trong danh sách/báo cáo, LOGIC CHƯA VIẾT (đang ghi FAIL "Chưa viết logic").
# Khi viết logic: thay tc_todo bằng tc_pass/tc_fail. Lưu ý 15.2 làm thiết bị reboot: dùng wait_device để chờ lên lại,
#   so boot_id trước/sau (xem devinfo_reboot_flow trong mmi/lib/devinfo.sh), và on_cleanup nếu có thay đổi cần khôi phục.
: "${WDT_DEV:=/dev/watchdog}"          # TODO: thiết bị watchdog (chỉnh theo phần cứng)
: "${WDT_TIMEOUT_S:=10}"               # TODO: timeout đặt khi test (giây)

CASES_WATCHDOG=(
  "15.1|Watchdog - Nhận thiết bị|clusteronly"
  "15.2|Watchdog - Tự reset khi không kick|clusteronly"
)

# 15.1: có $WDT_DEV (và /sys/class/watchdog/*)
case_15_1() {
  tc_todo "Chưa viết logic Watchdog 15.1 (kiểm tra có $WDT_DEV)"
}

# 15.2: đặt timeout $WDT_TIMEOUT_S, không kick, thiết bị phải tự reboot (boot_id đổi)
case_15_2() {
  tc_todo "Chưa viết logic Watchdog 15.2 (timeout ${WDT_TIMEOUT_S}s, không kick => reboot)"
}