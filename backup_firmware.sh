#!/bin/bash
# ESP32 Firmware Backup and Restore Script
# This script backs up or restores firmware from/to your ESP32 device

# Configuration
PORT="${1:-/dev/cu.usbserial-*}"  # Default port (macOS), pass as first argument if different
OUTPUT_DIR="./firmware_backups"
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
OUTPUT_FILE="${OUTPUT_DIR}/firmware_backup_${TIMESTAMP}.bin"

# Check if restore mode
if [ "$1" = "--restore" ] || [ "$1" = "-r" ]; then
    RESTORE_MODE=true
    FIRMWARE_FILE="$2"
    PORT="${3:-/dev/cu.usbserial-*}"
else
    RESTORE_MODE=false
    PORT="${1:-/dev/cu.usbserial-*}"
fi

# Create output directory if it doesn't exist
mkdir -p "${OUTPUT_DIR}"

echo "ESP32 Firmware Backup Tool"
echo "=========================="
echo ""

# Find the actual port if using wildcard
if [[ "$PORT" == *"*"* ]]; then
    PORT=$(ls $PORT 2>/dev/null | head -n 1)
fi

if [ -z "$PORT" ] || [ ! -e "$PORT" ]; then
    echo "Error: Serial port not found!"
    echo ""
    echo "Available ports:"
    ls /dev/cu.* 2>/dev/null | grep -i usb || echo "  (none found)"
    echo ""
    echo "Usage:"
    echo "  Backup:  $0 [PORT]"
    echo "  Restore: $0 --restore <firmware_file.bin> [PORT]"
    echo ""
    echo "Examples:"
    echo "  $0 /dev/cu.usbserial-0001"
    echo "  $0 --restore ./firmware_backups/firmware_backup_20260116_044441.bin"
    exit 1
fi

echo "Using port: $PORT"
echo "Output file: $OUTPUT_FILE"
echo ""

# Try to find esptool in PlatformIO
ESPTOOL=""
PYTHON_CMD=""
if command -v pio &> /dev/null; then
    # Try to find esptool in PlatformIO's Python environment
    ESPTOOL=$(pio system info 2>/dev/null | grep -i "esptool" | head -1 | awk '{print $NF}')
    if [ -z "$ESPTOOL" ]; then
        # Try common PlatformIO locations
        PLATFORMIO_DIR="$HOME/.platformio"
        if [ -d "$PLATFORMIO_DIR" ]; then
            ESPTOOL=$(find "$PLATFORMIO_DIR" -name "esptool.py" 2>/dev/null | head -1)
            # Try to find Python in PlatformIO environment
            if [ -n "$ESPTOOL" ]; then
                # Look for Python in PlatformIO's penv
                if [ -f "$PLATFORMIO_DIR/penv/bin/python" ]; then
                    PYTHON_CMD="$PLATFORMIO_DIR/penv/bin/python"
                elif [ -f "$PLATFORMIO_DIR/penv/bin/python3" ]; then
                    PYTHON_CMD="$PLATFORMIO_DIR/penv/bin/python3"
                fi
            fi
        fi
    fi
fi

# Fallback to system esptool
if [ -z "$ESPTOOL" ]; then
    if command -v esptool.py &> /dev/null; then
        ESPTOOL="esptool.py"
    elif command -v esptool &> /dev/null; then
        ESPTOOL="esptool"
    else
        echo "Error: esptool not found!"
        echo ""
        echo "Install esptool with one of these methods:"
        echo "  1. pip install esptool"
        echo "  2. PlatformIO includes esptool (should be auto-detected)"
        exit 1
    fi
fi

# Determine if we need Python to run esptool
if [[ "$ESPTOOL" == *.py ]] && [ -z "$PYTHON_CMD" ]; then
    # Try to find Python
    if command -v python3 &> /dev/null; then
        PYTHON_CMD="python3"
    elif command -v python &> /dev/null; then
        PYTHON_CMD="python"
    else
        echo "Error: Python not found but needed to run esptool.py"
        exit 1
    fi
