#!/bin/bash
# Bambu Lab Filament Spool RFID Reader
# Reads and decodes RFID tags from Bambu filament spools using Proxmark3
# Based on: https://github.com/Bambu-Research-Group/RFID-Tag-Guide
#
# Usage:
#   ./read-bambu-spool.sh       - Scan a single spool
#   ./read-bambu-spool.sh -l    - Loop continuously, scanning spools until Ctrl+C

# ==========================================
# COLORS
# ==========================================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
GRAY='\033[0;90m'
BOLD='\033[1m'
NC='\033[0m' # No Color

# ==========================================
# CONFIGURATION
# ==========================================
PM3_CLIENT="${PM3_CLIENT:-/mnt/kt/rfid/software/proxmark3/client/proxmark3}"
LOOP_MODE=false
VERBOSE=false
POLL_INTERVAL=2  # seconds between scans in loop mode

# ==========================================
# ARGUMENT PARSING
# ==========================================
while getopts "lvh" opt; do
    case $opt in
        l)
            LOOP_MODE=true
            ;;
        v)
            VERBOSE=true
            ;;
        h)
            echo -e "${CYAN}Bambu Lab Filament Spool RFID Reader${NC}"
            echo ""
            echo -e "Usage: $0 [-l] [-v] [-h]"
            echo -e "  ${GREEN}-l${NC}  Loop mode: continuously scan for spools until Ctrl+C"
            echo -e "  ${GREEN}-v${NC}  Verbose: show Proxmark3 command output"
            echo -e "  ${GREEN}-h${NC}  Show this help message"
            exit 0
            ;;
        *)
            echo "Usage: $0 [-l] [-v] [-h]"
            exit 1
            ;;
    esac
done

# ==========================================
# PREFLIGHT CHECKS
# ==========================================

# Validate PM3_CLIENT binary exists and is executable
if [[ ! -f "$PM3_CLIENT" ]]; then
    echo -e "${RED}[✗]${NC} PM3_CLIENT binary not found: ${WHITE}${PM3_CLIENT}${NC}"
    echo -e "    Set ${CYAN}PM3_CLIENT${NC} to the path of your proxmark3 client binary."
    echo -e "    Example: ${GRAY}PM3_CLIENT=/usr/local/bin/proxmark3 $0${NC}"
    exit 1
fi

if [[ ! -x "$PM3_CLIENT" ]]; then
    echo -e "${RED}[✗]${NC} PM3_CLIENT binary is not executable: ${WHITE}${PM3_CLIENT}${NC}"
    echo -e "    Try: ${GRAY}chmod +x ${PM3_CLIENT}${NC}"
    exit 1
fi

# Verify the binary actually loads (catches dyld / missing library errors)
smoke_test_err=$("$PM3_CLIENT" --help 2>&1 >/dev/null)
smoke_test_exit=$?
if [[ $smoke_test_exit -ne 0 ]]; then
    echo -e "${RED}[✗]${NC} PM3_CLIENT binary failed to run: ${WHITE}${PM3_CLIENT}${NC}"
    if echo "$smoke_test_err" | grep -qiE "(dyld|Symbol not found|Library not loaded)"; then
        echo -e "    ${RED}Missing dependency:${NC}"
        echo "$smoke_test_err" | grep -iE "(dyld|Symbol not found|Library not loaded|Referenced from|Expected in)" | head -5 | while IFS= read -r line; do
            echo -e "    ${GRAY}${line}${NC}"
        done
        echo -e "    ${YELLOW}Try rebuilding proxmark3 or reinstalling its dependencies.${NC}"
    else
        echo -e "    ${GRAY}${smoke_test_err}${NC}" | head -5
    fi
    exit 1
fi

if [[ "$VERBOSE" == "true" ]]; then
    echo -e "${GRAY}[*] PM3_CLIENT: ${PM3_CLIENT}${NC}"
fi

# ==========================================
# HELPER FUNCTIONS
# ==========================================

# Portable uppercase conversion
to_upper() {
    echo "$1" | tr '[:lower:]' '[:upper:]'
}

