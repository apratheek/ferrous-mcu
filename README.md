# Ferrous MCU

Ferrous MCU provides lightweight, automated shell scripts to quickly bootstrap and configure embedded Rust projects across various microcontrollers. 

## Supported Microcontrollers

* **ESP32-S3**: Configured with ESP-IDF, PSRAM support, OTA rollback partitions, and an image packaging utility.
* **STM32**: Configured with Embassy async framework, defmt logging, and probe-rs debugging/flashing support.

---

## Usage

You can execute these bootstrapping scripts directly from GitHub without cloning the repository. Ensure you have the required toolchains and dependencies installed for your target architecture before running.

### ESP32-S3

To initialize a new ESP32-S3 project named `my_esp_project`, run:

* **Bash / Zsh:**

```bash
bash <(curl -s https://raw.githubusercontent.com/apratheek/ferrous-mcu/master/esp32s3/bootstrap.sh) my_esp_project
```

* **Fish:**

```bash
curl -s https://raw.githubusercontent.com/apratheek/ferrous-mcu/master/esp32s3/bootstrap.sh | bash -s -- my_esp_project
```

### STM32

To initialize a new STM32 project named `my_stm_project`, run:

* **Bash / Zsh:**

```bash
bash <(curl -s https://raw.githubusercontent.com/apratheek/ferrous-mcu/master/stm32/bootstrap.sh) my_stm_project
```

* **Fish:**

```bash
curl -s https://raw.githubusercontent.com/apratheek/ferrous-mcu/master/stm32/bootstrap.sh | bash -s -- my_stm_project
```

### Local Development & Contribution

If you prefer to clone the repository and run or modify the scripts locally:

1. Clone the repository:

```bash
git clone https://github.com/apratheek/ferrous-mcu.git
cd ferrous-mcu
```

2. Run a specific script by passing the target project name:

```bash
./esp32s3/bootstrap.sh <project_name>
```

or

```bash
./stm32/bootstrap.sh <project_name>
```
