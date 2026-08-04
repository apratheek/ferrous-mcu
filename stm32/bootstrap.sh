#!/usr/bin/env bash

# Exit immediately if a command exits with a non-zero status
set -e

# Require a project name
if [ -z "$1" ]; then
    echo "Usage: $0 <project_name>"
    exit 1
fi

PROJECT_NAME=$1

echo "Bootstrapping Embassy Rust project: $PROJECT_NAME..."

# 1. Create project directories
mkdir -p "$PROJECT_NAME"/{.cargo,src}
cd "$PROJECT_NAME"

# 2. Generate .cargo/config.toml
cat << 'EOF' > .cargo/config.toml
[target.'cfg(all(target_arch = "arm", target_os = "none"))']
runner = "probe-rs run --chip STM32F401CCUx --speed 1800"

# ADD THESE RUSTFLAGS:
rustflags = ["-C", "link-arg=-Tlink.x", "-C", "link-arg=-Tdefmt.x"]

[build]
target = "thumbv7em-none-eabihf"

[env]
DEFMT_LOG = "info"
EOF

# 3. Generate Cargo.toml (with dynamic project name)
cat << EOF > Cargo.toml
[package]
edition = "2024"
name = "$PROJECT_NAME"
version = "0.1.0"
authors = ["apratheek"]
resolver = "2"

[[bin]]
name = "$PROJECT_NAME"
test = false
bench = false

[dependencies]
defmt = "1.1"
defmt-rtt = "1.2"
panic-probe = { version = "1.0", features = ["print-defmt"] }

embedded-hal = "1.0.0"
embedded-hal-async = "1.0.0"
embedded-io = "0.7"
embedded-io-async = "0.7"
embedded-storage = "0.3.1"
cortex-m-rt = "0.7.5"

embassy-executor = { version = "0.10", features = [
    "platform-cortex-m",
    "executor-thread",
    "defmt",
    "executor-interrupt",
] }
embassy-sync = { version = "0.8" }
embassy-time = { version = "0.5", features = [
    "defmt",
    "defmt-timestamp-uptime",
] }

cortex-m = { version = "0.7.7", features = ["critical-section-single-core"] }
embassy-stm32 = { version = "0.6", features = [
    "defmt",
    "stm32f401cc",
    "unstable-pac",
    "memory-x",
    "time-driver-any",
    "exti",
] }
embassy-futures = "0.1.2"
chacha20poly1305 = { version = "0.10.1", default-features = false }
heapless = "0.9.3"

[profile.release]
debug = 2
debug-assertions = false
incremental = false
lto = 'fat'              # Highly recommended for embedded
opt-level = 'z'
strip = false            # Automatically strip symbols from the binary
codegen-units = 1        # Maximize size reduction by compiling as a single unit
panic = "abort"          # Remove panic unwinding infrastructure

[profile.dev]
debug = 2
lto = true
opt-level = "z"
EOF

# 4. Generate package.sh
cat << 'EOF' > package.sh
#!/bin/bash
DEFMT_LOG=off cargo build --release
EOF
chmod +x package.sh

# 5. Generate rust-toolchain.toml
cat << 'EOF' > rust-toolchain.toml
[toolchain]
channel = "stable"
components = [ "rustfmt" ]
targets = [
    "thumbv6m-none-eabi",
    "thumbv7em-none-eabihf",
    "thumbv8m.main-none-eabihf",
    "riscv32imac-unknown-none-elf",
]
EOF

# 6. Generate a minimal Embassy main.rs
cat << 'EOF' > src/main.rs
#![no_std]
#![no_main]

use defmt_rtt as _;
use embassy_executor::Spawner;
use embassy_stm32::Config;
use embassy_time::Timer;
use panic_probe as _;

#[embassy_executor::main]
async fn main(_spawner: Spawner) {
    // Initialize the STM32 peripherals
    let _p = embassy_stm32::init(Config::default());

    defmt::info!("System initialized!");

    loop {
        // 2. Print a message
        defmt::info!("Hello from the loop!");

        // 3. Wait for 1000 milliseconds (1 second)
        Timer::after_millis(1000).await;
    }
}

EOF

# 7. Create README.md
cat << 'EOF' > README.md
The Recovery Procedure (The Bootloader Trick)

You can force the microcontroller to bypass your compiled code entirely and boot into its factory-programmed System Memory (the built-in ROM bootloader). In this mode, the SWD pins are guaranteed to be active and responsive.

    Locate the Buttons: On your board, you will see two tactile switches: BOOT0 and NRST (Reset).

    Trigger the Bootloader:

        Press and hold down the BOOT0 button.

        While continuing to hold BOOT0, press and release the NRST button.

        Release the BOOT0 button.

    Wipe the Flash: Your chip is now sitting in its native bootloader, completely ignoring your previous Rust code. Run the following command in your terminal to wipe the problematic binary:
    Bash

    probe-rs erase --chip STM32F401CCUx

    You should see a success message indicating the flash sectors have been erased.
EOF

echo "Project '$PROJECT_NAME' initialized successfully!"
echo "cd $PROJECT_NAME && cargo build"
