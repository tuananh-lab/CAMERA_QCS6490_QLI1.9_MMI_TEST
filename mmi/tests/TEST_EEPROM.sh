#!/bin/bash
# 14. EEPROM (trên Carrier). KHUNG BÀI TEST: đã hiện trong danh sách/báo cáo, LOGIC CHƯA VIẾT (đang ghi FAIL "Chưa viết logic").
# Khi viết logic: thay tc_todo bằng tc_pass/tc_fail. Nếu EEPROM nằm trên I2C: thêm dòng vào I2C_GATES (config.sh) để tool dò bus trước,
#   ví dụ  "EEPROM|1|50|14.1 14.2"  (tên|bus|địa chỉ|các mục).
: "${EEPROM_I2C_BUS:=1}"               # TODO: bus I2C của EEPROM Carrier
: "${EEPROM_I2C_ADDR:=50}"             # TODO: địa chỉ hex của EEPROM Carrier

CASES_EEPROM=(
  "14.1|EEPROM - Nhận thiết bị|clusteronly"
  "14.2|EEPROM - Ghi/đọc|clusteronly"
)

# 14.1: EEPROM hiện trên bus I2C $EEPROM_I2C_BUS tại 0x$EEPROM_I2C_ADDR
case_14_1() {
  tc_todo "Chưa viết logic EEPROM 14.1 (nhận i2c-$EEPROM_I2C_BUS 0x$EEPROM_I2C_ADDR)"
}

# 14.2: ghi một giá trị thử, đọc lại so sánh, khôi phục nội dung cũ
case_14_2() {
  tc_todo "Chưa viết logic EEPROM 14.2 (ghi/đọc lại, khôi phục)"
}