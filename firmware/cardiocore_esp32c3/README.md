# CardioCoreEdge ESP32-C3 Firmware (`cardiocore_esp32c3`)

Phase B physical wearable firmware implementing raw **AD8232 ECG (250 Hz)** and **MPU6050 IMU (50 Hz)** acquisition over **BLE GATT v1.1.0** (`CardioCore-C3`).

> [!CAUTION]
> **Bench-Only USB Safety Rule:** When the ESP32-C3 SuperMini is powered via USB from a PC or mains adapter, **do not attach ECG electrodes to a human subject**. Use an ECG simulator, resistor divider test signal, or bench-only test leads. Human ECG acquisition requires isolated battery power and electrical isolation safeguards.

---

## 1. Verified Hardware Wiring

- **MCU:** ESP32-C3 SuperMini (`Nologo ESP32C3 Super Mini`)
- **Disabled / Absent Hardware:**
  - MAX30100: physically disconnected and disabled
  - Skin temperature: permanently removed (MPU6050 internal temperature register `0x41..0x42` is never read or transmitted)
  - Battery ADC: absent (`0xFF` sentinel reported)

### AD8232 ECG Front-End
| AD8232 Pin | ESP32-C3 SuperMini Pin | Notes |
| --- | --- | --- |
| `3.3V` | `3V3` | Do not power from `5V` |
| `GND` | `GND` | Common ground |
| `OUTPUT` | `GPIO 0` | 12-bit `ADC1_CH0`, `ADC_11db` |
| `LO+` | `GPIO 1` | Lead-off positive comparator |
| `LO-` | `GPIO 3` | Lead-off negative comparator |

### MPU6050 IMU
| MPU6050 Pin | ESP32-C3 SuperMini Pin | Notes |
| --- | --- | --- |
| `VCC` | `3V3` | 3.3 V logic/power |
| `GND` | `GND` | Common ground |
| `SDA` | `GPIO 6` | `Wire.begin(6, 7)` @ `50 kHz` |
| `SCL` | `GPIO 7` | `Wire.setClock(50000)` |
| `AD0` | `GND` | I2C address `0x68` |

---

## 2. Arduino IDE Setup & Exact Package Versions

### Board Package
- **Boards Manager Package:** `esp32` by Espressif Systems
- **Verified Version:** `3.3.12`
- **Package Index URL:** `https://espressif.github.io/arduino-esp32/package_esp32_index.json` (or `https://downloads.arduino.cc/packages/package_index.tar.bz2`)

### Required Libraries (Library Manager)
- **`NimBLE-Arduino`** by h2zero / Ryan Powell — verified version **`2.6.0`**
  - No third-party MPU6050 library is required (direct `Wire` register driver avoids internal temperature polling and bus contention).

### Exact Arduino IDE Board Settings
Open `firmware/cardiocore_esp32c3/cardiocore_esp32c3.ino` in Arduino IDE 2.x and configure under **Tools**:
- **Board:** `Nologo ESP32C3 Super Mini` (`esp32:esp32:nologo_esp32c3_super_mini`)
- **USB CDC On Boot:** `Enabled` *(required for Serial Monitor over native USB-C)*
- **USB Mode:** `Hardware CDC and JTAG`
- **CPU Frequency:** `160MHz (WiFi)`
- **Flash Frequency:** `80MHz`
- **Flash Mode:** `QIO`
- **Partition Scheme:** `Default 4MB with spiffs (1.2MB APP/1.5MB SPIFFS)`
- **Upload Speed:** `921600` (reduce to `115200` or `460800` if USB-serial drops)
- **Erase All Flash Before Sketch Upload:** `Disabled` (`Enabled` on first flash if prior NVS state causes issues)

---

## 3. Upload Instructions

1. Connect the ESP32-C3 SuperMini via a data-capable USB-C cable (with AD8232 disconnected from any human subject).
2. Select the COM port in **Tools -> Port**. If the SuperMini does not enter bootloader mode automatically:
   - Hold the `BOOT` button, tap `RESET`, then release `BOOT` before clicking **Upload**.
3. Click **Verify / Upload** in Arduino IDE, or compile from CLI:
   ```powershell
   arduino-cli compile --fqbn esp32:esp32:nologo_esp32c3_super_mini:CDCOnBoot=cdc firmware/cardiocore_esp32c3
   ```

---

## 4. Serial Monitor Testing (`115200` baud)

Open **Serial Monitor** at `115200` baud. After reset, expect startup banner + 1 Hz diagnostic lines:

```text
=== CardioCoreEdge ESP32-C3 Firmware v1.1 (Phase B) ===
Target BLE Name: CardioCore-C3 | Service: 19B10000-E8F2-537E-4F6C-D104768A1214
Hardware: ESP32-C3 SuperMini + AD8232 (GPIO0/1/3) + MPU6050 (GPIO6/7 @ 50kHz)
Disabled: MAX30100=OFF | SkinTemp=REMOVED | Battery=UNAVAILABLE
SAFETY NOTICE: USB-powered ECG testing is BENCH-ONLY (no human electrode contact).
[INIT] MPU6050 (0x68 @ 50000 Hz): OK
[INIT] AD8232 ECG (250 Hz task + GPTimer): OK
[INIT] NimBLE GATT v1.1.0 server: ADVERTISING
[DIAG t=1s] BLE=ADV mtu=23(LOW) | ECG=250Hz raw=[1890..2210] LO=ON sat=0 ovf=0 drop=0 jit=18us(avg=4000) | IMU=50Hz err=0 ok=Y mag=998mg | PKT ecg=0 mot=0 hb=0 uni=0 mtuDrop=0
```

Expected healthy bench targets:
- `ECG=250Hz` (`avg=4000` us period, low jitter span)
- `IMU=50Hz`, `err=0`, `ok=Y`, `mag=~1000mg` at rest
- `ovf=0 drop=0 mtuDrop=0` once connected with `mtu >= 59`
- Flipping `LO+`/`LO-` to `3.3V` toggles `LO=ON`, while `ovf`/`drop` stay `0` and packets keep streaming with preserved raw counts.

---

## 5. nRF Connect Mobile Verification

1. Open **nRF Connect** on Android or iOS and scan for **`CardioCore-C3`**.
2. Tap **Connect**, then inspect Service **`19B10000-E8F2-537E-4F6C-D104768A1214`**.
3. Open the overflow menu (**Request MTU**) and request **185** (or at least **59**). Confirm Serial Monitor changes from `mtu=23(LOW)` to `mtu=185(OK)` (Android auto-negotiates, or request manually in nRF Connect).
4. Enable **Notifications** (`CCC`) on:
   - `19B10001` (Heartbeat): **12 bytes** every `1 s`, byte `[10]` status bitmask, byte `[11] = 0xFF`.
   - `19B10004` (ECG Waveform): **56 bytes** at `~10 Hz`, byte `[4]` sequence increments `0..255`, byte `[5]` has `0x10` centered-ADC bit set (`0x10` clean / `0x14` lead-off / `0x1D` saturated + lead-off), quality bits stay `0x00` (`UNKNOWN`) or `0x01` (`POOR`).
   - `19B10007` (Motion): **11 bytes** at `~5 Hz`; tilting MPU6050 rotates the `~1000 mg` (`0x03E8`) vector between X, Y, and Z axes.
   - `19B10008` (Unified): **19 bytes** at `1 s`, bytes `[4..6] = 00 00 00`, bytes `[7..8] = FF 7F` (`0x7FFF` little-endian reserved temp), byte `[15] = FF`, bytes `[17..18]` validity bitmask matches ECG/Motion state.
5. Disconnect from nRF Connect and confirm Serial returns to `BLE=ADV` automatically and device is immediately discoverable again.

---

## 6. Protocol Unit Tests

Host C++ protocol unit tests verify packet lengths, little-endian offsets, signed centered ADC encoding, lead-off/saturation flags, `uint8` sequence rollover, ring-buffer overflow/drop counters, and `MTU >= 59` enforcement:

```powershell
g++ -std=c++17 -Wall -Wextra -Werror firmware/cardiocore_esp32c3/packet_encoder.cpp firmware/cardiocore_esp32c3/tests/test_phase_b_protocol.cpp -o firmware/cardiocore_esp32c3/tests/test_phase_b_protocol.exe
.\firmware\cardiocore_esp32c3\tests\test_phase_b_protocol.exe
```

---

## 7. Current Phase B Limitations

- No ECG R-peak detection, HR calculation, or HRV (RMSSD/SDNN) calculation yet (`hr=0`, `hrv=0`, validity flags cleared — deferred to Phase E).
- Signal quality (`sqi_flags`) conservatively reports only `UNKNOWN` (`0x00`) or `POOR` (`0x01`) until validated SQI algorithms are implemented.
- Activity codes (`0/1/2`) use an unvalidated magnitude-deviation threshold heuristic (`<80 mg`, `80..349 mg`, `>=350 mg`).
- Gyroscope readings are acquired and preserved in memory (`ImuSample`) but not yet transmitted in `19B10007` (11-byte accelerometer-only v1.1.0 format).
- `50 kHz` I2C clock is retained intentionally; raising to `400 kHz` requires bench signal-integrity testing.
