#!/usr/bin/env bash
set -e

if [ -z "$1" ]; then
  echo "Usage: $0 <project_name>"
  exit 1
fi

PROJECT_NAME=$1

echo "Creating new ESP32-S3 Rust project: $PROJECT_NAME"
cargo new "$PROJECT_NAME" --bin
cd "$PROJECT_NAME"

# 1. Create build.rs
cat << 'EOF' > build.rs
fn main() {
    embuild::espidf::sysenv::output();
}
EOF

# 2. Inject Cargo.toml
cat << EOF > Cargo.toml
[package]
name = "$PROJECT_NAME"
version = "0.1.0"
authors = ["apratheek"]
edition = "2021"
resolver = "2"
rust-version = "1.82"

[[bin]]
name = "$PROJECT_NAME"
harness = false # do not use the built-in cargo test harness -> resolve rust-analyzer errors

[profile.release]
opt-level = "z"     # Optimize for size ('s' or 'z')
strip = true        # Automatically strip symbols from the binary
lto = true          # Enable Link-Time Optimization
codegen-units = 1   # Maximize size reduction by compiling as a single unit
panic = "abort"     # Remove panic unwinding infrastructure

[profile.dev]
debug = true    # Symbols are nice, and they don't increase the size on Flash
opt-level = "z"

[dependencies]
log = "0.4"
esp-idf-svc = { version = "0.52.1", features = ["critical-section", "embassy-time-driver", "embassy-sync", "native"] }
# Remove "generic-queue-8" if you plan to use "embassy-time" WITH "embassy-executor"
embassy-time = { version = "0.5", features = ["generic-queue-8"] }
esp-idf-hal = "0.46.2"
embedded-svc = "0.29.0"
esp-idf-sys = "0.37.2"
bme280 = "0.5.1"
mfrc522 = "0.8.0"
ssd1306 = "0.10.0"
embedded-graphics = "0.8.2"
serde = { version = "1.0", features = ["derive"] }
serde_json = "1.0"
anyhow = "1.0"

[build-dependencies]
embuild = "0.33"

[[package.metadata.esp-idf-sys.extra_components]]
remote_component = { name = "joltwallet/littlefs", version = "*" }
EOF

# 3. Inject .cargo/config.toml
mkdir -p .cargo
cat << 'EOF' > .cargo/config.toml
[build]
target = "xtensa-esp32s3-espidf"

[target.xtensa-esp32s3-espidf]
linker = "ldproxy"
runner = "espflash flash --monitor --chip esp32s3 --flash-size 16mb --partition-table partitions.csv"
rustflags = ["--cfg", "espidf_time64"]

[unstable]
build-std = ["std", "panic_abort"]

[env]
MCU = "esp32s3"
ESP_IDF_VERSION = "v5.5.3"
ESP_IDF_TOOLS_INSTALL_DIR = "workspace"

# Uncomment this if you have moved the target dir by setting CARGO_TARGET_DIR or similar.
# Required for now due to embuild limitations.
#CARGO_WORKSPACE_DIR = { value = "", relative = true }
EOF

# 4. Inject partitions.csv
cat << 'EOF' > partitions.csv
# Name,   Type, SubType, Offset,  Size, Flags
nvs,      data, nvs,     ,        64K,
otadata,  data, ota,     ,        8K,
phy_init, data, phy,     ,        4K,
ota_0,    app,  ota_0,   ,        4M,
ota_1,    app,  ota_1,   ,        4M,
storage,  data, littlefs,  ,        7M,
EOF

# 5. Inject sdkconfig.defaults
cat << 'EOF' > sdkconfig.defaults
# Rust often needs a bit of an extra main task stack size compared to C (the default is 3K)
# You might have to increase this further if you allocate large stack variables in the main task
CONFIG_ESP_MAIN_TASK_STACK_SIZE=8192

# Increase a bit these stack sizes as they are also a bit too small by default
CONFIG_ESP_SYSTEM_EVENT_TASK_STACK_SIZE=4096
CONFIG_FREERTOS_IDLE_TASK_STACKSIZE=4096

# You might have to increase this further if you spawn your own Rust threads 
# that allocate large stack variables; or better yet - use 
# `std::thread::Builder::new().stack_size(XXX)` for spawning
CONFIG_PTHREAD_TASK_STACK_SIZE_DEFAULT=4096

# Inform the compiler of the physical 16MB flash size
CONFIG_ESPTOOLPY_FLASHSIZE_16MB=y
CONFIG_ESPTOOLPY_FLASHSIZE="16MB"

# --- OTA and Partition Configuration ---
CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE=y
CONFIG_BOOTLOADER_NUM_PIN_APP_COUNT=3 # (This tells the bootloader to roll back if the app crashes X times sequentially before validating)

# Enable support for external SPI RAM
CONFIG_SPIRAM=y
CONFIG_SPIRAM_MODE_OCT=y