find_port() {
    ls /dev/cu.usbmodem* 2>/dev/null | head -n 1
}

# Print status messages with colors
print_info() {
    echo -e "${BLUE}[*]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[✓]${NC} $1"
}

print_error() {
    echo -e "${RED}[✗]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[!]${NC} $1"
}

print_waiting() {
    echo -ne "${GRAY}[.]${NC} $1"
}

# Run PM3 command, returns output
# Sets global PM3_STDERR with stderr from last command for error inspection
PM3_STDERR=""
run_pm3_command() {
    local cmd="$1"
    local description="$2"
    local quiet="${3:-false}"
    local port
    
    port=$(find_port)
    if [[ -z "$port" ]]; then
        print_error "No Proxmark3 found. Connect via USB." >&2
        return 1
    fi
    
    if [[ "$quiet" != "true" ]]; then
        print_info "${description}..." >&2
    fi
    
    local output
    local stderr_file
    stderr_file=$(mktemp)
    output=$("$PM3_CLIENT" "$port" -c "$cmd" 2>"$stderr_file")
    local exit_code=$?
    PM3_STDERR=$(cat "$stderr_file")
    rm -f "$stderr_file"
    
    if [[ "$VERBOSE" == "true" && "$quiet" != "true" ]]; then
        echo -e "${GRAY}────────────────────────────────────────${NC}" >&2
        echo -e "${GRAY}${output}${PM3_STDERR:+\n${PM3_STDERR}}${NC}" | head -50 >&2
        echo -e "${GRAY}────────────────────────────────────────${NC}" >&2
    fi
    
    # Detect fatal client errors (dyld, segfault, missing symbols, etc.)
    local combined="${output}${PM3_STDERR}"
    if echo "$combined" | grep -qiE "(dyld|Symbol not found|segmentation fault|Segfault|SIGABRT|SIGSEGV|Killed|Bus error|illegal instruction)"; then
        print_error "Proxmark3 client crashed!" >&2
        echo -e "${RED}    Error details:${NC}" >&2
        echo "$combined" | grep -iE "(dyld|Symbol not found|Referenced from|Expected in|segmentation|SIGABRT|SIGSEGV|Killed|Bus error|illegal)" | head -5 | while IFS= read -r line; do
            echo -e "    ${GRAY}${line}${NC}" >&2
        done
        echo -e "    ${YELLOW}This usually means the proxmark3 client binary has a dependency issue.${NC}" >&2
        echo -e "    ${YELLOW}Try rebuilding: ${WHITE}cd /path/to/proxmark3 && make clean && make -j${NC}" >&2
        echo "$output"
        return 2  # special exit code for fatal client errors
    fi
    
    echo "$output"
    return $exit_code
}

# Decode hex string to ASCII (strips null bytes)
hex_to_ascii() {
    echo "$1" | xxd -r -p 2>/dev/null | LC_ALL=C tr -d '\0' | LC_ALL=C tr -cd '[:print:]'
}

