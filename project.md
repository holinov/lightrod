Led strip controller project

Components:
MCU: ESP32-D0WD-V3 rev3.1 (Dual Core, 240MHz, WiFi, BT)
DISPLAY: Oled I2C SSD1306 128x64
LED: WS2805 (addres led, dual white)
COLTROLLER: Encoder

Pinout (ESP32 DevKit):
| Component | Signal | GPIO |
|-------------|--------|------|
| OLED I2C | SDA | 21 |
| OLED I2C | SCL | 22 |
| WS2805 | DATA | 5 |
| Encoder | CLK | 13 |
| Encoder | DT | 27 |
| Encoder | SW | 14 |

Working logic:
Система управлеят светодиодной лентой WS2805
Есть 5 каналов управления RGB и два БЕЛЫХ
При нажатии на енкодер происходит переклчюения между управляющими каналами
При повороте энкодера меняется значение управляющего канала от 0 до 255
На экран выводится текущее установленное значение всех 5и каналов