# Automatically route large memory allocations to the PSRAM
CONFIG_SPIRAM_USE_MALLOC=y
CONFIG_SPIRAM_MALLOC_ALWAYSINTERNAL=8192
EOF

# 6. Inject rust-toolchain.toml
cat << 'EOF' > rust-toolchain.toml
[toolchain]
channel = "esp"
EOF

# 7. Inject package.sh and make it executable
cat << 'EOF' > package.sh
#!/bin/bash

mkdir -p firmware

# Extract the version from Cargo.toml using grep and awk
VERSION=$(grep -m 1 '^version =' Cargo.toml | awk -F '"' '{print $2}')
NAME=$(grep -m 1 '^name =' Cargo.toml | awk -F '"' '{print $2}')

# Build and save with the dynamic filename
cargo espflash save-image --chip esp32s3 --flash-size 16mb --partition-table partitions.csv "firmware/${NAME}-${VERSION}.bin"
EOF

chmod +x package.sh

# 8. Create Bootstrap src/main.rs
cat << 'EOF' > src/main.rs
use esp_idf_svc::eventloop::EspSystemEventLoop;
// use esp_idf_svc::hal::prelude::*;
use esp_idf_svc::log::EspLogger;
use esp_idf_svc::nvs::EspDefaultNvsPartition;
use log::{error, info, warn};

// --- LittleFS FFI Definitions ---
#[repr(C)]
struct esp_vfs_littlefs_conf_t {
    base_path: *const core::ffi::c_char,
    partition_label: *const core::ffi::c_char,
    // In C, bitfields share a single byte.
    // Bit 0: format_if_mount_failed
    // Bit 1: dont_mount
    // Bit 2: grow_on_mount
    flags: u8,
    _padding: [u8; 15], // Pad out to prevent any ABI over-reads
}

extern "C" {
    fn esp_vfs_littlefs_register(conf: *const esp_vfs_littlefs_conf_t) -> i32;
    // Bind to the explicit format function
    fn esp_littlefs_format(partition_label: *const core::ffi::c_char) -> i32;
}

fn main() -> anyhow::Result<()> {
    // Required to ensure esp-idf-sys patches link correctly
    esp_idf_svc::sys::link_patches();

    // Bind the log crate to the ESP Logging facilities
    EspLogger::initialize_default();

    info!("Starting ESP32-S3 Application ($PROJECT_NAME)...");

    // Mount the LittleFS partition to the Virtual File System (VFS) on /data
    unsafe {
        let conf = esp_vfs_littlefs_conf_t {
            base_path: b"/data\0".as_ptr() as *const core::ffi::c_char,
            partition_label: b"storage\0".as_ptr() as *const core::ffi::c_char,
            // 0b0000_0101 = 5 (Sets format_if_mount_failed AND grow_on_mount to true)
            flags: 5,
            _padding: [0; 15],
        };

        let mut res = esp_vfs_littlefs_register(&conf);

        // If the auto-mount fails due to severe superblock corruption, force a manual format!
        if res != 0 {
            warn!(
                "SYSTEM: LittleFS auto-mount failed (Error Code: {}). Forcing manual wipe...",
                res
            );
            let format_res = esp_littlefs_format(conf.partition_label);

            if format_res == 0 {
                info!("SYSTEM: Partition wiped successfully. Retrying mount...");
                res = esp_vfs_littlefs_register(&conf);
            } else {
                error!(
                    "SYSTEM: Failed to format partition (Error Code: {})",
                    format_res
                );
            }
        }

        if res == 0 {
            info!("SYSTEM: Mounted LittleFS to /data successfully.");
        } else {
            error!("SYSTEM: FATAL - Could not mount or format LittleFS.");
        }
    }

    // Initialize NVS (Crucial for OTA boot state persistence)
    let _nvs_default_partition = EspDefaultNvsPartition::take()?;

    // Initialize System Event Loop
    let _sys_loop = EspSystemEventLoop::take()?;

    info!("Bootstrapping complete! PSRAM, OTA rollback, and 16MB Flash configured.");

    loop {
        std::thread::sleep(std::time::Duration::from_secs(5));
        info!("System heartbeat...");
    }
}
EOF

# 9. Update .gitignore
cat << 'EOF' >> .gitignore
/workspace
/.embuild
sdkconfig
/firmware
EOF

# 10. Create settings.json
mkdir -p .vscode
cat << 'EOF' > settings.json
{
    "rust-analyzer.cargo.target": "xtensa-esp32s3-espidf",
    "rust-analyzer.cargo.buildScripts.enable": true
}
EOF

echo "---"
echo "Project $PROJECT_NAME successfully scaffolded!"
echo "To build and flash immediately, run:"
echo "  cd $PROJECT_NAME"
echo "  cargo run"
echo ""
echo "To build an OTA-ready binary for distribution, run:"
echo "  ./package.sh"
