#include <Arduino.h>
#include <Wire.h>
#include <EEPROM.h>
#include <U8g2lib.h>
#include <NeoPixelBus.h>
#include <Encoder.h>

#define OLED_SDA 4   // D2
#define OLED_SCL 5   // D1

// WS2805 data is fixed to GPIO2 (D4) by the ESP8266 UART1 method
#define LED_PIN    2
#define LED_COUNT 60

#define ENC_CLK   14  // D5
#define ENC_DT    12  // D6
#define ENC_SW    13  // D7

#define NUM_CH 5
// Pseudo-channel ON/OFF (master power) is appended after the real channels.
// It is not stored in EEPROM and defaults to ON.
#define POWER_IDX  NUM_CH
#define MENU_COUNT (NUM_CH + 1)
#define CH_PER_PAGE 3
#define NUM_PAGES ((MENU_COUNT + CH_PER_PAGE - 1) / CH_PER_PAGE)

#define EEPROM_SIZE     16
#define EEPROM_MAGIC    0xA5
#define EEPROM_MAGIC_ADDR 0
#define EEPROM_DATA_ADDR  1

const char* CH_NAMES[NUM_CH] = {"R ", "G ", "B ", "W-", "W+"};
uint8_t chVal[NUM_CH] = {0};
bool powerOn = true;
int activeCh = 0;
bool dirty = false;

U8G2_SSD1306_128X32_UNIVISION_F_HW_I2C display(U8G2_R0, U8X8_PIN_NONE, OLED_SCL, OLED_SDA);

// WS2805: 5-channel (R,G,B,W1,W2), 40-bit per pixel, 800Kbps NRZ.
// ESP8266 UART1 method drives the fixed GPIO2 (D4) pin.
NeoPixelBus<NeoRgbwwFeature, NeoEsp8266Uart1Ws2805Method> strip(LED_COUNT, LED_PIN);

Encoder encoder(ENC_CLK, ENC_DT);

void updateDisplay() {
    display.clearBuffer();
    display.setFont(u8g2_font_5x7_tr);

    int page = activeCh / CH_PER_PAGE;
    int first = page * CH_PER_PAGE;

    for (int row = 0; row < CH_PER_PAGE; row++) {
        int i = first + row;
        if (i >= MENU_COUNT)
            break;

        uint8_t y = 9 + row * 11;  // baselines: 9, 20, 31

        display.drawStr(0, y, i == activeCh ? ">" : " ");

        if (i == POWER_IDX) {
            display.drawStr(7, y, "ON");
            display.drawFrame(20, y - 6, 78, 7);
            if (powerOn)
                display.drawBox(21, y - 5, 76, 5);
            display.drawStr(101, y, powerOn ? " ON" : "OFF");
        } else {
            display.drawStr(7, y, CH_NAMES[i]);
            display.drawFrame(20, y - 6, 78, 7);
            uint8_t fillW = (uint8_t)((chVal[i] / 255.0f) * 76);
            if (fillW > 0)
                display.drawBox(21, y - 5, fillW, 5);
            char buf[4];
            snprintf(buf, sizeof(buf), "%3d", chVal[i]);
            display.drawStr(101, y, buf);
        }
    }

    // page indicator: filled/empty dots along the right edge
    for (int p = 0; p < NUM_PAGES; p++) {
        uint8_t cy = 4 + p * 7;
        if (p == page)
            display.drawDisc(125, cy, 2);
        else
            display.drawCircle(125, cy, 2);
    }

    display.sendBuffer();
}

void updateLEDs() {
    RgbwwColor color = powerOn
        ? RgbwwColor(chVal[0], chVal[1], chVal[2], chVal[3], chVal[4])
        : RgbwwColor(0, 0, 0, 0, 0);
    strip.ClearTo(color);
    strip.Show();
    while (!strip.CanShow())
        yield();
}

void loadFromEeprom() {
    EEPROM.begin(EEPROM_SIZE);
    if (EEPROM.read(EEPROM_MAGIC_ADDR) != EEPROM_MAGIC)
        return;
    for (int i = 0; i < NUM_CH; i++)
        chVal[i] = EEPROM.read(EEPROM_DATA_ADDR + i);
}

void saveToEeprom() {
    EEPROM.write(EEPROM_MAGIC_ADDR, EEPROM_MAGIC);
    for (int i = 0; i < NUM_CH; i++)
        EEPROM.write(EEPROM_DATA_ADDR + i, chVal[i]);
    EEPROM.commit();
    dirty = false;
}

void setup() {
    // Blank the strip ASAP to minimize the boot-ROM glitch that the ESP8266
    // prints on GPIO2 (UART1 TX) and the WS2805 misreads as a white flash.
    strip.Begin();
    strip.ClearTo(RgbwwColor(0, 0, 0, 0, 0));
    strip.Show();
    while (!strip.CanShow())
        yield();

    Serial.begin(115200);

    loadFromEeprom();

    // WS2805 keeps W1/W2 latched until a full 40-bit frame + RESET; send twice after boot
    updateLEDs();
    delay(10);
    updateLEDs();

    display.begin();
    updateDisplay();

    pinMode(ENC_SW, INPUT_PULLUP);
}

void loop() {
    static long lastPos = 0;
    long pos = encoder.read();
    long delta = (pos - lastPos) / 4;  // 4 quadrature counts per detent
    if (delta != 0) {
        lastPos += delta * 4;
        if (activeCh == POWER_IDX) {
            // positive rotation -> ON, negative -> OFF (not persisted)
            powerOn = (delta > 0);
        } else {
            int newVal = (int)chVal[activeCh] + (int)delta * 6;
            chVal[activeCh] = (uint8_t)constrain(newVal, 0, 255);
            dirty = true;
        }
        updateDisplay();
        updateLEDs();
    }

    static uint32_t swLowSince = 0;
    if (digitalRead(ENC_SW) == LOW) {
        if (swLowSince == 0) swLowSince = millis();
        else if (millis() - swLowSince > 50) {
            if (dirty)
                saveToEeprom();
            activeCh = (activeCh + 1) % MENU_COUNT;
            swLowSince = 0;
            updateDisplay();
            updateLEDs();
            delay(300);
        }
    } else {
        swLowSince = 0;
    }
}