fi

# Build the command prefix
if [ -n "$PYTHON_CMD" ]; then
    ESPTOOL_CMD="$PYTHON_CMD $ESPTOOL"
else
    ESPTOOL_CMD="$ESPTOOL"
fi

echo "Using esptool: $ESPTOOL"
if [ -n "$PYTHON_CMD" ]; then
    echo "Using Python: $PYTHON_CMD"
fi
echo ""

# ============================================================================
# RESTORE MODE
# ============================================================================
if [ "$RESTORE_MODE" = true ]; then
    if [ -z "$FIRMWARE_FILE" ] || [ ! -f "$FIRMWARE_FILE" ]; then
        echo "Error: Firmware file not specified or not found!"
        echo ""
        echo "Usage: $0 --restore <firmware_file.bin> [PORT]"
        echo "Example: $0 --restore ./firmware_backups/firmware_backup_20260116_044441.bin"
        exit 1
    fi
    
    echo "ESP32 Firmware Restore Tool"
    echo "==========================="
    echo ""
    echo "Firmware file: $FIRMWARE_FILE"
    echo "Port: $PORT"
    echo ""
    echo "⚠️  WARNING: This will overwrite the current firmware!"
    echo "⚠️  Make sure the ESP32 is in bootloader mode:"
    echo "   1. Disconnect USB"
    echo "   2. Hold BOOT button"
    echo "   3. Connect USB while holding BOOT"
    echo "   4. Wait 1 second"
    echo "   5. Release BOOT button"
    echo ""
    read -p "Press Enter to continue or Ctrl+C to cancel..."
    echo ""
    
    # Function to attempt restore with given parameters
    attempt_restore() {
        local baud="$1"
        local extra_args="$2"
        
        echo "Attempting restore at ${baud} baud${extra_args:+ with $extra_args}..."
        
        # Add small delay before attempting
        sleep 1
        
        if $ESPTOOL_CMD --port "$PORT" --baud "$baud" $extra_args write_flash 0x0 "$FIRMWARE_FILE" 2>&1; then
            return 0
        fi
        
        return 1
    }
    
    # Try different baud rates and methods (start with lower, more stable rates)
    BAUD_RATES=(115200 57600 9600 460800)
    RESTORE_SUCCESS=false
    USED_BAUD=""
    USED_ARGS=""
    
    # First, try with --no-stub (more reliable for writing)
    for BAUD in "${BAUD_RATES[@]}"; do
        if attempt_restore "$BAUD" "--no-stub"; then
            RESTORE_SUCCESS=true
            USED_BAUD="$BAUD"
            USED_ARGS="--no-stub"
            break
        fi
        echo "  → Failed, trying next method..."
        sleep 2  # Wait between attempts
    done
    
    # If that failed, try with stub (faster but can be less reliable)
    if [ "$RESTORE_SUCCESS" = false ]; then
        echo ""
        echo "Trying with stub (faster method)..."
        for BAUD in "${BAUD_RATES[@]}"; do
            if attempt_restore "$BAUD" ""; then
                RESTORE_SUCCESS=true
                USED_BAUD="$BAUD"
                USED_ARGS=""
                break
            fi
            echo "  → Failed, trying next method..."
            sleep 2
        done
    fi
    
    # If still failed, try chunked writing
    if [ "$RESTORE_SUCCESS" = false ]; then
        echo ""
        echo "Trying chunked writing method (very slow but most reliable)..."
        echo "This will write the flash in 64KB chunks..."
        
        # Get file size
        FILE_SIZE=$(stat -f%z "$FIRMWARE_FILE" 2>/dev/null || stat -c%s "$FIRMWARE_FILE" 2>/dev/null)
        CHUNK_SIZE=$((64 * 1024))  # 64KB chunks
        NUM_CHUNKS=$(((FILE_SIZE + CHUNK_SIZE - 1) / CHUNK_SIZE))
        
        SUCCESS=true
        for ((i=0; i<NUM_CHUNKS; i++)); do
            OFFSET=$((i * CHUNK_SIZE))
            HEX_OFFSET=$(printf "0x%X" $OFFSET)
            HEX_SIZE=$(printf "0x%X" $CHUNK_SIZE)
            
            # Adjust last chunk size
            REMAINING=$((FILE_SIZE - OFFSET))
            if [ "$REMAINING" -lt "$CHUNK_SIZE" ]; then
                HEX_SIZE=$(printf "0x%X" $REMAINING)
            fi
            
            printf "\rWriting chunk %d/%d (offset: %s)..." $((i+1)) $NUM_CHUNKS $HEX_OFFSET
            
            # Use dd to extract chunk
            CHUNK_FILE=$(mktemp)
            dd if="$FIRMWARE_FILE" of="$CHUNK_FILE" bs=1 skip=$OFFSET count=$((OFFSET + CHUNK_SIZE > FILE_SIZE ? REMAINING : CHUNK_SIZE)) 2>/dev/null
            
            if ! $ESPTOOL_CMD --port "$PORT" --baud 115200 --no-stub write_flash "$HEX_OFFSET" "$CHUNK_FILE" >/dev/null 2>&1; then
                SUCCESS=false
                rm -f "$CHUNK_FILE"
                break
            fi
            
            rm -f "$CHUNK_FILE"
            sleep 0.5
        done
        
        echo ""
        
        if [ "$SUCCESS" = true ]; then
            RESTORE_SUCCESS=true
            USED_BAUD="115200"
            USED_ARGS="--no-stub (chunked)"
        fi
    fi
    
    if [ "$RESTORE_SUCCESS" = true ]; then
        echo ""
        echo "✓ Restore successful!"
        echo "  Method: ${USED_BAUD} baud${USED_ARGS:+ $USED_ARGS}"
        echo ""
        echo "The ESP32 should now be running the restored firmware."
        echo "You may need to reset the device or unplug/replug USB."
        exit 0
    else
        echo ""
        echo "✗ Restore failed with all methods!"
        echo ""
        echo "Troubleshooting steps:"
        echo "  1. Put ESP32 in bootloader mode (CRITICAL):"
        echo "     - Disconnect USB"
        echo "     - Hold BOOT button"
        echo "     - Connect USB while holding BOOT"
        echo "     - Wait 1 second"
        echo "     - Release BOOT button"
        echo "     - Run restore script immediately"
        echo ""
        echo "  2. Try a different USB cable (data cable, not charge-only)"
        echo "  3. Try a different USB port (prefer USB 2.0 over USB 3.0)"
        echo "  4. Close any programs using the serial port (Serial Monitor, etc.)"
        echo "  5. Verify the firmware file is valid and not corrupted"
        echo ""
        exit 1
    fi
