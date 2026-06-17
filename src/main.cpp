#include <Arduino.h>
#include <Wire.h>
#include <EEPROM.h>
#include <U8g2lib.h>
#include <NeoPixelBus.h>
#include <ESP32Encoder.h>

#define OLED_SDA 21
#define OLED_SCL 22

#define LED_PIN    5
#define LED_COUNT 60

#define ENC_CLK   13
#define ENC_DT    27
#define ENC_SW    14

#define NUM_CH 5

#define EEPROM_SIZE     16
#define EEPROM_MAGIC    0xA5
#define EEPROM_MAGIC_ADDR 0
#define EEPROM_DATA_ADDR  1

const char* CH_NAMES[NUM_CH] = {"R ", "G ", "B ", "W-", "W+"};
uint8_t chVal[NUM_CH] = {0};
int activeCh = 0;
bool dirty = false;

U8G2_SSD1306_128X64_NONAME_F_HW_I2C display(U8G2_R0, U8X8_PIN_NONE, OLED_SCL, OLED_SDA);

// WS2805: 5-channel (R,G,B,W1,W2), 40-bit per pixel, 800Kbps NRZ
NeoPixelBus<NeoRgbwwFeature, NeoEsp32Rmt0Ws2805Method> strip(LED_COUNT, LED_PIN);

ESP32Encoder encoder;

void updateDisplay() {
    display.clearBuffer();
    display.setFont(u8g2_font_5x7_tr);

    for (int i = 0; i < NUM_CH; i++) {
        uint8_t y = 10 + i * 11;

        display.drawStr(0, y, i == activeCh ? ">" : " ");
        display.drawStr(8, y, CH_NAMES[i]);

        display.drawFrame(22, y - 6, 82, 7);
        uint8_t fillW = (uint8_t)((chVal[i] / 255.0f) * 80);
        if (fillW > 0)
            display.drawBox(23, y - 5, fillW, 5);

        char buf[4];
        snprintf(buf, sizeof(buf), "%3d", chVal[i]);
        display.drawStr(107, y, buf);
    }

    display.sendBuffer();
}

void updateLEDs() {
    RgbwwColor color(chVal[0], chVal[1], chVal[2], chVal[3], chVal[4]);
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
    Serial.begin(115200);

    loadFromEeprom();

    pinMode(LED_PIN, OUTPUT);

    strip.Begin();
    // WS2805 keeps W1/W2 latched until a full 40-bit frame + RESET; send twice after boot
    delay(10);
    updateLEDs();
    delay(10);
    updateLEDs();

    display.begin();
    updateDisplay();

    ESP32Encoder::useInternalWeakPullResistors = puType::up;
    encoder.attachHalfQuad(ENC_CLK, ENC_DT);
    encoder.setCount(0);

    pinMode(ENC_SW, INPUT_PULLUP);
}

void loop() {
    static long lastPos = 0;
    long pos = encoder.getCount();
    long delta = pos - lastPos;
    if (delta != 0) {
        lastPos = pos;
        int newVal = (int)chVal[activeCh] + (int)delta*3;
        chVal[activeCh] = (uint8_t)constrain(newVal, 0, 255);
        dirty = true;
        updateDisplay();
        updateLEDs();
    }

    static uint32_t swLowSince = 0;
    if (digitalRead(ENC_SW) == LOW) {
        if (swLowSince == 0) swLowSince = millis();
        else if (millis() - swLowSince > 50) {
            if (dirty)
                saveToEeprom();
            activeCh = (activeCh + 1) % NUM_CH;
            swLowSince = 0;
            updateDisplay();
            updateLEDs();
            delay(300);
        }
    } else {
        swLowSince = 0;
    }
}
