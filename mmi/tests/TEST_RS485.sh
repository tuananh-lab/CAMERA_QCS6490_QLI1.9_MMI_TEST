#!/bin/bash
# 13. RS485 (trên Carrier). KHUNG BÀI TEST: đã hiện trong danh sách/báo cáo, LOGIC CHƯA VIẾT (đang ghi FAIL "Chưa viết logic").
# Khi viết logic: thay tc_todo trong từng case_ bằng tc_pass/tc_fail (mỗi case gọi đúng MỘT lần). Tham số đặt trong config.sh.
: "${RS485_TTY:=/dev/ttyHS2}"          # TODO: cổng RS485 trên thiết bị (chỉnh theo phần cứng)
: "${RS485_BAUD:=115200}"              # TODO: baudrate dùng khi test

CASES_RS485=(
  "13.1|RS485 - Nhận cổng|clusteronly"
  "13.2|RS485 - Truyền/nhận dữ liệu|clusteronly"
)

# 13.1: cổng $RS485_TTY có mặt trên thiết bị
case_13_1() {
  tc_todo "Chưa viết logic RS485 13.1 (kiểm tra có $RS485_TTY)"
}

# 13.2: gửi/nhận dữ liệu qua RS485 (loopback hoặc đối tác) ở $RS485_BAUD, so sánh dữ liệu
case_13_2() {
  tc_todo "Chưa viết logic RS485 13.2 (truyền/nhận $RS485_TTY @ $RS485_BAUD)"
}