fi

# ============================================================================
# BACKUP MODE (default)
# ============================================================================
echo "ESP32 Firmware Backup Tool"
echo "=========================="
echo ""

# Read chip info first
echo "Reading chip information..."
$ESPTOOL_CMD --port "$PORT" chip_id 2>/dev/null || echo "Warning: Could not read chip ID"

echo ""
echo "Backing up firmware..."
echo "This may take a few minutes..."

# Backup full flash (adjust size based on your ESP32 model)
# ESP32-C3 typically has 4MB flash
# Common sizes: 4MB (0x400000), 8MB (0x800000), 16MB (0x1000000)

# Try to detect flash size automatically
FLASH_SIZE="4MB"  # Default for ESP32-C3

# Read flash size from chip (with lower baud rate for stability)
CHIP_INFO=$($ESPTOOL_CMD --port "$PORT" --baud 115200 flash_id 2>&1)
if echo "$CHIP_INFO" | grep -q "Detected flash size"; then
    FLASH_SIZE=$(echo "$CHIP_INFO" | grep "Detected flash size" | sed 's/.*Detected flash size: //' | awk '{print $1}')
    echo "Detected flash size: $FLASH_SIZE"
fi

# Convert flash size to bytes for read_flash
case "$FLASH_SIZE" in
    "4MB"|"4 MB")
        FLASH_BYTES="0x400000"
        ;;
    "8MB"|"8 MB")
        FLASH_BYTES="0x800000"
        ;;
    "16MB"|"16 MB")
        FLASH_BYTES="0x1000000"
        ;;
    *)
        FLASH_BYTES="0x400000"  # Default to 4MB
        echo "Using default flash size: 4MB"
        ;;