# Decode little-endian 16-bit unsigned integer from hex
hex_to_uint16_le() {
    local hex="$1"
    local swapped="${hex:2:2}${hex:0:2}"
    echo $((16#$swapped))
}

# Decode little-endian 32-bit float from hex (uses perl, available on all systems)
hex_to_float_le() {
    local hex="$1"
    # Reverse bytes for little-endian to big-endian
    local reversed="${hex:6:2}${hex:4:2}${hex:2:2}${hex:0:2}"
    # Use perl for IEEE 754 float conversion (f> = big-endian float)
    perl -e "print sprintf('%.2f', unpack('f>', pack('H*', '$reversed')))" 2>/dev/null || echo "N/A"
}

# Map color hex to name - uses RGB analysis for better matching
get_color_name() {
    local hex
    hex=$(to_upper "$1")
    
    # Extract RGB components (hex is RRGGBBAA format)
    local r g b
    r=$((16#${hex:0:2}))
    g=$((16#${hex:2:2}))
    b=$((16#${hex:4:2}))
    
    # Check for exact matches first (common Bambu colors)
    case "$hex" in
        "000000FF") echo "Black"; return ;;
        "FFFFFFFF") echo "White"; return ;;
        "808080FF") echo "Grey"; return ;;
        "C0C0C0FF") echo "Silver"; return ;;
    esac
    
    # Calculate brightness and saturation
    local max min brightness saturation
    max=$r; [[ $g -gt $max ]] && max=$g; [[ $b -gt $max ]] && max=$b
    min=$r; [[ $g -lt $min ]] && min=$g; [[ $b -lt $min ]] && min=$b
    brightness=$(( (max + min) / 2 ))
    
    # Low brightness = dark/black
    if [[ $max -lt 30 ]]; then
        echo "Black"; return
    fi
    
    # High brightness, low saturation = white/grey
    if [[ $min -gt 200 ]]; then
        echo "White"; return
    fi
    
    # Grey detection (R ≈ G ≈ B)
    local diff=$(( max - min ))
    if [[ $diff -lt 30 ]]; then
        if [[ $brightness -gt 180 ]]; then
            echo "Light Grey"; return
        elif [[ $brightness -gt 80 ]]; then
            echo "Grey"; return
        else
            echo "Dark Grey"; return
        fi
    fi
    
    # Color detection based on dominant channel
    local color=""
    
    # Yellow: high R, high G, low B
    if [[ $r -gt 180 && $g -gt 180 && $b -lt 100 ]]; then
        color="Yellow"
    # Orange: high R, medium G, low B
    elif [[ $r -gt 200 && $g -gt 80 && $g -lt 180 && $b -lt 80 ]]; then
        color="Orange"
    # Red: high R, low G, low B
    elif [[ $r -gt 180 && $g -lt 100 && $b -lt 100 ]]; then
        color="Red"
    # Pink/Magenta: high R, low G, high B
    elif [[ $r -gt 180 && $g -lt 100 && $b -gt 180 ]]; then
        color="Magenta"
    # Purple: medium R, low G, high B
    elif [[ $r -gt 80 && $r -lt 180 && $g -lt 100 && $b -gt 150 ]]; then
        color="Purple"
    # Blue: low R, low G, high B
    elif [[ $r -lt 100 && $g -lt 150 && $b -gt 180 ]]; then
        color="Blue"
    # Cyan: low R, high G, high B
    elif [[ $r -lt 100 && $g -gt 180 && $b -gt 180 ]]; then
        color="Cyan"
    # Green: low R, high G, low B
    elif [[ $r -lt 100 && $g -gt 150 && $b -lt 100 ]]; then
        color="Green"
    # Lime: medium R, high G, low B
    elif [[ $r -gt 100 && $r -lt 200 && $g -gt 200 && $b -lt 100 ]]; then
        color="Lime"
    # Brown: medium R, low-medium G, low B
    elif [[ $r -gt 100 && $r -lt 180 && $g -gt 40 && $g -lt 120 && $b -lt 80 ]]; then
        color="Brown"
    # Beige/Tan: high R, high G, medium B
    elif [[ $r -gt 180 && $g -gt 150 && $b -gt 100 && $b -lt 180 ]]; then
        color="Beige"
    else
        # Fallback: determine by dominant channel
        if [[ $r -ge $g && $r -ge $b ]]; then
            if [[ $g -gt $(( r / 2 )) ]]; then
                color="Orange"
            else
                color="Red"
            fi
        elif [[ $g -ge $r && $g -ge $b ]]; then
            if [[ $r -gt $(( g / 2 )) ]]; then
                color="Yellow"
            else
                color="Green"
            fi
        else
            if [[ $r -gt $(( b / 2 )) ]]; then
                color="Purple"
            else
                color="Blue"
            fi
        fi
    fi
    
    echo "$color"
}

parse_dump_file() {
    local uid="$1"
    local uid_upper
    uid_upper=$(to_upper "$uid")
    
    # Proxmark3 saves files to home directory - may or may not have incrementing suffix
    local filename
    # Try with suffix first (newer versions), then without (older versions)
    filename=$(ls -t ~/hf-mf-"${uid_upper}"-dump-*.json ~/hf-mf-"${uid_upper}"-dump.json 2>/dev/null | head -1)
    
    if [[ -z "$filename" || ! -f "$filename" ]]; then
        print_error "Dump file for UID '${uid}' not found."
        return 1
    fi
    
    echo ""
    print_info "Parsing file: ${CYAN}${filename}${NC}"
    
    if ! command -v jq &>/dev/null; then
        print_error "jq is required. Install with: brew install jq"
        return 1
    fi
    
    # Read all blocks
    local b1 b2 b4 b5 b6 b8 b9 b10 b12 b13 b14 b16
    b1=$(jq -r '.blocks["1"] // empty' "$filename" 2>/dev/null)
    b2=$(jq -r '.blocks["2"] // empty' "$filename" 2>/dev/null)
    b4=$(jq -r '.blocks["4"] // empty' "$filename" 2>/dev/null)
    b5=$(jq -r '.blocks["5"] // empty' "$filename" 2>/dev/null)
    b6=$(jq -r '.blocks["6"] // empty' "$filename" 2>/dev/null)
    b8=$(jq -r '.blocks["8"] // empty' "$filename" 2>/dev/null)
    b9=$(jq -r '.blocks["9"] // empty' "$filename" 2>/dev/null)
    b10=$(jq -r '.blocks["10"] // empty' "$filename" 2>/dev/null)
    b12=$(jq -r '.blocks["12"] // empty' "$filename" 2>/dev/null)
    b13=$(jq -r '.blocks["13"] // empty' "$filename" 2>/dev/null)
    b14=$(jq -r '.blocks["14"] // empty' "$filename" 2>/dev/null)
    b16=$(jq -r '.blocks["16"] // empty' "$filename" 2>/dev/null)
    
    echo ""
    echo -e "${CYAN}╔══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}║${NC}${BOLD}                    BAMBU SPOOL DATA                          ${NC}${CYAN}║${NC}"
    echo -e "${CYAN}╠══════════════════════════════════════════════════════════════╣${NC}"
    
    # === IDENTIFICATION ===
    echo -e "${CYAN}║${NC} ${MAGENTA}IDENTIFICATION${NC}                                               ${CYAN}║${NC}"
    echo -e "${CYAN}╟──────────────────────────────────────────────────────────────╢${NC}"
    
    # Block 1: Tray Info Index
    if [[ -n "$b1" ]]; then
        local variant_id material_id
        variant_id=$(hex_to_ascii "${b1:0:16}")
        material_id=$(hex_to_ascii "${b1:16:16}")
        printf "${CYAN}║${NC}  Variant ID:      ${WHITE}%-42s${NC} ${CYAN}║${NC}\n" "$variant_id"
        printf "${CYAN}║${NC}  Material ID:     ${WHITE}%-42s${NC} ${CYAN}║${NC}\n" "$material_id"
    fi
    
    # Block 2: Filament Type (basic)
    if [[ -n "$b2" ]]; then
        local filament_type
        filament_type=$(hex_to_ascii "$b2")
        printf "${CYAN}║${NC}  Filament Type:   ${GREEN}${BOLD}%-42s${NC} ${CYAN}║${NC}\n" "$filament_type"
    fi
    
    # Block 4: Detailed Filament Type
    if [[ -n "$b4" ]]; then
        local detailed_type
        detailed_type=$(hex_to_ascii "$b4")
        printf "${CYAN}║${NC}  Detailed Type:   ${GREEN}${BOLD}%-42s${NC} ${CYAN}║${NC}\n" "$detailed_type"
    fi
    
    # Block 9: Tray UID - skip if it looks like garbage (encrypted data)
    if [[ -n "$b9" ]]; then
        local tray_uid
        tray_uid=$(hex_to_ascii "$b9")
        if [[ -n "$tray_uid" && "$tray_uid" =~ ^[A-Za-z0-9_-]+$ ]]; then
            printf "${CYAN}║${NC}  Tray UID:        ${WHITE}%-42s${NC} ${CYAN}║${NC}\n" "$tray_uid"
        fi
    fi
    
    echo -e "${CYAN}╟──────────────────────────────────────────────────────────────╢${NC}"
    echo -e "${CYAN}║${NC} ${MAGENTA}COLOR${NC}                                                        ${CYAN}║${NC}"
    echo -e "${CYAN}╟──────────────────────────────────────────────────────────────╢${NC}"
    
    # Block 5: Color
    if [[ -n "$b5" ]]; then
        local color_hex color_name
        color_hex="${b5:0:8}"
        color_name=$(get_color_name "$color_hex")
        printf "${CYAN}║${NC}  Color:           ${YELLOW}${BOLD}%-42s${NC} ${CYAN}║${NC}\n" "$color_name"
        printf "${CYAN}║${NC}  Color Hex:       ${WHITE}#%-41s${NC} ${CYAN}║${NC}\n" "${color_hex:0:6} (RGBA: $color_hex)"
    fi
    
    # Block 16: Extra Color Info (for multi-color/special)
    if [[ -n "$b16" ]]; then
        local format_id color_count
        format_id=$(hex_to_uint16_le "${b16:0:4}")
        if [[ "$format_id" -eq 2 ]]; then
            color_count=$(hex_to_uint16_le "${b16:4:4}")
            local second_color="${b16:8:8}"
            local rgba="${second_color:6:2}${second_color:4:2}${second_color:2:2}${second_color:0:2}"
            printf "${CYAN}║${NC}  Color Count:     ${WHITE}%-42s${NC} ${CYAN}║${NC}\n" "$color_count"
            printf "${CYAN}║${NC}  Second Color:    ${WHITE}#%-41s${NC} ${CYAN}║${NC}\n" "${rgba:0:6}"
        fi
    fi
    
    echo -e "${CYAN}╟──────────────────────────────────────────────────────────────╢${NC}"
    echo -e "${CYAN}║${NC} ${MAGENTA}PHYSICAL PROPERTIES${NC}                                          ${CYAN}║${NC}"
    echo -e "${CYAN}╟──────────────────────────────────────────────────────────────╢${NC}"
    
    # Block 5: Spool Weight, Diameter
    if [[ -n "$b5" ]]; then
        local spool_weight diameter
        spool_weight=$(hex_to_uint16_le "${b5:8:4}")
        diameter=$(hex_to_float_le "${b5:16:8}")
        printf "${CYAN}║${NC}  Spool Weight:    ${WHITE}%-42s${NC} ${CYAN}║${NC}\n" "${spool_weight}g"
        printf "${CYAN}║${NC}  Diameter:        ${WHITE}%-42s${NC} ${CYAN}║${NC}\n" "${diameter}mm"
    fi
    
    # Block 10: Spool Width
    if [[ -n "$b10" ]]; then
        local width_raw spool_width
        width_raw=$(hex_to_uint16_le "${b10:8:4}")
        if [[ "$width_raw" -gt 0 ]]; then
            # Auto-detect scale: if /100 gives reasonable width (46-100mm), use that
            # Otherwise use /10. Standard Bambu spools are ~53-68mm wide
            local width_100 width_10
            width_100=$(echo "scale=2; $width_raw / 100" | bc)
            width_10=$(echo "scale=1; $width_raw / 10" | bc)
            
            # Check if /100 gives reasonable spool width (46-100mm)
            if (( $(echo "$width_100 >= 46 && $width_100 <= 100" | bc -l) )); then
                spool_width="$width_100"
            else
                spool_width="$width_10"
            fi
            printf "${CYAN}║${NC}  Spool Width:     ${WHITE}%-42s${NC} ${CYAN}║${NC}\n" "${spool_width}mm"
        fi
    fi
    
    # Block 14: Filament Length
    if [[ -n "$b14" ]]; then
        local length
        length=$(hex_to_uint16_le "${b14:8:4}")
        if [[ "$length" -gt 0 ]]; then
            printf "${CYAN}║${NC}  Filament Length: ${WHITE}%-42s${NC} ${CYAN}║${NC}\n" "${length}m"
        fi
    fi
    
    # Block 8: Nozzle Diameter
    if [[ -n "$b8" ]]; then
        local nozzle_diameter
        nozzle_diameter=$(hex_to_float_le "${b8:24:8}")
        if [[ "$nozzle_diameter" != "N/A" && "$nozzle_diameter" != "0.00" ]]; then
            printf "${CYAN}║${NC}  Nozzle Diameter: ${WHITE}%-42s${NC} ${CYAN}║${NC}\n" "${nozzle_diameter}mm"
        fi
    fi
    
    echo -e "${CYAN}╟──────────────────────────────────────────────────────────────╢${NC}"
    echo -e "${CYAN}║${NC} ${MAGENTA}TEMPERATURE SETTINGS${NC}                                         ${CYAN}║${NC}"
    echo -e "${CYAN}╟──────────────────────────────────────────────────────────────╢${NC}"
    
    # Block 6: Temperatures
    if [[ -n "$b6" ]]; then
        local dry_temp dry_time bed_temp_type bed_temp max_hotend min_hotend
        dry_temp=$(hex_to_uint16_le "${b6:0:4}")
        dry_time=$(hex_to_uint16_le "${b6:4:4}")
        bed_temp_type=$(hex_to_uint16_le "${b6:8:4}")
        bed_temp=$(hex_to_uint16_le "${b6:12:4}")
        max_hotend=$(hex_to_uint16_le "${b6:16:4}")
        min_hotend=$(hex_to_uint16_le "${b6:20:4}")
        
        if [[ "$min_hotend" -gt 0 || "$max_hotend" -gt 0 ]]; then
            printf "${CYAN}║${NC}  Hotend Temp:     ${RED}%-44s${NC} ${CYAN}║${NC}\n" "${min_hotend}°C - ${max_hotend}°C"
        fi
        if [[ "$bed_temp" -gt 0 ]]; then
            printf "${CYAN}║${NC}  Bed Temp:        ${RED}%-43s${NC} ${CYAN}║${NC}\n" "${bed_temp}°C"
        fi
        if [[ "$dry_temp" -gt 0 ]]; then
            printf "${CYAN}║${NC}  Drying:          ${YELLOW}%-43s${NC} ${CYAN}║${NC}\n" "${dry_temp}°C for ${dry_time}h"
        fi
    fi
    
    echo -e "${CYAN}╟──────────────────────────────────────────────────────────────╢${NC}"
    echo -e "${CYAN}║${NC} ${MAGENTA}PRODUCTION INFO${NC}                                              ${CYAN}║${NC}"
    echo -e "${CYAN}╟──────────────────────────────────────────────────────────────╢${NC}"
    
    # Block 12: Production Date/Time
    local prod_datetime=""
    if [[ -n "$b12" ]]; then
        prod_datetime=$(hex_to_ascii "$b12")
        if [[ -n "$prod_datetime" ]]; then
            local formatted
            formatted=$(echo "$prod_datetime" | sed 's/_/-/g; s/-\([0-9][0-9]\)-\([0-9][0-9]\)$/ \1:\2/')
            printf "${CYAN}║${NC}  Produced:        ${WHITE}%-42s${NC} ${CYAN}║${NC}\n" "$formatted"
        fi
    fi
    
    # Block 13: Short Production Date
    if [[ -n "$b13" ]]; then
        local short_date
        short_date=$(hex_to_ascii "$b13")
        if [[ -n "$short_date" && "$short_date" != "$prod_datetime" ]]; then
            printf "${CYAN}║${NC}  Production Date: ${WHITE}%-42s${NC} ${CYAN}║${NC}\n" "$short_date"
        fi
    fi
    
    echo -e "${CYAN}╚══════════════════════════════════════════════════════════════╝${NC}"
    echo ""
}

# ==========================================
# MAIN EXECUTION
# ==========================================

# Check for Proxmark3 USB device on startup
check_connection() {
    local port
    port=$(find_port)
    if [[ -z "$port" ]]; then
        print_error "No Proxmark3 USB device detected"
        echo -e "       Please connect your Proxmark3 via USB"
        return 1
    fi
    print_success "Proxmark3 USB device found on ${CYAN}${port}${NC}"
    print_info "Using client: ${CYAN}${PM3_CLIENT}${NC}"
    return 0
}

if [[ "$LOOP_MODE" == "true" ]]; then
    echo ""
    echo -e "${CYAN}${BOLD}╔═══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}${BOLD}║${NC}     ${WHITE}${BOLD}🎨 BAMBU SPOOL SCANNER ${NC}${GRAY}(Loop Mode)${NC}                       ${CYAN}${BOLD}║${NC}"
    echo -e "${CYAN}${BOLD}╚═══════════════════════════════════════════════════════════════╝${NC}"
    echo ""
    
    check_connection || exit 1
    echo ""
    print_info "Press ${YELLOW}Ctrl+C${NC} to stop"
    echo ""
    
    last_uid=""
    scan_count=0
    
    # Trap Ctrl+C for clean exit
    trap 'echo ""; echo ""; print_success "Stopped. Scanned ${GREEN}${BOLD}$scan_count${NC} spool(s)."; exit 0' INT
    
    while true; do
        # Show that we're actively scanning
        echo -ne "\r${BLUE}[*]${NC} Scanning for spool...                                    "
        
        # Check Proxmark3 is still connected
        if [[ -z "$(find_port)" ]]; then
            echo ""
            print_error "Proxmark3 disconnected! Waiting for reconnection..."
            while [[ -z "$(find_port)" ]]; do
                sleep "$POLL_INTERVAL"
            done
            print_success "Proxmark3 reconnected"
            continue
        fi
        
        # Quick check for tag presence (capture output regardless of exit code)
        log=$(run_pm3_command "hf search" "Searching" true 2>&1)
        pm3_exit=$?
        
        # Fatal client error (exit code 2 = crash detected in run_pm3_command)
        if [[ $pm3_exit -eq 2 ]]; then
            echo ""
            print_error "Proxmark3 client has a fatal error (see above). Cannot continue."
            exit 1
        fi
        
        # Check if port is busy (proxmark3 client open elsewhere)
        if echo "$log" | grep -qiE "(locked|busy|already in use|exclusive|cannot open|could not open)"; then
            echo ""
            print_error "Proxmark3 port is busy - is another client already connected?"
            echo -e "    ${YELLOW}Close any other proxmark3 sessions and try again.${NC}"
            exit 1
        fi
        
        # Check for communication errors with the device
        if echo "$log" | grep -qiE "(cannot communicate with|Proxmark3 not found)"; then
            echo -e "\r${YELLOW}[!]${NC} Proxmark3 communication error, retrying...             "
            sleep "$POLL_INTERVAL"
            continue
        fi
        
        # Check for other unexpected errors (but not "no tag" which is normal)
        if [[ $pm3_exit -ne 0 ]] && ! echo "$log" | grep -qiE "(no known|can.t select)"; then
            echo ""
            print_warning "Unexpected error from Proxmark3 (exit code: $pm3_exit)"
            # Show stderr if available
            if [[ -n "$PM3_STDERR" ]]; then
                echo "$PM3_STDERR" | head -5 | while IFS= read -r line; do
                    echo -e "    ${GRAY}${line}${NC}"
                done
            fi
            # Show relevant lines from stdout (skip banner noise)
            echo "$log" | grep -iE "(error|fail|unable|timeout|refused|denied|locked|busy|cannot|could not|warning)" | head -5 | while IFS= read -r line; do
                echo -e "    ${GRAY}${line}${NC}"
            done
            sleep "$POLL_INTERVAL"
            continue
        fi
        
        uid=$(echo "$log" | grep -oE "UID: [0-9A-Fa-f ]+" | head -1 | sed 's/UID: //' | tr -d ' ')
        
        if [[ -z "$uid" ]]; then
            # No spool on reader
            echo -e "\r${GRAY}[.]${NC} No spool detected, waiting... ${GRAY}(scanned: ${scan_count})${NC}   "
            last_uid=""
            sleep "$POLL_INTERVAL"
            continue
        fi
        
        # Spool is on the reader
        if [[ "$uid" != "$last_uid" ]]; then
            # NEW spool detected (different UID)
            echo ""
            echo ""
            echo -e "${GREEN}${BOLD}════════════════════════════════════════════════════════════════${NC}"
            echo -e "${GREEN}${BOLD}  🆕 NEW SPOOL DETECTED${NC}"
            echo -e "${GREEN}${BOLD}════════════════════════════════════════════════════════════════${NC}"
            
            print_success "Found Tag UID: ${CYAN}${BOLD}${uid}${NC}"
            
            # Crack keys
            key_output=$(run_pm3_command "hf mf keygen -k 4 -u ${uid} -d" "Generating keys (Bambu KDF)")
            uid_upper=$(to_upper "$uid")
            key_file=$(echo "$key_output" | grep -oE "Saved.*to binary file \`[^\`]+\`" | grep -oE "/[^\`]+\.bin" | tail -1)
            if [[ -z "$key_file" ]]; then
                key_file=$(ls -t ~/hf-mf-"${uid_upper}"-key-*.bin 2>/dev/null | head -1)
            fi
            
            if [[ -n "$key_file" && -f "$key_file" ]]; then
                print_success "Key file: ${CYAN}${key_file}${NC}"
                run_pm3_command "hf mf dump -k ${key_file}" "Reading tag data" >/dev/null
                parse_dump_file "$uid"
                ((scan_count++))
            else
                print_error "Key file not found. Skipping."
            fi
            
            last_uid="$uid"
            echo ""
            print_info "Remove spool and place next one, or press ${YELLOW}Ctrl+C${NC} to stop..."
        else
            # Same spool still on reader - show "ready for next"
            echo -ne "\r${CYAN}[✓]${NC} Spool ${GRAY}${uid}${NC} on reader - remove to scan next          "
        fi
        
        sleep "$POLL_INTERVAL"
    done
else
    # Single scan mode
    echo ""
    echo -e "${CYAN}${BOLD}╔═══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}${BOLD}║${NC}     ${WHITE}${BOLD}🎨 BAMBU SPOOL SCANNER${NC}                                     ${CYAN}${BOLD}║${NC}"
    echo -e "${CYAN}${BOLD}╚═══════════════════════════════════════════════════════════════╝${NC}"
    echo ""
    
    check_connection || exit 1
    
    # STEP 1: Find UID
    log=$(run_pm3_command "hf search" "Searching for tag")
    pm3_exit=$?
    
    # Check for fatal client errors first
    if [[ $pm3_exit -eq 2 ]]; then
        exit 1
    fi
    
    uid=$(echo "$log" | grep -oE "UID: [0-9A-Fa-f ]+" | head -1 | sed 's/UID: //' | tr -d ' ')
    
    if [[ -z "$uid" ]]; then
        if [[ $pm3_exit -ne 0 ]]; then
            print_error "Proxmark3 command failed (exit code: $pm3_exit)"
            if [[ -n "$PM3_STDERR" ]]; then
                echo -e "    ${GRAY}${PM3_STDERR}${NC}" | head -5
            fi
        else
            print_error "No tag found. Place a spool on the reader."
        fi
        exit 1
    fi
    
    print_success "Found Tag UID: ${CYAN}${BOLD}${uid}${NC}"
    
    # STEP 2: Crack keys using KDF 4 and save to file
    key_output=$(run_pm3_command "hf mf keygen -k 4 -u ${uid} -d" "Generating keys (Bambu KDF)")
    
    # Extract key file path from output
    uid_upper=$(to_upper "$uid")
    key_file=$(echo "$key_output" | grep -oE "Saved.*to binary file \`[^\`]+\`" | grep -oE "/[^\`]+\.bin" | tail -1)
    if [[ -z "$key_file" ]]; then
        key_file=$(ls -t ~/hf-mf-"${uid_upper}"-key-*.bin 2>/dev/null | head -1)
    fi
    
    if [[ -z "$key_file" || ! -f "$key_file" ]]; then
        print_error "Key file not found. Keygen may have failed."
        exit 1
    fi
    
    print_success "Key file: ${CYAN}${key_file}${NC}"
    
    # STEP 3: Dump tag data using the key file
    run_pm3_command "hf mf dump -k ${key_file}" "Reading tag data" >/dev/null
    
    # STEP 4: Parse the dump
    parse_dump_file "$uid"
fi