esac

# Function to reset device connection
reset_device() {
    echo "  → Resetting device connection..."
    # Try to reset via RTS/DTR if supported
    $ESPTOOL_CMD --port "$PORT" --baud 115200 --before no_reset --after hard_reset chip_id >/dev/null 2>&1 || true
    sleep 2
}

# Function to verify backup file
verify_backup() {
    local file="$1"
    local expected_size="$2"
    
    if [ ! -f "$file" ] || [ ! -s "$file" ]; then
        return 1
    fi
    
    local file_size=$(stat -f%z "$file" 2>/dev/null || stat -c%s "$file" 2>/dev/null)
    local min_size=$((expected_size * 90 / 100))
    
    if [ "$file_size" -ge "$min_size" ]; then
        return 0
    fi
    return 1
}

# Function to attempt backup with given parameters
attempt_backup() {
    local baud="$1"
    local extra_args="$2"
    local output_file="$3"
    
    echo "Attempting backup at ${baud} baud${extra_args:+ with $extra_args}..."
    
    # Add small delay before attempting
    sleep 1
    
    if $ESPTOOL_CMD --port "$PORT" --baud "$baud" $extra_args read_flash 0x0 "$FLASH_BYTES" "$output_file" 2>&1 | tee /tmp/esptool_output.log; then
        if verify_backup "$output_file" "$((0x400000))"; then
            return 0
        fi
    fi
    
    # Check for specific errors
    if grep -q "Corrupt data\|Unable to verify\|Invalid head\|serial noise" /tmp/esptool_output.log 2>/dev/null; then
        echo "  → Communication error, trying next method..."
    fi
    
    rm -f "$output_file"
    return 1
}

# Try different baud rates and methods
BAUD_RATES=(115200 57600 9600 460800)
BACKUP_SUCCESS=false
USED_BAUD=""
USED_ARGS=""

# First, try with stub (faster but can be less reliable)
for BAUD in "${BAUD_RATES[@]}"; do
    if attempt_backup "$BAUD" "" "$OUTPUT_FILE"; then
        BACKUP_SUCCESS=true
        USED_BAUD="$BAUD"
        USED_ARGS=""
        break
    fi
    sleep 2  # Wait between attempts
done

# If that failed, try without stub (slower but more reliable)
if [ "$BACKUP_SUCCESS" = false ]; then
    echo ""
    echo "Standard method failed, trying without stub (slower but more reliable)..."
    for BAUD in "${BAUD_RATES[@]}"; do
        if attempt_backup "$BAUD" "--no-stub" "$OUTPUT_FILE"; then
            BACKUP_SUCCESS=true
            USED_BAUD="$BAUD"
            USED_ARGS="--no-stub"
            break
        fi
        sleep 2
    done
fi

# If still failed, try chunked reading (very slow but most reliable)
if [ "$BACKUP_SUCCESS" = false ]; then
    echo ""
    echo "Trying chunked reading method (very slow but most reliable)..."
    echo "This will read the flash in 64KB chunks..."
    
    CHUNK_SIZE=$((64 * 1024))  # 64KB chunks
    TOTAL_SIZE=$((0x400000))
    NUM_CHUNKS=$((TOTAL_SIZE / CHUNK_SIZE))
    TEMP_DIR=$(mktemp -d)
    CHUNK_FILES=()
    
    SUCCESS=true
    for ((i=0; i<NUM_CHUNKS; i++)); do
        OFFSET=$((i * CHUNK_SIZE))
        HEX_OFFSET=$(printf "0x%X" $OFFSET)
        HEX_SIZE=$(printf "0x%X" $CHUNK_SIZE)
        CHUNK_FILE="${TEMP_DIR}/chunk_${i}.bin"
        CHUNK_FILES+=("$CHUNK_FILE")
        
        printf "\rReading chunk %d/%d (offset: %s)..." $((i+1)) $NUM_CHUNKS $HEX_OFFSET
        
        if ! $ESPTOOL_CMD --port "$PORT" --baud 115200 --no-stub read_flash "$HEX_OFFSET" "$HEX_SIZE" "$CHUNK_FILE" >/dev/null 2>&1; then
            SUCCESS=false
            break
        fi
        sleep 0.5
    done
    
    echo ""
    
    if [ "$SUCCESS" = true ]; then
        echo "Combining chunks..."
        cat "${CHUNK_FILES[@]}" > "$OUTPUT_FILE"
        rm -rf "$TEMP_DIR"
        
        if verify_backup "$OUTPUT_FILE" "$TOTAL_SIZE"; then
            BACKUP_SUCCESS=true
            USED_BAUD="115200"
            USED_ARGS="--no-stub (chunked)"
        fi
    else
        rm -rf "$TEMP_DIR"
    fi
fi

# Clean up temp file
rm -f /tmp/esptool_output.log

if [ "$BACKUP_SUCCESS" = true ]; then
    echo ""
    echo "✓ Backup successful!"
    echo "  File: $OUTPUT_FILE"
    echo "  Size: $(ls -lh "$OUTPUT_FILE" | awk '{print $5}')"
    echo "  Method: ${USED_BAUD} baud${USED_ARGS:+ $USED_ARGS}"
    echo ""
    echo "To restore this backup later, use:"
    if [ -n "$PYTHON_CMD" ]; then
        if [[ "$USED_ARGS" != *"chunked"* ]]; then
            echo "  $PYTHON_CMD $ESPTOOL --port $PORT --baud $USED_BAUD ${USED_ARGS} write_flash 0x0 $OUTPUT_FILE"
        else
            echo "  $PYTHON_CMD $ESPTOOL --port $PORT --baud $USED_BAUD --no-stub write_flash 0x0 $OUTPUT_FILE"
        fi
    else
        if [[ "$USED_ARGS" != *"chunked"* ]]; then
            echo "  $ESPTOOL --port $PORT --baud $USED_BAUD ${USED_ARGS} write_flash 0x0 $OUTPUT_FILE"
        else
            echo "  $ESPTOOL --port $PORT --baud $USED_BAUD --no-stub write_flash 0x0 $OUTPUT_FILE"
        fi
    fi
else
    echo ""
    echo "✗ Backup failed with all methods!"
    echo ""
    echo "Troubleshooting steps:"
    echo "  1. Put ESP32 in bootloader mode (CRITICAL):"
    echo "     - Disconnect USB"
    echo "     - Hold BOOT button"
    echo "     - Connect USB while holding BOOT"
    echo "     - Wait 1 second"
    echo "     - Release BOOT button"
    echo "     - Run backup script immediately"
    echo ""
    echo "  2. Try a different USB cable (data cable, not charge-only)"
    echo "  3. Try a different USB port (prefer USB 2.0 over USB 3.0)"
    echo "  4. Close any programs using the serial port (Serial Monitor, etc.)"
    echo "  5. On macOS, you may need to install drivers:"
    echo "     - CH340/CH341: https://github.com/WCHSoftGroup/ch34xser_macos_driver"
    echo "     - CP210x: Usually built-in, but check System Preferences"
    echo ""
    echo "  6. Try manual backup with:"
    if [ -n "$PYTHON_CMD" ]; then
        echo "     $PYTHON_CMD $ESPTOOL --port $PORT --baud 115200 --no-stub read_flash 0x0 $FLASH_BYTES backup.bin"
    else
        echo "     $ESPTOOL --port $PORT --baud 115200 --no-stub read_flash 0x0 $FLASH_BYTES backup.bin"
    fi
    exit 1
fi
